import ArdiaSyncCore
import Foundation
import Testing
@testable import ArdiaSync

@MainActor
@Suite struct SyncHardeningTests {
  static let scope = SyncEndToEndTests.scope
  @TaskLocal private static var isManualSync = false

  struct Joined {
    let sandbox: Sandbox
    let entropy: Data
    let mac: FakeMac
    let source: FakeSource
    let clock: TestClock
    let service: SyncService
    let device: String
  }

  func makeService(_ sandbox: Sandbox, source: FakeSource, clock: TestClock, timeout: TimeInterval = 20, schedule: SyncCoordination.Schedule? = nil) -> SyncService {
    let service = SyncService(directory: sandbox.state, keyStore: FileKeyStore(directory: sandbox.keys), coordinationTimeout: timeout, now: { clock.now })
    service.coordinationSchedule = schedule
    service.withoutWallClockDeadline()
    service.source = source
    return service
  }

  func joined(
    timeout: TimeInterval = 20,
    schedule: SyncCoordination.Schedule? = nil,
    sleepBeforeForegroundCycle: (@MainActor (Duration) async throws -> Void)? = nil
  ) async throws -> Joined {
    let sandbox = try Sandbox()
    let entropy = RecoveryPhrase.generateEntropy()
    let mac = try await SyncEndToEndTests().seededMac(sandbox, entropy: entropy)
    let source = FakeSource()
    source.tabs = [LocalTabRecord(url: "https://phone.example/", title: "Phone", lastActive: .now, profileSyncId: nil)]
    let clock = TestClock()
    let service = makeService(sandbox, source: source, clock: clock, timeout: timeout, schedule: schedule)
    if let sleepBeforeForegroundCycle { service.sleepBeforeForegroundCycle = sleepBeforeForegroundCycle }
    let result = await service.connect(phrase: RecoveryPhrase.words(for: entropy).joined(separator: " "), folder: sandbox.root)
    try #require(result == .connected)
    await service.syncNow()
    let device = try #require(service.snapshot.devices.first { $0.isCurrent }).id
    return Joined(sandbox: sandbox, entropy: entropy, mac: mac, source: source, clock: clock, service: service, device: device)
  }

  var stateFile: (Sandbox) -> URL { { $0.state.appendingPathComponent("sync-state.nns") } }

  @Test func aStateThatWontOpenStartsOverAsANewDeviceAndKeepsTheFileAside() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    try Data(repeating: 9, count: 4096).write(to: stateFile(j.sandbox))

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    await relaunched.syncNow()
    #expect(relaunched.phase == .updated)
    let fresh = try #require(relaunched.snapshot.devices.first { $0.isCurrent }).id
    #expect(fresh != j.device)
    #expect(j.sandbox.contents(j.sandbox.state).contains { $0.hasPrefix("sync-state.previous") })
    #expect(await relaunched.addBookmark(url: URL(string: "https://after.example/")!, title: "After") == .pinned)
    await relaunched.syncNow()
    try await j.mac.sync([Self.scope])
    #expect(try await j.mac.store(Self.scope).values.contains { ($0 as? [String: Any])?["u"] as? String == "https://after.example/" })
    #expect(j.mac.logs(Self.scope, device: fresh).map(\.seq) == Array(1...j.mac.logs(Self.scope, device: fresh).count))
    j.clock.advance(15)
    await relaunched.syncNow()
    try await j.mac.sync(["app", Self.scope])
    #expect(try await j.mac.store("app")["dev:\(j.device)"] == nil)
    #expect(try await j.mac.store(Self.scope)["tabs:\(j.device)"] == nil)
    await relaunched.stopSyncing()
  }

  @Test func aRelaunchHasReadItsCacheOnlyOnceTheCachedSpacesAreBack() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let spaces = j.service.snapshot.profiles.map(\.syncId)
    try #require(!spaces.isEmpty)
    await j.service.close()

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    #expect(!relaunched.hasReadCache)
    relaunched.start()
    #expect(relaunched.isEnabled)
    #expect(!relaunched.hasReadCache)
    #expect(relaunched.snapshot.profiles.isEmpty)
    let deadline = ContinuousClock.now + .seconds(10)
    while !relaunched.hasReadCache, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(relaunched.hasReadCache)
    #expect(relaunched.snapshot.profiles.map(\.syncId) == spaces)
    await relaunched.syncNow()
    await relaunched.stopSyncing()
  }

  @Test func theCachedSnapshotTellsAMissingCacheFromOneThatWontOpen() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let spaces = j.service.snapshot.profiles.map(\.syncId)
    try #require(!spaces.isEmpty)
    await j.service.close()
    let (grant, _) = try SyncFolderAccess.grant(picked: j.sandbox.root)
    let engine = try SyncEngine(directory: j.sandbox.state, deviceId: j.device, entropy: j.entropy, folder: grant)
    let snapshotFile = j.sandbox.state.appendingPathComponent("sync-snapshot.nns")

    guard case .read(let cached) = await engine.cachedSnapshot() else { Issue.record("the saved snapshot did not read"); return }
    #expect(cached.profiles.map(\.syncId) == spaces)

    try Data(repeating: 7, count: 512).write(to: snapshotFile)
    #expect(await engine.cachedSnapshot() == .unreadable)

    try FileManager.default.removeItem(at: snapshotFile)
    #expect(await engine.cachedSnapshot() == .missing)
    await engine.retire()
  }

  @Test func aLockedServiceNeverSaysItKnowsItsSpaces() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    FileKeyStore(directory: j.sandbox.keys).delete(account: j.device)

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    #expect(relaunched.phase == .locked)
    #expect(relaunched.isEnabled)
    #expect(!relaunched.hasReadCache)
    #expect(relaunched.snapshot.profiles.isEmpty)
  }

  @Test func aFolderGrantedAgainReadsTheLocalCacheEvenWhenItsFirstCycleFails() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let spaces = j.service.snapshot.profiles.map(\.syncId)
    try #require(!spaces.isEmpty)

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    #expect(relaunched.isEnabled)
    #expect(!relaunched.hasReadCache)
    await j.service.close()

    #expect(await relaunched.changeFolder(j.sandbox.root) == .connected)
    try FileManager.default.moveItem(at: j.sandbox.folder, to: j.sandbox.root.appendingPathComponent("Away", isDirectory: true))
    let deadline = ContinuousClock.now + .seconds(10)
    while !relaunched.hasReadCache, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(relaunched.hasReadCache)
    #expect(relaunched.snapshot.profiles.map(\.syncId) == spaces)
    await relaunched.close()
  }

  @Test func comingBackToTheForegroundWhileStoppingLeavesSyncOff() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let stop = Task { await j.service.stopSyncing() }
    for _ in 0..<1000 where j.service.isEnabled { await Task.yield() }
    try #require(!j.service.isEnabled)
    j.service.appBecameActive()
    await stop.value
    #expect(j.service.phase == .off)
    #expect(!j.service.isEnabled)
    #expect(j.service.hasReadCache)
  }

  @Test func stoppingWhileACorruptStateStartsOverLeavesSyncOffAndReady() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    try Data(repeating: 9, count: 4096).write(to: stateFile(j.sandbox))
    let keysBefore = Set(j.sandbox.contents(j.sandbox.keys))

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    let asked = relaunched.transitionsAskedFor
    relaunched.start()
    try #require(await Checkpoint.reached("the unreadable state queued a start-over") { relaunched.transitionsAskedFor > asked })
    await relaunched.transitionsSettled()
    let replaced = try #require(relaunched.deviceIdNow)
    try #require(replaced != j.device && Set(j.sandbox.contents(j.sandbox.keys)) != keysBefore, "start-over replaced the device and its key")
    await relaunched.stopSyncing()
    for _ in 0..<500 { await Task.yield() }
    #expect(relaunched.phase == .off)
    #expect(!relaunched.isEnabled)
    #expect(relaunched.hasReadCache)
    await relaunched.close()
  }

  @MainActor final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var opened = false
    private(set) var arrived = 0

    func wait() async {
      guard !opened else { return }
      arrived += 1
      await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
      opened = true
      waiting.forEach { $0.resume() }
      waiting = []
    }
  }

  func expectOffAndReady(_ service: SyncService) {
    #expect(service.phase == .off)
    #expect(!service.isEnabled)
    #expect(service.hasReadCache)
  }

  @Test func changingTheFolderWhileStoppingLeavesSyncOff() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let gate = Gate()
    defer { gate.open() }
    j.service.holdFolderCheck = { await gate.wait() }
    let change = Task { await j.service.changeFolder(j.sandbox.root) }
    while gate.arrived == 0 { await Task.yield() }
    let asked = j.service.transitionsAskedFor
    let stop = Task { await j.service.stopSyncing() }
    let since = ContinuousClock.now
    while j.service.transitionsAskedFor == asked, ContinuousClock.now - since < .seconds(30) { await Task.yield() }
    try #require(j.service.transitionsAskedFor == asked + 1, "Stop entered the queue while the first transition was held")
    gate.open()
    #expect(await change.value == .connected, "Change Folder finishes before Stop starts")
    await stop.value
    for _ in 0..<200 { await Task.yield() }
    expectOffAndReady(j.service)
  }

  @Test func enteringThePhraseWhileStoppingLeavesSyncOff() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let gate = Gate()
    defer { gate.open() }
    j.service.holdFolderCheck = { await gate.wait() }
    let words = RecoveryPhrase.words(for: j.entropy).joined(separator: " ")
    let connect = Task { await j.service.connect(phrase: words, folder: j.sandbox.root) }
    while gate.arrived == 0 { await Task.yield() }
    let asked = j.service.transitionsAskedFor
    let stop = Task { await j.service.stopSyncing() }
    let since = ContinuousClock.now
    while j.service.transitionsAskedFor == asked, ContinuousClock.now - since < .seconds(30) { await Task.yield() }
    try #require(j.service.transitionsAskedFor == asked + 1, "Stop entered the queue while the first transition was held")
    gate.open()
    #expect(await connect.value == .connected, "the phrase finishes connecting before Stop starts")
    await stop.value
    for _ in 0..<200 { await Task.yield() }
    expectOffAndReady(j.service)
  }

  @Test func startingAndStoppingAtOnceLeavesSyncOff() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    await relaunched.stopSyncing()
    relaunched.appBecameActive()
    for _ in 0..<200 { await Task.yield() }
    expectOffAndReady(relaunched)
  }

  @Test func aServiceWithNoCacheToReadHasReadItAtOnce() throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let off = makeService(sandbox, source: FakeSource(), clock: TestClock())
    off.start()
    #expect(!off.isEnabled)
    #expect(off.hasReadCache)
    #expect(SyncService.demo.hasReadCache)
  }

  @Test func aStateThatCantBeReadRightNowIsNeverOverwritten() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    let file = stateFile(j.sandbox)
    let before = try Data(contentsOf: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    await relaunched.syncNow()
    #expect(relaunched.phase != .updated)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    #expect(try Data(contentsOf: file) == before)

    await relaunched.syncNow()
    #expect(relaunched.phase == .updated)
    #expect(relaunched.snapshot.devices.first { $0.isCurrent }?.id == j.device)
    await relaunched.stopSyncing()
  }

  @Test func thereIsOnlyEverOneEngineForADevice() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    _ = try await FakeMac(folder: sandbox.folder, entropy: entropy)
    let (grant, _) = try SyncFolderAccess.grant(picked: sandbox.folder)
    let first = try SyncEngine(directory: sandbox.state, deviceId: "onlyone00000000000000000000", entropy: entropy, folder: grant)
    #expect(throws: SyncError.self) {
      _ = try SyncEngine(directory: sandbox.state, deviceId: "onlyone00000000000000000000", entropy: entropy, folder: grant)
    }
    _ = first
  }

  @Test func aMissingChainNeedsTwoListingsAMinuteApartAndTheKeyStaysUntilTheResetIsSeen() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    try FileManager.default.removeItem(at: j.mac.vault.chainURL)
    try FileManager.default.createDirectory(at: j.sandbox.folder.appendingPathComponent(String(repeating: "b", count: 26)), withIntermediateDirectories: true)

    await j.service.syncNow()
    #expect(j.service.phase != .reset)
    #expect(!j.sandbox.contents(j.sandbox.keys).isEmpty)
    j.clock.advance(20)
    await j.service.syncNow()
    #expect(j.service.phase != .reset)
    j.clock.advance(45)
    await j.service.syncNow()
    #expect(j.service.phase == .reset)
    #expect(!j.sandbox.contents(j.sandbox.keys).isEmpty)
    #expect(j.sandbox.contents(j.sandbox.state).contains { $0.hasPrefix("sync-state.") && $0 != "sync-state.nns" })
    await j.service.acknowledgeReset()
    #expect(j.service.phase == .off)
    #expect(j.sandbox.contents(j.sandbox.keys).isEmpty)
  }

  @Test func review3_aMissingResultFromTheOldFolderNeverResetsTheFolderChangedTo() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let second = try Sandbox()
    defer { second.remove() }
    try FileManager.default.removeItem(at: second.folder)
    try FileManager.default.copyItem(at: j.sandbox.folder, to: second.folder)
    try FileManager.default.removeItem(at: j.mac.vault.chainURL)
    try FileManager.default.createDirectory(at: j.sandbox.folder.appendingPathComponent(String(repeating: "b", count: 26)), withIntermediateDirectories: true)
    await j.service.syncNow()
    #expect(j.service.phase != .reset)
    j.clock.advance(65)
    let confirming = Gate()
    defer { confirming.open() }
    let cycles = Counter()
    j.service.cycleReturned = {
      if cycles.next() == 0 { await confirming.wait() }
    }
    let cycle = Task { await j.service.syncNow() }
    try #require(await Checkpoint.reached("the confirming cycle returned from the old folder") { confirming.arrived == 1 })
    let checking = Gate()
    defer { checking.open() }
    j.service.holdFolderCheck = { await checking.wait() }
    let asked = j.service.transitionsAskedFor
    let changing = Task { await j.service.changeFolder(second.root) }
    try #require(await Checkpoint.reached("Change Folder is checking the new folder") { checking.arrived == 1 })
    confirming.open()
    try #require(await Checkpoint.reached("the old folder's missing result queued a reset behind Change Folder") { j.service.transitionsAskedFor == asked + 2 })
    checking.open()
    #expect(await changing.value == .connected)
    await cycle.value
    await j.service.transitionsSettled()
    #expect(j.service.phase != .reset && j.service.isEnabled, "\(j.service.phase)")
    await j.service.syncNow()
    #expect(j.service.phase == .updated, "\(j.service.phase)")
    await j.service.stopSyncing()
  }

  @Test func aCoordinatedReadThatNeverFinishesEndsTheCycleAsOffline() async throws {
    let timers = CoordinationTimers()
    let j = try await joined(timeout: 0.3, schedule: timers.schedule)
    defer { j.sandbox.remove() }
    let scopeFolder = j.mac.scopeFolder(Self.scope)
    let held = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    defer { release.signal() }
    let holderLetGo = Counter()
    Thread.detachNewThread {
      NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: scopeFolder, options: .forReplacing, error: nil) { _ in
        held.signal()
        _ = release.wait(timeout: .now() + 60)
        _ = holderLetGo.next()
      }
    }
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        held.wait()
        continuation.resume()
      }
    }
    timers.forget()
    await j.service.syncNow()
    let armed = timers.delays
    #expect(!armed.isEmpty && armed.allSatisfy { $0 == 0.3 }, "the cycle's reads gave up on the service's own 0.3 s timeout: \(armed)")
    #expect(holderLetGo.value == 0, "the cycle ended while the coordinated write still held the folder")
    #expect(j.service.phase == .offline)
    release.signal()
    await j.service.syncNow()
    #expect(j.service.phase == .updated)
    await j.service.stopSyncing()
  }

  @Test func changingTheFolderKeepsOneEngineAndEverySeqIsWrittenOnce() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    #expect(await j.service.changeFolder(j.sandbox.root) == .connected)
    await j.service.syncNow()
    #expect(await j.service.addBookmark(url: URL(string: "https://moved.example/")!, title: "Moved") == .pinned)
    j.source.tabs.append(LocalTabRecord(url: "https://second.example/", title: "Second", lastActive: .now, profileSyncId: nil))
    j.service.localDidChange()
    await j.service.syncNow()
    #expect(j.service.phase == .updated)
    let seqs = j.mac.logs(Self.scope, device: j.device).map(\.seq)
    #expect(seqs == Array(1...seqs.count))
    try await j.mac.sync([Self.scope])
    #expect(try await j.mac.store(Self.scope).values.contains { ($0 as? [String: Any])?["u"] as? String == "https://moved.example/" })
    await j.service.stopSyncing()
  }

  @Test func aMissingFolderStaysOffline() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    try FileManager.default.moveItem(at: j.sandbox.folder, to: j.sandbox.root.appendingPathComponent("Away", isDirectory: true))
    for _ in 0..<3 {
      j.clock.advance(120)
      await j.service.syncNow()
      #expect(j.service.phase == .offline)
    }
    #expect(!j.sandbox.contents(j.sandbox.keys).isEmpty)
  }

  @Test func aChainDeletedFromItsOwnFolderIsAResetAndRejoiningRepublishes() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    try FileManager.default.removeItem(at: j.mac.vault.chainURL)
    #expect(j.sandbox.contents(j.sandbox.folder).isEmpty)
    await j.service.syncNow()
    #expect(j.service.phase == .offline)
    j.clock.advance(61)
    await j.service.syncNow()
    #expect(j.service.phase == .reset)
    await j.service.acknowledgeReset()

    let mac = try await SyncEndToEndTests().seededMac(j.sandbox, entropy: j.entropy)
    #expect(await j.service.connect(phrase: RecoveryPhrase.words(for: j.entropy).joined(separator: " "), folder: j.sandbox.root) == .connected)
    await j.service.syncNow()
    let device = try #require(j.service.snapshot.devices.first { $0.isCurrent }).id
    #expect(device != j.device)
    try await mac.sync(["app", Self.scope])
    #expect(try await mac.store("app")["dev:\(device)"] != nil)
    #expect(try await mac.store(Self.scope)["tabs:\(device)"] != nil)
    await j.service.stopSyncing()
  }

  @Test func aMissingChainStreakEndsWhenTheFolderGoesAway() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    try FileManager.default.removeItem(at: j.mac.vault.chainURL)
    await j.service.syncNow()
    let away = j.sandbox.root.appendingPathComponent("Away", isDirectory: true)
    try FileManager.default.moveItem(at: j.sandbox.folder, to: away)
    j.clock.advance(30)
    await j.service.syncNow()
    try FileManager.default.moveItem(at: away, to: j.sandbox.folder)
    j.clock.advance(31)
    await j.service.syncNow()
    #expect(j.service.phase == .offline)
  }

  @Test func aRetiredEngineRefusesEverythingAndWritesNothing() async throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    let entropy = RecoveryPhrase.generateEntropy()
    _ = try await SyncEndToEndTests().seededMac(sandbox, entropy: entropy)
    let (grant, _) = try SyncFolderAccess.grant(picked: sandbox.folder)
    try SyncEngine.prepareFresh(directory: sandbox.state, deviceId: "retired0000000000000000000", ghosts: [])
    let engine = try SyncEngine(directory: sandbox.state, deviceId: "retired0000000000000000000", entropy: entropy, folder: grant)
    let local = LocalBrowsing(deviceName: "iPhone", tabs: [], visits: nil)
    _ = try await engine.cycle(local)
    try await engine.stop(local)
    #expect(sandbox.contents(sandbox.state).filter { $0.hasSuffix(".nns") }.isEmpty)
    await #expect(throws: SyncError.retired) { try await engine.cycle(local) }
    await #expect(throws: SyncError.retired) { try await engine.acknowledge([ReceivedTab(key: "send:x", url: "https://x.example/", title: "", fromDevice: "", sentAt: .now, profileSyncId: "p")]) }
    #expect(sandbox.contents(sandbox.state).filter { $0.hasSuffix(".nns") }.isEmpty)
  }

  @Test func aKeychainFailureWhileStartingOverNeverReusesTheOldId() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    try Data(repeating: 9, count: 4096).write(to: stateFile(j.sandbox))
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: j.sandbox.keys.path)
    let failing = makeService(j.sandbox, source: j.source, clock: j.clock)
    failing.start()
    await failing.syncNow()
    #expect(failing.phase != .updated)
    await failing.close()
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: j.sandbox.keys.path)

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    await relaunched.syncNow()
    #expect(relaunched.phase == .updated)
    #expect(relaunched.snapshot.devices.first { $0.isCurrent }?.id != j.device)
    let seqs = j.mac.logs(Self.scope, device: j.device).map(\.seq)
    #expect(seqs == Array(Set(seqs)).sorted())
    await relaunched.stopSyncing()
  }

  @Test func aStateThatVanishedStartsOverUnderANewId() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    await j.service.close()
    try FileManager.default.removeItem(at: stateFile(j.sandbox))
    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    await relaunched.syncNow()
    #expect(relaunched.phase == .updated)
    #expect(relaunched.snapshot.devices.first { $0.isCurrent }?.id != j.device)
    #expect(j.mac.logs(Self.scope, device: j.device).map(\.seq) == [1])
    await relaunched.stopSyncing()
  }

  @Test func aConnectAndAStopAskedForTogetherRunOneAfterTheOtherAndTheStopWins() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let service = j.service
    let gate = Gate()
    defer { gate.open() }
    service.holdFolderCheck = { await gate.wait() }
    let connecting = Task { await service.connect(phrase: RecoveryPhrase.words(for: j.entropy).joined(separator: " "), folder: j.sandbox.root) }
    let held = ContinuousClock.now
    while gate.arrived == 0, ContinuousClock.now - held < .seconds(30) { await Task.yield() }
    try #require(gate.arrived == 1, "Connect is held at its folder check")
    let asked = service.transitionsAskedFor
    let stopped = Task { await service.stopSyncing() }
    while service.transitionsAskedFor == asked, ContinuousClock.now - held < .seconds(30) { await Task.yield() }
    try #require(service.transitionsAskedFor == asked + 1, "Stop entered the queue while Connect was held")
    gate.open()
    #expect(await connecting.value == .connected)
    await stopped.value
    #expect(j.service.phase == .off)
    #expect(j.sandbox.contents(j.sandbox.keys).isEmpty)
  }

  @Test func aMacDeletionRemovesVisitsWithNoProfileTooAndIsReportedUntilRemoved() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let url = "https://gone.example/"
    j.source.visits = [LocalVisitRecord(url: url, title: "Gone", visitedAt: [j.clock.now], profileSyncId: nil)]
    j.service.localDidChange()
    await j.service.syncNow()
    try await j.mac.sync([Self.scope])
    #expect(try await j.mac.store(Self.scope)["h:\(url)"] != nil)
    try await j.mac.delete(Self.scope, "h:\(url)")
    try await j.mac.sync([Self.scope])
    await j.service.syncNow()
    let removals = j.source.removed.filter { $0.urls.contains(url) }
    #expect(removals.map(\.profile) == [SyncEndToEndTests.profile, nil])
    await j.service.syncNow()
    #expect(j.source.removed.filter { $0.urls.contains(url) }.count == 2)
    await j.service.stopSyncing()
  }

  @Test func aRemovalThePhoneCouldNotRecordIsDeliveredAgain() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let url = "https://kept.example/"
    j.source.visits = [LocalVisitRecord(url: url, title: "Kept", visitedAt: [j.clock.now], profileSyncId: nil)]
    j.service.localDidChange()
    await j.service.syncNow()
    try await j.mac.sync([Self.scope])
    try await j.mac.delete(Self.scope, "h:\(url)")
    try await j.mac.sync([Self.scope])
    j.source.failsRemovals = true
    await j.service.syncNow()
    #expect(j.service.phase == .stalled(SyncService.localWriteMessage))
    #expect(j.source.removed.isEmpty)
    j.source.failsRemovals = false
    await j.service.syncNow()
    #expect(j.source.removed.filter { $0.urls.contains(url) }.map(\.profile) == [SyncEndToEndTests.profile, nil])
    await j.service.stopSyncing()
  }

  @Test func aBusyDatabaseSkipsThePassWithoutStallingAndTheNextPassPublishes() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let retryDelay = Gate()
    defer { retryDelay.open() }
    j.service.sleepBeforeBusyRetry = { _ in await retryDelay.wait() }
    j.source.tabs = [LocalTabRecord(url: "https://busy.example/", title: "Busy", lastActive: j.clock.now, profileSyncId: nil)]
    let seqs = j.mac.logs(Self.scope, device: j.device).map(\.seq)
    j.source.busy = true
    j.service.localDidChange()
    await j.service.syncNow()
    #expect(j.service.phase == .updated)
    #expect(j.mac.logs(Self.scope, device: j.device).map(\.seq) == seqs)
    let retry = try #require(j.service.busyRetryTask)
    guard await Checkpoint.reached("the busy retry delay", { retryDelay.arrived == 1 }) else { return }
    j.service.localDidChange()
    #expect(j.service.busyRetryTask == retry)
    j.source.busy = false
    retryDelay.open()
    await retry.value
    #expect(j.service.phase == .updated)
    try await j.mac.sync([Self.scope])
    let published = try #require(try await j.mac.store(Self.scope)["tabs:\(j.device)"] as? [String: Any])
    #expect((published["tabs"] as? [[String: String]])?.map { $0["u"] } == ["https://busy.example/"])
    await j.service.stopSyncing()
  }

  @Test func persistentBusyReadsExhaustThreeAutomaticRetries() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let delays = (0..<4).map { _ in Gate() }
    defer { delays.forEach { $0.open() } }
    var requested: [Duration] = []
    j.service.sleepBeforeBusyRetry = { delay in
      let gate = delays[min(requested.count, delays.count - 1)]
      requested.append(delay)
      await gate.wait()
    }
    let seqs = j.mac.logs(Self.scope, device: j.device).map(\.seq)
    j.source.busy = true
    await j.service.syncNow()
    for delay in delays.prefix(3) {
      let retry = try #require(j.service.busyRetryTask)
      guard await Checkpoint.reached("the busy retry delay", { delay.arrived == 1 }) else { return }
      delay.open()
      await retry.value
    }
    #expect(requested == Array(repeating: .seconds(2), count: 3))
    #expect(j.service.busyRetryTask == nil)
    #expect(j.service.phase == .updated)
    #expect(j.mac.logs(Self.scope, device: j.device).map(\.seq) == seqs)
    await j.service.stopSyncing()
  }

  @Test func cancellingABackgroundCycleDuringABusyReadDoesNotScheduleARetry() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let read = Gate()
    defer { read.open() }
    j.source.beforeReturningRead = {
      await read.wait()
      throw LocalBrowsingBusy()
    }

    let pass = Task { await j.service.backgroundCycle() }
    guard await Checkpoint.reached("the background database read", { read.arrived == 1 }) else { return }
    j.service.cancelCoordination()
    pass.cancel()
    read.open()
    _ = await pass.value

    #expect(j.service.busyRetryTask == nil)
    #expect(j.service.phase == .updated)
    await j.service.stopSyncing()
  }

  @Test(arguments: [false, true])
  func resignActiveFlushesAfterCancellingTheForegroundRead(cancelFlush: Bool) async throws {
    let tick = Gate()
    let j = try await joined(sleepBeforeForegroundCycle: { _ in await tick.wait() })
    let read = Gate()
    defer {
      tick.open()
      read.open()
      j.sandbox.remove()
    }
    let initialReads = j.source.reads
    j.service.appBecameActive()
    try #require(await Checkpoint.reached("the activation read") { j.source.reads > initialReads })
    await j.service.untilIdle()

    j.source.beforeReturningRead = {
      await read.wait()
      if Task.isCancelled { throw LocalBrowsingBusy() }
    }
    tick.open()
    try #require(await Checkpoint.reached("the foreground database read") { read.arrived == 1 })
    let reads = j.source.reads
    j.source.tabs = [LocalTabRecord(url: "https://flush.example/", title: "Flush", lastActive: j.clock.now, profileSyncId: nil)]
    j.service.localDidChange()
    let flush = try #require(j.service.appWillResignActive())
    try #require(await Checkpoint.reached("the background flush waiting for the foreground read") { j.service.cycleWaiterCount == 1 })
    if cancelFlush { flush.cancel() }
    read.open()
    await flush.value

    #expect(j.service.busyRetryTask == nil)
    #expect((j.source.reads > reads) == !cancelFlush)
    #expect(j.mac.logs(Self.scope, device: j.device).contains { $0.json.contains("flush.example") } == !cancelFlush)
    await j.service.stopSyncing()
  }

  @Test func expiredFlushDoesNotRepeatTheActivationRead() async throws {
    let tick = Gate()
    let j = try await joined(sleepBeforeForegroundCycle: { _ in await tick.wait() })
    let read = Gate()
    defer {
      tick.open()
      read.open()
      j.sandbox.remove()
    }
    j.source.beforeReturningRead = { await read.wait() }
    let initialReads = j.source.reads
    j.service.appBecameActive()
    try #require(await Checkpoint.reached("the activation read") { read.arrived == 1 })

    j.service.localDidChange()
    let flush = try #require(j.service.appWillResignActive())
    try #require(await Checkpoint.reached("the flush waiting for the activation read") { j.service.cycleWaiterCount == 1 })
    j.service.cancelCoordination()
    flush.cancel()
    read.open()
    await flush.value
    await j.service.untilIdle()

    #expect(j.source.reads == initialReads + 1)
    await j.service.stopSyncing()
  }

  @Test func liveWaitersShareOneReplacementForACancelledRead() async throws {
    let j = try await joined()
    let read = Gate()
    let replacement = Gate()
    defer {
      read.open()
      replacement.open()
      j.sandbox.remove()
    }
    let initialReads = j.source.reads
    j.source.beforeReturningRead = {
      if read.arrived == 0 {
        await read.wait()
      } else if replacement.arrived == 0 {
        await replacement.wait()
      }
    }
    let owner = Task { await j.service.backgroundCycle() }
    try #require(await Checkpoint.reached("the original read") { read.arrived == 1 })

    j.source.tabs = [LocalTabRecord(url: "https://replacement.example/", title: "Replacement", lastActive: j.clock.now, profileSyncId: nil)]
    let waiters = (0..<2).map { _ in
      Task {
        await j.service.syncNow()
        return j.mac.logs(Self.scope, device: j.device).contains { $0.json.contains("replacement.example") }
      }
    }
    try #require(await Checkpoint.reached("both waiters on the original read") { j.service.cycleWaiterCount == 2 })
    owner.cancel()
    read.open()
    _ = await owner.value
    try #require(await Checkpoint.reached("the replacement read and its waiter") {
      replacement.arrived == 1 && j.service.cycleWaiterCount == 1
    })
    replacement.open()

    for waiter in waiters { #expect(await waiter.value) }
    #expect(j.source.reads == initialReads + 2)
    await j.service.stopSyncing()
  }

  @Test func syncNowWaitsForTheNewFolderAfterAnOldFolderReadFinishes() async throws {
    let j = try await joined()
    let second = try Sandbox()
    let checking = Gate()
    let oldRead = Gate()
    let newRead = Gate()
    defer {
      checking.open()
      oldRead.open()
      newRead.open()
      j.sandbox.remove()
      second.remove()
    }
    try FileManager.default.removeItem(at: second.folder)
    try FileManager.default.copyItem(at: j.sandbox.folder, to: second.folder)
    j.service.holdFolderCheck = { await checking.wait() }
    var manualSyncOwnsNewRead = false
    j.source.beforeReturningRead = {
      if oldRead.arrived == 0 {
        await oldRead.wait()
      } else {
        manualSyncOwnsNewRead = Self.isManualSync
        await newRead.wait()
      }
    }

    j.service.appBecameActive()
    try #require(await Checkpoint.reached("the old folder read") { oldRead.arrived == 1 })
    let changing = Task { await j.service.changeFolder(second.root) }
    try #require(await Checkpoint.reached("the new folder check") { checking.arrived == 1 })
    var started = false
    var returned = false
    let syncing = Task {
      await Self.$isManualSync.withValue(true) {
        started = true
        await j.service.syncNow()
      }
      returned = true
    }
    try #require(await Checkpoint.reached("syncNow during the folder check") { started })
    oldRead.open()
    await j.service.untilIdle()
    checking.open()
    try #require(await changing.value == .connected)
    try #require(await Checkpoint.reached("syncNow at the new folder read") {
      newRead.arrived == 1 && (returned || manualSyncOwnsNewRead || j.service.cycleWaiterCount == 1)
    })
    #expect(!returned)
    newRead.open()
    try #require(await Checkpoint.reached("syncNow after the new folder read") { returned })
    await syncing.value
    #expect(j.service.phase == .updated)
    await j.service.stopSyncing()
  }

  @Test func stopSyncingDropsAReadThatWasSuspendedBeforeItCouldPublish() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let read = Gate()
    let revoking = Gate()
    defer {
      read.open()
      revoking.open()
    }
    j.source.tabs = [LocalTabRecord(url: "https://stale.example/", title: "Stale", lastActive: j.clock.now, profileSyncId: nil)]
    j.source.beforeReturningRead = { await read.wait() }
    j.service.loginsRevoker = { _ in
      await revoking.wait()
      return true
    }
    var starts = 0
    j.service.cycleStarted = { starts += 1 }
    let before = j.mac.logs(Self.scope, device: j.device).map(\.seq)

    let pass = Task { await j.service.syncNow() }
    guard await Checkpoint.reached("the suspended database read", { read.arrived == 1 }) else { return }
    let stop = Task { await j.service.stopSyncing() }
    guard await Checkpoint.reached("the login revocation", { revoking.arrived == 1 }) else { return }
    read.open()
    await j.service.untilIdle()
    #expect(starts == 0)
    #expect(j.mac.logs(Self.scope, device: j.device).map(\.seq) == before)

    revoking.open()
    #expect(await stop.value)
    await pass.value
    #expect(starts == 0)
    #expect(j.service.phase == .off)
    #expect(j.service.snapshot == .empty)
  }

  @Test func aSourceThatIsNotReadyPublishesNothingUntilItIs() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    j.source.tabs = [LocalTabRecord(url: "https://before.example/", title: "Before", lastActive: j.clock.now, profileSyncId: nil)]
    j.service.localDidChange()
    await j.service.syncNow()
    await j.service.close()
    let seqs = j.mac.logs(Self.scope, device: j.device).map(\.seq)

    let importing = FakeSource()
    importing.ready = false
    let relaunched = makeService(j.sandbox, source: importing, clock: j.clock)
    relaunched.start()
    await relaunched.syncNow()
    relaunched.localDidChange()
    await relaunched.syncNow()
    #expect(relaunched.phase == .stalled(SyncService.localNotReadyMessage))
    #expect(importing.reads == 0)
    #expect(j.mac.logs(Self.scope, device: j.device).map(\.seq) == seqs)
    try await j.mac.sync([Self.scope])
    let held = try #require(try await j.mac.store(Self.scope)["tabs:\(j.device)"] as? [String: Any])
    #expect((held["tabs"] as? [[String: String]])?.map { $0["u"] } == ["https://before.example/"])

    importing.tabs = j.source.tabs + [LocalTabRecord(url: "https://imported.example/", title: "Imported", lastActive: j.clock.now, profileSyncId: nil)]
    importing.ready = true
    await relaunched.syncNow()
    #expect(relaunched.phase == .updated)
    try await j.mac.sync([Self.scope])
    let published = try #require(try await j.mac.store(Self.scope)["tabs:\(j.device)"] as? [String: Any])
    #expect((published["tabs"] as? [[String: String]])?.map { $0["u"] } == ["https://before.example/", "https://imported.example/"])
    await relaunched.stopSyncing()
  }

  @Test func aVisitThatLostToAConcurrentMacRecordIsFetchedAgainByURL() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let url = "https://shared.example/"
    let mine = j.clock.now
    j.source.visits = [LocalVisitRecord(url: url, title: "Shared", visitedAt: [mine], profileSyncId: nil)]
    j.service.localDidChange()
    await j.service.syncNow()
    let theirs = Int(mine.addingTimeInterval(20).millisecondsSince1970)
    try await j.mac.put(Self.scope, "h:\(url)", #"{"t":"Shared","n":1,"vt":[\#(theirs)]}"#)
    try await j.mac.sync([Self.scope])
    j.clock.advance(30)
    await j.service.syncNow()
    #expect(j.source.urlFetches.last == [url])
    try await j.mac.sync([Self.scope])
    let record = try #require(try await j.mac.store(Self.scope)["h:\(url)"] as? [String: Any])
    #expect((record["vt"] as? [Double])?.contains(mine.millisecondsSince1970) == true)
    await j.service.stopSyncing()
  }

  @Test func stoppingWhileOfflineRetiresTheDeviceOnceTheFolderIsBack() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let away = j.sandbox.root.appendingPathComponent("Away", isDirectory: true)
    try FileManager.default.moveItem(at: j.sandbox.folder, to: away)
    await j.service.stopSyncing()
    #expect(j.service.phase == .off)
    try FileManager.default.moveItem(at: away, to: j.sandbox.folder)

    let relaunched = makeService(j.sandbox, source: j.source, clock: j.clock)
    relaunched.start()
    await relaunched.syncNow()
    #expect(relaunched.phase == .off)
    try await j.mac.sync(["app", Self.scope])
    #expect(try await j.mac.store("app")["dev:\(j.device)"] == nil)
    #expect(try await j.mac.store(Self.scope)["tabs:\(j.device)"] == nil)
    #expect(j.sandbox.contents(j.sandbox.keys).isEmpty)
  }

  @Test func visitsAreFetchedOnlyAfterALocalChangeAndOnlySinceTheLastPublish() async throws {
    let j = try await joined()
    defer { j.sandbox.remove() }
    let fetches = j.source.visitFetches.count
    for _ in 0..<3 {
      try await j.mac.put(Self.scope, "bm:remote\(UUID().uuidString.prefix(4))", #"{"k":"u","p":"other","t":"Remote","u":"https://remote.example/","a":1,"pos":"9"}"#)
      try await j.mac.sync([Self.scope])
      j.clock.advance(15)
      await j.service.syncNow()
    }
    #expect(j.source.visitFetches.count == fetches)
    j.clock.advance(15)
    j.source.visits = [LocalVisitRecord(url: "https://visited.example/", title: "Visited", visitedAt: [j.clock.now], profileSyncId: nil)]
    j.service.localDidChange()
    await j.service.syncNow()
    #expect(j.source.visitFetches.count == fetches + 1)
    let since = try #require(j.source.visitFetches.last)
    #expect(j.clock.now.timeIntervalSince(since) < 3600)
    await j.service.stopSyncing()
  }
}
