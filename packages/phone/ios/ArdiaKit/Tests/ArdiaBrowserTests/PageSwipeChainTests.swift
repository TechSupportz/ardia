import CoreGraphics
import Testing
@testable import ArdiaBrowser

@Suite struct PageSwipeChainTests {
  @Test func verticalAndDiagonalGesturesNeverBeginASwipe() {
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: 0, y: 40), velocity: CGPoint(x: 0, y: 800)) == nil)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: 15, y: 12), velocity: CGPoint(x: 500, y: 400)) == nil)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: 3, y: 20), velocity: CGPoint(x: 100, y: 900)) == nil)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: CGFloat.nan, y: 0), velocity: CGPoint(x: 500, y: 0)) == nil)
    #expect(PageSwipeChain<String>.direction(translation: .zero, velocity: CGPoint(x: CGFloat.infinity, y: 0)) == nil)
  }

  @Test func directionUsesTranslationPastDecideDistanceAndVelocityBeforeIt() {
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: 12, y: 2), velocity: CGPoint(x: -50, y: 0)) == .back)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: -12, y: 2), velocity: .zero) == .forward)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: 4, y: 0), velocity: CGPoint(x: 300, y: 20)) == .back)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: -4, y: 0), velocity: CGPoint(x: -300, y: 20)) == .forward)
    #expect(PageSwipeChain<String>.direction(translation: CGPoint(x: 4, y: 0), velocity: .zero) == nil)
  }

  @Test func ordinarySwipePreservesDirectionalNavigationAndRespectsWebKitAvailability() {
    let chain = PageSwipeChain<String>()
    let items = ["A", "B", "C"]

    let directionalBack = chain.availability(
      for: .back, items: items, currentIndex: 2,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(directionalBack == .directionalHistory)

    let filteredBackBlocked = chain.availability(
      for: .back, items: items, currentIndex: 2,
      fallbackCanGoBack: false, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(filteredBackBlocked == .blocked)

    let filteredBackPastHistory = chain.availability(
      for: .back, items: items, currentIndex: 2,
      fallbackCanGoBack: false, fallbackCanGoForward: false,
      closesPastBack: true, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(filteredBackPastHistory == .pastHistory)
  }

  @Test func chainedBackSwipesQueueDirectionalStepsUntilCurrentItemAdvances() {
    var chain = PageSwipeChain<String>()
    let items = ["A", "B", "C", "D"]

    let firstAvailability = chain.availability(
      for: .back, items: items, currentIndex: 3,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(firstAvailability == .directionalHistory)

    chain.settling = .init(direction: .back, isPastHistory: false)
    let projectedSecond = chain.availability(
      for: .back, items: items, currentIndex: 3,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(projectedSecond == .history(index: 1, item: "B"))

    chain.settling = nil
    let firstCommit = chain.resolveCommit(
      direction: .back,
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: false
    )
    #expect(firstCommit == .navigate(.back))
    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0)

    let secondAvailability = chain.availability(
      for: .back, items: items, currentIndex: 3,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(secondAvailability == .history(index: 1, item: "B"))

    let secondCommitWhileUnmoved = chain.resolveCommit(
      direction: .back,
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(secondCommitWhileUnmoved == .queued)
    #expect(chain.queuedSteps == -1)

    let thirdAvailability = chain.availability(
      for: .back, items: items, currentIndex: 3,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(thirdAvailability == .history(index: 0, item: "A"))

    let thirdCommitWhileUnmoved = chain.resolveCommit(
      direction: .back,
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(thirdCommitWhileUnmoved == .queued)
    #expect(chain.queuedSteps == -2)

    let fourthBlocked = chain.availability(
      for: .back, items: items, currentIndex: 3,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(fourthBlocked == .blocked)

    #expect(chain.takeNextQueuedStep(currentItem: "D", committedDocuments: 1, sameDocumentNavigations: 0) == nil)
    #expect(chain.takeNextQueuedStep(currentItem: "C", committedDocuments: 1, sameDocumentNavigations: 0) == .back)
    #expect(chain.queuedSteps == -1)

    chain.recordNavigation(direction: .back, from: "C", committedDocuments: 1, sameDocumentNavigations: 0)
    #expect(chain.takeNextQueuedStep(currentItem: "C", committedDocuments: 1, sameDocumentNavigations: 0) == nil)
    #expect(chain.takeNextQueuedStep(currentItem: "B", committedDocuments: 1, sameDocumentNavigations: 0) == .back)
    #expect(chain.queuedSteps == 0)
  }

  @Test func chainedBackAtStartOfHistoryRespectsClosesPastBack() {
    var chain = PageSwipeChain<String>()
    let items = ["A", "B"]
    chain.settling = .init(direction: .back, isPastHistory: false)

    let blocked = chain.availability(
      for: .back, items: items, currentIndex: 1,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(blocked == .blocked)

    let past = chain.availability(
      for: .back, items: items, currentIndex: 1,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: true, reopensPastForward: false,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(past == .pastHistory)
  }

  @Test func reversingWhileUnmovedOrProvisionalCancelsInFlightNavigation() {
    var chain = PageSwipeChain<String>()
    let items = ["A", "B", "C"]
    chain.settling = .init(direction: .back, isPastHistory: false)

    let projectedForward = chain.availability(
      for: .forward, items: items, currentIndex: 2,
      fallbackCanGoBack: true, fallbackCanGoForward: false,
      closesPastBack: false, reopensPastForward: false,
      committedDocuments: 2, sameDocumentNavigations: 0
    )
    #expect(projectedForward == .history(index: 2, item: "C"))

    chain.settling = nil
    chain.recordNavigation(direction: .back, from: "C", committedDocuments: 2, sameDocumentNavigations: 0)

    let cancelUnmoved = chain.resolveCommit(
      direction: .forward,
      currentItem: "C",
      committedDocuments: 2,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(cancelUnmoved == .cancelInFlight)
    #expect(chain.pending == nil)
    #expect(chain.queuedSteps == 0)

    chain.recordNavigation(direction: .back, from: "C", committedDocuments: 2, sameDocumentNavigations: 0)
    let cancelMidProvisional = chain.resolveCommit(
      direction: .forward,
      currentItem: "B",
      committedDocuments: 2,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(cancelMidProvisional == .cancelInFlight)
    #expect(chain.pending == nil)

    chain.recordNavigation(direction: .back, from: "C", committedDocuments: 2, sameDocumentNavigations: 0)
    let forwardAfterCommit = chain.resolveCommit(
      direction: .forward,
      currentItem: "B",
      committedDocuments: 3,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(forwardAfterCommit == .navigate(.forward))

    chain.recordNavigation(direction: .back, from: "C", committedDocuments: 2, sameDocumentNavigations: 0)
    let forwardAfterSameURLTraversal = chain.resolveCommit(
      direction: .forward,
      currentItem: "B",
      committedDocuments: 2,
      sameDocumentNavigations: 0,
      isLoading: false
    )
    #expect(forwardAfterSameURLTraversal == .navigate(.forward))
  }

  @Test func reversingCancelsQueuedStepBeforeCancellingInFlight() {
    var chain = PageSwipeChain<String>()
    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0)
    #expect(
      chain.resolveCommit(
        direction: .back,
        currentItem: "D",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .queued
    )
    #expect(chain.queuedSteps == -1)

    let cancelledQueue = chain.resolveCommit(
      direction: .forward,
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(cancelledQueue == .cancelledQueuedStep)
    #expect(chain.queuedSteps == 0)
    #expect(chain.pending != nil)

    let cancelledInFlight = chain.resolveCommit(
      direction: .forward,
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(cancelledInFlight == .cancelInFlight)
    #expect(chain.pending == nil)
  }

  @Test func reversingWhileProvisionalAfterCurrentItemMovedPreservesPendingUntilSecondReversalOrArrival() {
    var chain = PageSwipeChain<String>()
    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0)
    #expect(
      chain.resolveCommit(
        direction: .back,
        currentItem: "D",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .queued
    )
    #expect(chain.queuedSteps == -1)

    let cancelledQueue = chain.resolveCommit(
      direction: .forward,
      currentItem: "C",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(cancelledQueue == .cancelledQueuedStep)
    #expect(chain.queuedSteps == 0)
    #expect(chain.pending != nil)

    let cancelledInFlight = chain.resolveCommit(
      direction: .forward,
      currentItem: "C",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(cancelledInFlight == .cancelInFlight)
    #expect(chain.pending == nil)

    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0)
    #expect(
      chain.resolveCommit(
        direction: .back,
        currentItem: "D",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .queued
    )
    #expect(
      chain.resolveCommit(
        direction: .forward,
        currentItem: "C",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .cancelledQueuedStep
    )
    #expect(chain.pending != nil)

    let navigatedAfterCommit = chain.resolveCommit(
      direction: .forward,
      currentItem: "C",
      committedDocuments: 2,
      sameDocumentNavigations: 0,
      isLoading: true
    )
    #expect(navigatedAfterCommit == .navigate(.forward))
    #expect(chain.pending == nil)
  }

  @Test func settlingPastHistoryBlocksAdditionalChainedSwipes() {
    var chain = PageSwipeChain<String>()
    chain.settling = .init(direction: .back, isPastHistory: true)
    let result = chain.availability(
      for: .back, items: ["A"], currentIndex: 0,
      fallbackCanGoBack: false, fallbackCanGoForward: false,
      closesPastBack: true, reopensPastForward: true,
      committedDocuments: 1, sameDocumentNavigations: 0
    )
    #expect(result == .blocked)
  }

  @Test func pendingNavigationExpiresAfterCommitSameDocOrCurrentItemMove() {
    var chain = PageSwipeChain<String>()
    let items = ["A", "B", "C"]
    chain.recordNavigation(direction: .back, from: "C", committedDocuments: 4, sameDocumentNavigations: 1)

    #expect(chain.logicalIndex(in: items, currentIndex: 2, committedDocuments: 4, sameDocumentNavigations: 1) == 1)
    #expect(chain.logicalIndex(in: items, currentIndex: 2, committedDocuments: 5, sameDocumentNavigations: 1) == 2)
    #expect(chain.logicalIndex(in: items, currentIndex: 2, committedDocuments: 4, sameDocumentNavigations: 2) == 2)
    #expect(chain.logicalIndex(in: items, currentIndex: 1, committedDocuments: 4, sameDocumentNavigations: 1) == 1)
  }

  @Test func navigationArrivalDetectsSameURLTraversalWithoutTriggeringOnProvisionalLoads() {
    #expect(
      !PageSwipeChain<String>.hasNavigationArrived(
        committedDocuments: 2, initialCommittedDocuments: 2,
        sameDocumentNavigations: 0, initialSameDocumentNavigations: 0,
        currentItemMoved: true, isLoading: true,
        hasQueuedSteps: false, hasFailure: false
      )
    )
    #expect(
      PageSwipeChain<String>.hasNavigationArrived(
        committedDocuments: 2, initialCommittedDocuments: 2,
        sameDocumentNavigations: 0, initialSameDocumentNavigations: 0,
        currentItemMoved: true, isLoading: false,
        hasQueuedSteps: false, hasFailure: false
      )
    )
    #expect(
      PageSwipeChain<String>.hasNavigationArrived(
        committedDocuments: 3, initialCommittedDocuments: 2,
        sameDocumentNavigations: 0, initialSameDocumentNavigations: 0,
        currentItemMoved: true, isLoading: true,
        hasQueuedSteps: false, hasFailure: false
      )
    )
    #expect(
      PageSwipeChain<String>.hasNavigationArrived(
        committedDocuments: 2, initialCommittedDocuments: 2,
        sameDocumentNavigations: 1, initialSameDocumentNavigations: 0,
        currentItemMoved: false, isLoading: true,
        hasQueuedSteps: false, hasFailure: false
      )
    )
    #expect(
      !PageSwipeChain<String>.hasNavigationArrived(
        committedDocuments: 3, initialCommittedDocuments: 2,
        sameDocumentNavigations: 0, initialSameDocumentNavigations: 0,
        currentItemMoved: true, isLoading: false,
        hasQueuedSteps: true, hasFailure: false
      )
    )
    #expect(
      PageSwipeChain<String>.hasNavigationArrived(
        committedDocuments: 2, initialCommittedDocuments: 2,
        sameDocumentNavigations: 0, initialSameDocumentNavigations: 0,
        currentItemMoved: false, isLoading: false,
        hasQueuedSteps: false, hasFailure: true
      )
    )
  }

  @Test func unrestoredEmptyHistoryFallsBackWhenIdleAndBlocksWhileSettling() {
    var chain = PageSwipeChain<String>()
    #expect(
      chain.availability(
        for: .back, items: [], currentIndex: -1,
        fallbackCanGoBack: true, fallbackCanGoForward: false,
        closesPastBack: false, reopensPastForward: false,
        committedDocuments: 0, sameDocumentNavigations: 0
      ) == .directionalHistory
    )
    chain.settling = .init(direction: .back, isPastHistory: false)
    #expect(
      chain.availability(
        for: .back, items: [], currentIndex: -1,
        fallbackCanGoBack: true, fallbackCanGoForward: false,
        closesPastBack: true, reopensPastForward: false,
        committedDocuments: 0, sameDocumentNavigations: 0
      ) == .blocked
    )
  }

  @Test func commitAndSettleVelocityScaleByRemainingDistanceAndCap() {
    #expect(PageSwipeChain<String>.shouldCommit(translation: 90, velocity: 0, direction: .back, ended: true, commitDistance: 80, flickDistance: 24))
    #expect(!PageSwipeChain<String>.shouldCommit(translation: 90, velocity: -60, direction: .back, ended: true, commitDistance: 80, flickDistance: 24))
    #expect(PageSwipeChain<String>.shouldCommit(translation: 30, velocity: 700, direction: .back, ended: true, commitDistance: 80, flickDistance: 24))
    #expect(!PageSwipeChain<String>.shouldCommit(translation: 90, velocity: 700, direction: .back, ended: false, commitDistance: 80, flickDistance: 24))
    #expect(PageSwipeChain<String>.shouldCommit(translation: -90, velocity: 0, direction: .forward, ended: true, commitDistance: 80, flickDistance: 24))

    let nearFinish = PageSwipeChain<String>.settleInitialVelocity(velocity: 400, progress: 0.75, width: 400, commit: true, maxVelocity: 6)
    #expect(nearFinish == 4)
    let capped = PageSwipeChain<String>.settleInitialVelocity(velocity: 2000, progress: 0.9, width: 400, commit: true, maxVelocity: 6)
    #expect(capped == 6)
    let snapBack = PageSwipeChain<String>.settleInitialVelocity(velocity: 200, progress: 0.25, width: 400, commit: false, maxVelocity: 6)
    #expect(snapBack == 2)
  }

  @Test func paintGraceStaysWithinHoldDeadline() {
    #expect(PageSwipeChain<String>.paintGrace(remaining: .milliseconds(400), firstPaintGrace: .milliseconds(50)) == .milliseconds(50))
    #expect(PageSwipeChain<String>.paintGrace(remaining: .milliseconds(20), firstPaintGrace: .milliseconds(50)) == .milliseconds(20))
    #expect(PageSwipeChain<String>.paintGrace(remaining: .zero, firstPaintGrace: .milliseconds(50)) == .zero)
    #expect(PageSwipeChain<String>.paintGrace(remaining: .milliseconds(-10), firstPaintGrace: .milliseconds(50)) == .zero)
  }

  @Test func stoppingOrCancellingBeforeCurrentItemAdvancesClearsQueuedSteps() {
    var chain = PageSwipeChain<String>()
    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0, endedLoads: 2)
    #expect(
      chain.resolveCommit(
        direction: .back,
        currentItem: "D",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .queued
    )
    #expect(chain.queuedSteps == -1)

    let shouldDrainAfterFinishWithoutAdvance = chain.reconcileLoad(
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: false,
      finishedLoad: true,
      endedLoads: 3,
      hasFailure: false
    )
    #expect(!shouldDrainAfterFinishWithoutAdvance)
    #expect(chain.pending == nil)
    #expect(chain.queuedSteps == 0)
    #expect(chain.takeNextQueuedStep(currentItem: "E", committedDocuments: 2, sameDocumentNavigations: 0) == nil)

    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0, endedLoads: 3)
    #expect(
      chain.resolveCommit(
        direction: .back,
        currentItem: "D",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .queued
    )
    #expect(chain.queuedSteps == -1)

    let shouldDrainAfterStopWithoutFinishedTransition = chain.reconcileLoad(
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: false,
      finishedLoad: false,
      endedLoads: 4,
      hasFailure: false
    )
    #expect(!shouldDrainAfterStopWithoutFinishedTransition)
    #expect(chain.pending == nil)
    #expect(chain.queuedSteps == 0)
    #expect(chain.takeNextQueuedStep(currentItem: "E", committedDocuments: 2, sameDocumentNavigations: 0) == nil)
  }

  @Test func finishingLoadAfterCurrentItemAdvancesPreservesQueuedStepsForDrain() {
    var chain = PageSwipeChain<String>()
    chain.recordNavigation(direction: .back, from: "D", committedDocuments: 1, sameDocumentNavigations: 0, endedLoads: 0)
    #expect(
      chain.resolveCommit(
        direction: .back,
        currentItem: "D",
        committedDocuments: 1,
        sameDocumentNavigations: 0,
        isLoading: true
      ) == .queued
    )
    #expect(chain.queuedSteps == -1)

    let shouldDrainWhileStillLoading = chain.reconcileLoad(
      currentItem: "D",
      committedDocuments: 1,
      sameDocumentNavigations: 0,
      isLoading: true,
      finishedLoad: false,
      endedLoads: 0,
      hasFailure: false
    )
    #expect(shouldDrainWhileStillLoading)
    #expect(chain.queuedSteps == -1)
    #expect(chain.takeNextQueuedStep(currentItem: "D", committedDocuments: 1, sameDocumentNavigations: 0) == nil)

    let shouldDrainAfterAdvance = chain.reconcileLoad(
      currentItem: "C",
      committedDocuments: 2,
      sameDocumentNavigations: 0,
      isLoading: false,
      finishedLoad: true,
      endedLoads: 1,
      hasFailure: false
    )
    #expect(shouldDrainAfterAdvance)
    #expect(chain.pending == nil)
    #expect(chain.queuedSteps == -1)
    #expect(chain.takeNextQueuedStep(currentItem: "C", committedDocuments: 2, sameDocumentNavigations: 0) == .back)
    #expect(chain.queuedSteps == 0)
  }
}
