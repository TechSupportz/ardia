import Darwin
import Foundation
import os

public struct BrowserDatabaseLocation: Sendable {
  public static let fileName = "browser.db"
  public static let sidecarSuffixes = ["-journal", "-wal", "-shm"]
  public static let familyNames = sidecarSuffixes.map { fileName + $0 } + [fileName]

  public enum Failure: Error, Equatable {
    case moveFailed(Int32)
    case invalidSource(String)
  }

  public typealias Move = @Sendable (URL, URL) throws -> Void

  public let filesVisibleFolder: URL
  public let privateFolder: URL
  private let access = NSLock()

  public init(filesVisibleFolder: URL, privateFolder: URL) {
    self.filesVisibleFolder = filesVisibleFolder
    self.privateFolder = privateFolder
  }

  public static let app = BrowserDatabaseLocation(
    filesVisibleFolder: URL.documentsDirectory.appending(path: "SQLite", directoryHint: .isDirectory),
    privateFolder: URL.applicationSupportDirectory.appending(path: "SQLite", directoryHint: .isDirectory)
  )

  private static let settled: (folder: URL, moved: Bool)? = {
    do {
      return try app.settleDetails(now: .now, move: rename)
    } catch {
      Logger(subsystem: "com.ardia.browser.ios", category: "database").error("browser database move did not finish: \(String(describing: error), privacy: .public)")
      return nil
    }
  }()

  public static var settledFolder: URL? { settled?.folder }
  public static var movedAtLaunch: Bool { settled?.moved ?? false }

  public static var settledFile: URL? { settledFolder?.appending(path: fileName) }

  public static let rename: Move = { from, to in
    let failure: Int32 = from.withUnsafeFileSystemRepresentation { source in
      to.withUnsafeFileSystemRepresentation { target in
        guard let source, let target else { return EINVAL }
        return Darwin.rename(source, target) == 0 ? 0 : errno
      }
    }
    guard failure == 0 else { throw Failure.moveFailed(failure) }
  }

  @discardableResult
  public func settle(now: Date = .now, move: Move = BrowserDatabaseLocation.rename) throws -> URL {
    try settleDetails(now: now, move: move).folder
  }

  func settleDetails(now: Date, move: Move) throws -> (folder: URL, moved: Bool) {
    access.lock()
    defer { access.unlock() }
    let parent = privateFolder.deletingLastPathComponent()
    var moved = false
    let stamp = String(Int(now.timeIntervalSince1970 * 1000))
    let resumingQuarantine = Self.exists(Self.quarantineFolder(for: privateFolder))
    try Self.finishQuarantine(Self.fileName, in: privateFolder, stamp: stamp, move: move)
    let migration = parent.appending(path: "SQLite-migrating", directoryHint: .isDirectory)
    var source = try Self.sourceFamily(in: filesVisibleFolder)
    if !resumingQuarantine, !Self.exists(privateFolder.appending(path: Self.fileName)) {
      if !Self.exists(migration), source.contains(Self.fileName) {
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try move(filesVisibleFolder, migration)
      }
      if Self.exists(migration) {
        guard try Self.sourceFamily(in: migration).contains(Self.fileName) else { throw Failure.invalidSource(Self.fileName) }
        try Self.restoreOtherFiles(from: migration, to: filesVisibleFolder, move: move)
        if Self.exists(privateFolder) {
          try move(privateFolder, Self.aside(in: parent, named: "SQLite-stale-\(stamp)"))
        }
        try move(migration, privateFolder)
        moved = true
        source = try Self.sourceFamily(in: filesVisibleFolder)
      }
    }
    let archive = parent.appending(path: "SQLite-archiving", directoryHint: .isDirectory)
    while Self.exists(archive) || !source.isEmpty {
      if !Self.exists(archive) {
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try move(filesVisibleFolder, archive)
      }
      _ = try Self.sourceFamily(in: archive)
      try Self.restoreOtherFiles(from: archive, to: filesVisibleFolder, move: move)
      try move(archive, Self.aside(in: parent, named: "SQLite-left-in-documents-\(stamp)"))
      source = try Self.sourceFamily(in: filesVisibleFolder)
    }
    _ = filesVisibleFolder.withUnsafeFileSystemRepresentation { path in path.map { rmdir($0) } }
    return (privateFolder, moved)
  }

  public func setAside(_ name: String, stamp: String, move: Move = BrowserDatabaseLocation.rename) throws -> Bool {
    guard name == Self.fileName, Self.isPlainName(stamp) else { return false }
    return try access.withLock {
      let staging = Self.quarantineFolder(for: privateFolder)
      if !Self.exists(staging) {
        guard Self.exists(privateFolder.appending(path: name)) else { return false }
        try move(privateFolder, staging)
      }
      try Self.finishQuarantine(name, in: privateFolder, stamp: stamp, move: move)
      return true
    }
  }

  public func databaseExists() throws -> Bool {
    try Self.entryExists(privateFolder.appending(path: Self.fileName), kind: S_IFREG)
  }

  public var recoveryPending: Bool { Self.exists(Self.recoveryReceipt(for: privateFolder)) }

  public func acknowledgeRecovery() {
    try? FileManager.default.removeItem(at: Self.recoveryReceipt(for: privateFolder))
  }

  func beginRead() -> Bool {
    access.lock()
    if !Self.exists(Self.quarantineFolder(for: privateFolder)),
       Self.exists(privateFolder.appending(path: Self.fileName)) {
      return true
    }
    access.unlock()
    return false
  }

  func endRead() {
    access.unlock()
  }

  private static func recoveryReceipt(for folder: URL) -> URL {
    folder.deletingLastPathComponent().appending(path: "SQLite-recovery-pending")
  }

  private static func quarantineFolder(for folder: URL) -> URL {
    folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent)-quarantining", directoryHint: .isDirectory)
  }

  private static func finishQuarantine(_ name: String, in folder: URL, stamp: String, move: Move) throws {
    let staging = quarantineFolder(for: folder)
    guard exists(staging) else { return }
    try restoreOtherFiles(from: staging, to: folder, move: move)
    try Data().write(to: recoveryReceipt(for: folder), options: .atomic)
    let target = aside(in: folder.deletingLastPathComponent(), named: "\(name).corrupt-\(stamp)")
    try move(staging, target)
  }

  private static func restoreOtherFiles(from staging: URL, to original: URL, move: Move) throws {
    let manager = FileManager.default
    let files = try manager.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
    for file in files where !familyNames.contains(file.lastPathComponent) {
      try manager.createDirectory(at: original, withIntermediateDirectories: true)
      try move(file, aside(in: original, named: file.lastPathComponent))
    }
  }

  static func isPlainName(_ name: String) -> Bool {
    !name.isEmpty && name.count <= 128 && !name.hasPrefix(".") && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
  }

  private static func sourceFamily(in folder: URL) throws -> [String] {
    guard try entryExists(folder.deletingLastPathComponent(), kind: S_IFDIR),
          try entryExists(folder, kind: S_IFDIR) else { return [] }
    return try familyNames.filter { try entryExists(folder.appending(path: $0), kind: S_IFREG) }
  }

  private static func entryExists(_ url: URL, kind: mode_t) throws -> Bool {
    let path = url.path(percentEncoded: false)
    let entryPath = path.hasSuffix("/") ? String(path.dropLast()) : path
    var metadata = stat()
    if lstat(entryPath, &metadata) != 0 {
      if errno == ENOENT { return false }
      throw Failure.invalidSource(url.lastPathComponent)
    }
    guard metadata.st_mode & S_IFMT == kind else { throw Failure.invalidSource(url.lastPathComponent) }
    return true
  }

  private static func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
  }

  private static func aside(in folder: URL, named name: String) -> URL {
    var candidate = folder.appending(path: name)
    var attempt = 1
    while exists(candidate) {
      attempt += 1
      candidate = folder.appending(path: "\(name)-\(attempt)")
    }
    return candidate
  }
}
