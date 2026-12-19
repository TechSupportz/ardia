import ArdiaSync
import Foundation
import Testing

@testable import ArdiaDesign

struct SystemLinkTests {
  @Test(arguments: [
    SystemLink.search(query: nil),
    .search(query: "pastéis de nata & coffee?"),
    .voiceSearch,
    .incognito,
    .open(URL(string: "https://en.wikipedia.org/wiki/Lisbon?a=1&b=2#History")!),
    .tab(UUID()),
    .macTabs,
    .inbox,
  ])
  func `every link survives a round trip through its URL`(link: SystemLink) {
    #expect(SystemLink(link.url) == link)
  }

  @Test(arguments: [
    "ardia://open?url=javascript:alert(1)",
    "ardia://open?url=file:///etc/passwd",
    "ardia://open",
    "ardia://tab/not-a-uuid",
    "ardia://browse/6F9619FF-8B86-D011-B42D-00C04FC964FF",
    "https://ardia.dev/search",
  ])
  func `links that aren't ours or open non-web pages are refused`(text: String) {
    #expect(SystemLink(URL(string: text)!) == nil)
  }

  @Test func `a blank query opens an empty search`() {
    #expect(SystemLink(URL(string: "ardia://search?q=%20%20")!) == .search(query: nil))
  }
}

struct SystemStoreTests {
  let directory = URL.temporaryDirectory.appending(path: "SystemStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)

  @Test func `the inbox keeps every item until it is removed, oldest first, even past a week`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let now = Date.now
    let mac = SystemDevice(id: "mac", name: "MacBook Pro", kind: .mac)
    let send = SystemInboxItem(action: .send(to: mac), url: "https://b.example", title: "B", created: now.addingTimeInterval(-10), spaceId: "work")
    let open = SystemInboxItem(action: .open, url: "https://a.example", title: "A", created: now.addingTimeInterval(-20))
    let old = SystemInboxItem(action: .send(to: mac), url: "https://old.example", title: "Old", created: now.addingTimeInterval(-SystemStore.inboxLifetime - 1))
    #expect(store.enqueue(send))
    #expect(store.enqueue(open))
    #expect(store.enqueue(old))
    #expect(store.pendingInbox().map(\.title) == ["Old", "A", "B"])
    #expect(store.pendingInbox().last?.spaceId == "work")
    #expect(store.hasPendingSends)
    store.removeFromInbox(send.id)
    store.removeFromInbox(old.id)
    #expect(store.pendingInbox() == [open])
    #expect(!store.hasPendingSends)
  }

  @Test func `opening queued pages prunes stale opens and leaves old sends for expiry notices`() {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let now = Date.now
    let old = now.addingTimeInterval(-SystemStore.inboxLifetime - 1)
    let open = SystemInboxItem(action: .open, url: "https://fresh.example/", title: "Fresh", created: now)
    let stale = SystemInboxItem(action: .open, url: "https://old.example/", title: "Stale", created: old)
    let mac = SystemDevice(id: "mac", name: "Mac", kind: .mac)
    let send = SystemInboxItem(action: .send(to: mac), url: "https://old.example/", title: "Send", created: old)
    for item in [open, stale, send] { #expect(store.enqueue(item)) }
    #expect(store.pendingShareOpens(now: now) == [open])
    #expect(!store.contains(stale.id))
    #expect(store.pendingInbox().map(\.id).sorted() == [open.id, send.id].sorted())
  }

  @Test func `the exported Spaces include the selected profile beyond the cap`() {
    let profiles = (0...SystemSnapshot.spaceLimit).map { index in
      SyncedProfile(syncId: "space-\(index)", name: "\(index)", color: nil, icon: nil, isDefault: index == 0, theme: nil, deviceTabs: [], pinned: .init(), bookmarks: [], history: [])
    }
    let selected = profiles[SystemSnapshot.spaceLimit].syncId
    let mac = SyncedDevice(id: "mac", name: "Mac", kind: .mac, lastSeen: .now, isCurrent: false, canReceiveTabs: true)
    let exported = SystemSnapshot.shareProfiles(profiles, selected: selected) { _ in [mac] }
    #expect(exported.count == SystemSnapshot.spaceLimit)
    #expect(exported.last?.profile.syncId == selected)
    #expect(exported.first?.profile.syncId == profiles.first?.syncId)

    let first = profiles[0].syncId
    let eligible = SystemSnapshot.shareProfiles(profiles, selected: first) { $0 == selected ? [mac] : [] }
    #expect(eligible.map { $0.profile.syncId } == [first, selected])
    #expect(eligible.first?.receivers.isEmpty == true)
  }

  @Test func `the Mac cap keeps the selected Space receiver`() {
    let recent = (0..<SystemSnapshot.macLimit).map { index in
      SyncedDevice(id: "mac-\(index)", name: "Mac \(index)", kind: .mac, lastSeen: .now, isCurrent: false, canReceiveTabs: true)
    }
    let selected = SyncedDevice(id: "selected", name: "Selected Mac", kind: .mac, lastSeen: .distantPast, isCurrent: false, canReceiveTabs: true)
    let full = SystemSnapshot.shareMacs(recent + [selected], selectedReceivers: [selected.id])
    #expect(full.count == SystemSnapshot.macLimit)
    #expect(full.first?.id == selected.id)
    let withinCap = SystemSnapshot.shareMacs([selected, recent[0]], selectedReceivers: [selected.id])
    #expect(withinCap.map(\.id) == [recent[0].id, selected.id])
  }

  @Test func `a retry rewrites the same file under the same id instead of adding one`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let mac = SystemDevice(id: "mac", name: "MacBook Pro", kind: .mac)
    var send = SystemInboxItem(action: .send(to: mac), url: "https://b.example", title: "B")
    #expect(store.enqueue(send))
    #expect(store.enqueue(send))
    send.submitted = true
    send = ShareDelivery.afterFailedSend(send)
    #expect(store.update(send))
    #expect(store.pendingInbox() == [send])
    store.removeFromInbox(send.id)
    #expect(!store.update(send))
    #expect(store.pendingInbox().isEmpty)
  }

  @Test(arguments: [
    "javascript:alert(1)",
    "file:///etc/passwd",
    "data:text/html,hi",
    "ardia://voice",
    "https://",
    "not a url",
  ])
  func `the inbox refuses anything that is not a web page`(url: String) throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let mac = SystemDevice(id: "mac", name: "MacBook Pro", kind: .mac)
    #expect(!store.enqueue(SystemInboxItem(action: .send(to: mac), url: url, title: "X")))
    #expect(!store.enqueue(SystemInboxItem(action: .open, url: url, title: "X")))
    #expect(store.pendingInbox().isEmpty)
  }

  @Test func `the inbox caps lengths, strips credentials and refuses hostile ids`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let mac = SystemDevice(id: "mac", name: "MacBook\u{0}Pro", kind: .mac)
    let long = "https://a.example/" + String(repeating: "a", count: SharedLink.urlLimit)
    #expect(!store.enqueue(SystemInboxItem(action: .send(to: mac), url: long, title: "Long")))
    #expect(!store.enqueue(SystemInboxItem(action: .send(to: SystemDevice(id: "../x", name: "M", kind: .mac)), url: "https://a.example", title: "A")))
    #expect(!store.enqueue(SystemInboxItem(action: .send(to: mac), url: "https://a.example", title: "A", spaceId: "a/b")))
    #expect(store.enqueue(SystemInboxItem(action: .send(to: mac), url: "https://user:pass@A.example/p", title: String(repeating: "t", count: 1_000))))
    let kept = try #require(store.pendingInbox().first)
    #expect(kept.url == "https://A.example/p")
    #expect(kept.title.count == SharedLink.titleLimit)
    #expect(kept.device?.name == "MacBookPro")
  }

  @Test func `a full inbox refuses new items and garbage files are cleared`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let mac = SystemDevice(id: "mac", name: "Mac", kind: .mac)
    for index in 0..<SystemStore.inboxCapacity {
      #expect(store.enqueue(SystemInboxItem(action: .send(to: mac), url: "https://a.example/\(index)", title: "\(index)")))
    }
    #expect(!store.enqueue(SystemInboxItem(action: .send(to: mac), url: "https://a.example/over", title: "Over")))
    let inbox = directory.appending(path: "Inbox")
    try Data("{".utf8).write(to: inbox.appending(path: "\(UUID().uuidString).json"))
    try Data(count: SystemStore.inboxItemSizeLimit + 1).write(to: inbox.appending(path: "\(UUID().uuidString).json"))
    #expect(store.pendingInbox().count == SystemStore.inboxCapacity)
    #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path(percentEncoded: false)).count == SystemStore.inboxCapacity)
  }

  @Test func `an unreadable inbox file stays available for the next drain`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let item = SystemInboxItem(action: .open, url: "https://a.example", title: "A")
    #expect(store.enqueue(item))
    #expect(store.pendingInbox(read: { _ in throw CocoaError(.fileReadNoPermission) }).isEmpty)
    #expect(store.pendingInbox() == [item])
  }

  @Test func `a decoded attempt count at Int max cannot overflow on retry`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let mac = SystemDevice(id: "mac", name: "Mac", kind: .mac)
    var item = SystemInboxItem(action: .send(to: mac), url: "https://a.example", title: "")
    item.attempts = Int.max
    #expect(store.enqueue(item))
    let decoded = try #require(store.pendingInbox().first)
    let retry = ShareDelivery.afterFailedSend(decoded)
    #expect(retry.id == item.id)
    #expect(retry.attempts == Int.max)
    #expect(retry.failure == .notSent)
  }

  @MainActor
  @Test(arguments: [false, true])
  func `expiry stays pending if a notification was denied or failed`(throwsOnDelivery: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let mac = SystemDevice(id: "mac", name: "Mac", kind: .mac)
    let created = Date.now.addingTimeInterval(-SystemStore.inboxLifetime)
    var item = SystemInboxItem(action: .send(to: mac), url: "https://a.example", title: "", created: created)
    item.submitted = true
    item.failure = .notSent
    item.surfaced = true
    #expect(store.enqueue(item))
    let expiry = ShareDelivery.withFailure(.expired, on: try #require(store.pendingInbox().first))
    #expect(store.update(expiry))
    #expect(ShareDelivery.needsSurfacing(expiry))
    #expect(ShareDelivery.withFailure(.expired, on: expiry) == expiry)
    #expect(!store.hasPendingSends)
    await store.presentFailure(expiry) {
      if throwsOnDelivery { throw CocoaError(.fileWriteUnknown) }
      return false
    }
    #expect(store.pendingInbox() == [expiry])
    #expect(!(await store.acknowledgeFailure(item.id, failure: .notSent)))
    if throwsOnDelivery {
      #expect(await store.acknowledgeFailure(item.id, failure: .expired))
    } else {
      await store.presentFailure(expiry) { true }
    }
    #expect(store.pendingInbox().isEmpty)
    #expect(!(await store.acknowledgeFailure(item.id, failure: .expired)))
  }

  @Test func `an item written by the older share sheet still decodes`() throws {
    let id = UUID()
    let json = #"{"id":"\#(id.uuidString)","action":{"send":{"to":{"id":"mac","name":"Mac","kind":"mac"}}},"url":"https://a.example","title":"A","created":0}"#
    let item = try JSONDecoder().decode(SystemInboxItem.self, from: Data(json.utf8))
    #expect(item.spaceId == nil)
    #expect(item.attempts == nil)
    #expect(item.device?.id == "mac")
  }

  @Test func `saving a snapshot keeps only the favicons it still uses`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let kept = SystemStore.faviconName(forHost: "swift.org")
    let dropped = SystemStore.faviconName(forHost: "example.com")
    #expect(store.saveFavicon(Data([1]), named: kept))
    #expect(store.saveFavicon(Data([2]), named: dropped))
    let snapshot = SystemSnapshot(
      isSyncEnabled: true,
      macTabs: [SystemDeviceTabs(device: SystemDevice(id: "mac", name: "Mac", kind: .mac), tabs: [SystemTab(title: "Swift", url: "https://swift.org", favicon: kept)])]
    )

    #expect(store.save(snapshot))
    #expect(store.loadSnapshot() == snapshot)
    #expect(store.hasFavicon(named: kept))
    #expect(!store.hasFavicon(named: dropped))
  }

  @Test func `a snapshot with Spaces round-trips and hostile fields are cleaned on read`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let snapshot = SystemSnapshot(
      isSyncEnabled: true,
      spaces: [
        SystemSpace(id: "work", name: "Work\u{7}\n", color: "#00ff00", gradient: ["#123456", "red", "#zzzzzz"], icon: "briefcase", isDefault: true, receivers: ["mac", "ghost"]),
        SystemSpace(id: "work", name: "Duplicate", receivers: ["mac"]),
        SystemSpace(id: "bad/id", name: "Bad", receivers: ["mac"]),
        SystemSpace(id: "home", name: String(repeating: "h", count: 200), color: "url(evil)", receivers: ["mac"]),
      ],
      macs: [SystemMac(id: "mac", name: "MacBook Pro", lastSeen: Date(timeIntervalSince1970: 1_700_000_000))]
    )
    #expect(store.save(snapshot))
    let read = store.loadSnapshot()
    #expect(read.spaces?.map(\.id) == ["work", "home"])
    #expect(read.spaces?.first?.name == "Work")
    #expect(read.spaces?.first?.color == "#00FF00")
    #expect(read.spaces?.first?.gradient == ["#123456"])
    #expect(read.spaces?.first?.receivers == ["mac"])
    #expect(read.spaces?.last?.name.count == SystemSpace.nameLimit)
    #expect(read.spaces?.last?.color == nil)
    #expect(read.spaces(receivedBy: "mac").count == 2)
    #expect(read.macs?.first?.lastSeen == Date(timeIntervalSince1970: 1_700_000_000))
  }

  @Test func `a snapshot from before Spaces still reads, and an oversized one reads as empty`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let earlier = #"{"version":1,"isSyncEnabled":true,"macTabs":[],"sendTargets":[{"id":"mac","name":"Mac","kind":"mac"}],"gradient":[]}"#
    try Data(earlier.utf8).write(to: directory.appending(path: "snapshot.json"))
    #expect(store.loadSnapshot().sendTargets.map(\.id) == ["mac"])
    #expect(store.loadSnapshot().spaces == nil)
    try Data(count: SystemStore.snapshotSizeLimit + 1).write(to: directory.appending(path: "snapshot.json"))
    #expect(store.loadSnapshot() == .empty)
  }

  @Test func `the writer trims oversized widget data and keeps share targets`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    let devices = (0..<SystemSnapshot.macLimit).map { SystemDevice(id: "mac\($0)", name: "Mac \($0)", kind: .mac) }
    let tabs = (0..<SystemSnapshot.tabLimitPerDevice).map {
      SystemTab(title: "Tab \($0)", url: "https://a.example/\($0)/" + String(repeating: "x", count: 30_000))
    }
    let space = SystemSpace(id: "work", name: "Work", receivers: devices.map(\.id))
    let snapshot = SystemSnapshot(
      isSyncEnabled: true,
      macTabs: devices.map { SystemDeviceTabs(device: $0, tabs: tabs) },
      sendTargets: devices,
      spaces: [space],
      macs: devices.map { SystemMac(id: $0.id, name: $0.name) }
    )
    #expect(try JSONEncoder().encode(snapshot).count > SystemStore.snapshotSizeLimit)
    #expect(store.save(snapshot))
    #expect(try Data(contentsOf: store.snapshotURL).count <= SystemStore.snapshotSizeLimit)
    let written = store.loadSnapshot()
    #expect(written.sendTargets == devices)
    #expect(written.spaces == [space])
    #expect(written.macTabs.allSatisfy { !$0.tabs.isEmpty })
  }

  @Test func `a missing or unreadable snapshot reads as empty`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SystemStore(directory: directory)
    #expect(store.loadSnapshot() == .empty)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("{\"version\":99}".utf8).write(to: directory.appending(path: "snapshot.json"))
    #expect(store.loadSnapshot() == .empty)
  }
}

struct ShareDeliveryTests {
  let mac = SystemDevice(id: "mac", name: "MacBook Pro", kind: .mac)
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  func item(url: String = "https://a.example/", space: String? = "work", age: TimeInterval = 0) -> SystemInboxItem {
    SystemInboxItem(action: .send(to: mac), url: url, title: "A", created: now.addingTimeInterval(-age), spaceId: space)
  }

  func facts(enabled: Bool = true, settled: Bool = true, spaces: [String: [String]] = ["mac": ["home", "work"]]) -> ShareDeliveryFacts {
    ShareDeliveryFacts(syncEnabled: enabled, settled: settled, spacesByMac: spaces)
  }

  @Test func `missing accepted shares can resubmit but queued shares wait`() {
    var accepted = item()
    accepted.submitted = true
    #expect(ShareDelivery.needsSubmission(accepted, publication: ShareDelivery.publication("missing")))
    #expect(!ShareDelivery.needsSubmission(accepted, publication: ShareDelivery.publication("queued")))
    #expect(!ShareDelivery.needsSubmission(accepted, publication: ShareDelivery.publication(nil)))
  }

  @Test func `share telemetry sees Incognito immediately after the setter returns`() async {
    let privacy = ShareTelemetryPrivacy()
    var recorded = 0
    privacy.recordIfPublic { recorded += 1 }
    await Task.detached { privacy.setPrivate(true) }.value
    privacy.recordIfPublic { recorded += 1 }
    #expect(recorded == 1)
    privacy.setPrivate(false)
    privacy.recordIfPublic { recorded += 1 }
    #expect(recorded == 2)
  }

  @Test func `a send goes to the chosen Space on the chosen Mac`() {
    #expect(ShareDelivery.decide(item(), facts: facts(), now: now) == .send(url: URL(string: "https://a.example/")!, deviceId: "mac", spaceId: "work"))
  }

  @Test func `a Space the Mac no longer receives falls back to its first Space instead of being lost`() {
    #expect(ShareDelivery.decide(item(space: "gone"), facts: facts(), now: now) == .send(url: URL(string: "https://a.example/")!, deviceId: "mac", spaceId: "home"))
    #expect(ShareDelivery.decide(item(space: nil), facts: facts(), now: now) == .send(url: URL(string: "https://a.example/")!, deviceId: "mac", spaceId: "home"))
  }

  @Test func `nothing is decided before sync has caught up`() {
    #expect(ShareDelivery.decide(item(), facts: facts(spaces: [:]).with(settled: false), now: now) == .wait)
    #expect(ShareDelivery.decide(item(), facts: facts(settled: false, spaces: ["mac": ["home"]]), now: now) == .wait)
    #expect(ShareDelivery.decide(item(), facts: facts(settled: false), now: now) == .send(url: URL(string: "https://a.example/")!, deviceId: "mac", spaceId: "work"))
  }

  @Test(arguments: [ShareSendFailure.missingSpace, .oversized])
  func `terminal engine states are surfaced after acceptance instead of counting as delivery`(failure: ShareSendFailure) {
    #expect(ShareDelivery.publication("queued") == .pending)
    #expect(ShareDelivery.publication(nil) == .unavailable)
    #expect(ShareDelivery.publication("published") == .delivered)
    #expect(ShareDelivery.publication(failure.rawValue) == .failed(failure))
    #expect(failure.removesItem)
  }

  @Test func `sync off, a missing Mac, an old item and a non-web link each fail with their reason`() {
    #expect(ShareDelivery.decide(item(), facts: facts(enabled: false), now: now) == .fail(.syncOff))
    #expect(ShareDelivery.decide(item(), facts: facts(spaces: [:]), now: now) == .fail(.macGone))
    #expect(ShareDelivery.decide(item(age: SystemStore.inboxLifetime), facts: facts(), now: now) == .fail(.expired))
    #expect(ShareDelivery.decide(item(url: "javascript:alert(1)"), facts: facts(), now: now) == .fail(.unsupported))
    #expect(ShareSendFailure.expired.removesItem)
    #expect(!ShareSendFailure.syncOff.removesItem)
    #expect(!ShareSendFailure.macGone.removesItem)
  }

  @Test func `a failed send is surfaced once, after three tries`() {
    var next = item()
    for _ in 1..<ShareDelivery.attemptsBeforeSurfacing {
      next = ShareDelivery.afterFailedSend(next)
      #expect(next.failure == nil)
    }
    next = ShareDelivery.afterFailedSend(next)
    #expect(next.failure == .notSent)
    #expect(ShareDelivery.needsSurfacing(next))
    next.surfaced = true
    #expect(!ShareDelivery.needsSurfacing(next))
  }
}

extension ShareDeliveryFacts {
  func with(settled: Bool) -> ShareDeliveryFacts {
    ShareDeliveryFacts(syncEnabled: syncEnabled, settled: settled, spacesByMac: spacesByMac)
  }
}
