import Foundation

public enum ShareTargets {
  public static let searchThreshold = 8
  public static let titleNameLimit = 24
  public static let offlineAfter: TimeInterval = 24 * 3600

  public static func macs(in snapshot: SystemSnapshot) -> [SystemMac] {
    guard snapshot.isSyncEnabled else { return [] }
    if let macs = snapshot.macs {
      return macs.filter { mac in mac.kind == .mac && !snapshot.spaces(receivedBy: mac.id).isEmpty }
    }
    return snapshot.sendTargets.filter { $0.kind == .mac }.map { SystemMac(id: $0.id, name: $0.name, kind: $0.kind) }
  }

  public static func preferredMac(in macs: [SystemMac], recents: ShareRecents) -> SystemMac? {
    macs.first { $0.id == recents.macId } ?? macs.first
  }

  public static func spaces(for mac: SystemMac, in snapshot: SystemSnapshot, recents: ShareRecents) -> [SystemSpace] {
    let received = snapshot.spaces(receivedBy: mac.id)
    let position = Dictionary(uniqueKeysWithValues: received.enumerated().map { ($1.id, $0) })
    return received.sorted { left, right in
      let leftRank = recents.rank(of: left.id, on: mac.id) ?? Int.max
      let rightRank = recents.rank(of: right.id, on: mac.id) ?? Int.max
      if leftRank != rightRank { return leftRank < rightRank }
      if left.isSelected != right.isSelected { return left.isSelected }
      return position[left.id, default: 0] < position[right.id, default: 0]
    }
  }

  public static func filter(_ spaces: [SystemSpace], query: String) -> [SystemSpace] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return spaces }
    return spaces.filter { $0.name.localizedStandardContains(trimmed) }
  }

  public static func isOffline(_ mac: SystemMac, now: Date) -> Bool {
    guard let lastSeen = mac.lastSeen else { return false }
    return now.timeIntervalSince(lastSeen) > offlineAfter
  }

  public static func titleName(_ name: String, limit: Int = titleNameLimit) -> String {
    guard name.count > limit, limit > 1 else { return name }
    let kept = limit - 1
    return String(name.prefix(kept - kept / 2)) + "\u{2026}" + String(name.suffix(kept / 2))
  }

  public static func initial(of name: String) -> String? {
    name.trimmingCharacters(in: .whitespacesAndNewlines).first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() }
  }
}
