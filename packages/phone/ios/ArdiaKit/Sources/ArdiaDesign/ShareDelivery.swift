import Foundation
import os

public struct ShareTelemetryPrivacy: Sendable {
  public static let shared = ShareTelemetryPrivacy()
  private let state = OSAllocatedUnfairLock(initialState: false)

  public func setPrivate(_ isPrivate: Bool) {
    state.withLock { $0 = isPrivate }
  }

  public func recordIfPublic(_ record: () -> Void) {
    state.withLockUnchecked {
      if !$0 { record() }
    }
  }
}

public enum ShareSendFailure: String, Codable, Equatable, Sendable {
  case syncOff
  case macGone
  case notSent
  case expired
  case unsupported
  case missingSpace
  case oversized

  public var detail: String {
    switch self {
    case .syncOff: String(localized: "Turn on Sync to send pages to your Mac.")
    case .macGone: String(localized: "This Mac isn’t syncing with this iPhone.")
    case .notSent: String(localized: "Ardia will keep trying.")
    case .expired: String(localized: "The send expired after a week.")
    case .unsupported: String(localized: "Ardia only sends web pages.")
    case .missingSpace: String(localized: "This Space is no longer synced to your Mac.")
    case .oversized: String(localized: "This link is too large to sync.")
    }
  }

  public var removesItem: Bool {
    switch self {
    case .expired, .unsupported, .missingSpace, .oversized: true
    case .syncOff, .macGone, .notSent: false
    }
  }
}

public struct ShareDeliveryFacts: Equatable, Sendable {
  public var syncEnabled: Bool
  public var settled: Bool
  public var spacesByMac: [String: [String]]

  public init(syncEnabled: Bool, settled: Bool, spacesByMac: [String: [String]]) {
    self.syncEnabled = syncEnabled
    self.settled = settled
    self.spacesByMac = spacesByMac
  }
}

public enum ShareDelivery {
  public static let attemptsBeforeSurfacing = 3

  public enum Decision: Equatable, Sendable {
    case send(url: URL, deviceId: String, spaceId: String)
    case wait
    case fail(ShareSendFailure)
  }

  public enum Publication: Equatable, Sendable {
    case delivered
    case missing
    case pending
    case pendingRecovery
    case unavailable
    case failed(ShareSendFailure)

    public var afterExpiry: Self {
      switch self {
      case .missing, .pending, .unavailable: .failed(.expired)
      case .delivered, .pendingRecovery, .failed: self
      }
    }
  }

  public static func publication(_ sendState: String?) -> Publication {
    switch sendState {
    case "published": .delivered
    case "missing": .missing
    case "missingSpace": .failed(.missingSpace)
    case "oversized": .failed(.oversized)
    case "queued": .pending
    case "pendingRecovery": .pendingRecovery
    default: .unavailable
    }
  }

  public static func needsSubmission(_ item: SystemInboxItem, publication: Publication) -> Bool {
    switch publication {
    case .missing: true
    case .unavailable: item.submitted != true
    case .pending, .pendingRecovery, .delivered, .failed: false
    }
  }

  public static func afterAcceptance(_ item: SystemInboxItem) -> SystemInboxItem {
    var next = item
    next.submitted = true
    if next.failure == .syncOff || next.failure == .macGone {
      next.failure = nil
      next.surfaced = nil
    }
    return next
  }

  public static func decide(_ item: SystemInboxItem, facts: ShareDeliveryFacts, now: Date) -> Decision {
    guard case .send(let target) = item.action, let url = SharedLink.sendable(item.url),
      SystemText.identifier(target.id, limit: SystemSpace.idLimit) != nil,
      item.spaceId.map({ SystemText.identifier($0, limit: SystemSpace.idLimit) != nil }) ?? true
    else { return .fail(.unsupported) }
    if SystemStore.isExpired(item, now: now) { return .fail(.expired) }
    guard facts.syncEnabled else { return facts.settled ? .fail(.syncOff) : .wait }
    guard let spaces = facts.spacesByMac[target.id], let first = spaces.first else { return facts.settled ? .fail(.macGone) : .wait }
    if let requested = item.spaceId {
      if spaces.contains(requested) { return .send(url: url, deviceId: target.id, spaceId: requested) }
      if !facts.settled { return .wait }
    }
    return .send(url: url, deviceId: target.id, spaceId: first)
  }

  public static func afterFailedSend(_ item: SystemInboxItem) -> SystemInboxItem {
    var next = item
    let attempts = max(0, item.attempts ?? 0)
    next.attempts = attempts < Int.max ? attempts + 1 : attempts
    if attempts >= attemptsBeforeSurfacing - 1 { return withFailure(.notSent, on: next) }
    return next
  }

  public static func withFailure(_ failure: ShareSendFailure, on item: SystemInboxItem) -> SystemInboxItem {
    var next = item
    if item.failure != failure {
      next.failure = failure
      next.surfaced = false
    }
    return next
  }

  public static func needsSurfacing(_ item: SystemInboxItem) -> Bool {
    item.failure != nil && item.surfaced != true
  }
}
