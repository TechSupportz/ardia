import ArdiaBrowser
import ArdiaDesign
import SwiftUI
import UIKit
import WebKit

@MainActor
final class PageGestures: NSObject, UIGestureRecognizerDelegate {
  enum Swipe: String { case anywhere, edges, off }

  private struct SwipeState {
    var direction: SwipeNavigationDirection
    var isPastHistory: Bool
    var previewItem: WKBackForwardListItem?
    var target: UIView
    var shade: UIView
    var isPastCommit = false
  }

  private struct SettlingSwipe {
    let token: Int
    let state: SwipeState
    let commit: Bool
    let origin: WebTab?
  }

  private struct ArrivalBaseline {
    let committedDocuments: Int
    let sameDocumentNavigations: Int
    weak var priorItem: WKBackForwardListItem?
  }

  static let commitDistance = Layout.swipeCommit
  static let flickDistance = Layout.swipeFlickCommit
  static let commitHysteresis: CGFloat = 12
  static let parallax = -Layout.swipeParallax
  static let edgeWidth: CGFloat = 24
  static let decideDistance: CGFloat = 10
  static let maxSettleVelocity: CGFloat = 6
  static let snapshotFade = 0.2
  static let snapshotHoldLimit: Duration = .milliseconds(600)
  static let firstPaintGrace: Duration = .milliseconds(50)
  static let queuedStepDeadline: Duration = .seconds(2)

  var swipe: Swipe = .edges { didSet { if swipe != oldValue { apply() } } }
  var pulls = true { didSet { if pulls != oldValue { apply() } } }
  var closesPastBack = false { didSet { if closesPastBack != oldValue { apply() } } }
  var reopensPastForward = false { didSet { if reopensPastForward != oldValue { apply() } } }
  var onSwipedPastHistory: ((SwipeNavigationDirection) -> Void)?
  var ignoresTouch: ((UITouch) -> Bool)?
  var isSwiping: Bool { state != nil }

  private weak var container: UIView?
  private weak var webView: WKWebView?
  private weak var page: WebTab?
  private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
  private let refreshControl = UIRefreshControl()
  private var state: SwipeState?
  private var settling: SettlingSwipe?
  private var settlingToken = 0
  private var animator: UIViewPropertyAnimator?
  private var fadingTarget: UIView?
  private var awaitingDestinationCommit = false
  private var arrivalBaseline: ArrivalBaseline?
  private var commitWatch: Task<Void, Never>? { didSet { oldValue?.cancel() } }
  private var pendingDrainToken = 0
  private var pendingDrainTask: Task<Void, Never>? { didSet { oldValue?.cancel() } }
  private var chain = PageSwipeChain<ObjectIdentifier>()
  private var plannedDirection: SwipeNavigationDirection?
  private var refreshHold = PullRefreshHold()
  private var refreshStartWatch: Task<Void, Never>?
  private lazy var refreshFeedback = UIImpactFeedbackGenerator(style: .light, view: container ?? UIView())

  init(container: UIView) {
    self.container = container
    super.init()
    pan.delegate = self
    pan.maximumNumberOfTouches = 1
    container.addGestureRecognizer(pan)
    refreshControl.addTarget(self, action: #selector(refreshPulled), for: .valueChanged)
  }

  func attach(_ webView: WKWebView?, page: WebTab?) {
    if webView !== self.webView || page !== self.page {
      cancel()
      endRefreshing()
      if let old = self.webView, old.scrollView.refreshControl === refreshControl { old.scrollView.refreshControl = nil }
    }
    self.webView = webView
    self.page = page
    apply()
  }

  func detach() {
    cancel()
    endRefreshing()
    if let webView, webView.scrollView.refreshControl === refreshControl { webView.scrollView.refreshControl = nil }
    webView = nil
    page = nil
  }

  @discardableResult
  private func reconcilePendingLoad(for page: WebTab, finishedLoad: Bool = false) -> Bool {
    let shouldDrain = chain.reconcileLoad(
      currentItem: page.webView?.backForwardList.currentItem.map(ObjectIdentifier.init),
      committedDocuments: page.committedDocuments,
      sameDocumentNavigations: page.sameDocumentNavigations,
      isLoading: page.webView?.isLoading == true,
      finishedLoad: finishedLoad,
      endedLoads: page.endedLoads,
      hasFailure: page.failure != nil
    )
    if !chain.hasQueuedSteps { pendingDrainTask = nil }
    return shouldDrain
  }

  func pageLoadChanged(_ page: WebTab, finishedLoad: Bool = false) {
    guard page === self.page else { return }
    if refreshHold.isHolding, refreshHold.ends(loading: page.isLoading, started: page.startedNavigations, committed: page.committedDocuments) { endRefreshing() }
    if reconcilePendingLoad(for: page, finishedLoad: finishedLoad) { drainQueuedStepsIfReady() }
  }

  private func apply() {
    guard let webView else { return }
    webView.allowsBackForwardNavigationGestures = swipe == .edges
    pan.isEnabled = swipe == .anywhere || swipe == .edges && (closesPastBack || reopensPastForward)
    if pulls {
      if webView.scrollView.refreshControl !== refreshControl { webView.scrollView.refreshControl = refreshControl }
    } else if webView.scrollView.refreshControl === refreshControl {
      endRefreshing()
      webView.scrollView.refreshControl = nil
    }
  }

  private func endRefreshing() {
    refreshHold.release()
    refreshStartWatch?.cancel()
    refreshStartWatch = nil
    if refreshControl.isRefreshing { refreshControl.endRefreshing() }
  }

  @objc private func refreshPulled() {
    guard let page else { return endRefreshing() }
    refreshFeedback.impactOccurred()
    refreshStartWatch?.cancel()
    refreshStartWatch = nil
    let token = refreshHold.pulled(started: page.startedNavigations, committed: page.committedDocuments, loading: page.isLoading)
    let consent = UsageConsent.state()
    let sampledWindow = PullRefreshHold.consentWindow(isPrivate: page.isPrivate, sharing: consent.sharing, generation: consent.generation)
    page.reload()
    pageLoadChanged(page)
    guard refreshHold.isHolding else { return }
    refreshStartWatch = Task { @MainActor [weak self] in
      try? await Task.sleep(for: PullRefreshHold.startGrace)
      guard !Task.isCancelled, let self else { return }
      if self.refreshHold.endsUnstarted(token: token) {
        if let sampledWindow { PendingCounts.add(PendingCounts.pullRefreshStartTimeouts, sampledWindow: sampledWindow) }
        self.endRefreshing()
      }
    }
  }

  func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    ignoresTouch?(touch) != true
  }

  func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
    guard recognizer === pan, let page, let accepted = acceptedSwipe(on: page) else { return false }
    plannedDirection = accepted.direction
    if isSettling {
      if swipe == .anywhere, !accepted.isPastHistory, !page.isPrivate { PendingCounts.add(PendingCounts.pageSwipesChained) }
      settleNow()
    }
    return true
  }

  private func settleNow() {
    if let animator {
      animator.stopAnimation(true)
      self.animator = nil
    }
    if let settling {
      completeSettle(token: settling.token, keepSnapshot: false)
    } else if let state {
      clearSwipeViews(state)
      self.state = nil
      chain.settling = nil
    }
    clearFadingTarget()
  }

  private var isSettling: Bool { animator != nil || settling != nil || state != nil || fadingTarget != nil }

  private func acceptedSwipe(on page: WebTab) -> (direction: SwipeNavigationDirection, isPastHistory: Bool)? {
    guard swipe != .off, let container, let webView, webView.superview === container else { return nil }
    guard let direction = PageSwipeChain<ObjectIdentifier>.direction(
      translation: pan.translation(in: container),
      velocity: pan.velocity(in: container),
      decideDistance: Self.decideDistance
    ) else { return nil }
    let back = direction == .back
    let resolved = evaluateHistory(for: direction, on: page, in: webView)
    if swipe == .edges {
      guard case .pastHistory = resolved.availability else { return nil }
      let startX = pan.location(in: container).x - pan.translation(in: container).x
      return (back ? startX <= Self.edgeWidth : startX >= container.bounds.width - Self.edgeWidth) ? (direction, true) : nil
    }
    if case .blocked = resolved.availability { return nil }
    if settling?.commit != true && !awaitingDestinationCommit && !chain.hasQueuedSteps,
       Self.scrollerUnder(untransformedLocation(in: webView, container: container), in: webView, canScrollBack: back) { return nil }
    return (direction, resolved.availability == .pastHistory)
  }

  private func untransformedLocation(in webView: WKWebView, container: UIView) -> CGPoint {
    if webView.transform.isIdentity { return pan.location(in: webView) }
    let location = pan.location(in: container)
    let originX = webView.center.x - webView.bounds.width * webView.layer.anchorPoint.x
    let originY = webView.center.y - webView.bounds.height * webView.layer.anchorPoint.y
    return CGPoint(x: location.x - originX, y: location.y - originY)
  }

  private func historyItems(in webView: WKWebView) -> (items: [WKBackForwardListItem], ids: [ObjectIdentifier], currentIndex: Int) {
    let list = webView.backForwardList
    guard let current = list.currentItem else { return ([], [], -1) }
    let items = list.backList + [current] + list.forwardList
    return (items, items.map(ObjectIdentifier.init), list.backList.count)
  }

  private func evaluateHistory(for direction: SwipeNavigationDirection, on page: WebTab, in webView: WKWebView) -> (availability: PageSwipeChain<ObjectIdentifier>.Availability, previewItem: WKBackForwardListItem?) {
    reconcilePendingLoad(for: page)
    let snapshot = historyItems(in: webView)
    let availability = chain.availability(
      for: direction, items: snapshot.ids, currentIndex: snapshot.currentIndex,
      fallbackCanGoBack: page.canGoBack, fallbackCanGoForward: page.canGoForward,
      closesPastBack: closesPastBack, reopensPastForward: reopensPastForward,
      committedDocuments: page.committedDocuments, sameDocumentNavigations: page.sameDocumentNavigations
    )
    if case .history(let index, _) = availability, snapshot.items.indices.contains(index) { return (availability, snapshot.items[index]) }
    return (availability, nil)
  }

  static func scrollerUnder(_ point: CGPoint, in webView: WKWebView, canScrollBack back: Bool) -> Bool {
    var view = webView.hitTest(point, with: nil)
    while let current = view, current !== webView {
      if let scroller = current as? UIScrollView, scroller.isScrollEnabled, canScroll(scroller, back: back) { return true }
      view = current.superview
    }
    return canScroll(webView.scrollView, back: back)
  }

  static func canScroll(_ scroller: UIScrollView, back: Bool) -> Bool {
    let inset = scroller.adjustedContentInset
    guard scroller.contentSize.width > scroller.bounds.width - inset.left - inset.right + 1 else { return false }
    if back { return scroller.contentOffset.x > -inset.left + 1 }
    return scroller.contentOffset.x + scroller.bounds.width < scroller.contentSize.width + inset.right - 1
  }

  @objc private func handleSwipe(_ recognizer: UIPanGestureRecognizer) {
    guard let container, let webView, let page else { return }
    let width = container.bounds.width
    switch recognizer.state {
    case .began:
      let direction = plannedDirection ?? PageSwipeChain<ObjectIdentifier>.direction(
        translation: recognizer.translation(in: container),
        velocity: recognizer.velocity(in: container),
        decideDistance: Self.decideDistance
      ) ?? (recognizer.velocity(in: container).x > 0 ? .back : .forward)
      plannedDirection = nil
      let resolved = evaluateHistory(for: direction, on: page, in: webView)
      if case .blocked = resolved.availability { return }
      let isPastHistory = resolved.availability == .pastHistory
      let previewItem = resolved.previewItem
      let scrollPan = webView.scrollView.panGestureRecognizer
      scrollPan.isEnabled = false
      scrollPan.isEnabled = true
      let snapshotImage: UIImage? = if isPastHistory { nil }
        else if let previewItem { page.snapshotForSwipe(to: previewItem) }
        else { page.snapshotForSwipe(direction) }
      let target: UIView
      if let image = snapshotImage {
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        target = imageView
      } else {
        target = UIView()
      }
      let pageFrame = CGRect(x: webView.center.x - webView.bounds.width * webView.layer.anchorPoint.x, y: webView.center.y - webView.bounds.height * webView.layer.anchorPoint.y, width: webView.bounds.width, height: webView.bounds.height)
      target.backgroundColor = webView.underPageBackgroundColor ?? .systemBackground
      target.frame = pageFrame
      target.isUserInteractionEnabled = false
      let shade = UIView(frame: pageFrame)
      shade.backgroundColor = UIColor.black.withAlphaComponent(0.12)
      shade.isUserInteractionEnabled = false
      if direction == .back {
        container.insertSubview(target, belowSubview: webView)
        container.insertSubview(shade, aboveSubview: target)
        target.transform = CGAffineTransform(translationX: -width * Self.parallax, y: 0)
      } else {
        container.insertSubview(target, aboveSubview: webView)
        target.transform = CGAffineTransform(translationX: width, y: 0)
        target.layer.shadowColor = UIColor.black.cgColor
        target.layer.shadowOpacity = 0.18
        target.layer.shadowRadius = 12
        target.layer.shadowPath = UIBezierPath(rect: target.bounds).cgPath
        container.insertSubview(shade, belowSubview: target)
      }
      webView.layer.shadowColor = UIColor.black.cgColor
      webView.layer.shadowOpacity = direction == .back ? 0.18 : 0
      webView.layer.shadowRadius = 12
      webView.layer.shadowPath = UIBezierPath(rect: webView.bounds).cgPath
      state = SwipeState(direction: direction, isPastHistory: isPastHistory, previewItem: previewItem, target: target, shade: shade)
    case .changed:
      guard var state else { return }
      let raw = recognizer.translation(in: container).x
      layout(state, progress: progress(raw, state.direction))
      let signed = state.direction == .back ? raw : -raw
      let isPastCommit = state.isPastCommit ? signed > Self.commitDistance - Self.commitHysteresis : signed > Self.commitDistance
      if isPastCommit != state.isPastCommit {
        state.isPastCommit = isPastCommit
        self.state = state
      }
    case .ended, .cancelled, .failed:
      plannedDirection = nil
      guard let state else { return }
      let raw = recognizer.translation(in: container).x
      let velocity = recognizer.velocity(in: container).x
      let commits = PageSwipeChain<ObjectIdentifier>.shouldCommit(
        translation: raw, velocity: velocity, direction: state.direction,
        ended: recognizer.state == .ended, commitDistance: Self.commitDistance, flickDistance: Self.flickDistance
      )
      finish(state, commit: commits, velocity: abs(velocity), progress: progress(raw, state.direction))
    default:
      break
    }
  }

  private func progress(_ translation: CGFloat, _ direction: SwipeNavigationDirection) -> CGFloat {
    let signed = direction == .back ? translation : -translation
    return min(max(signed / max(container?.bounds.width ?? 1, 1), 0), 1)
  }

  private func layout(_ state: SwipeState, progress: CGFloat) {
    guard let webView, let width = container?.bounds.width else { return }
    switch state.direction {
    case .back:
      webView.transform = CGAffineTransform(translationX: width * progress, y: 0)
      state.target.transform = CGAffineTransform(translationX: -width * Self.parallax * (1 - progress), y: 0)
      state.shade.alpha = 1 - progress
    case .forward:
      state.target.transform = CGAffineTransform(translationX: width * (1 - progress), y: 0)
      webView.transform = CGAffineTransform(translationX: -width * Self.parallax * progress, y: 0)
      state.shade.alpha = progress
    }
  }

  private func finish(_ state: SwipeState, commit: Bool, velocity: CGFloat, progress: CGFloat) {
    let initial = PageSwipeChain<ObjectIdentifier>.settleInitialVelocity(
      velocity: velocity, progress: progress, width: container?.bounds.width ?? 1,
      commit: commit, maxVelocity: Self.maxSettleVelocity
    )
    let animator = UIViewPropertyAnimator(duration: 0.22, timingParameters: UISpringTimingParameters(dampingRatio: 1, initialVelocity: CGVector(dx: initial, dy: 0)))
    animator.addAnimations { [self] in layout(state, progress: commit ? 1 : 0) }
    settlingToken += 1
    let token = settlingToken
    settling = SettlingSwipe(token: token, state: state, commit: commit, origin: page)
    chain.settling = commit ? .init(direction: state.direction, isPastHistory: state.isPastHistory) : nil
    animator.addCompletion { [weak self] _ in self?.completeSettle(token: token, keepSnapshot: true) }
    self.animator = animator
    animator.startAnimation()
  }

  private func completeSettle(token: Int, keepSnapshot: Bool) {
    guard let settling, settling.token == token else { return }
    self.settling = nil
    chain.settling = nil
    animator = nil
    let swipeState = settling.state
    if state?.target === swipeState.target { state = nil }
    clearWebViewTransformAndShadow()
    swipeState.shade.removeFromSuperview()
    guard settling.commit, let page = settling.origin, page === self.page, let container else {
      swipeState.target.removeFromSuperview()
      if !awaitingDestinationCommit, !chain.hasQueuedSteps, self.page?.webView?.isLoading != true { chain.pending = nil }
      return
    }
    let committed = page.committedDocuments
    let sameDoc = page.sameDocumentNavigations
    if keepSnapshot {
      container.bringSubviewToFront(swipeState.target)
      swipeState.target.transform = .identity
      clearShadow(on: swipeState.target)
      fadingTarget = swipeState.target
    } else {
      swipeState.target.removeFromSuperview()
    }
    let waitsForLoad = performCommittedNavigation(for: swipeState, on: page, committed: committed, sameDoc: sameDoc)
    if keepSnapshot { fadeWhenDrawn(swipeState.target, page: page, waitsForLoad: waitsForLoad) }
  }

  private func isStillPastHistory(for direction: SwipeNavigationDirection, on page: WebTab) -> Bool {
    if let webView = page.webView { return evaluateHistory(for: direction, on: page, in: webView).availability == .pastHistory }
    let canStep = direction == .back ? page.canGoBack : page.canGoForward
    return !canStep && (direction == .back ? closesPastBack : reopensPastForward)
  }

  private func ensureArrivalBaseline(committed: Int, sameDoc: Int, currentItem: WKBackForwardListItem?) {
    if arrivalBaseline != nil { return }
    arrivalBaseline = ArrivalBaseline(
      committedDocuments: chain.pending?.committedDocuments ?? committed,
      sameDocumentNavigations: chain.pending?.sameDocumentNavigations ?? sameDoc,
      priorItem: currentItem
    )
  }

  private func performCommittedNavigation(for swipeState: SwipeState, on page: WebTab, committed: Int, sameDoc: Int) -> Bool {
    if swipeState.isPastHistory {
      if isStillPastHistory(for: swipeState.direction, on: page) {
        chain.reset()
        pendingDrainTask = nil
        arrivalBaseline = nil
        onSwipedPastHistory?(swipeState.direction)
        return false
      }
      let canStep = swipeState.direction == .back ? page.canGoBack : page.canGoForward
      guard canStep || chain.pending != nil || chain.hasQueuedSteps else { return false }
    }
    let currentItem = page.webView?.backForwardList.currentItem
    let action = chain.resolveCommit(
      direction: swipeState.direction, currentItem: currentItem.map(ObjectIdentifier.init),
      committedDocuments: committed, sameDocumentNavigations: sameDoc, isLoading: page.webView?.isLoading == true
    )
    switch action {
    case .cancelInFlight:
      pendingDrainTask = nil
      arrivalBaseline = nil
      page.stopLoading()
      return false
    case .cancelledQueuedStep:
      if !chain.hasQueuedSteps { pendingDrainTask = nil }
      let stillWaiting = chain.hasQueuedSteps || chain.pending != nil
      if stillWaiting {
        ensureArrivalBaseline(committed: committed, sameDoc: sameDoc, currentItem: currentItem)
        if chain.hasQueuedSteps { ensurePendingDrain() }
      } else {
        arrivalBaseline = nil
      }
      return stillWaiting
    case .queued:
      ensureArrivalBaseline(committed: committed, sameDoc: sameDoc, currentItem: currentItem)
      ensurePendingDrain()
      return chain.hasQueuedSteps || arrivalBaseline != nil
    case .navigate(let direction):
      return executeDirectionalNavigation(direction, on: page, committed: committed, sameDoc: sameDoc)
    }
  }

  private func executeDirectionalNavigation(_ direction: SwipeNavigationDirection, on page: WebTab, committed: Int, sameDoc: Int) -> Bool {
    let canStep = direction == .back ? page.canGoBack : page.canGoForward
    guard canStep else {
      chain.clearPending()
      pendingDrainTask = nil
      arrivalBaseline = nil
      return false
    }
    let priorCurrent = page.webView?.backForwardList.currentItem
    arrivalBaseline = ArrivalBaseline(committedDocuments: committed, sameDocumentNavigations: sameDoc, priorItem: priorCurrent)
    let navigated = direction == .back ? page.goBack() : page.goForward()
    if navigated, let priorCurrent, page.webView?.backForwardList.currentItem === priorCurrent {
      chain.recordNavigation(direction: direction, from: ObjectIdentifier(priorCurrent), committedDocuments: committed, sameDocumentNavigations: sameDoc, endedLoads: page.endedLoads)
    } else {
      chain.pending = nil
    }
    if !navigated { arrivalBaseline = nil }
    return navigated
  }

  private func drainQueuedStepsIfReady() {
    guard let page, chain.hasQueuedSteps, reconcilePendingLoad(for: page) else { return }
    while chain.hasQueuedSteps {
      let currentItem = page.webView?.backForwardList.currentItem
      guard let direction = chain.takeNextQueuedStep(currentItem: currentItem.map(ObjectIdentifier.init), committedDocuments: page.committedDocuments, sameDocumentNavigations: page.sameDocumentNavigations) else { break }
      if !executeDirectionalNavigation(direction, on: page, committed: page.committedDocuments, sameDoc: page.sameDocumentNavigations) { break }
    }
  }

  private func ensurePendingDrain() {
    drainQueuedStepsIfReady()
    guard chain.hasQueuedSteps, pendingDrainTask == nil else { return }
    pendingDrainToken += 1
    let token = pendingDrainToken
    pendingDrainTask = Task { @MainActor [weak self] in
      let deadline = ContinuousClock.now + Self.queuedStepDeadline
      while ContinuousClock.now < deadline, !Task.isCancelled, let self, self.chain.hasQueuedSteps {
        self.drainQueuedStepsIfReady()
        guard self.chain.hasQueuedSteps else { break }
        try? await Task.sleep(for: .milliseconds(16))
      }
      guard !Task.isCancelled, let self, self.pendingDrainToken == token else { return }
      if self.chain.hasQueuedSteps { self.chain.clearPending() }
      self.pendingDrainTask = nil
    }
  }

  private func fadeWhenDrawn(_ target: UIView, page: WebTab, waitsForLoad: Bool) {
    let fade = { [weak self, weak target, weak page] in
      guard let self, let target, self.fadingTarget === target else { return }
      self.commitWatch = nil
      self.awaitingDestinationCommit = false
      UIView.animate(withDuration: Self.snapshotFade, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
        target.alpha = 0
      } completion: { [weak self] _ in
        target.removeFromSuperview()
        guard let self, self.fadingTarget === target else { return }
        self.fadingTarget = nil
        if !self.chain.hasQueuedSteps, page?.webView?.isLoading != true { self.chain.pending = nil }
      }
    }
    guard waitsForLoad else {
      awaitingDestinationCommit = false
      fade()
      return
    }
    awaitingDestinationCommit = true
    commitWatch = Task { @MainActor [weak self, weak page] in
      let deadline = ContinuousClock.now + Self.snapshotHoldLimit
      while ContinuousClock.now < deadline, !Task.isCancelled, let self, let page {
        if self.chain.hasQueuedSteps { self.drainQueuedStepsIfReady() }
        guard let webView = page.webView else { break }
        let baseline = self.arrivalBaseline
        let currentItem = webView.backForwardList.currentItem
        let currentItemMoved = baseline?.priorItem != nil && currentItem != nil && currentItem !== baseline?.priorItem
        if PageSwipeChain<ObjectIdentifier>.hasNavigationArrived(
          committedDocuments: page.committedDocuments, initialCommittedDocuments: baseline?.committedDocuments ?? page.committedDocuments,
          sameDocumentNavigations: page.sameDocumentNavigations, initialSameDocumentNavigations: baseline?.sameDocumentNavigations ?? page.sameDocumentNavigations,
          currentItemMoved: currentItemMoved, isLoading: webView.isLoading,
          hasQueuedSteps: self.chain.hasQueuedSteps, hasFailure: page.failure != nil
        ) { break }
        try? await Task.sleep(for: .milliseconds(16))
      }
      guard !Task.isCancelled else { return }
      self?.awaitingDestinationCommit = false
      if self?.chain.hasQueuedSteps == false, page?.webView?.isLoading != true { self?.chain.pending = nil }
      let grace = PageSwipeChain<ObjectIdentifier>.paintGrace(remaining: ContinuousClock.now.duration(to: deadline), firstPaintGrace: Self.firstPaintGrace)
      if grace > .zero {
        try? await Task.sleep(for: grace)
        guard !Task.isCancelled else { return }
      }
      fade()
    }
  }

  private func clearShadow(on view: UIView) {
    view.layer.shadowOpacity = 0
    view.layer.shadowRadius = 0
    view.layer.shadowPath = nil
    view.layer.shadowColor = nil
  }

  private func clearWebViewTransformAndShadow() {
    guard let webView else { return }
    webView.transform = .identity
    clearShadow(on: webView)
  }

  private func clearSwipeViews(_ state: SwipeState) {
    state.target.removeFromSuperview()
    state.shade.removeFromSuperview()
    clearWebViewTransformAndShadow()
  }

  private func clearFadingTarget() {
    let hadCover = fadingTarget != nil
    commitWatch = nil
    awaitingDestinationCommit = false
    fadingTarget?.layer.removeAllAnimations()
    fadingTarget?.removeFromSuperview()
    fadingTarget = nil
    if hadCover, !chain.hasQueuedSteps, page?.webView?.isLoading != true { chain.pending = nil }
  }

  func cancel() {
    animator?.stopAnimation(true)
    animator = nil
    settling = nil
    plannedDirection = nil
    arrivalBaseline = nil
    pendingDrainTask = nil
    chain.reset()
    clearFadingTarget()
    guard let state else { return }
    clearSwipeViews(state)
    self.state = nil
  }
}
