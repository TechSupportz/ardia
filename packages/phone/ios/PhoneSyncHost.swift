import ArdiaBrowser
import ArdiaDesign
import ArdiaSync
import Foundation
import Observation
import PhoneSync

@MainActor
public final class PhoneSyncHost {
  public static let shared = PhoneSyncHost()

  nonisolated static var folder: URL { URL.applicationSupportDirectory.appending(path: "PhoneSync", directoryHint: .isDirectory) }
  static var database: URL? { BrowserDatabaseLocation.settledFile }

  public static var legacyGate: LegacyImportGate { LegacyPaths.gate }

  enum Change {
    case status
    case view
    case incoming
    case inbox(Int)
    case shareFailed
  }

  nonisolated static let inboxStore = PhoneInbox(file: folder.appending(path: "inbox.json"))
  var inbox: PhoneInbox { Self.inboxStore }
  private let source: PhoneBrowsingSource
  private(set) var service: SyncService
  private(set) var isDemo = false
  private var launched = false
  private var replacing: Task<Void, Never>?
  private var generation = 0
  private var announced = Set<String>()
  private(set) var incoming: [ReceivedTab] = []
  private let exporter = WidgetExporter()
  private(set) lazy var outbox = ShareOutbox { PhoneSyncHost.shared }

  var widgetColorChoice: String? {
    didSet { if widgetColorChoice != oldValue { exportWidget() } }
  }

  private(set) var listener: ((Change) -> Void)?
  private weak var listenerOwner: AnyObject?

  func listen(_ owner: AnyObject, _ handler: @escaping (Change) -> Void) {
    listenerOwner = owner
    listener = handler
  }

  func stopListening(_ owner: AnyObject) {
    guard listenerOwner === owner else { return }
    listenerOwner = nil
    listener = nil
  }

  private init() {
    try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
    var folder = Self.folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    let database = Self.database
    source = PhoneBrowsingSource(
      database: database ?? BrowserDatabaseLocation.app.privateFolder.appending(path: BrowserDatabaseLocation.fileName),
      inbox: Self.inboxStore,
      engine: .expoSQLite,
      location: BrowserDatabaseLocation.app,
      isReady: { database != nil && !PhoneSyncHost.legacyGate.holdsSync }
    )
    service = SyncService()
    service.source = source
    service.afterBackgroundRefresh = { [weak self] in await self?.drainOutbox() }
    source.onReceived = { [weak self] tabs in self?.announce(tabs) }
    inbox.onChange = { [weak self] count in
      Task { @MainActor in self?.listener?(.inbox(count)) }
    }
    inbox.onProblem = { [weak self] _ in
      Task { @MainActor in self?.listener?(.status) }
    }
  }

  public func launch() {
    guard !launched else { return }
    launched = true
    LegacySettings.applyAtLaunch()
    SyncService.registerBackgroundRefresh()
    ShareOutbox.registerProcessingTask()
    outbox.observeSignal()
    inbox.load()
    service.start()
    scheduleShareProcessing()
    track()
  }

  public func sceneBecameActive() {
    service.appBecameActive()
    PhoneLogins.shared.refresh()
    Task { await drainOutbox() }
  }

  public func sceneWillResignActive() {
    service.appWillResignActive()
    scheduleShareProcessing()
  }

  func scheduleShareProcessing() {
    guard !PhoneTestBuild.isDemo, !isDemo, service.isEnabled || SystemStore.shared?.hasPendingSends == true else { return }
    ShareOutbox.scheduleProcessing()
  }

  func drainOutbox() async {
    await outbox.drain()
  }

  func shareFailuresChanged() {
    listener?(.shareFailed)
  }

  func ready() async -> SyncService {
    if let replacing { await replacing.value }
    return service
  }

  func useDemoIfAsked() async {
    guard PhoneTestBuild.isDemo else { return }
    await useDemo(overConnection: true)
  }

  func useDemo(overConnection: Bool = false) async {
    if let replacing { return await replacing.value }
    guard PhoneTestBuild.isOn, !isDemo else { return }
    guard overConnection || (!service.isEnabled && service.folderName == nil) else { return }
    let old = service
    let task = Task { @MainActor in
      await old.close()
      let demo = SyncService.demo
      self.service = demo
      self.isDemo = true
      self.announced = []
      self.incoming = []
      self.track()
      self.listener?(.status)
      self.listener?(.view)
    }
    replacing = task
    await task.value
    replacing = nil
  }

  func legacyImportFinished() {
    guard !PhoneSyncHost.legacyGate.holdsSync else { return }
    service.localDidChange()
    Task { await service.syncNow() }
  }

  @discardableResult
  func stopSyncing() async -> Bool {
    let loginsRevoked = await ready().stopSyncing()
    announced = []
    incoming = []
    listener?(.incoming)
    if !loginsRevoked { NSLog("Stop Syncing couldn't delete the AutoFill items; fills stay denied and every pass retries") }
    return loginsRevoked
  }

  func profileSavingLogins(forPage pageID: String) -> String? {
    switch try? source.tabProfile(pageID) {
    case .profile(let syncId)?: syncId
    case .unassigned?: service.selectedProfile?.syncId
    case nil: nil
    }
  }

  func clearIncoming() {
    incoming = []
  }

  private func announce(_ tabs: [ReceivedTab]) {
    let fresh = tabs.filter { announced.insert($0.key).inserted }
    guard !fresh.isEmpty else { return }
    incoming = fresh
    listener?(.incoming)
  }

  private func track() {
    generation += 1
    let current = generation
    trackStatus(current)
    trackView(current)
    if isDemo { PhoneLogins.shared.drive(nil) } else { PhoneLogins.shared.drive(service) }
    scheduleLabStop()
  }

  private var labScheduled = false

  private func scheduleLabStop() {
    guard !isDemo, !labScheduled else { return }
    labScheduled = true
    let seconds: (String) -> Double? = { key in
      let value = PhoneTestBuild.launchArguments[key]
      return ((value as? String).flatMap(Double.init) ?? (value as? Double)).flatMap { $0.isFinite && $0 > 0 && $0 <= 3600 ? $0 : nil }
    }
    if let slow = seconds("ArdiaLabSlowFolderCheck") {
      service.labFolderCheckDelay = .seconds(slow)
      NSLog("PAGELAB lab folder checks wait %.0f s", slow)
    }
    let scheduledFor = ObjectIdentifier(service)
    if let after = seconds("ArdiaLabStopSyncingAfter") {
      DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
        Task { @MainActor [weak self] in
          guard let self, !self.isDemo, ObjectIdentifier(self.service) == scheduledFor else {
            NSLog("PAGELAB lab stop syncing skipped: the service changed")
            return
          }
          NSLog("PAGELAB lab stop syncing begins")
          let removed = await self.stopSyncing()
          NSLog("PAGELAB lab stop syncing done removed=%@", removed ? "yes" : "no")
        }
      }
    }
    if let after = seconds("ArdiaLabSyncNowAfter") {
      DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
        Task { @MainActor [weak self] in
          guard let self, !self.isDemo, ObjectIdentifier(self.service) == scheduledFor else {
            NSLog("PAGELAB lab sync now skipped: the service changed")
            return
          }
          NSLog("PAGELAB lab sync now begins")
          await self.service.syncNow()
          NSLog("PAGELAB lab sync now done")
        }
      }
    }
  }

  private func trackStatus(_ current: Int) {
    let service = service
    let lastSynced = service.lastSynced
    withObservationTracking {
      _ = (service.phase, service.isEnabled, service.pendingDownloads, service.lastSynced, service.folderName, service.deviceName, service.selectedProfileId)
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self, self.generation == current else { return }
        self.listener?(.status)
        self.trackStatus(current)
        if !self.outbox.draining, service.lastSynced != lastSynced, SystemStore.shared?.hasPendingSends == true {
          await self.drainOutbox()
        }
      }
    }
  }

  private func trackView(_ current: Int) {
    let service = service
    let widget = withObservationTracking {
      _ = (service.snapshot, service.selectedProfileId, service.isEnabled, service.hasReadCache)
      return WidgetExporter.snapshot(sync: service, colorChoice: widgetColorChoice)
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self, self.generation == current else { return }
        self.listener?(.view)
        self.trackView(current)
      }
    }
    if let store = SystemStore.shared { exporter.export(ShareDemo.shaped(widget), into: store) }
  }

  private func exportWidget() {
    guard let store = SystemStore.shared else { return }
    exporter.export(ShareDemo.shaped(WidgetExporter.snapshot(sync: service, colorChoice: widgetColorChoice)), into: store)
  }
}
