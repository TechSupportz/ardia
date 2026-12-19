import ArdiaDesign
import ExpoModulesCore
import GameController
import QuartzCore
import SwiftUI
import UIKit

final class SearchStageView: ExpoView {
  enum Exit: String {
    case morph
    case depart
    case drop
  }

  let onLift = EventDispatcher()
  let onReveal = EventDispatcher()
  let onSettled = EventDispatcher()
  let onLanding = EventDispatcher()

  var shownProp = false
  private var appliedShown = false
  var anchorNativeId: String?
  var faceNativeId: String?
  var focusNativeId: String?
  var revealNativeId: String?
  var rowsRevealNativeId: String?
  var focusPending = false
  var contentIsLate = false
  private(set) var isStarted = false
  var contentGaveUp = false
  private var pendingAnchor: StageAnchor?
  private var resumedShape: StageMorph.Start?
  private var startWaiters: [() -> Void] = []
  var fieldCenter = BrowseLayout.stageFieldCenter(fieldHeight: BrowseLayout.searchFieldHeight)
  var commandTop: CGFloat?
  var landsDirectly = false
  var docked = false
  var backdropNativeId: String?
  var panelFaceNativeId: String?
  let backdrop = StageBackdrop()
  var travelling = false
  var travelStartup = StageTravelStartup()
  var travelReveal = StageTravelReveal()
  weak var watchedField: CompletingFieldView?
  var ledEarly = false
  var earlyLeadTimeout: Task<Void, Never>?
  var landingWatch: Task<Void, Never>?
  var travelFallback: Task<Void, Never>?
  var travelGeneration: UInt64 = 0
  var hiddenAnchor: (view: UIView, alpha: CGFloat)?
  var look = StageMorphLook()
  var corners = StageCorners()
  var cardPlace = StageCardPlace()

  let keyboardSentinel = UIView()
  let keyboardProbe = UIView()
  var keyboardGlue: CADisplayLink?
  private var keyboard: StageKeyboardTracker?
  private var keyboardHeight: CGFloat = 0
  private(set) var reduceMotion = UIAccessibility.isReduceMotionEnabled

  private(set) var isShown = false
  var isClosing = false
  private var isDeparting = false
  var hasLanded = false
  private var isHoldingLift = false
  private var heldLift: CGFloat?
  private var dragOffset: CGFloat = 0
  var releaseVelocity: CGFloat = 0
  var revealsContents = true
  var hasRevealed = false
  private var reportedLift: (lift: CGFloat, up: Bool, predicted: Bool)?
  var face: StageFace?
  var emergence: StageEmergence?
  var morph: StageMorph?
  var fadingMorph: StageMorph?
  var pendingFlight: CGFloat?
  var pendingFallback: Task<Void, Never>?
  private var landingTask: Task<Void, Never>?
  private var releaseTask: Task<Void, Never>?
  var settleTask: Task<Void, Never>?
  var arrivalTask: Task<Void, Never>?
  var settledReported = false
  var revealDeadline: Task<Void, Never>?
  var revealHold: Task<Void, Never>?
  var revealLink: CADisplayLink?
  private var rise: UIViewPropertyAnimator?
  private var anticipatedLift: CGFloat?
  var closingPath = "none"
  private var anticipationTask: Task<Void, Never>?
  private static var keyboardMemory: StageKeyboardMemory?

  private static let keyboardThreshold: CGFloat = 120
  static let keyboardGrace: Duration = .milliseconds(50)
  static let keyboardAnticipation: Duration = .milliseconds(600)
  static let landingLead: TimeInterval = 0.05
  static let contentDeadline: Duration = .milliseconds(250)
  static let contentCap: Duration = .milliseconds(750)
  static let settlePoll: Duration = .milliseconds(16)
  static let settleDeadline: Duration = .milliseconds(1500)
  static let stillReleaseSpeed: CGFloat = 1
  private static let commandBarTuckedScale: CGFloat = 0.96
  private static let panelTuckedScale: CGFloat = 0.94
  private static let panelTuckedDrop: CGFloat = 36

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    backgroundColor = .clear
    keyboardSentinel.isHidden = true
    keyboardSentinel.isUserInteractionEnabled = false
    addSubview(keyboardSentinel)
    probeKeyboard()
    NotificationCenter.default.addObserver(self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard window != nil else {
      keyboard?.stop()
      keyboard = nil
      tearDown()
      return
    }
    guard keyboard == nil else { return }
    let tracker = StageKeyboardTracker(minimumHeight: Self.keyboardThreshold, onMove: { [weak self] move in self?.keyboardWillMove(move) }, onUnchanged: { [weak self] height in self?.keyboardStayed(at: height) })
    tracker.start()
    keyboard = tracker
  }

  private func releaseStartWaiters() {
    let waiters = startWaiters
    startWaiters = []
    waiters.forEach { $0() }
  }

  private func tearDown() {
    resumedShape = nil
    releaseStartWaiters()
    stopAnticipating()
    landingTask?.cancel()
    releaseTask?.cancel()
    settleTask?.cancel()
    arrivalTask?.cancel()
    revealHold?.cancel()
    stopWaitingForContent()
    cancelPendingFlight()
    dropMorph()
    endTravel()
    showAnchor()
    backdrop.clear()
    if let panel { emergence?.end(on: panel) }
    emergence = nil
    pendingAnchor = nil
    keyboardHeight = 0
    isShown = false
    isClosing = false
    isDeparting = false
    hasLanded = false
    heldLift = nil
    dragOffset = 0
  }

  @objc private func reduceMotionChanged() {
    reduceMotion = UIAccessibility.isReduceMotionEnabled
    if reduceMotion { settleForReduceMotion() }
  }

  var panel: SearchStagePanelView? {
    subviews.lazy.compactMap { $0 as? SearchStagePanelView }.first
  }

  override func didAddSubview(_ subview: UIView) {
    super.didAddSubview(subview)
    if let panel = subview as? SearchStagePanelView {
      panel.onResize = { [weak self] in self?.place() }
      place()
    }
    if subview !== keyboardSentinel, keyboardSentinel.superview === self { bringSubviewToFront(keyboardSentinel) }
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard isShown else { return nil }
    if isClosing { return bounds.contains(point) && !anchorTakesTouch(at: point) ? self : nil }
    if !hasRevealed || travelling, anchorTakesTouch(at: point) { return self }
    let hit = super.hitTest(point, with: event)
    return hit === self ? nil : hit
  }

  func propsDidUpdate() {
    let turnedOn = shownProp && !appliedShown
    let turnedOff = !shownProp && appliedShown
    appliedShown = shownProp
    if turnedOn {
      present()
    } else if turnedOff, isShown {
      finish()
    } else {
      switch stageBackdropUpdate(hasBackdropId: backdropNativeId != nil, isShown: isShown, isClosing: isClosing, backdropShown: backdrop.isShown) {
      case .clear: backdrop.clear()
      case .show: showBackdrop(true)
      case .attach: attachBackdrop()
      case .none: break
      }
      place()
    }
  }

  var keyboardUp: Bool { keyboardHeight > 0 }
  var keyboardHeightNow: CGFloat { keyboardHeight }
  private var trayHeight: CGFloat { panel?.bounds.height ?? 0 }
  var isUp: Bool { keyboardUp || (!isClosing && hasLanded) }
  private var offscreenDrop: CGFloat { trayHeight + BrowseLayout.sheetTopRadius }

  private var liftState: StageLiftState {
    StageLiftState(keyboardHeight: keyboardHeight, safeBottom: safeBottom, anticipated: anticipatedLift, hasLanded: hasLanded, isShown: isShown, isClosing: isClosing, reduceMotion: reduceMotion)
  }

  private var liveLift: CGFloat { liftState.lift }

  func stopAnticipating() {
    anticipationTask?.cancel()
    anticipationTask = nil
    anticipatedLift = nil
  }

  var card: CGRect {
    CGRect(x: cardPlace.cardInset, y: 0, width: (panel?.bounds.width ?? 0) - 2 * cardPlace.cardInset, height: max(trayHeight - cardPlace.cardGap, 0))
  }

  var trayOffset: CGFloat {
    let departure = isDeparting ? -BrowseLayout.stageDepartLift : 0
    guard !isCommandBar else { return dragOffset + departure }
    if travelling, !isUp, !isClosing, let lead {
      return lead.anchorMidY - (panelField?.midY ?? lead.anchorMidY) + dragOffset
    }
    if let emergence, !isUp, !isClosing {
      return emergence.restingOffset(trayHeight: trayHeight, stageBottom: bounds.maxY) + dragOffset
    }
    let restingDrop: CGFloat
    if isUp || isDeparting || reduceMotion {
      restingDrop = 0
    } else if isClosing {
      restingDrop = offscreenDrop
    } else {
      restingDrop = Self.panelTuckedDrop
    }
    return -(heldLift ?? liveLift) + dragOffset + restingDrop + departure
  }

  private var trayAlpha: CGFloat {
    stageTrayAlpha(isStarted: isStarted, isDeparting: isDeparting, morphShown: morph?.isShown == true, isUp: isUp, reduceMotion: reduceMotion, isCommandBar: isCommandBar, hasEmergence: emergence != nil, travelling: travelling, isClosing: isClosing)
  }

  var hasSettled: Bool {
    guard !keyboardUp, pendingFlight == nil else { return false }
    guard let morph else { return !isAnimating }
    return !morph.isMoving
  }

  private var isAnimating: Bool {
    [panel?.layer, keyboardSentinel.layer].contains { !(($0?.animationKeys()) ?? []).isEmpty }
  }

  func present(onStarted: (() -> Void)? = nil) {
    appliedShown = true
    guard !isShown || isClosing else {
      if isStarted { onStarted?() } else if let onStarted { startWaiters.append(onStarted) }
      focusField()
      return
    }
    startWaiters.forEach { $0() }
    startWaiters = onStarted.map { [$0] } ?? []
    landingTask?.cancel()
    releaseTask?.cancel()
    settleTask?.cancel()
    arrivalTask?.cancel()
    stopAnticipating()
    let resumed = isClosing ? morph?.shownShape : nil
    let early = ledEarly && !isShown && lead != nil
    earlyLeadTimeout?.cancel()
    ledEarly = false
    if early { dropMorphKeepingLead() } else { dropMorph() }
    endEmergence()
    let anchor = resolveAnchor()
    travelStartup.reset()
    clearFieldEditWatch()
    travelling = early || (travels && (anchor != nil || resumed == nil))
    if !early { travelReveal = StageTravelReveal() }
    resumedShape = travelling ? nil : resumed
    face = anchor.flatMap(renderFace(of:))
    pendingAnchor = anchor
    Self.animatingDuringMount { [self] in
      if travelling, !early {
        if let anchor { beginTravel(from: anchor, resumed: resumed) } else { riseFromBar() }
      } else if travelling, early, !leadRidesKeyboard {
        glueLeadToKeyboard()
      } else if !travelling, resumed == nil, let anchor, !reduceMotion, !keyboardUp, !isCommandBar {
        startLead(from: convert(anchor.frame, from: nil), radius: corners.anchor(height: anchor.frame.height), tint: nil, rest: face?.makeView(), words: nil)
      }
      if anchor != nil || early { hideAnchor() }
      showBackdrop(true)
    }
    if PhoneTestBuild.isOn { NSLog("PAGELAB time stage present %.0f", Date().timeIntervalSince1970 * 1000) }
    move(.immediate) { [self] in
      isShown = true
      isStarted = false
      isClosing = false
      isDeparting = false
      hasLanded = keyboardUp
      dragOffset = 0
      heldLift = nil
      isHoldingLift = false
      hasRevealed = false
      revealsContents = true
    }
    holdReveals()
    contentIsLate = false
    contentGaveUp = false
    focusPending = focusNativeId != nil
    focusField()
    startWaitingForContent()
    startIfLaidOut()
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let resumes = self.resumedShape != nil
      self.startIfLaidOut()
      if self.isShown, !self.isClosing, !resumes, self.face == nil { self.face = self.resolveAnchor().flatMap(self.renderFace(of:)) }
      self.attachBackdrop()
    }
  }

  func startIfLaidOut() {
    guard isShown, !isStarted, !isClosing, contentIsLaidOut || contentGaveUp, let panel else { return }
    isStarted = true
    holdReveals()
    if travelling {
      revealsContents = false
      switch travelStartup.stageStarted(travelling: true, keyboardUp: keyboardUp, now: CACurrentMediaTime(), fallbackDuration: Motion.stageDeepen.settlingDuration, revealShare: Self.travelRevealShare, landsAt: 1, landingGrace: Self.landingGrace) {
      case .arrive(let arrival):
        arriveTravel(arrival)
      case .armFallback:
        armTravelFallback()
      case .none:
        break
      }
    } else if let anchor = pendingAnchor, !keyboardUp, !isCommandBar, !reduceMotion {
      revealsContents = false
      resumedShape = takeLeadShape() ?? resumedShape
      let start = resumedShape ?? StageMorph.Start(frame: convert(anchor.frame, from: nil), radius: corners.anchor(height: anchor.frame.height))
      emergence = StageEmergence(pill: start.frame, pillRadius: start.radius, fieldCenter: fieldCenter, corners: corners, place: cardPlace, face: resumedShape == nil ? face?.makeView() : nil, on: panel)
    }
    pendingAnchor = nil
    resumedShape = nil
    if !hasLanded, focusNativeId != nil, !isCommandBar, let predicted = predictedKeyboardHeight {
      anticipatedLift = predicted
      anticipationTask = Task { [weak self] in
        try? await Task.sleep(for: Self.keyboardAnticipation)
        guard let self, !Task.isCancelled, self.isShown, !self.isClosing, self.anticipatedLift != nil, !self.keyboardUp else { return }
        self.settleWithoutKeyboard()
      }
    }
    place()
    focusField()
    releaseStartWaiters()
    guard !hasLanded, !travelling else { return }
    rise = move(reduceMotion ? .timing(Motion.stageReduced) : .spring(Motion.stageOpenSpring, velocity: 0)) { [self] in self.hasLanded = true }
  }

  private var keyboardGeometry: StageKeyboardGeometry? {
    guard let window, let scene = window.windowScene else { return nil }
    return StageKeyboardGeometry(window: ObjectIdentifier(window), windowSize: window.bounds.size, orientation: scene.effectiveGeometry.interfaceOrientation)
  }

  private var predictedKeyboardHeight: CGFloat? {
    guard GCKeyboard.coalesced == nil, let memory = Self.keyboardMemory, let geometry = keyboardGeometry, memory.geometry == geometry else { return nil }
    return memory.height
  }

  private func stopRise() {
    if let rise, rise.isRunning {
      UIView.performWithoutAnimation { rise.stopAnimation(true) }
    }
    rise = nil
  }

  private func settleWithoutKeyboard() {
    anticipationTask?.cancel()
    anticipationTask = nil
    guard liftState.settlesAnticipation else { return }
    stopRise()
    move(.spring(Motion.smoothSpring, velocity: 0)) { [self] in self.anticipatedLift = nil }
  }

  private func keyboardStayed(at height: CGFloat) {
    guard window != nil, height == 0, isShown, !isClosing, anticipatedLift != nil else { return }
    if searchFieldFocused { Self.keyboardMemory = nil }
    settleWithoutKeyboard()
  }

  private var searchFieldFocused: Bool {
    guard let id = focusNativeId, let field = Self.find(nativeId: id, in: self) as? CompletingFieldView else { return false }
    return field.field.isFirstResponder
  }

  func holdLift() {
    guard isShown, !isClosing else { return }
    releaseTask?.cancel()
    isHoldingLift = true
    if heldLift == nil { heldLift = liveLift }
  }

  func releaseLift() {
    isHoldingLift = false
    guard heldLift != nil, !isClosing else { return }
    move(.spring(Motion.smoothSpring, velocity: 0)) { [self] in heldLift = nil }
  }

  func close(_ exit: Exit, velocity: CGFloat) {
    guard isShown, !isClosing else { return }
    settledReported = false
    if liftState.holdsLiftOnClose { heldLift = heldLift ?? liveLift }
    stopAnticipating()
    landingTask?.cancel()
    releaseTask?.cancel()
    foldDragIntoStage()
    releaseVelocity = velocity
    defer { releaseVelocity = 0 }
    let shownSurface = emergence.flatMap { emergence in panel.map { emergence.shownSurface(of: $0, card: card, in: self) } } ?? takeLeadShape()
    endTravel()
    endEmergence()
    showBackdrop(false)
    if exit != .morph || reduceMotion || isCommandBar { showAnchor() }
    closingPath = exit.rawValue
    if exit == .morph, !reduceMotion, !isCommandBar {
      beginMorph(from: shownSurface)
    } else if exit == .depart, !reduceMotion {
      heldLift = heldLift ?? liveLift
      move(.timing(Motion.stageDepartCurve)) { [self] in
        isClosing = true
        isDeparting = true
      }
    } else if keyboardUp, heldLift == nil {
      move(.immediate) { [self] in isClosing = true }
    } else {
      let travel = trayHeight + (heldLift ?? 0) + BrowseLayout.sheetTopRadius
      let slidesOut = heldLift != nil && !reduceMotion
      let distance = (slidesOut ? max(travel - dragOffset, 0) : 0) + (reduceMotion ? 0 : offscreenDrop)
      let relative = Motion.relativeVelocity(releaseVelocity, over: distance)
      move(reduceMotion ? .timing(Motion.stageReduced) : .spring(Motion.leaveSpring, velocity: relative)) { [self] in
        isClosing = true
        if slidesOut { dragOffset = max(dragOffset, travel) }
      }
    }
    if exit == .morph, reduceMotion || isCommandBar { reportLanding(false, path: "morphSkipped") }
    if PhoneTestBuild.isOn { traceOverAnchor("close \(exit.rawValue)") }
    watchSettling()
  }

  func finish() {
    if PhoneTestBuild.isOn { traceOverAnchor("finish") }
    releaseStartWaiters()
    stopAnticipating()
    landingTask?.cancel()
    releaseTask?.cancel()
    settleTask?.cancel()
    arrivalTask?.cancel()
    stopWaitingForContent()
    handOffMorph()
    endTravel()
    endEmergence()
    showAnchor()
    backdrop.clear()
    pendingAnchor = nil
    move(.immediate) { [self] in
      isShown = false
      isClosing = false
      isDeparting = false
      hasLanded = false
      dragOffset = 0
      heldLift = nil
      isHoldingLift = false
    }
  }

  private func foldDragIntoStage() {
    guard let content = panel?.content else { return }
    let shown = (content.layer.presentation() ?? content.layer).affineTransform().ty
    guard shown != 0 else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    content.layer.removeAllAnimations()
    content.layer.setAffineTransform(.identity)
    dragOffset = max(dragOffset + shown, 0)
    place()
    CATransaction.commit()
  }

  private func keyboardWillMove(_ move: StageKeyboardMove) {
    guard window != nil else { return }
    let height = move.height
    if height > 0, isShown, !isClosing, searchFieldFocused, let geometry = keyboardGeometry { Self.keyboardMemory = StageKeyboardMemory(height: height, geometry: geometry) }
    if !liftState.keepsAnticipation(whenKeyboardMovesTo: height) { stopAnticipating() }
    keyboardHeight = height
    if isShown, keyboardUp, !isClosing, !hasLanded {
      landingTask?.cancel()
      hasLanded = true
    }
    stopRise()
    if !isHoldingLift, liftState.releasesHeldLiftOnKeyboardMatch, let held = heldLift, abs(liveLift - held) < 2 {
      heldLift = nil
    }
    if move.duration > 0 {
      UIView.animate(withDuration: move.duration, delay: 0, options: [UIView.AnimationOptions(rawValue: move.curve << 16), .beginFromCurrentState, .allowUserInteraction], animations: { [self] in
        self.keyboardSentinel.center.y = height
        self.place()
      })
    } else {
      UIView.performWithoutAnimation {
        self.keyboardSentinel.center.y = height
        self.place()
      }
    }
    if let velocity = pendingFlight, !keyboardUp { flyMorph(velocity: velocity) }
    let duration = move.duration > 0 ? move.duration : Motion.stageDeepen.settlingDuration
    if let arrival = travelStartup.keyboardMoved(up: keyboardUp, travelling: travelling, isShown: isShown, isClosing: isClosing, isStarted: isStarted, now: CACurrentMediaTime(), duration: duration, revealShare: Self.travelRevealShare, landsAt: 1, landingGrace: Self.landingGrace) {
      arriveTravel(arrival)
    } else if travelling, keyboardUp, isShown, !isClosing {
      travelFallback?.cancel()
      if !leadRidesKeyboard { glueLeadToKeyboard() }
    }
  }

  enum Curve {
    case immediate
    case spring(Spring, velocity: CGFloat)
    case timing(ArdiaDesign.MotionCurve)
  }

  @discardableResult
  func move(_ curve: Curve, _ changes: @escaping () -> Void) -> UIViewPropertyAnimator? {
    switch curve {
    case .immediate:
      UIView.performWithoutAnimation {
        changes()
        place()
      }
      return nil
    case .spring(let spring, let velocity):
      let animator = UIViewPropertyAnimator(duration: 0, timingParameters: spring.stageTimingParameters(initialVelocity: velocity))
      animator.addAnimations {
        changes()
        self.place()
      }
      animator.isUserInteractionEnabled = true
      animator.startAnimation()
      return animator
    case .timing(let timing):
      let animator = timing.stageAnimator {
        changes()
        self.place()
      }
      animator.startAnimation()
      return animator
    }
  }

  func place() {
    guard window != nil, let panel, panel.window != nil else { return }
    let lift = heldLift ?? liveLift
    let scale: CGFloat = !isUp && !isClosing && !reduceMotion ? (isCommandBar ? Self.commandBarTuckedScale : (emergence == nil && !travelling ? Self.panelTuckedScale : 1)) : 1
    let height = panel.bounds.height
    let pivot = isCommandBar ? -height / 2 : height / 2
    panel.isHidden = !isShown
    panel.transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: 0, ty: trayOffset + pivot * (1 - scale))
    panel.alpha = trayAlpha
    placeLead(offset: trayOffset)
    placeEmergence(on: panel)
    let isUnrevealed = !isStarted || ((emergence != nil || travelling) && !isUp)
    panel.takesTouches = isShown && !isClosing && !isUnrevealed
    panel.accessibilityElementsHidden = isUnrevealed
    accessibilityViewIsModal = isShown
    panel.accessibilityViewIsModal = false
    let up = isShown && isUp
    let predicted = anticipatedLift != nil && !keyboardUp
    if reportedLift?.lift != lift || reportedLift?.up != up || reportedLift?.predicted != predicted {
      reportedLift = (lift, up, predicted)
      onLift(["lift": lift, "up": up, "predicted": predicted])
    }
  }
}
