import ArdiaSync
import Foundation
import SQLite3

@MainActor
public final class PhoneBrowsingSource: LocalBrowsingSource {
  public enum ReadFailure: Error, Equatable {
    case newerSchema(Int32)
    case unreadable(Int32)
  }

  nonisolated public static let schemaVersion: Int32 = 4
  nonisolated public static let syncedTabLimit = 30
  nonisolated public static let historyRetention: TimeInterval = 90 * 86_400
  nonisolated static let busyTimeoutMilliseconds: Int32 = 250
  nonisolated static let chunk = 500

  public let database: URL
  public let inbox: PhoneInbox
  private let engine: SQLiteEngine
  private let location: BrowserDatabaseLocation?
  private let isReady: () -> Bool
  private let now: () -> Date
  public var onReceived: (([ReceivedTab]) -> Void)?
  private var session: BrowsingReader?

  public init(database: URL, inbox: PhoneInbox, engine: SQLiteEngine, location: BrowserDatabaseLocation? = nil, isReady: @escaping () -> Bool = { true }, now: @escaping () -> Date = Date.init) {
    self.database = database
    self.inbox = inbox
    self.engine = engine
    self.location = location
    self.isReady = isReady
    self.now = now
  }

  isolated deinit {
    session?.end()
  }

  public func read(_ request: LocalBrowsingRequest) async throws -> LocalBrowsingRead {
    endRead()
    guard isReady() else { throw LocalBrowsingNotReady() }
    return try await Self.readApart(request, database: database, inbox: inbox, engine: engine, location: location, now: now())
  }

  @concurrent
  nonisolated static func readApart(_ request: LocalBrowsingRequest, database: URL, inbox: PhoneInbox, engine: SQLiteEngine, location: BrowserDatabaseLocation?, now: Date) async throws -> LocalBrowsingRead {
    let reader = BrowsingReader(database: database, inbox: inbox, engine: engine, location: location, now: now)
    try reader.begin(snapshotRemovals: request.visitsSince != nil || !request.dueUrls.isEmpty)
    defer { reader.end() }
    var visits = try request.visitsSince.map { try reader.syncedVisits(since: $0) }
    if !request.dueUrls.isEmpty { visits = (visits ?? []) + (try reader.syncedVisits(urls: request.dueUrls)) }
    return LocalBrowsingRead(tabs: try reader.syncedTabs(), visits: visits)
  }

  public func beginRead() throws {
    endRead()
    guard isReady() else { throw LocalBrowsingNotReady() }
    let reader = BrowsingReader(database: database, inbox: inbox, engine: engine, location: location, now: now())
    try reader.begin()
    session = reader
  }

  public func endRead() {
    session?.end()
    session = nil
  }

  public func syncedTabs() throws -> [LocalTabRecord] {
    try withRead { try $0.syncedTabs() }
  }

  public enum TabProfile: Equatable, Sendable {
    case unassigned
    case profile(String)
  }

  public func tabProfile(_ id: String) throws -> TabProfile? {
    try withRead { try $0.tabProfile(id) }
  }

  public func syncedVisits(since: Date) throws -> [LocalVisitRecord] {
    try withRead { try $0.syncedVisits(since: since) }
  }

  public func syncedVisits(urls: Set<String>) throws -> [LocalVisitRecord] {
    try withRead { try $0.syncedVisits(urls: urls) }
  }

  public func removeVisits(urls: Set<String>, profileSyncId: String?) throws {
    guard !urls.isEmpty else { return }
    guard inbox.remove(PhoneInbox.Removal(profileSyncId: profileSyncId, urls: urls)) else { throw PhoneInbox.WriteFailed() }
  }

  public func receive(_ tabs: [ReceivedTab]) -> Bool {
    let kept = tabs.filter { Self.isSyncable($0.url) }
    guard inbox.receive(kept) else { return false }
    if !kept.isEmpty { onReceived?(kept) }
    return true
  }

  nonisolated public static func isSyncable(_ url: String) -> Bool {
    let lower = url.lowercased()
    return lower.hasPrefix("https://") || lower.hasPrefix("http://")
  }

  private func withRead<Value>(_ body: (BrowsingReader) throws -> Value) throws -> Value {
    if let session { return try body(session) }
    try beginRead()
    defer { endRead() }
    guard let session else { throw ReadFailure.unreadable(SQLITE_MISUSE) }
    return try body(session)
  }
}

final class BrowsingReader {
  typealias ReadFailure = PhoneBrowsingSource.ReadFailure

  private let database: URL
  private let inbox: PhoneInbox
  private let engine: SQLiteEngine
  private let location: BrowserDatabaseLocation?
  private let now: Date
  private var connection: OpaquePointer?
  private var holdsLocation = false
  private var reading = false
  private var empty = false
  private var pendingRemovals: [String?: Set<String>]?

  init(database: URL, inbox: PhoneInbox, engine: SQLiteEngine, location: BrowserDatabaseLocation?, now: Date) {
    self.database = database
    self.inbox = inbox
    self.engine = engine
    self.location = location
    self.now = now
  }

  deinit { end() }

  func begin(snapshotRemovals: Bool = false) throws {
    if let location {
      guard location.beginRead() else { throw LocalBrowsingNotReady() }
      holdsLocation = true
    } else if !FileManager.default.fileExists(atPath: database.path(percentEncoded: false)) {
      empty = true
      reading = true
      return
    }
    do {
      if snapshotRemovals { pendingRemovals = inbox.pendingRemovalUrls() }
      let handle = try open(database.path(percentEncoded: false))
      connection = handle
      engine.busyTimeout(handle, PhoneBrowsingSource.busyTimeoutMilliseconds)
      try execute("PRAGMA query_only = ON")
      try execute("BEGIN")
      reading = true
      let version = try rows("PRAGMA user_version", []).first?.first.flatMap { $0 as? Int64 }.map { Int32(truncatingIfNeeded: $0) } ?? 0
      if version > PhoneBrowsingSource.schemaVersion { throw ReadFailure.newerSchema(version) }
      if version == 0, location != nil { throw LocalBrowsingNotReady() }
      empty = version == 0
    } catch {
      end()
      throw error
    }
  }

  func end() {
    if let connection {
      if reading { _ = engine.exec(connection, "ROLLBACK") }
      engine.close(connection)
    }
    connection = nil
    reading = false
    empty = false
    pendingRemovals = nil
    if holdsLocation {
      holdsLocation = false
      location?.endRead()
    }
  }

  func syncedTabs() throws -> [LocalTabRecord] {
    guard !empty else { return [] }
    var counts: [String?: Int] = [:]
    return try rows("SELECT url, title, lastActive, profileSyncId FROM tabs WHERE archivedAt IS NULL", [])
      .compactMap { row -> LocalTabRecord? in
        guard let url = row[0] as? String, PhoneBrowsingSource.isSyncable(url) else { return nil }
        return LocalTabRecord(url: url, title: row[1] as? String ?? "", lastActive: Self.date(row[2]), profileSyncId: row[3] as? String)
      }
      .sorted { $0.lastActive > $1.lastActive }
      .filter { tab in
        let count = counts[tab.profileSyncId, default: 0]
        counts[tab.profileSyncId] = count + 1
        return count < PhoneBrowsingSource.syncedTabLimit
      }
  }

  func tabProfile(_ id: String) throws -> PhoneBrowsingSource.TabProfile? {
    guard !empty, let row = try rows("SELECT profileSyncId FROM tabs WHERE id = ? AND archivedAt IS NULL", [id]).first else { return nil }
    return (row[0] as? String).map(PhoneBrowsingSource.TabProfile.profile) ?? .unassigned
  }

  func syncedVisits(since: Date) throws -> [LocalVisitRecord] {
    guard !empty else { return [] }
    return try visits("SELECT url, title, visitedAt, profileSyncId FROM visits WHERE visitedAt >= ? ORDER BY visitedAt, id", [Self.milliseconds(since)])
  }

  func syncedVisits(urls: Set<String>) throws -> [LocalVisitRecord] {
    guard !empty, !urls.isEmpty else { return [] }
    let cutoff = Self.milliseconds(now.addingTimeInterval(-PhoneBrowsingSource.historyRetention))
    let list = urls.sorted()
    var found: [LocalVisitRecord] = []
    let chunk = PhoneBrowsingSource.chunk
    for start in stride(from: 0, to: list.count, by: chunk) {
      let part = Array(list[start..<min(start + chunk, list.count)])
      let marks = Array(repeating: "?", count: part.count).joined(separator: ",")
      found += try visits("SELECT url, title, visitedAt, profileSyncId FROM visits WHERE url IN (\(marks)) AND visitedAt >= ? ORDER BY visitedAt, id", part + [cutoff])
    }
    return found
  }

  private func visits(_ sql: String, _ arguments: [Any]) throws -> [LocalVisitRecord] {
    let removed = pendingRemovals ?? inbox.pendingRemovalUrls()
    var order: [String] = []
    var records: [String: LocalVisitRecord] = [:]
    for row in try rows(sql, arguments) {
      guard let url = row[0] as? String else { continue }
      let title = row[1] as? String ?? ""
      let at = Self.date(row[2])
      let profile = row[3] as? String
      if removed[profile]?.contains(url) == true { continue }
      let key = "\(profile ?? "")\u{0}\(profile == nil ? "n" : "p")\u{0}\(url)"
      if var record = records[key] {
        record.visitedAt.append(at)
        if !title.isEmpty { record.title = title }
        records[key] = record
      } else {
        order.append(key)
        records[key] = LocalVisitRecord(url: url, title: title, visitedAt: [at], profileSyncId: profile)
      }
    }
    return order.compactMap { records[$0] }
  }

  private func open(_ path: String) throws -> OpaquePointer {
    let (opened, handle) = engine.open(path, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX)
    guard opened == SQLITE_OK, let handle else {
      if let handle { engine.close(handle) }
      throw Self.failure(opened)
    }
    return handle
  }

  private func execute(_ sql: String) throws {
    guard let connection else { throw ReadFailure.unreadable(SQLITE_MISUSE) }
    let result = engine.exec(connection, sql)
    guard result == SQLITE_OK else { throw Self.failure(result) }
  }

  private func rows(_ sql: String, _ arguments: [Any]) throws -> [[Any?]] {
    guard let connection else { throw ReadFailure.unreadable(SQLITE_MISUSE) }
    let (prepared, statement) = engine.prepare(connection, sql)
    guard prepared == SQLITE_OK, let statement else { throw Self.failure(prepared) }
    defer { engine.finalize(statement) }
    for (index, argument) in arguments.enumerated() {
      let position = Int32(index + 1)
      switch argument {
      case let text as String: engine.bindText(statement, position, text)
      case let number as Int64: engine.bindInt64(statement, position, number)
      default: engine.bindNull(statement, position)
      }
    }
    var found: [[Any?]] = []
    while true {
      let step = engine.step(statement)
      if step == SQLITE_DONE { break }
      guard step == SQLITE_ROW else { throw Self.failure(step) }
      found.append((0..<engine.columnCount(statement)).map { column -> Any? in
        switch engine.columnType(statement, column) {
        case SQLITE_NULL: return nil
        case SQLITE_INTEGER: return engine.columnInt64(statement, column)
        case SQLITE_FLOAT: return engine.columnDouble(statement, column)
        default: return engine.columnText(statement, column)
        }
      })
    }
    return found
  }

  static func failure(_ code: Int32) -> any Error {
    let primary = code & 0xff
    if primary == SQLITE_BUSY || primary == SQLITE_LOCKED { return LocalBrowsingBusy() }
    return ReadFailure.unreadable(code)
  }

  private static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

  private static func date(_ value: Any?) -> Date {
    switch value {
    case let number as Int64: Date(timeIntervalSince1970: Double(number) / 1000)
    case let number as Double: Date(timeIntervalSince1970: number / 1000)
    default: .distantPast
    }
  }
}
