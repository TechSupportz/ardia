import ArdiaDesign
import Foundation

enum ShareDemo {
  static func shaped(_ snapshot: SystemSnapshot, now: Date = .now) -> SystemSnapshot {
    guard PhoneTestBuild.isDemo, let mode = UserDefaults.standard.string(forKey: "ArdiaShareDemo") else { return snapshot }
    switch mode {
    case "none":
      return SystemSnapshot()
    case "offline":
      var copy = snapshot
      copy.macs = copy.macs?.map { mac in
        var stale = mac
        stale.lastSeen = now.addingTimeInterval(-3 * 86400)
        return stale
      }
      return copy
    case "many":
      var copy = snapshot
      let studio = SystemMac(id: "demo-studio", name: "Mac Studio", lastSeen: now.addingTimeInterval(-600))
      copy.macs = (copy.macs ?? []) + [studio]
      let receivers = copy.macs?.map(\.id) ?? []
      let names = ["Reading", "Recipes", "Design", "Lisbon Trip", "Home", "Music", "Garden", "Research", "Gifts"]
      let colors = ["blue", "red", "purple", "orange", "green", "pink", "yellow", "neutral", "plum"]
      copy.spaces = (copy.spaces ?? []).map { space in
        var shared = space
        shared.receivers = receivers
        return shared
      } + zip(names, colors).map { SystemSpace(id: "demo-\($0.0.lowercased())", name: $0.0, color: $0.1, receivers: receivers) }
      return copy
    default:
      return snapshot
    }
  }
}
