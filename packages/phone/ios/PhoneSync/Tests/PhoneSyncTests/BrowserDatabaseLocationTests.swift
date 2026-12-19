import ArdiaSync
import Darwin
import Foundation
import SQLite3
import Synchronization
import Testing
@testable import PhoneSync

struct BrowserDatabaseLocationTests {
  final class Container {
    let root = FileManager.default.temporaryDirectory.appending(path: "db-location-\(UUID().uuidString)", directoryHint: .isDirectory)
    var documents: URL { root.appending(path: "Documents/SQLite", directoryHint: .isDirectory) }
    var support: URL { root.appending(path: "Library/Application Support/SQLite", directoryHint: .isDirectory) }
    var location: BrowserDatabaseLocation { BrowserDatabaseLocation(filesVisibleFolder: documents, privateFolder: support) }

    init() throws {
      try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: support.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func names(_ folder: URL) -> [String] {
      ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted()
    }

    func exists(_ folder: URL) -> Bool {
      FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    func writeCrashedDatabase(titles: [String], to folder: URL? = nil) throws {
      let target = folder ?? documents
      let live = root.appending(path: "live-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
      var handle: OpaquePointer?
      #expect(sqlite3_open(live.appending(path: "browser.db").path(percentEncoded: false), &handle) == SQLITE_OK)
      defer { sqlite3_close(handle) }
      #expect(sqlite3_exec(handle, "PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0; CREATE TABLE tabs (title TEXT NOT NULL)", nil, nil, nil) == SQLITE_OK)
      for title in titles {
        #expect(sqlite3_exec(handle, "INSERT INTO tabs VALUES ('\(title)')", nil, nil, nil) == SQLITE_OK)
      }
      for name in ["browser.db", "browser.db-wal", "browser.db-shm"] {
        try FileManager.default.copyItem(at: live.appending(path: name), to: target.appending(path: name))
      }
    }

    func copies(named prefix: String) -> [URL] {
      let parent = support.deletingLastPathComponent()
      return names(parent).filter { $0.hasPrefix(prefix) }.map { parent.appending(path: $0) }
    }

    func titles(in folder: URL) -> [String] {
      var handle: OpaquePointer?
      guard sqlite3_open(folder.appending(path: "browser.db").path(percentEncoded: false), &handle) == SQLITE_OK else { return [] }
      defer { sqlite3_close(handle) }
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(handle, "SELECT title FROM tabs ORDER BY rowid", -1, &statement, nil) == SQLITE_OK else { return [] }
      defer { sqlite3_finalize(statement) }
      var titles: [String] = []
      while sqlite3_step(statement) == SQLITE_ROW { titles.append(String(cString: sqlite3_column_text(statement, 0))) }
      return titles
    }
  }

  struct Crash: Error {}

  static func crashing(after allowed: Int) -> BrowserDatabaseLocation.Move {
    let count = Mutex(0)
    return { from, to in
      let attempt = count.withLock { value in
        value += 1
        return value
      }
      guard attempt <= allowed else { throw Crash() }
      try BrowserDatabaseLocation.rename(from, to)
    }
  }

  @Test func `an upgrade moves the database with the writes still in its log out of Documents`() throws {
    let container = try Container()
    try container.writeCrashedDatabase(titles: ["Red Pandas", "Otters"])
    #expect(container.names(container.documents).contains("browser.db-wal"))

    let result = try container.location.settleDetails(now: .now, move: BrowserDatabaseLocation.rename)
    #expect(result.folder == container.support)
    #expect(result.moved)
    #expect(try !container.location.settleDetails(now: .now, move: BrowserDatabaseLocation.rename).moved)

    #expect(!container.exists(container.documents))
    #expect(container.names(container.support) == ["browser.db", "browser.db-shm", "browser.db-wal"])
    #expect(container.titles(in: container.support) == ["Red Pandas", "Otters"])
  }

  @Test(arguments: 0...2)
  func `a move stopped after any step finishes on the next launch without losing a write`(stepsBeforeCrash: Int) throws {
    let container = try Container()
    try container.writeCrashedDatabase(titles: ["Red Pandas", "Otters"])

    do {
      try container.location.settle(move: Self.crashing(after: stepsBeforeCrash))
    } catch is Crash {}
    let orphanLogs = container.names(container.support).filter { $0.hasPrefix("browser.db-") }
    #expect(orphanLogs.isEmpty || container.exists(container.support.appending(path: "browser.db")))

    try container.location.settle()
    try container.location.settle()

    #expect(container.names(container.support) == ["browser.db", "browser.db-shm", "browser.db-wal"])
    #expect(container.titles(in: container.support) == ["Red Pandas", "Otters"])
    #expect(!container.exists(container.documents))
    #expect(!container.exists(container.root.appending(path: "Library/Application Support/SQLite-migrating")))
  }

  @Test(arguments: ["Documents", "SQLite", "browser.db", "browser.db-wal", "browser.db-shm", "browser.db-journal"])
  func `migration rejects symlinked source directories and family members`(name: String) throws {
    let container = try Container()
    let manager = FileManager.default
    let outside = container.root.appending(path: "outside")
    let source: URL
    switch name {
    case "Documents": source = container.documents.deletingLastPathComponent()
    case "SQLite": source = container.documents
    default: source = container.documents.appending(path: name)
    }
    try container.writeCrashedDatabase(titles: ["Kept"])
    if name == "browser.db-journal" { try Data().write(to: source) }
    try manager.moveItem(at: source, to: outside)
    try #require(symlink(outside.path, source.path) == 0)

    #expect(throws: BrowserDatabaseLocation.Failure.invalidSource(name)) {
      try container.location.settle()
    }
    #expect(try manager.destinationOfSymbolicLink(atPath: source.path) == outside.path)
    #expect(container.exists(outside))
    #expect(container.copies(named: "SQLite").isEmpty)
  }

  @Test(arguments: ["SQLite", "browser.db-wal"])
  func `migration rejects a non-directory source or non-file sidecar`(name: String) throws {
    let container = try Container()
    let manager = FileManager.default
    if name == "SQLite" {
      try manager.removeItem(at: container.documents)
      try Data().write(to: container.documents)
    } else {
      try container.writeCrashedDatabase(titles: ["Kept"])
      let sidecar = container.documents.appending(path: name)
      try manager.removeItem(at: sidecar)
      try manager.createDirectory(at: sidecar, withIntermediateDirectories: false)
    }
    #expect(throws: BrowserDatabaseLocation.Failure.invalidSource(name)) {
      try container.location.settle()
    }
    #expect(container.copies(named: "SQLite").isEmpty)
  }

  @Test func `a first launch has nothing to move and opens in Application Support`() throws {
    let container = try Container()
    try FileManager.default.removeItem(at: container.documents)

    #expect(try container.location.settle() == container.support)
    #expect(container.names(container.root.appending(path: "Library/Application Support")).isEmpty)
    #expect(!container.exists(container.documents))
  }

  @Test func `a database an older build left in Documents after the move is kept aside, out of Files, and the moved one wins`() throws {
    let container = try Container()
    try container.writeCrashedDatabase(titles: ["Moved"])
    try container.location.settle()
    try container.writeCrashedDatabase(titles: ["Older Build"])

    try container.location.settle()

    #expect(!container.exists(container.documents))
    #expect(container.titles(in: container.support) == ["Moved"])
    let kept = try #require(container.names(container.root.appending(path: "Library/Application Support")).first { $0.hasPrefix("SQLite-left-in-documents-") })
    #expect(container.titles(in: container.root.appending(path: "Library/Application Support/\(kept)")) == ["Older Build"])
  }

  @Test func `other files in the Documents folder stay where they are`() throws {
    let container = try Container()
    try container.writeCrashedDatabase(titles: ["Red Pandas"])
    try Data("lab".utf8).write(to: container.documents.appending(path: "page-lab.db"))

    try container.location.settle()

    #expect(container.names(container.documents) == ["page-lab.db"])
    #expect(container.titles(in: container.support) == ["Red Pandas"])
  }

  @Test(arguments: [false, true])
  func `a downgrade recreating a WAL during staging leaves both committed states readable`(archiving: Bool) throws {
    let container = try Container()
    if archiving {
      try container.writeCrashedDatabase(titles: ["Active"])
      try container.location.settle()
    }
    try container.writeCrashedDatabase(titles: ["First family"])
    #expect(throws: Crash.self) {
      try container.location.settle(move: Self.crashing(after: 1))
    }
    try container.writeCrashedDatabase(titles: ["Recreated WAL", "Second commit"])
    try container.location.settle()

    #expect(container.titles(in: container.support) == [archiving ? "Active" : "First family"])
    let copies = container.copies(named: "SQLite-left-in-documents-").map { container.titles(in: $0) }
    #expect(copies.contains(["Recreated WAL", "Second commit"]))
    #expect(copies.count == (archiving ? 2 : 1))
    #expect(copies.contains(["First family"]) == archiving)
  }

  @Test func `a corrupt database is set aside with its log and unrelated files stay put`() throws {
    let container = try Container()
    try container.writeCrashedDatabase(titles: ["Red Pandas"])
    try container.location.settle()
    try Data("lab".utf8).write(to: container.support.appending(path: "page-lab.db"))

    #expect(try container.location.setAside("browser.db", stamp: "42"))
    let kept = try #require(container.copies(named: "browser.db.corrupt-42").first)
    #expect(container.names(kept) == ["browser.db", "browser.db-shm", "browser.db-wal"])
    #expect(container.titles(in: kept) == ["Red Pandas"])
    #expect(container.names(container.support) == ["page-lab.db"])

    #expect(try !container.location.setAside("../Documents/browser.db", stamp: "43"))
    #expect(try !container.location.setAside("browser.db", stamp: "../43"))
    #expect(try !container.location.setAside("browser.db", stamp: "44"))
  }

  private static func wait(_ signal: DispatchSemaphore, _ timeout: DispatchTimeInterval = .seconds(5)) async -> Bool {
    await withCheckedContinuation { result in
      DispatchQueue.global().async {
        result.resume(returning: signal.wait(timeout: .now() + timeout) == .success)
      }
    }
  }

  @MainActor
  @Test func `quarantine waits for an active Sync handle to close and Sync waits for a fresh store`() async throws {
    let container = try Container()
    let location = container.location
    let folder = container.support
    let database = folder.appending(path: "browser.db")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let writer = try Writer(database)
    try writer.tab("https://old.example/", at: .now)
    writer.close()

    let closing = DispatchSemaphore(value: 0)
    let allowClose = DispatchSemaphore(value: 0)
    var engine = SQLiteEngine.system
    let close = engine.close
    engine.close = { handle in
      closing.signal()
      #expect(allowClose.wait(timeout: .now() + 5) == .success)
      close(handle)
    }
    let inbox = PhoneInbox(file: container.root.appending(path: "inbox.json"))
    let source = PhoneBrowsingSource(database: database, inbox: inbox, engine: engine, location: location)
    let request = LocalBrowsingRequest(visitsSince: nil, dueUrls: [])
    let active = Task { try await source.read(request) }
    try #require(await Self.wait(closing))

    let quarantineStarted = DispatchSemaphore(value: 0)
    let staged = DispatchSemaphore(value: 0)
    let allowPublication = DispatchSemaphore(value: 0)
    let quarantine = Task {
      try await withCheckedThrowingContinuation { (result: CheckedContinuation<Bool, any Error>) in
        DispatchQueue.global().async {
          quarantineStarted.signal()
          result.resume(with: Result {
            try location.setAside("browser.db", stamp: "42") { from, to in
              try BrowserDatabaseLocation.rename(from, to)
              if from == folder {
                staged.signal()
                #expect(allowPublication.wait(timeout: .now() + 5) == .success)
              }
            }
          })
        }
      }
    }
    try #require(await Self.wait(quarantineStarted))
    let stagedTooEarly = await Self.wait(staged, .milliseconds(100))
    #expect(!stagedTooEarly)
    allowClose.signal()
    #expect(try await active.value.tabs.map(\.url) == ["https://old.example/"])
    if !stagedTooEarly { try #require(await Self.wait(staged)) }

    let subsequent = PhoneBrowsingSource(database: database, inbox: inbox, engine: .system, location: location)
    let readFinished = DispatchSemaphore(value: 0)
    let pending = Task {
      defer { readFinished.signal() }
      return try await subsequent.read(request)
    }
    let finishedDuringRename = await Self.wait(readFinished, .milliseconds(100))
    #expect(!finishedDuringRename)
    allowPublication.signal()
    #expect(try await quarantine.value)
    await #expect(throws: LocalBrowsingNotReady.self) {
      try await pending.value
    }

    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let fresh = try Writer(database)
    try fresh.tab("https://fresh.example/", at: .now)
    #expect(try await subsequent.read(request).tabs.map(\.url) == ["https://fresh.example/"])
  }

  @Test func `a quarantine interrupted before publication survives reopening with a fresh database`() throws {
    let container = try Container()
    try container.writeCrashedDatabase(titles: ["Kept for recovery"])
    try container.location.settle()
    #expect(throws: Crash.self) {
      _ = try container.location.setAside("browser.db", stamp: "7", move: Self.crashing(after: 1))
    }
    #expect(container.names(container.support).isEmpty)
    try container.writeCrashedDatabase(titles: ["Fresh"], to: container.support)
    try container.location.settle()

    let kept = try #require(container.copies(named: "browser.db.corrupt-").first)
    #expect(container.titles(in: kept) == ["Kept for recovery"])
    #expect(container.titles(in: container.support) == ["Fresh"])
    #expect(container.copies(named: "SQLite-quarantining").isEmpty)
    #expect(container.location.recoveryPending)
    container.location.acknowledgeRecovery()
    #expect(!container.location.recoveryPending)
  }
}
