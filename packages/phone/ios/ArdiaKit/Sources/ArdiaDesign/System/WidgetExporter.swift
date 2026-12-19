import ArdiaSync
import Foundation

#if canImport(UIKit)
import ArdiaBrowser
import UIKit
import WidgetKit

@MainActor
public final class WidgetExporter {
  static let macTabsKind = "MacTabs"
  static let searchKinds = ["Search", "SearchLockScreen", "SearchLockScreenRectangular", "VoiceSearchLockScreen"]
  static let faviconSide: CGFloat = 64
  static let faviconBudget = 24

  private var last: SystemSnapshot?
  private var faviconTask: Task<Void, Never>?
  private var failedHosts: Set<String> = []

  public init() {}

  public func export(_ snapshot: SystemSnapshot, into store: SystemStore) {
    if last == nil { last = store.loadSnapshot() }
    guard snapshot != last else { return }
    let searchChanged = snapshot.look != last?.look
    guard store.save(snapshot) else { return }
    last = snapshot
    WidgetCenter.shared.reloadTimelines(ofKind: Self.macTabsKind)
    if searchChanged {
      for kind in Self.searchKinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
    fetchFavicons(for: snapshot, into: store)
  }

  public static func snapshot(sync: SyncService, colorChoice choice: String?) -> SystemSnapshot {
    guard sync.isEnabled, let profile = sync.selectedProfile ?? sync.snapshot.defaultProfile else {
      return SystemSnapshot(isSyncEnabled: sync.isEnabled, color: choice)
    }
    let devices = sync.snapshot.devices
    let current = Set(devices.filter(\.isCurrent).map(\.id))
    let lastSeen = Dictionary(devices.map { ($0.id, $0.lastSeen ?? .distantPast) }, uniquingKeysWith: max)
    let macs = profile.deviceTabs
      .filter { $0.kind == .mac && !current.contains($0.deviceId) }
      .sorted { (lastSeen[$0.deviceId] ?? .distantPast) > (lastSeen[$1.deviceId] ?? .distantPast) }
      .map { group in
        SystemDeviceTabs(
          device: SystemDevice(id: group.deviceId, name: group.deviceName, kind: .mac),
          tabs: group.tabs
            .filter { BrowserURL.isSyncable($0.url) }
            .prefix(SystemSnapshot.tabLimitPerDevice)
            .map { tab in
              SystemTab(title: tab.title, url: tab.url, favicon: BrowserURL.host(of: tab.url).map(SystemStore.faviconName(forHost:)))
            }
        )
      }
    let targets = sync.devicesThatReceiveTabs(in: profile.syncId).map {
      SystemDevice(id: $0.id, name: $0.name, kind: $0.kind)
    }
    let shareTargets = Self.shareTargets(sync: sync, selected: profile.syncId)
    return SystemSnapshot(
      isSyncEnabled: true,
      macTabs: macs,
      sendTargets: targets,
      gradient: choice == nil ? profile.theme?.colors ?? [] : [],
      darkGradient: choice == nil ? profile.theme?.darkColors : nil,
      color: choice ?? profile.color,
      spaces: shareTargets.spaces,
      macs: shareTargets.macs
    )
  }

  static func shareTargets(sync: SyncService, selected: String) -> (spaces: [SystemSpace], macs: [SystemMac]) {
    var receivers: [String: SyncedDevice] = [:]
    let profiles = SystemSnapshot.shareProfiles(sync.snapshot.profiles, selected: selected) { sync.devicesThatReceiveTabs(in: $0) }
    let spaces = profiles.map { profile, devices in
      for device in devices { receivers[device.id] = device }
      return SystemSpace(
        id: profile.syncId,
        name: profile.name,
        color: profile.color,
        gradient: profile.theme?.colors,
        icon: profile.icon,
        isDefault: profile.isDefault,
        isSelected: profile.syncId == selected,
        receivers: devices.map(\.id)
      )
    }
    let selectedReceivers = spaces.first(where: \.isSelected)?.receivers ?? []
    return (spaces, SystemSnapshot.shareMacs(Array(receivers.values), selectedReceivers: Set(selectedReceivers)))
  }

  private func fetchFavicons(for snapshot: SystemSnapshot, into store: SystemStore) {
    var hosts: [String] = []
    for tab in snapshot.macTabs.flatMap(\.tabs) {
      guard let host = tab.host, let name = tab.favicon, !store.hasFavicon(named: name),
        !failedHosts.contains(host), !hosts.contains(host)
      else { continue }
      hosts.append(host)
    }
    guard !hosts.isEmpty else { return }
    faviconTask?.cancel()
    faviconTask = Task { [weak self] in
      var saved = 0
      for host in hosts.prefix(Self.faviconBudget) {
        guard !Task.isCancelled else { return }
        if let data = await FaviconFetcher.png(forHost: host, side: Self.faviconSide),
          store.saveFavicon(data, named: SystemStore.faviconName(forHost: host))
        {
          saved += 1
        } else {
          self?.failedHosts.insert(host)
        }
      }
      if saved > 0 { WidgetCenter.shared.reloadTimelines(ofKind: Self.macTabsKind) }
    }
  }
}

nonisolated enum FaviconFetcher {
  @concurrent
  static func png(forHost host: String, side: CGFloat) async -> Data? {
    for path in ["/apple-touch-icon.png", "/favicon.ico"] {
      guard let url = URL(string: "https://\(host)\(path)"), let image = await FaviconCache.shared.image(for: url) else { continue }
      return render(image, side: side)
    }
    return nil
  }

  static func render(_ image: UIImage, side: CGFloat) -> Data? {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    let size = CGSize(width: side, height: side)
    return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
  }
}
#endif

extension SystemSnapshot {
  static func shareProfiles(
    _ profiles: [SyncedProfile], selected: String, receiversIn: (String) -> [SyncedDevice]
  ) -> [(profile: SyncedProfile, receivers: [SyncedDevice])] {
    let eligible = profiles.compactMap { profile -> (profile: SyncedProfile, receivers: [SyncedDevice])? in
      let receivers = receiversIn(profile.syncId)
      return profile.syncId == selected || !receivers.isEmpty ? (profile, receivers) : nil
    }
    let first = eligible.prefix(spaceLimit)
    guard !first.contains(where: { $0.profile.syncId == selected }),
      let chosen = eligible.dropFirst(spaceLimit).first(where: { $0.profile.syncId == selected })
    else { return Array(first) }
    return Array(first.dropLast()) + [chosen]
  }

  static func shareMacs(_ devices: [SyncedDevice], selectedReceivers: Set<String>) -> [SystemMac] {
    let preferred = devices.count > macLimit ? selectedReceivers : []
    return devices
      .sorted {
        (preferred.contains($0.id) ? 1 : 0, $0.lastSeen ?? .distantPast, $1.name)
          > (preferred.contains($1.id) ? 1 : 0, $1.lastSeen ?? .distantPast, $0.name)
      }
      .prefix(macLimit)
      .map { SystemMac(id: $0.id, name: $0.name, kind: $0.kind, lastSeen: $0.lastSeen) }
  }
}
