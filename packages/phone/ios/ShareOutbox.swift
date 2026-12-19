import ArdiaDesign
import ArdiaSync
import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

@MainActor
final class ShareOutbox {
  static let processingIdentifier = "com.ardia.browser.ios.share-outbox"
  static let syncWait: Duration = .seconds(20)
  nonisolated static let notificationCategory = "ardia.share.failed"

  private let host: () -> PhoneSyncHost
  private(set) var draining = false
  private var drainAgain = false
  private var drainWaiters: [CheckedContinuation<Void, Never>] = []
  private var signalObserved = false

  init(host: @escaping () -> PhoneSyncHost) {
    self.host = host
  }

  func observeSignal() {
    guard !signalObserved else { return }
    signalObserved = true
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(), { _, _, _, _, _ in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { Task { await PhoneSyncHost.shared.drainOutbox() } }
      }
    }, SystemStore.outboxSignal as CFString, nil, .deliverImmediately)
  }

  static func registerProcessingTask() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: processingIdentifier, using: .main) { task in
      MainActor.assumeIsolated {
        let host = PhoneSyncHost.shared
        host.scheduleShareProcessing()
        let completion = BackgroundCompletion(task)
        let work = Task { @MainActor in
          if SystemStore.shared?.hasPendingSends == true { await host.ready().syncNow() }
          await host.drainOutbox()
          return !Task.isCancelled
        }
        task.expirationHandler = {
          Task { @MainActor in
            work.cancel()
            host.service.cancelCoordination()
            completion.finish(success: false)
          }
        }
        Task { @MainActor in completion.finish(success: await work.value) }
      }
    }
  }

  static func scheduleProcessing() {
    let request = BGProcessingTaskRequest(identifier: processingIdentifier)
    request.earliestBeginDate = Date.now.addingTimeInterval(15 * 60)
    request.requiresNetworkConnectivity = true
    request.requiresExternalPower = false
    try? BGTaskScheduler.shared.submit(request)
  }

  func drain() async {
    guard let store = SystemStore.shared else { return }
    if draining {
      drainAgain = true
      await withCheckedContinuation { drainWaiters.append($0) }
      return
    }
    draining = true
    defer {
      draining = false
      let waiters = drainWaiters
      drainWaiters.removeAll()
      for waiter in waiters { waiter.resume() }
    }
    repeat {
      drainAgain = false
      let host = host()
      let service = await host.ready()
      let sends = store.pendingShareSendsForDrain()
      let window = UsageConsent.lock.withLock { UsageConsent.windowLocked() }
      await waitForSync(sends, service: service)
      var submitted: [SystemInboxItem] = []
      var needsCycle = false
      for item in sends where !Task.isCancelled && store.contains(item.id) {
        let publication = await publication(for: item, service: service)
        if await finishPublication(publication, item: item, store: store, window: window) { continue }
        if SystemStore.isExpired(item, now: .now) {
          await finishExpired(item, service: service, store: store, window: window)
          continue
        }
        if ShareDelivery.needsSubmission(item, publication: publication) {
          guard let accepted = await submit(item, service: service, store: store, window: window) else { continue }
          submitted.append(accepted)
          needsCycle = true
        } else {
          submitted.append(item)
        }
      }
      if needsCycle { await service.syncNow() }
      for item in submitted where !Task.isCancelled {
        let publication = await publication(for: item, service: service)
        if await finishPublication(publication, item: item, store: store, window: window) { continue }
        if SystemStore.isExpired(item, now: .now) {
          await finishExpired(item, service: service, store: store, window: window)
        } else if !service.isEnabled {
          await fail(item, .syncOff, store: store, window: window)
        } else if needsCycle || publicationStalled(service) {
          retry(item, store: store, window: window)
        }
      }
      if !Task.isCancelled {
        await publishFailures(store)
      }
    } while drainAgain && !Task.isCancelled
  }

  private func submit(_ item: SystemInboxItem, service: SyncService, store: SystemStore, window: Int?) async -> SystemInboxItem? {
    switch ShareDelivery.decide(item, facts: facts(service), now: .now) {
    case .wait:
      return nil
    case .fail(.expired):
      await finishExpired(item, service: service, store: store, window: window)
      return nil
    case .fail(let failure):
      await fail(item, failure, store: store, window: window)
      return nil
    case .send(let url, let deviceId, let spaceId):
      guard let device = service.snapshot.devices.first(where: { $0.id == deviceId }),
        var routed = store.inboxItem(item.id)
      else { return nil }
      routed.submittedSpaceId = spaceId
      guard store.update(routed) else { return nil }
      guard await service.send(url: url, title: item.title, to: device, profileSyncId: spaceId, key: item.id, createdAt: item.created, syncImmediately: false) else {
        retry(item, store: store, window: window)
        return nil
      }
      guard let current = store.inboxItem(item.id) else { return nil }
      let accepted = ShareDelivery.afterAcceptance(current)
      store.update(accepted)
      return accepted
    }
  }

  private func publication(for item: SystemInboxItem, service: SyncService, afterCurrentCycle: Bool = false) async -> ShareDelivery.Publication {
    guard item.submitted == true || item.submittedSpaceId != nil else { return .missing }
    let status = await service.sendState(key: item.id, profileSyncId: item.sendStateSpaceId, afterCurrentCycle: afterCurrentCycle)
    return ShareDelivery.publication(status)
  }

  private func finishExpired(_ item: SystemInboxItem, service: SyncService, store: SystemStore, window: Int?) async {
    let publication = await publication(for: item, service: service, afterCurrentCycle: true)
    guard !Task.isCancelled else { return }
    _ = await finishPublication(publication.afterExpiry, item: item, store: store, window: window)
  }

  private func finishPublication(_ publication: ShareDelivery.Publication, item: SystemInboxItem, store: SystemStore, window: Int?) async -> Bool {
    switch publication {
    case .delivered:
      if await store.finishShareSend(item.id) {
        count("share_sends_delivered", window: window)
      } else if !Task.isCancelled {
        Self.scheduleProcessing()
      }
      return true
    case .failed(let failure):
      await fail(item, failure, store: store, window: window)
      return true
    case .missing, .pending, .pendingRecovery, .unavailable:
      return false
    }
  }

  private func publicationStalled(_ service: SyncService) -> Bool {
    switch service.phase {
    case .stalled, .needsFolderAccess, .offline: true
    default: false
    }
  }

  private func retry(_ item: SystemInboxItem, store: SystemStore, window: Int?) {
    guard let item = store.inboxItem(item.id) else { return }
    let next = ShareDelivery.afterFailedSend(item)
    guard store.update(next) else { return }
    count("share_sends_retried", window: window)
    if next.failure != item.failure { count("share_sends_failed", window: window) }
  }

  private func fail(_ item: SystemInboxItem, _ failure: ShareSendFailure, store: SystemStore, window: Int?) async {
    guard let item = store.inboxItem(item.id) else { return }
    let next = ShareDelivery.withFailure(failure, on: item)
    guard next != item else { return }
    let saved = failure.removesItem ? await store.finishShareSend(item.id, rejecting: failure) : store.update(next)
    guard saved else {
      if failure.removesItem && !Task.isCancelled { Self.scheduleProcessing() }
      return
    }
    if failure == .expired { count("share_sends_expired", window: window) }
    else if failure.removesItem { count("share_sends_failed", window: window) }
  }

  private func count(_ field: String, window: Int?) {
    guard !PhoneTestBuild.isDemo, !host().isDemo else { return }
    ShareTelemetryPrivacy.shared.recordIfPublic { PendingCounts.add(field, sampledWindow: window) }
  }

  func nextFailure() async -> SystemInboxItem? {
    guard UIApplication.shared.applicationState == .active, let store = SystemStore.shared else { return nil }
    let center = UNUserNotificationCenter.current()
    let delivered = Set(await center.deliveredNotifications().map { $0.request.identifier })
    return await store.nextShareFailure(
      isAppActive: { UIApplication.shared.applicationState == .active },
      wasDelivered: { delivered.contains(Self.notificationID($0, $1)) },
      cancelPending: { center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID($0, $1)]) }
    )
  }

  private func publishFailures(_ store: SystemStore) async {
    let sends = store.pendingInbox().filter { $0.device != nil }
    for item in sends where item.surfaced == true && !Task.isCancelled {
      if let failure = item.failure, failure.removesItem {
        await store.acknowledgeFailure(item.id, failure: failure)
      }
    }
    let failures = sends.filter(ShareDelivery.needsSurfacing)
    guard !failures.isEmpty else { return }
    if UIApplication.shared.applicationState == .active {
      host().shareFailuresChanged()
      return
    }
    let center = UNUserNotificationCenter.current()
    let status = await center.notificationSettings().authorizationStatus
    guard status == .authorized || status == .provisional || status == .ephemeral else { return }
    let pending = Set(await center.pendingNotificationRequests().map(\.identifier))
    let delivered = Set(await center.deliveredNotifications().map { $0.request.identifier })
    for item in failures where !Task.isCancelled && UIApplication.shared.applicationState != .active {
      guard let failure = item.failure else { continue }
      let identifier = Self.notificationID(item.id, failure)
      if delivered.contains(identifier) {
        await store.acknowledgeFailure(item.id, failure: failure)
      } else if !pending.contains(identifier) {
        await store.presentFailure(item) {
          try await Self.notify(center, item: item, failure: failure, identifier: identifier)
        }
      }
    }
  }

  private static func notificationID(_ id: UUID, _ failure: ShareSendFailure) -> String {
    "ardia-share-\(id.uuidString)-\(failure.rawValue)"
  }

  private static func notify(_ center: UNUserNotificationCenter, item: SystemInboxItem, failure: ShareSendFailure, identifier: String) async throws -> Bool {
    let content = UNMutableNotificationContent()
    let deviceName = item.device?.name ?? String(localized: "Your Mac")
    content.title = String(localized: "Couldn’t Send to \(deviceName)")
    content.body = item.title.isEmpty ? failure.detail : "\(item.title)\n\(failure.detail)"
    content.categoryIdentifier = notificationCategory
    content.threadIdentifier = notificationCategory
    content.userInfo = ["shareID": item.id.uuidString, "failure": failure.rawValue]
    let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    try await center.add(request)
    return await center.deliveredNotifications().contains(where: { $0.request.identifier == identifier })
  }

  private func facts(_ service: SyncService) -> ShareDeliveryFacts {
    var spacesByMac: [String: [String]] = [:]
    let ordered = service.snapshot.profiles.sorted { $0.isDefault && !$1.isDefault }
    for profile in ordered {
      for device in service.devicesThatReceiveTabs(in: profile.syncId) { spacesByMac[device.id, default: []].append(profile.syncId) }
    }
    let settled = !service.isEnabled || (service.phase == .updated && !service.isCycleRunning && service.pendingDownloads == 0)
    return ShareDeliveryFacts(syncEnabled: service.isEnabled, settled: settled, spacesByMac: spacesByMac)
  }

  private func waitForSync(_ sends: [SystemInboxItem], service: SyncService) async {
    var pending: [SystemInboxItem] = []
    for item in sends {
      let publication = await publication(for: item, service: service)
      if ShareDelivery.needsSubmission(item, publication: publication) { pending.append(item) }
    }
    let deadline = ContinuousClock.now + Self.syncWait
    while ContinuousClock.now < deadline, !Task.isCancelled {
      let facts = facts(service)
      if pending.allSatisfy({ ShareDelivery.decide($0, facts: facts, now: .now) != .wait }) { return }
      try? await Task.sleep(for: .milliseconds(250))
    }
  }
}
