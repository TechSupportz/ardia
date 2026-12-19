import ArdiaDesign
import ArdiaSyncCore
import Foundation
import Testing
@testable import ArdiaSync

@MainActor
@Suite struct SyncEndToEndTests {
  static let profile = "personal000000000000000000"
  static let scope = "p:\(profile)"

  func seededMac(_ sandbox: Sandbox, entropy: Data) async throws -> FakeMac {
    let mac = try await FakeMac(folder: sandbox.folder, entropy: entropy)
    try await mac.put("app", "dev:\(mac.device)", #"{"n":"MacBook Pro"}"#)
    try await mac.put("app", "prof:\(Self.profile)", #"{"n":"Personal","c":"blue","i":null,"d":true}"#)
    try await mac.put("app", "set:searchEngine", #"{"v":"duckduckgo"}"#)
    try await mac.put("app", "set:interfaceStyle", #"{"v":"classic"}"#)
    try await mac.put("app", "set:appearance", #"{"v":"dark"}"#)
    try await mac.put(Self.scope, "tabs:\(mac.device)", #"{"n":"MacBook Pro","tabs":[{"u":"https://news.example/","t":"News"},{"u":"https://mail.example/","t":"Mail"}]}"#)
    try await mac.put(Self.scope, "pin:t:tile", #"{"g":null,"u":"https://calendar.example/","t":null,"i":null,"ti":"Calendar","pos":"1"}"#)
    try await mac.put(Self.scope, "pin:t:row", #"{"g":null,"u":"https://notes.example/","t":"Notes","i":null,"ti":"Notes page","pos":"2"}"#)
    try await mac.put(Self.scope, "pinrow:row", "1")
    try await mac.put(Self.scope, "pin:g:group", #"{"n":"Trip","i":null,"c":"orange","pos":"3"}"#)
    try await mac.put(Self.scope, "pin:t:member", #"{"g":"group","u":"https://flights.example/","t":null,"i":null,"ti":"Flights","pos":"1"}"#)
    try await mac.put(Self.scope, "bm:folder", #"{"k":"f","p":"bar","t":"Reading","a":1,"pos":"1"}"#)
    try await mac.put(Self.scope, "bm:docs", #"{"k":"u","p":"folder","t":"Docs","u":"https://docs.example/","a":2,"pos":"1"}"#)
    try await mac.put(Self.scope, "pw:https://bank.example\nluke", #"{"o":"https://bank.example","u":"luke","p":"hunter2"}"#)
    let visit = Date.now.addingTimeInterval(-3600).millisecondsSince1970
    try await mac.put(Self.scope, "h:https://read.example/", #"{"t":"Reading","n":1,"vt":[\#(Int(visit))]}"#)
    try await mac.sync(["app", Self.scope])
    return mac
  }

  func service(_ sandbox: Sandbox, source: FakeSource) -> SyncService {
    let service = SyncService(directory: sandbox.state, keyStore: FileKeyStore(directory: sandbox.keys))
    service.withoutWallClockDeadline()
    service.source = source
    return service
  }

  @Test func wrongPhrasesAreRejectedBeforeAnythingIsWritten() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    _ = try await seededMac(sandbox, entropy: entropy)
    let words = RecoveryPhrase.words(for: entropy)
    let folderBefore = sandbox.contents(sandbox.folder)
    let source = FakeSource()
    let service = service(sandbox, source: source)
    var swapped = words
    swapped.swapAt(0, 1)
    if (try? RecoveryPhrase.entropy(from: swapped.joined(separator: " "))) != nil { swapped.swapAt(2, 5) }
    let cases: [(String, ConnectResult)] = [
      (words.dropLast().joined(separator: " "), .invalidPhrase("Recovery phrase must be exactly 24 words.")),
      ((words.dropLast() + ["zzzzzz"]).joined(separator: " "), .invalidPhrase("“zzzzzz” is not a valid recovery phrase word.")),
      (swapped.joined(separator: " "), .invalidPhrase("This recovery phrase is not valid. Please check for typos.")),
      (RecoveryPhrase.words(for: RecoveryPhrase.generateEntropy()).joined(separator: " "), .mismatch),
    ]
    for (phrase, expected) in cases {
      #expect(await service.connect(phrase: phrase, folder: sandbox.root) == expected)
    }
    #expect(service.phase == .off)
    #expect(!service.isEnabled)
    #expect(sandbox.contents(sandbox.folder) == folderBefore)
    #expect(sandbox.contents(sandbox.keys).isEmpty)
    #expect(sandbox.contents(sandbox.state).isEmpty)

    let empty = sandbox.root.appendingPathComponent("Empty", isDirectory: true)
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    #expect(await service.connect(phrase: words.joined(separator: " "), folder: empty) == .noSyncData)
    #expect(sandbox.contents(sandbox.keys).isEmpty)
  }

  @Test func aSentTabThePhoneCouldNotSaveIsKeptUntilItIsSaved() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    source.savesReceived = false
    let service = service(sandbox, source: source)
    #expect(await service.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.root) == .connected)
    await service.syncNow()
    let me = try #require(service.snapshot.devices.first { $0.isCurrent })
    let key = "send:bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    try await mac.put(Self.scope, key, #"{"u":"https://sent.example/","t":"Sent","to":"\#(me.id)","from":"\#(mac.device)","at":\#(Int(Date.now.millisecondsSince1970))}"#)
    try await mac.sync([Self.scope])
    await service.syncNow()
    await service.syncNow()
    #expect(source.received.map(\.url).contains("https://sent.example/"))
    try await mac.sync([Self.scope])
    #expect(try await mac.store(Self.scope)[key] != nil)

    source.savesReceived = true
    source.received = []
    await service.syncNow()
    await service.syncNow()
    #expect(source.received.map(\.url) == ["https://sent.example/"])
    try await mac.sync([Self.scope])
    #expect(try await mac.store(Self.scope)[key] == nil)
  }

  @Test func theIPhoneJoinsSeesTheMacAndTheMacSeesTheIPhone() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    source.tabs = [LocalTabRecord(url: "https://phone.example/", title: "On the phone", lastActive: .now, profileSyncId: nil)]
    let service = service(sandbox, source: source)
    let kit = RecoveryPhrase.words(for: entropy).enumerated().map { "\($0.offset + 1). \($0.element.uppercased())" }.joined(separator: "\n")
    #expect(service.check(phrase: kit).isValid)

    #expect(await service.connect(phrase: kit, folder: sandbox.root) == .connected)
    await service.syncNow()
    #expect(service.phase == .updated)
    #expect(service.statusText == "Updated just now")
    #expect(service.folderName == "Ardia Sync")
    let profile = try #require(service.snapshot.defaultProfile)
    #expect(profile.name == "Personal")
    #expect(profile.deviceTabs.map(\.deviceName) == ["MacBook Pro"])
    #expect(profile.deviceTabs.first?.tabs.map(\.url) == ["https://news.example/", "https://mail.example/"])
    #expect(profile.pinned.tiles.map(\.title) == ["Calendar"])
    #expect(profile.pinned.sections.map(\.id) == ["t:row", "g:group"])
    #expect(profile.bookmarks.first?.children?.map(\.title) == ["Docs"])
    #expect(profile.history.map(\.url) == ["https://read.example/"])
    #expect(service.snapshot.search?.engineId == "duckduckgo")
    #expect(service.snapshot.look == SyncedLook(interfaceStyle: .classic, appearance: .dark))
    let me = try #require(service.snapshot.devices.first { $0.isCurrent })
    #expect(me.kind == .phone)
    #expect(service.devicesThatReceiveTabs.isEmpty)

    try await mac.sync(["app", Self.scope])
    #expect((try await mac.store("app")["dev:\(me.id)"] as? [String: Any])?["k"] as? String == "phone")
    let tabs = try #require(try await mac.store(Self.scope)["tabs:\(me.id)"] as? [String: Any])
    #expect((tabs["tabs"] as? [[String: String]])?.map { $0["u"] } == ["https://phone.example/"])

    try await mac.put(Self.scope, "send:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", #"{"u":"https://sent.example/","t":"Sent","to":"\#(me.id)","from":"\#(mac.device)","at":\#(Int(Date.now.millisecondsSince1970))}"#)
    try await mac.sync([Self.scope])
    await service.syncNow()
    await service.syncNow()
    #expect(source.received.map(\.url) == ["https://sent.example/"])
    #expect(source.received.first?.fromDevice == "MacBook Pro")
    try await mac.sync([Self.scope])
    #expect(try await mac.store(Self.scope)["send:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"] == nil)

    try await mac.put("app", "dev:\(mac.device)", #"{"n":"MacBook Pro","k":"mac","f":["send"]}"#)
    try await mac.sync(["app"])
    await service.syncNow()
    let target = try #require(service.devicesThatReceiveTabs.first)
    let shareKey = UUID()
    #expect(await service.send(url: URL(string: "https://to-mac.example/")!, title: "To Mac", to: target, key: shareKey, syncImmediately: false))
    #expect(await service.sendState(key: shareKey) == "queued")
    await service.syncNow()
    #expect(await service.sendState(key: shareKey) == "published")
    #expect(await service.send(url: URL(string: "https://to-mac.example/")!, title: "Retry", to: target, key: shareKey))
    await service.syncNow()
    #expect(await service.sendState(key: shareKey) == "published")
    try await mac.sync([Self.scope])
    let sendRecords = try await mac.store(Self.scope).filter { $0.key.hasPrefix("send:") }
    #expect(sendRecords.map(\.key) == ["send:\(shareKey.uuidString.lowercased())"])
    let sent = sendRecords.compactMap { $0.value as? [String: Any] }
    #expect(sent.map { $0["u"] as? String } == ["https://to-mac.example/"])
    #expect(sent.first?["to"] as? String == mac.device)
    #expect(sent.first?["t"] as? String == "To Mac")

    await service.stopSyncing()
    #expect(service.phase == .off)
    #expect(sandbox.contents(sandbox.keys).isEmpty)
    try await mac.sync(["app", Self.scope])
    #expect(try await mac.store("app")["dev:\(me.id)"] == nil)
    #expect(try await mac.store(Self.scope)["tabs:\(me.id)"] == nil)
    #expect(try await mac.store(Self.scope)["bm:docs"] != nil)
    #expect(try await mac.store(Self.scope)["pw:https://bank.example\nluke"] != nil)
  }

  @Test func aShareAcceptedOnDaySixNeverPublishesAfterExpiry() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    try await mac.put("app", "dev:\(mac.device)", #"{"n":"MacBook Pro","k":"mac","f":["send"]}"#)
    try await mac.sync(["app"])
    let clock = TestClock()
    let createdAt = clock.now
    let source = FakeSource()
    let service = SyncService(directory: sandbox.state, keyStore: FileKeyStore(directory: sandbox.keys), now: { clock.now })
    service.withoutWallClockDeadline()
    service.source = source
    #expect(await service.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.root) == .connected)
    await service.syncNow()
    let target = try #require(service.devicesThatReceiveTabs.first)
    let key = UUID()
    clock.advance(6 * 86_400)
    #expect(await service.send(url: URL(string: "https://late.example/")!, title: "Late", to: target, key: key, createdAt: createdAt, syncImmediately: false))
    #expect(await service.sendState(key: key) == "queued")
    clock.advance(86_400)
    await service.syncNow()
    #expect(await service.sendState(key: key) == "missing")
    clock.advance(86_400)
    await service.syncNow()
    try await mac.sync([Self.scope])
    #expect(try await mac.store(Self.scope)["send:\(key.uuidString.lowercased())"] == nil)
  }

  @Test func aSharePastExpiryWaitsForItsPublishedBatchToDownloadAfterRelaunch() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    try await mac.put("app", "dev:\(mac.device)", #"{"n":"MacBook Pro","k":"mac","f":["send"]}"#)
    try await mac.sync(["app"])
    let clock = TestClock()
    let createdAt = clock.now
    let source = FakeSource()
    let keys = FileKeyStore(directory: sandbox.keys)
    let first = SyncService(directory: sandbox.state, keyStore: keys, now: { clock.now })
    first.withoutWallClockDeadline()
    first.source = source
    let phrase = RecoveryPhrase.words(for: entropy).joined(separator: " ")
    try #require(await first.connect(phrase: phrase, folder: sandbox.root) == .connected)
    await first.syncNow()
    let target = try #require(first.devicesThatReceiveTabs.first)
    let phone = try #require(first.snapshot.devices.first { $0.isCurrent })
    let key = UUID()
    let record = "send:\(key.uuidString.lowercased())"
    let scope = mac.scopeFolder(Self.scope)
    first.appWillResignActive()
    clock.advance(SystemStore.inboxLifetime - 1)
    try #require(await first.send(url: URL(string: "https://delivered.example/")!, title: "Delivered", to: target, key: key, createdAt: createdAt, syncImmediately: false))
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: scope.path)
    await first.syncNow()
    await first.close()
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scope.path)
    let files = SyncFiles(directory: sandbox.state)
    let saved = try #require(files.readSealed(files.journalURL, keys: SyncKeys(entropy: entropy), fileId: SyncFiles.journalFile))
    let journal = try JSONDecoder().decode(SyncJournal.self, from: saved)
    let batch = try #require(journal.entries.first { $0.scope == Self.scope && $0.batch.contains(record) })
    let id = try mac.vault.write(scope: Self.scope, payload: Data(batch.batch.utf8))
    let name = "\(id).nns"
    let file = scope.appendingPathComponent(name)
    let holding = sandbox.root.appendingPathComponent(name)
    let placeholder = scope.appendingPathComponent(".\(name).icloud")
    try FileManager.default.moveItem(at: file, to: holding)
    try Data().write(to: placeholder)

    clock.advance(2)
    let relaunched = SyncService(directory: sandbox.state, keyStore: keys, now: { clock.now })
    relaunched.withoutWallClockDeadline()
    relaunched.source = source
    relaunched.start()
    await relaunched.syncNow()
    let status = await relaunched.sendState(key: key, profileSyncId: Self.profile, afterCurrentCycle: true)
    #expect(ShareDelivery.publication(status).afterExpiry == .pendingRecovery)
    #expect(sandbox.contents(scope).contains(placeholder.lastPathComponent))
    #expect(mac.logs(Self.scope, device: phone.id).allSatisfy { $0.seq != batch.seq })

    try FileManager.default.removeItem(at: placeholder)
    try FileManager.default.moveItem(at: holding, to: file)
    await relaunched.syncNow()
    let recovered = await relaunched.sendState(key: key, profileSyncId: Self.profile, afterCurrentCycle: true)
    #expect(ShareDelivery.publication(recovered).afterExpiry == .delivered)
    #expect(mac.logs(Self.scope, device: phone.id).filter { $0.seq == batch.seq }.map(\.json) == [batch.batch])
    await relaunched.close()
  }

  @Test func anUnpublishedShareCanBeResubmittedAfterReconnecting() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    try await mac.put("app", "dev:\(mac.device)", #"{"n":"MacBook Pro","k":"mac","f":["send"]}"#)
    try await mac.sync(["app"])
    let source = FakeSource()
    let service = service(sandbox, source: source)
    let phrase = RecoveryPhrase.words(for: entropy).joined(separator: " ")
    #expect(await service.connect(phrase: phrase, folder: sandbox.root) == .connected)
    await service.syncNow()
    let target = try #require(service.devicesThatReceiveTabs.first)
    let key = UUID()
    let url = URL(string: "https://retry.example/")!
    #expect(await service.send(url: url, title: "Original", to: target, key: key, syncImmediately: false))
    #expect(await service.sendState(key: key) == "queued")
    await service.stopSyncing()
    #expect(await service.connect(phrase: phrase, folder: sandbox.root) == .connected)
    await service.syncNow()
    let restoredTarget = try #require(service.devicesThatReceiveTabs.first)
    #expect(await service.sendState(key: key) == "missing")
    #expect(await service.send(url: url, title: "Restored", to: restoredTarget, key: key, syncImmediately: false))
    #expect(await service.sendState(key: key) == "queued")
    #expect(await service.send(url: url, title: "Duplicate", to: restoredTarget, key: key, syncImmediately: false))
    await service.syncNow()
    #expect(await service.sendState(key: key) == "published")
    try await mac.sync([Self.scope])
    let sends = try await mac.store(Self.scope).filter { $0.key.hasPrefix("send:") }
    #expect(sends.keys.sorted() == ["send:\(key.uuidString.lowercased())"])
    #expect((sends.values.first as? [String: Any])?["t"] as? String == "Restored")
  }

  @Test func aFreshEngineWaitsForAnAcknowledgedShareInItsFallbackSpace() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let requested = "work0000000000000000000000"
    try await mac.put("app", "prof:\(requested)", #"{"n":"Work","c":"green","i":null}"#)
    try await mac.sync(["app"])
    let device = SystemDevice(id: mac.device, name: "Mac", kind: .mac)
    let store = SystemStore(directory: sandbox.root.appending(path: "share-outbox"))
    var item = SystemInboxItem(action: .send(to: device), url: "https://delivered.example/", title: "Delivered", spaceId: requested)
    try #require(store.enqueue(item))
    let facts = ShareDeliveryFacts(syncEnabled: true, settled: true, spacesByMac: [device.id: [Self.profile]])
    guard case .send(_, _, let routed) = ShareDelivery.decide(item, facts: facts, now: .now) else {
      Issue.record("Expected a send to the fallback Space")
      return
    }
    item.submittedSpaceId = routed
    try #require(store.update(ShareDelivery.afterAcceptance(item)))
    let pending = try #require(store.inboxItem(item.id))
    #expect(pending.spaceId == requested)
    #expect(pending.sendStateSpaceId == Self.profile)
    let key = pending.id
    let record = "send:\(key.uuidString.lowercased())"
    try await mac.put(Self.scope, record, #"{"u":"https://delivered.example/","t":"Delivered","to":"\#(mac.device)","from":"previous-phone","at":\#(Int(Date.now.millisecondsSince1970))}"#)
    try await mac.sync([Self.scope])
    try await mac.delete(Self.scope, record)
    try await mac.sync([Self.scope])

    let scope = mac.scopeFolder(Self.scope)
    let staged = try sandbox.contents(scope).filter { $0.hasSuffix(".nns") }.map { name in
      let file = scope.appendingPathComponent(name)
      let holding = sandbox.root.appendingPathComponent(name)
      let placeholder = scope.appendingPathComponent(".\(name).icloud")
      try FileManager.default.moveItem(at: file, to: holding)
      try Data().write(to: placeholder)
      return (file, holding, placeholder)
    }
    try #require(!staged.isEmpty)
    let source = FakeSource()
    let service = service(sandbox, source: source)
    let phrase = RecoveryPhrase.words(for: entropy).joined(separator: " ")
    try #require(await service.connect(phrase: phrase, folder: sandbox.root) == .connected)
    await service.syncNow()
    #expect(service.snapshot.defaultProfile?.syncId == Self.profile)
    #expect(service.pendingDownloads == staged.count)
    #expect(await service.sendState(key: key, profileSyncId: requested) == "missing")
    let publication = ShareDelivery.publication(await service.sendState(key: key, profileSyncId: pending.sendStateSpaceId))
    #expect(publication == .pendingRecovery)
    #expect(publication.afterExpiry == .pendingRecovery)
    #expect(!ShareDelivery.needsSubmission(pending, publication: publication))

    for (file, holding, placeholder) in staged {
      try FileManager.default.removeItem(at: placeholder)
      try FileManager.default.moveItem(at: holding, to: file)
    }
    await service.syncNow()
    #expect(service.pendingDownloads == 0)
    #expect(await service.sendState(key: key, profileSyncId: pending.sendStateSpaceId) == "published")
    let phone = try #require(service.snapshot.devices.first { $0.isCurrent })
    #expect(!mac.logs(Self.scope, device: phone.id).contains { $0.json.contains(record) })
    await service.stopSyncing()
  }

  @Test func damagedAndHalfWrittenFilesAreNotApplied() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    let service = service(sandbox, source: source)
    #expect(await service.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.folder) == .connected)
    await service.syncNow()

    let scopeFolder = mac.scopeFolder(Self.scope)
    let before = Set(sandbox.contents(scopeFolder))
    try await mac.put(Self.scope, "bm:late", #"{"k":"u","p":"other","t":"Late","u":"https://late.example/","a":3,"pos":"5"}"#)
    try await mac.sync([Self.scope])
    let added = try #require(Set(sandbox.contents(scopeFolder)).subtracting(before).first)
    let file = scopeFolder.appendingPathComponent(added)
    let whole = try Data(contentsOf: file)
    try whole.prefix(whole.count / 2).write(to: file)
    try Data(repeating: 7, count: 2048).write(to: scopeFolder.appendingPathComponent("\(String(repeating: "a", count: 26)).nns"))

    await service.syncNow()
    #expect(service.phase == .updated)
    #expect(!(service.snapshot.defaultProfile?.bookmarks.contains { $0.title == "Late" } ?? true))

    try whole.write(to: file)
    await service.syncNow()
    #expect(service.snapshot.defaultProfile?.bookmarks.contains { $0.title == "Late" } == true)
    await service.stopSyncing()
  }

  @Test func stateSurvivesARelaunchAndACrashedWriteWithNoSeqReused() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    source.tabs = [LocalTabRecord(url: "https://one.example/", title: "One", lastActive: .now, profileSyncId: nil)]
    let first = service(sandbox, source: source)
    #expect(await first.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.root) == .connected)
    await first.syncNow()
    let me = try #require(first.snapshot.devices.first { $0.isCurrent }).id
    first.appWillResignActive()

    let scopeFolder = mac.scopeFolder(Self.scope)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: scopeFolder.path)
    source.tabs.append(LocalTabRecord(url: "https://two.example/", title: "Two", lastActive: .now, profileSyncId: nil))
    await first.syncNow()
    if case .stalled = first.phase {} else { Issue.record("a failed write should stall, not report updated") }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scopeFolder.path)
    #expect(sandbox.contents(sandbox.state).contains("sync-journal.nns"))

    await first.close()
    let relaunched = service(sandbox, source: source)
    relaunched.start()
    await relaunched.syncNow()
    #expect(relaunched.phase == .updated)
    #expect(relaunched.snapshot.defaultProfile?.name == "Personal")
    source.tabs.append(LocalTabRecord(url: "https://three.example/", title: "Three", lastActive: .now, profileSyncId: nil))
    relaunched.localDidChange()
    await relaunched.syncNow()

    let logs = mac.logs(Self.scope, device: me)
    #expect(logs.map(\.seq) == Array(1...logs.count))
    #expect(logs.count == 3)
    #expect(logs[1].json.contains("two.example") && !logs[1].json.contains("three.example"))
    #expect(!sandbox.contents(sandbox.state).contains("sync-journal.nns"))
    await relaunched.stopSyncing()
  }

  @Test func waitingTextCountsFiles() {
    #expect(SyncService.waitingForDownloads(1) == "Waiting for 1 file to download")
    #expect(SyncService.waitingForDownloads(3) == "Waiting for 3 files to download")
  }

  @Test func localChangeAfterResignActiveFlushesWithoutWaitingForDebounce() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    source.tabs = [LocalTabRecord(url: "https://before.example/", title: "Before", lastActive: .now, profileSyncId: nil)]
    let svc = service(sandbox, source: source)
    #expect(await svc.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.root) == .connected)
    await svc.syncNow()
    let me = try #require(svc.snapshot.devices.first { $0.isCurrent }).id
    svc.appWillResignActive()

    source.tabs.append(LocalTabRecord(url: "https://resign.example/", title: "Resign", lastActive: .now, profileSyncId: nil))
    svc.localDidChange()
    let deadline = ContinuousClock.now + .seconds(2)
    while mac.logs(Self.scope, device: me).allSatisfy({ !$0.json.contains("resign.example") }) && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(mac.logs(Self.scope, device: me).contains { $0.json.contains("resign.example") })
    await svc.stopSyncing()
  }

  @Test func connectAfterResignActiveKeepsBackgroundedLifecycleState() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    source.tabs = [LocalTabRecord(url: "https://before.example/", title: "Before", lastActive: .now, profileSyncId: nil)]
    let svc = service(sandbox, source: source)
    svc.appWillResignActive()
    #expect(await svc.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.root) == .connected)
    #expect(!svc.hasForegroundLoop)
    await svc.syncNow()
    let me = try #require(svc.snapshot.devices.first { $0.isCurrent }).id

    source.tabs.append(LocalTabRecord(url: "https://post-connect-resign.example/", title: "PostConnectResign", lastActive: .now, profileSyncId: nil))
    svc.localDidChange()
    let deadline = ContinuousClock.now + .seconds(2)
    while mac.logs(Self.scope, device: me).allSatisfy({ !$0.json.contains("post-connect-resign.example") }) && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(mac.logs(Self.scope, device: me).contains { $0.json.contains("post-connect-resign.example") })
    svc.appBecameActive()
    #expect(svc.hasForegroundLoop)
    await svc.stopSyncing()
  }
}
