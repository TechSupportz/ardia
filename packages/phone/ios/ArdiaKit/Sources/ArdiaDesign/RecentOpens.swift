import Foundation

public struct RecentOpens: Equatable, Sendable {
  public static let window: TimeInterval = 10
  public static let limit = 128

  private var inFlight: Set<UUID> = []
  private var cleanupPending: Set<UUID> = []
  private var opened: [(id: UUID, at: Date)] = []

  public init() {}

  public mutating func begin(_ id: UUID, now: Date, store: SystemStore? = nil) -> Bool {
    opened.removeAll { now.timeIntervalSince($0.at) >= Self.window || $0.at > now }
    guard !cleanupPending.contains(id), store?.hasConsumedShareOpen(id) != true, !opened.contains(where: { $0.id == id }) else { return false }
    return inFlight.insert(id).inserted
  }

  public mutating func acknowledge(_ id: UUID, now: Date, store: SystemStore? = nil) {
    guard inFlight.remove(id) != nil else { return }
    opened.append((id, now))
    if opened.count > Self.limit { opened.removeFirst(opened.count - Self.limit) }
    if let store, !store.finishShareOpen(id) { cleanupPending.insert(id) }
  }

  public mutating func retryCleanup(in store: SystemStore) {
    cleanupPending = cleanupPending.filter { !store.finishShareOpen($0) }
  }

  public static func == (left: RecentOpens, right: RecentOpens) -> Bool {
    left.inFlight == right.inFlight && left.cleanupPending == right.cleanupPending
      && left.opened.elementsEqual(right.opened) { $0.id == $1.id && $0.at == $1.at }
  }
}

extension SystemStore {
  private var consumedOpensDirectory: URL { directory.appending(path: "ConsumedOpens", directoryHint: .isDirectory) }

  private func consumedOpenFile(_ id: UUID) -> URL {
    consumedOpensDirectory.appending(path: id.uuidString)
  }

  func hasConsumedShareOpen(_ id: UUID) -> Bool {
    FileManager.default.fileExists(atPath: consumedOpenFile(id).path(percentEncoded: false))
  }

  func recordShareOpen(_ id: UUID) -> Bool {
    let marker = consumedOpenFile(id)
    let files = FileManager.default
    guard !hasConsumedShareOpen(id) else { return true }
    do {
      try files.createDirectory(at: consumedOpensDirectory, withIntermediateDirectories: true)
      try Data().write(to: marker, options: [.withoutOverwriting, Self.fileProtection])
      pruneShareOpenReceipts(keeping: id)
      return true
    } catch {
      return hasConsumedShareOpen(id)
    }
  }

  fileprivate func finishShareOpen(_ id: UUID) -> Bool {
    let marked = recordShareOpen(id)
    return removeFromInbox(id) || !contains(id) || marked
  }

  private func pruneShareOpenReceipts(keeping id: UUID) {
    let files = FileManager.default
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
    guard let entries = try? files.contentsOfDirectory(at: consumedOpensDirectory, includingPropertiesForKeys: Array(keys)) else { return }
    let receipts = entries.compactMap { file -> (UUID, URL, Date)? in
      guard let receiptID = UUID(uuidString: file.lastPathComponent), receiptID != id,
        let attributes = try? file.resourceValues(forKeys: keys), attributes.isRegularFile == true,
        let date = attributes.contentModificationDate else { return nil }
      return (receiptID, file, date)
    }.sorted { $0.2 > $1.2 }
    let cutoff = Date.now.addingTimeInterval(-Self.inboxLifetime)
    for (index, (receiptID, file, date)) in receipts.enumerated()
      where (index >= RecentOpens.limit - 1 || date < cutoff) && !contains(receiptID) {
      try? files.removeItem(at: file)
    }
  }
}
