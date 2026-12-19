import CoreGraphics
import Testing
@testable import PhoneMotion

private func state(keyboard: CGFloat = 0, anticipated: CGFloat? = nil, landed: Bool, shown: Bool = true, closing: Bool = false, reduceMotion: Bool) -> StageLiftState {
  StageLiftState(keyboardHeight: keyboard, safeBottom: 34, anticipated: anticipated, hasLanded: landed, isShown: shown, isClosing: closing, reduceMotion: reduceMotion)
}

@Test func reduceMotionOpensAtItsRestingLiftSoLandingOnlyFades() {
  let before = state(landed: false, reduceMotion: true).lift
  let after = state(landed: true, reduceMotion: true).lift
  #expect(before == 34)
  #expect(after == 34)
}

@Test func reduceMotionClosesInPlaceWithoutDroppingToTheBottomEdge() {
  #expect(state(landed: true, closing: true, reduceMotion: true).lift == 34)
}

@Test func withMotionTheStageRisesFromTheBottomEdgeToItsRestingLift() {
  #expect(state(landed: false, reduceMotion: false).lift == 0)
  #expect(state(landed: true, reduceMotion: false).lift == 34)
  #expect(state(landed: true, closing: true, reduceMotion: false).lift == 0)
}

@Test func aShownKeyboardAlwaysOwnsTheLift() {
  for reduceMotion in [false, true] {
    #expect(state(keyboard: 300, landed: false, reduceMotion: reduceMotion).lift == 300)
    #expect(state(keyboard: 300, landed: true, closing: true, reduceMotion: reduceMotion).lift == 300)
  }
}

@Test func anAnticipatedKeyboardLiftsTheStageBeforeItLands() {
  #expect(state(anticipated: 320, landed: false, reduceMotion: false).lift == 320)
  #expect(state(anticipated: 320, landed: false, closing: true, reduceMotion: false).lift == 0)
}

@Test func reduceMotionHoldsTheLiftWhenSearchClosesWithTheKeyboardUpSoTheKeyboardLeavingCannotSlideIt() {
  let closingOverKeyboard = state(keyboard: 300, landed: true, reduceMotion: true)
  #expect(closingOverKeyboard.holdsLiftOnClose)
  #expect(closingOverKeyboard.lift == 300)
  #expect(!state(keyboard: 300, landed: true, reduceMotion: false).holdsLiftOnClose)
}

@Test func anAnticipatedLiftIsHeldOnCloseWithOrWithoutReduceMotion() {
  #expect(state(anticipated: 320, landed: false, reduceMotion: false).holdsLiftOnClose)
  #expect(state(anticipated: 320, landed: false, reduceMotion: true).holdsLiftOnClose)
}

@Test func reduceMotionKeepsAnExpiredKeyboardAnticipationInPlaceInsteadOfSpringingDown() {
  let anticipating = state(anticipated: 320, landed: false, reduceMotion: true)
  #expect(!anticipating.settlesAnticipation)
  #expect(anticipating.keepsAnticipation(whenKeyboardMovesTo: 0))
  #expect(!anticipating.keepsAnticipation(whenKeyboardMovesTo: 300))
  #expect(anticipating.lift == 320)
}

@Test func withMotionAnExpiredKeyboardAnticipationSettlesToTheSafeArea() {
  let anticipating = state(anticipated: 320, landed: false, reduceMotion: false)
  #expect(anticipating.settlesAnticipation)
  #expect(!anticipating.keepsAnticipation(whenKeyboardMovesTo: 0))
}

@Test func reduceMotionKeepsHeldLiftThroughKeyboardFramesWhileClosing() {
  #expect(!state(keyboard: 300, landed: true, closing: true, reduceMotion: true).releasesHeldLiftOnKeyboardMatch)
  #expect(state(keyboard: 300, landed: true, closing: false, reduceMotion: true).releasesHeldLiftOnKeyboardMatch)
  #expect(state(keyboard: 300, landed: true, closing: true, reduceMotion: false).releasesHeldLiftOnKeyboardMatch)
}

@Test func keyboardRisingBeforeStartDefersRevealUntilStartAndKeepsLandingWatch() {
  var startup = StageTravelStartup()
  let early = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 10.0, duration: 0.4, revealShare: 0.5, landsAt: 0.85)
  #expect(early == nil)
  let action = startup.stageStarted(travelling: true, keyboardUp: true, now: 10.05, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  guard case .arrive(let arrival) = action else {
    Issue.record("Expected start to schedule arrival after early keyboard, got \(action)")
    return
  }
  #expect(abs(arrival.revealDelay - 0.15) < 0.0001)
  #expect(abs(arrival.revealDuration - 0.2) < 0.0001)
  #expect(abs(arrival.landAfter - 0.29) < 0.0001)
}

@Test func normalOrderArmsFallbackThenArrivesWhenKeyboardRises() {
  var startup = StageTravelStartup()
  let started = startup.stageStarted(travelling: true, keyboardUp: false, now: 10.0, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  #expect(started == .armFallback)
  let arrival = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: true, now: 10.02, duration: 0.4, revealShare: 0.5, landsAt: 0.85)
  #expect(arrival == StageTravelStartup.Arrival(revealDelay: 0.2, revealDuration: 0.2, landAfter: 0.34, emitsReveal: true))
}

@Test func earlyKeyboardThatDropsBeforeStartFallsBackCleanly() {
  var startup = StageTravelStartup()
  let rose = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 10.0, duration: 0.4, revealShare: 0.5, landsAt: 0.85)
  let dropped = startup.keyboardMoved(up: false, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 10.03, duration: 0.25, revealShare: 0.5, landsAt: 0.85)
  let started = startup.stageStarted(travelling: true, keyboardUp: false, now: 10.05, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  #expect(rose == nil)
  #expect(dropped == nil)
  #expect(started == .armFallback)
}

@Test func keyboardAlreadyUpAtStartWithoutPriorMoveStillCompletesTravelAndClampsElapsed() {
  var immediate = StageTravelStartup()
  let direct = immediate.stageStarted(travelling: true, keyboardUp: true, now: 20.0, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  guard case .arrive(let directArrival) = direct else {
    Issue.record("Expected arrival when keyboard is already up, got \(direct)")
    return
  }
  #expect(abs(directArrival.revealDelay - 0.15) < 0.0001)
  #expect(abs(directArrival.landAfter - 0.255) < 0.0001)

  var delayed = StageTravelStartup()
  let early = delayed.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 20.0, duration: 0.4, revealShare: 0.5, landsAt: 0.85)
  #expect(early == nil)
  let late = delayed.stageStarted(travelling: true, keyboardUp: true, now: 21.0, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  guard case .arrive(let lateArrival) = late else {
    Issue.record("Expected clamped arrival after long delay, got \(late)")
    return
  }
  #expect(lateArrival.revealDelay == 0)
  #expect(lateArrival.landAfter == 0)
}

@Test func supersedingEarlyKeyboardMoveReplacesTimestampAndDurationTogether() {
  var startup = StageTravelStartup()
  let first = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 10.0, duration: 0.4, revealShare: 0.5, landsAt: 0.85)
  let second = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 10.03, duration: 0.25, revealShare: 0.5, landsAt: 0.85)
  #expect(first == nil)
  #expect(second == nil)
  let action = startup.stageStarted(travelling: true, keyboardUp: true, now: 10.05, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  guard case .arrive(let arrival) = action else {
    Issue.record("Expected arrival after superseding early keyboard move, got \(action)")
    return
  }
  #expect(abs(arrival.revealDelay - 0.105) < 0.0001)
  #expect(abs(arrival.revealDuration - 0.125) < 0.0001)
  #expect(abs(arrival.landAfter - 0.1925) < 0.0001)
  #expect(arrival.emitsReveal)
}

@Test func secondKeyboardMoveAfterStartReschedulesRevealAndLandingWithoutEmittingSecondReveal() {
  var startup = StageTravelStartup()
  let started = startup.stageStarted(travelling: true, keyboardUp: false, now: 10.0, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 0.85)
  #expect(started == .armFallback)
  let first = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: true, now: 10.0, duration: 0.4, revealShare: 0.5, landsAt: 0.85)
  #expect(first == StageTravelStartup.Arrival(revealDelay: 0.2, revealDuration: 0.2, landAfter: 0.34, emitsReveal: true))
  let second = startup.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: true, now: 10.03, duration: 0.1, revealShare: 0.5, landsAt: 0.85)
  #expect(second != nil)
  if let second {
    #expect(abs(second.revealDelay - 0.05) < 0.0001)
    #expect(abs(second.revealDuration - 0.05) < 0.0001)
    #expect(abs(second.landAfter - 0.085) < 0.0001)
    #expect(!second.emitsReveal)
  }
}

@Test func backdropUpdateRestartsBlurWhenIdBecomesAvailableWhileOpen() {
  #expect(stageBackdropUpdate(hasBackdropId: false, isShown: true, isClosing: false, backdropShown: true) == .clear)
  #expect(stageBackdropUpdate(hasBackdropId: true, isShown: true, isClosing: false, backdropShown: false) == .show)
  #expect(stageBackdropUpdate(hasBackdropId: true, isShown: true, isClosing: false, backdropShown: true) == .show)
  #expect(stageBackdropUpdate(hasBackdropId: true, isShown: true, isClosing: true, backdropShown: false) == .none)
  #expect(stageBackdropUpdate(hasBackdropId: true, isShown: true, isClosing: true, backdropShown: true) == .attach)
  #expect(stageBackdropUpdate(hasBackdropId: true, isShown: false, isClosing: false, backdropShown: false) == .none)
}

@Test func morphSurfacePreservesSystemGlassForStandardClarityAndUsesClarityGlassOtherwise() {
  #expect(stageMorphSurface(usesGlass: true, frosted: false, clarity: 0.5) == .systemGlass)
  #expect(stageMorphSurface(usesGlass: true, frosted: false, clarity: 0.0) == .clarityGlass)
  #expect(stageMorphSurface(usesGlass: true, frosted: false, clarity: 1.0) == .clarityGlass)
  #expect(stageMorphSurface(usesGlass: false, frosted: true, clarity: 0.0) == .frosted)
  #expect(stageMorphSurface(usesGlass: false, frosted: false, clarity: 1.0) == .classic)
}

@Test func travelRevealEndsWordsHandoffOnFirstAcceptedEditAndPreservesUntouchedHandoff() {
  var untouched = StageTravelReveal(wordsCaptured: true)
  #expect(untouched.shouldHoldFieldReveal)
  #expect(!untouched.revealsFieldWithRows)
  #expect(untouched.handsOffWordsOnLanding)

  let firstEdit = untouched.acceptEdit()
  #expect(firstEdit)
  #expect(!untouched.shouldHoldFieldReveal)
  #expect(!untouched.revealsFieldWithRows)
  #expect(!untouched.handsOffWordsOnLanding)
  let secondEdit = untouched.acceptEdit()
  #expect(!secondEdit)

  var plain = StageTravelReveal(wordsCaptured: false)
  #expect(plain.shouldHoldFieldReveal)
  #expect(plain.revealsFieldWithRows)
  #expect(!plain.handsOffWordsOnLanding)
  let plainEdit = plain.acceptEdit()
  #expect(!plainEdit)
}

@Test func landingGraceExtendsFallbackDeadlineForNormalAndEarlyKeyboardStarts() {
  var normal = StageTravelStartup()
  #expect(normal.stageStarted(travelling: true, keyboardUp: false, now: 10.0, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 1, landingGrace: 0.35) == .armFallback)
  let arrival = normal.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: true, now: 10.05, duration: 0.25, revealShare: 0.5, landsAt: 1, landingGrace: 0.35)
  #expect(arrival != nil)
  if let arrival {
    #expect(abs(arrival.revealDelay - 0.125) < 0.0001)
    #expect(abs(arrival.landAfter - 0.6) < 0.0001)
  }

  var early = StageTravelStartup()
  #expect(early.keyboardMoved(up: true, travelling: true, isShown: true, isClosing: false, isStarted: false, now: 20.0, duration: 0.25, revealShare: 0.5, landsAt: 1, landingGrace: 0.35) == nil)
  let action = early.stageStarted(travelling: true, keyboardUp: true, now: 20.1, fallbackDuration: 0.3, revealShare: 0.5, landsAt: 1, landingGrace: 0.35)
  guard case .arrive(let earlyArrival) = action else {
    Issue.record("Expected arrival after early keyboard with grace, got \(action)")
    return
  }
  #expect(abs(earlyArrival.landAfter - 0.5) < 0.0001)
}

@Test func reduceMotionMidFlightBeforeKeyboardLandsAndRevealsSoTrayStaysVisible() {
  let plusBeforeKeyboard = StageReduceMotionSettle.action(
    travelling: true,
    ledEarly: false,
    isShown: true,
    isClosing: false,
    isStarted: true,
    hasLanded: false,
    hasRevealed: false,
    handsOffWords: false
  )
  #expect(plusBeforeKeyboard == .settleTravel(setLanded: true, revealContents: true, snapFieldReveal: false, releaseWordsSelection: false))

  let hiddenWithoutLanding = stageTrayAlpha(
    isStarted: true,
    isDeparting: false,
    morphShown: false,
    isUp: false,
    reduceMotion: true,
    isCommandBar: false,
    hasEmergence: false,
    travelling: false,
    isClosing: false
  )
  #expect(hiddenWithoutLanding == 0)

  let visibleAfterSettle = stageTrayAlpha(
    isStarted: true,
    isDeparting: false,
    morphShown: false,
    isUp: true,
    reduceMotion: true,
    isCommandBar: false,
    hasEmergence: false,
    travelling: false,
    isClosing: false
  )
  #expect(visibleAfterSettle == 1)
  #expect(state(keyboard: 0, landed: true, reduceMotion: true).lift == 34)

  let addressBeforeKeyboard = StageReduceMotionSettle.action(
    travelling: true,
    ledEarly: false,
    isShown: true,
    isClosing: false,
    isStarted: true,
    hasLanded: false,
    hasRevealed: false,
    handsOffWords: true
  )
  #expect(addressBeforeKeyboard == .settleTravel(setLanded: true, revealContents: true, snapFieldReveal: false, releaseWordsSelection: true))
}

@Test func reduceMotionAfterKeyboardArrivalPreservesOneShotRevealAndSnapsHiddenAddressField() {
  let plusAfterKeyboard = StageReduceMotionSettle.action(
    travelling: true,
    ledEarly: false,
    isShown: true,
    isClosing: false,
    isStarted: true,
    hasLanded: true,
    hasRevealed: true,
    handsOffWords: false
  )
  #expect(plusAfterKeyboard == .settleTravel(setLanded: false, revealContents: true, snapFieldReveal: false, releaseWordsSelection: false))

  let addressAfterKeyboard = StageReduceMotionSettle.action(
    travelling: true,
    ledEarly: false,
    isShown: true,
    isClosing: false,
    isStarted: true,
    hasLanded: true,
    hasRevealed: true,
    handsOffWords: true
  )
  #expect(addressAfterKeyboard == .settleTravel(setLanded: false, revealContents: true, snapFieldReveal: true, releaseWordsSelection: true))

  let beforeStart = StageReduceMotionSettle.action(
    travelling: true,
    ledEarly: false,
    isShown: true,
    isClosing: false,
    isStarted: false,
    hasLanded: false,
    hasRevealed: false,
    handsOffWords: false
  )
  #expect(beforeStart == .settleTravel(setLanded: false, revealContents: false, snapFieldReveal: false, releaseWordsSelection: false))

  let earlyLead = StageReduceMotionSettle.action(
    travelling: false,
    ledEarly: true,
    isShown: false,
    isClosing: false,
    isStarted: false,
    hasLanded: false,
    hasRevealed: false,
    handsOffWords: false
  )
  #expect(earlyLead == .cancelEarlyLead)

  let closing = StageReduceMotionSettle.action(
    travelling: true,
    ledEarly: false,
    isShown: true,
    isClosing: true,
    isStarted: true,
    hasLanded: false,
    hasRevealed: false,
    handsOffWords: false
  )
  #expect(closing == .none)
}

@Test func onscreenAnchorCheckAcceptsVisibleControlsAndRejectsParkedOffscreenViews() {
  let screen = CGRect(x: 0, y: 0, width: 390, height: 844)
  #expect(stageAnchorIsOnscreen(CGRect(x: 326, y: 760, width: 48, height: 48), in: screen))
  #expect(stageAnchorIsOnscreen(CGRect(x: 72, y: 760, width: 246, height: 48), in: screen))
  #expect(stageAnchorIsOnscreen(CGRect(x: 370, y: 760, width: 48, height: 48), in: screen))
  #expect(!stageAnchorIsOnscreen(CGRect(x: 100072, y: 760, width: 246, height: 48), in: screen))
  #expect(!stageAnchorIsOnscreen(CGRect(x: -100000, y: 760, width: 246, height: 48), in: screen))
  #expect(!stageAnchorIsOnscreen(CGRect(x: 390, y: 760, width: 48, height: 48), in: screen))
  #expect(!stageAnchorIsOnscreen(CGRect(x: 72, y: 760, width: 0, height: 48), in: screen))
  #expect(!stageAnchorIsOnscreen(.null, in: screen))
  #expect(!stageAnchorIsOnscreen(.infinite, in: screen))
  #expect(!stageAnchorIsOnscreen(CGRect(x: CGFloat.nan, y: 760, width: 48, height: 48), in: screen))
  #expect(!stageAnchorIsOnscreen(CGRect(x: 72, y: 760, width: 246, height: 48), in: .zero))
}
