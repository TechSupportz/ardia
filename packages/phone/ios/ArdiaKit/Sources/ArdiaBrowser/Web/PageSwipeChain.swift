import CoreGraphics
import Foundation

public struct PageSwipeChain<Item: Equatable & Sendable>: Equatable, Sendable {
  public struct PendingNavigation: Equatable, Sendable {
    public let direction: SwipeNavigationDirection
    public let from: Item
    public let committedDocuments: Int
    public let sameDocumentNavigations: Int
    public let endedLoads: Int

    public init(
      direction: SwipeNavigationDirection,
      from: Item,
      committedDocuments: Int,
      sameDocumentNavigations: Int,
      endedLoads: Int = 0
    ) {
      self.direction = direction
      self.from = from
      self.committedDocuments = committedDocuments
      self.sameDocumentNavigations = sameDocumentNavigations
      self.endedLoads = endedLoads
    }
  }

  public struct SettlingCommit: Equatable, Sendable {
    public let direction: SwipeNavigationDirection
    public let isPastHistory: Bool

    public init(direction: SwipeNavigationDirection, isPastHistory: Bool) {
      self.direction = direction
      self.isPastHistory = isPastHistory
    }
  }

  public enum Availability: Equatable, Sendable {
    case directionalHistory
    case history(index: Int, item: Item)
    case pastHistory
    case blocked
  }

  public enum CommitAction: Equatable, Sendable {
    case navigate(SwipeNavigationDirection)
    case queued
    case cancelInFlight
    case cancelledQueuedStep
  }

  public var pending: PendingNavigation?
  public var queuedSteps: Int
  public var settling: SettlingCommit?

  public var hasQueuedSteps: Bool { queuedSteps != 0 }

  public init(
    pending: PendingNavigation? = nil,
    queuedSteps: Int = 0,
    settling: SettlingCommit? = nil
  ) {
    self.pending = pending
    self.queuedSteps = queuedSteps
    self.settling = settling
  }

  public mutating func reset() {
    pending = nil
    queuedSteps = 0
    settling = nil
  }

  public mutating func clearQueue() {
    queuedSteps = 0
  }

  public mutating func clearPending() {
    pending = nil
    queuedSteps = 0
  }

  public mutating func recordNavigation(
    direction: SwipeNavigationDirection,
    from current: Item,
    committedDocuments: Int,
    sameDocumentNavigations: Int,
    endedLoads: Int = 0
  ) {
    pending = PendingNavigation(
      direction: direction,
      from: current,
      committedDocuments: committedDocuments,
      sameDocumentNavigations: sameDocumentNavigations,
      endedLoads: endedLoads
    )
  }

  @discardableResult
  public mutating func reconcileLoad(
    currentItem: Item?,
    committedDocuments: Int,
    sameDocumentNavigations: Int,
    isLoading: Bool,
    finishedLoad: Bool,
    endedLoads: Int = 0,
    hasFailure: Bool = false
  ) -> Bool {
    if hasFailure {
      clearPending()
      return false
    }
    let loadEnded = finishedLoad || (pending.map { $0.endedLoads != endedLoads } ?? false)
    if loadEnded, !isLoading {
      if isPendingUnmoved(
        currentItem: currentItem,
        committedDocuments: committedDocuments,
        sameDocumentNavigations: sameDocumentNavigations
      ) {
        clearPending()
        return false
      }
      pending = nil
    }
    return queuedSteps != 0
  }

  public func isPendingUnmoved(
    currentItem: Item?,
    committedDocuments: Int,
    sameDocumentNavigations: Int
  ) -> Bool {
    guard let pending, let currentItem else { return false }
    return pending.from == currentItem
      && pending.committedDocuments == committedDocuments
      && pending.sameDocumentNavigations == sameDocumentNavigations
  }

  public func logicalIndex(
    in items: [Item],
    currentIndex: Int,
    committedDocuments: Int,
    sameDocumentNavigations: Int
  ) -> Int? {
    guard items.indices.contains(currentIndex) else { return nil }
    let unmoved = isPendingUnmoved(
      currentItem: items[currentIndex],
      committedDocuments: committedDocuments,
      sameDocumentNavigations: sameDocumentNavigations
    )
    let offset = (unmoved ? Self.step(for: pending!.direction) : 0) + queuedSteps
    guard offset != 0 else { return currentIndex }
    return min(max(currentIndex + offset, 0), items.count - 1)
  }

  public func availability(
    for direction: SwipeNavigationDirection,
    items: [Item],
    currentIndex: Int,
    fallbackCanGoBack: Bool,
    fallbackCanGoForward: Bool,
    closesPastBack: Bool,
    reopensPastForward: Bool,
    committedDocuments: Int,
    sameDocumentNavigations: Int
  ) -> Availability {
    if let settling, settling.isPastHistory { return .blocked }
    let allowsPast = direction == .back ? closesPastBack : reopensPastForward
    if items.indices.contains(currentIndex) {
      let unmoved = isPendingUnmoved(
        currentItem: items[currentIndex],
        committedDocuments: committedDocuments,
        sameDocumentNavigations: sameDocumentNavigations
      )
      let isChaining = settling != nil || unmoved || queuedSteps != 0
      guard isChaining else {
        let canStep = direction == .back ? fallbackCanGoBack : fallbackCanGoForward
        if canStep { return .directionalHistory }
        return allowsPast ? .pastHistory : .blocked
      }
      let unappliedOffset = (unmoved ? Self.step(for: pending!.direction) : 0)
        + queuedSteps
        + (settling.map { Self.step(for: $0.direction) } ?? 0)
      let next = currentIndex + unappliedOffset + Self.step(for: direction)
      if items.indices.contains(next) {
        return .history(index: next, item: items[next])
      }
      return allowsPast ? .pastHistory : .blocked
    }
    if settling != nil || queuedSteps != 0 { return .blocked }
    let hasFallback = direction == .back ? fallbackCanGoBack : fallbackCanGoForward
    if hasFallback { return .directionalHistory }
    return allowsPast ? .pastHistory : .blocked
  }

  public mutating func resolveCommit(
    direction: SwipeNavigationDirection,
    currentItem: Item?,
    committedDocuments: Int,
    sameDocumentNavigations: Int,
    isLoading: Bool
  ) -> CommitAction {
    let step = Self.step(for: direction)
    if isPendingUnmoved(
      currentItem: currentItem,
      committedDocuments: committedDocuments,
      sameDocumentNavigations: sameDocumentNavigations
    ), let pending {
      if direction == pending.direction {
        queuedSteps += step
        return .queued
      }
      if queuedSteps != 0 {
        queuedSteps += step
        return .cancelledQueuedStep
      }
      self.pending = nil
      return .cancelInFlight
    }
    let isProvisional = pending != nil
      && pending?.committedDocuments == committedDocuments
      && pending?.sameDocumentNavigations == sameDocumentNavigations
      && isLoading
    if isProvisional, pending?.direction != direction, queuedSteps == 0 {
      pending = nil
      return .cancelInFlight
    }
    if queuedSteps == 0 {
      pending = nil
      return .navigate(direction)
    }
    if !isProvisional {
      pending = nil
    }
    if (queuedSteps < 0 && step > 0) || (queuedSteps > 0 && step < 0) {
      queuedSteps += step
      return .cancelledQueuedStep
    }
    queuedSteps += step
    return .queued
  }

  public mutating func takeNextQueuedStep(
    currentItem: Item?,
    committedDocuments: Int,
    sameDocumentNavigations: Int
  ) -> SwipeNavigationDirection? {
    guard queuedSteps != 0 else { return nil }
    if isPendingUnmoved(
      currentItem: currentItem,
      committedDocuments: committedDocuments,
      sameDocumentNavigations: sameDocumentNavigations
    ) {
      return nil
    }
    pending = nil
    let direction: SwipeNavigationDirection = queuedSteps < 0 ? .back : .forward
    queuedSteps -= Self.step(for: direction)
    return direction
  }

  public static func hasNavigationArrived(
    committedDocuments: Int,
    initialCommittedDocuments: Int,
    sameDocumentNavigations: Int,
    initialSameDocumentNavigations: Int,
    currentItemMoved: Bool,
    isLoading: Bool,
    hasQueuedSteps: Bool,
    hasFailure: Bool
  ) -> Bool {
    guard !hasQueuedSteps else { return false }
    if hasFailure { return true }
    if committedDocuments != initialCommittedDocuments { return true }
    if sameDocumentNavigations != initialSameDocumentNavigations { return true }
    return currentItemMoved && !isLoading
  }

  public static func direction(
    translation: CGPoint,
    velocity: CGPoint,
    decideDistance: CGFloat = 10,
    axisRatio: CGFloat = 1.6
  ) -> SwipeNavigationDirection? {
    guard translation.x.isFinite, translation.y.isFinite, velocity.x.isFinite, velocity.y.isFinite else { return nil }
    let vector = hypot(translation.x, translation.y) >= decideDistance ? translation : velocity
    guard abs(vector.x) > abs(vector.y) * axisRatio, vector.x != 0 else { return nil }
    return vector.x > 0 ? .back : .forward
  }

  public static func shouldCommit(
    translation: CGFloat,
    velocity: CGFloat,
    direction: SwipeNavigationDirection,
    ended: Bool,
    commitDistance: CGFloat,
    flickDistance: CGFloat
  ) -> Bool {
    guard ended, translation.isFinite, velocity.isFinite else { return false }
    let signed = direction == .back ? translation : -translation
    let signedVelocity = direction == .back ? velocity : -velocity
    return signed > commitDistance && signedVelocity > -50 || signed > flickDistance && signedVelocity > 600
  }

  public static func settleInitialVelocity(
    velocity: CGFloat,
    progress: CGFloat,
    width: CGFloat,
    commit: Bool,
    maxVelocity: CGFloat = 6
  ) -> CGFloat {
    guard velocity.isFinite, progress.isFinite, width.isFinite else { return 0 }
    let clampedProgress = min(max(progress, 0), 1)
    let clampedWidth = max(width, 1)
    let remaining = max((commit ? 1 - clampedProgress : clampedProgress) * clampedWidth, 1)
    return min(abs(velocity) / remaining, maxVelocity)
  }

  public static func paintGrace(remaining: Duration, firstPaintGrace: Duration) -> Duration {
    guard remaining > .zero else { return .zero }
    return min(firstPaintGrace, remaining)
  }

  private static func step(for direction: SwipeNavigationDirection) -> Int {
    direction == .back ? -1 : 1
  }
}
