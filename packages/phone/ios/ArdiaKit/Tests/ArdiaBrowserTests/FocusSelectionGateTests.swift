import ArdiaBrowser
import Testing

@Suite("Focus selection gate")
struct FocusSelectionGateTests {
  @Test("Focusing with prefilled text schedules an async select-all once")
  func normalFocusSelectsAsyncOnce() {
    var gate = FocusSelectionGate()
    let plan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    guard case .selectAsync(let token) = plan else {
      Issue.record("Expected async select plan, got \(plan)")
      return
    }
    let first = gate.shouldSelectAsync(generation: token, isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    let second = gate.shouldSelectAsync(generation: token, isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    let again = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(first)
    #expect(!second)
    #expect(again == .none)
  }

  @Test("An early keystroke before async select-all fires cancels selection")
  func earlyKeystrokeCancelsAsyncSelectAll() {
    var gate = FocusSelectionGate()
    let plan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    guard case .selectAsync(let token) = plan else {
      Issue.record("Expected async select plan, got \(plan)")
      return
    }
    gate.noteEdit()
    let afterTyped = gate.shouldSelectAsync(generation: token, isFirstResponder: true, text: "a", hasMarkedText: false)
    let evenSameText = gate.shouldSelectAsync(generation: token, isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    #expect(!afterTyped)
    #expect(!evenSameText)
  }

  @Test("Held selection allows caret-at-start and selects all on release when untouched")
  func heldSelectionUntouchedPath() {
    var gate = FocusSelectionGate()
    gate.hold()
    let plan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(plan == .hold)
    #expect(gate.canShowStart(isFirstResponder: true, text: "https://example.com", hasMarkedText: false))
    let released = gate.releaseSelection(isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    let releasedAgain = gate.releaseSelection(isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    #expect(released)
    #expect(!gate.holdsSelection)
    #expect(!releasedAgain)
  }

  @Test("An early keystroke during the open animation prevents both caretAtStart and deferred selectAll")
  func earlyKeystrokeDuringOpenAnimation() {
    var gate = FocusSelectionGate()
    gate.hold()
    let plan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(plan == .hold)
    gate.noteEdit()
    #expect(!gate.canShowStart(isFirstResponder: true, text: "h", hasMarkedText: false))
    #expect(!gate.canShowStart(isFirstResponder: true, text: "https://example.com", hasMarkedText: false))
    let releaseTyped = gate.releaseSelection(isFirstResponder: true, text: "h", hasMarkedText: false)
    let releaseOriginal = gate.releaseSelection(isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    #expect(!releaseTyped)
    #expect(!releaseOriginal)
  }

  @Test("A keystroke during the words handoff fade prevents deferred selectAll")
  func keystrokeDuringHandoffPreventsReleaseSelection() {
    var gate = FocusSelectionGate()
    gate.hold()
    let plan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(plan == .hold)
    #expect(gate.canShowStart(isFirstResponder: true, text: "https://example.com", hasMarkedText: false))
    gate.noteEdit()
    let released = gate.releaseSelection(isFirstResponder: true, text: "https://example.com/a", hasMarkedText: false)
    #expect(!released)
  }

  @Test("Out-of-band text change or marked IME text blocks caretAtStart and selectAll")
  func textMismatchAndMarkedTextBlocked() {
    var held = FocusSelectionGate()
    held.hold()
    let heldPlan = held.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(heldPlan == .hold)
    #expect(!held.canShowStart(isFirstResponder: true, text: "different", hasMarkedText: false))
    #expect(!held.canShowStart(isFirstResponder: true, text: "https://example.com", hasMarkedText: true))
    let releasedMarked = held.releaseSelection(isFirstResponder: true, text: "https://example.com", hasMarkedText: true)
    #expect(!releasedMarked)

    var asyncGate = FocusSelectionGate()
    guard case .selectAsync(let token) = asyncGate.beginEditing(selectsAllOnFocus: true, text: "https://example.com") else {
      Issue.record("Expected async plan")
      return
    }
    let selectedMismatch = asyncGate.shouldSelectAsync(generation: token, isFirstResponder: true, text: "edited", hasMarkedText: false)
    #expect(!selectedMismatch)
  }

  @Test("Losing focus or cancelling the hold never selects later")
  func blurAndCancelHoldBlockSelection() {
    var blurred = FocusSelectionGate()
    blurred.hold()
    let blurredPlan = blurred.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(blurredPlan == .hold)
    blurred.noteEndEditing()
    #expect(!blurred.canShowStart(isFirstResponder: true, text: "https://example.com", hasMarkedText: false))
    let releasedAfterBlur = blurred.releaseSelection(isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    #expect(!releasedAfterBlur)

    var notResponder = FocusSelectionGate()
    notResponder.hold()
    let notResponderPlan = notResponder.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(notResponderPlan == .hold)
    #expect(!notResponder.canShowStart(isFirstResponder: false, text: "https://example.com", hasMarkedText: false))
    let releasedNotResponder = notResponder.releaseSelection(isFirstResponder: false, text: "https://example.com", hasMarkedText: false)
    #expect(!releasedNotResponder)

    var cancelled = FocusSelectionGate()
    cancelled.hold()
    let cancelledPlan = cancelled.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(cancelledPlan == .hold)
    cancelled.cancelHold()
    #expect(!cancelled.holdsSelection)
    let releasedCancelled = cancelled.releaseSelection(isFirstResponder: true, text: "https://example.com", hasMarkedText: false)
    #expect(!releasedCancelled)
  }

  @Test("Replace selection respects hold, external reset, and early edits")
  func replaceSelectionRespectsHoldAndEdits() {
    var gate = FocusSelectionGate()
    gate.hold()
    let heldReplace = gate.requestReplaceSelection(text: "https://ardia.dev")
    #expect(heldReplace == .hold)
    #expect(gate.canShowStart(isFirstResponder: true, text: "https://ardia.dev", hasMarkedText: false))
    gate.noteExternalReset()
    #expect(!gate.canShowStart(isFirstResponder: true, text: "https://ardia.dev", hasMarkedText: false))
    let releasedReset = gate.releaseSelection(isFirstResponder: true, text: "https://ardia.dev", hasMarkedText: false)
    #expect(!releasedReset)

    var unheld = FocusSelectionGate()
    guard case .selectAsync(let token) = unheld.requestReplaceSelection(text: "https://ardia.dev") else {
      Issue.record("Expected async plan")
      return
    }
    unheld.noteEdit()
    let selectedAfterEdit = unheld.shouldSelectAsync(generation: token, isFirstResponder: true, text: "https://ardia.dev", hasMarkedText: false)
    let emptyPlan = unheld.requestReplaceSelection(text: "")
    #expect(!selectedAfterEdit)
    #expect(emptyPlan == .none)
  }

  @Test("Empty initial text or selectsAllOnFocus false never arms selection")
  func emptyOrDisabledNeverArms() {
    var gate = FocusSelectionGate()
    let disabledPlan = gate.beginEditing(selectsAllOnFocus: false, text: "https://example.com")
    let emptyPlan = gate.beginEditing(selectsAllOnFocus: true, text: "")
    #expect(disabledPlan == .none)
    #expect(emptyPlan == .none)
    #expect(!gate.didSelectAllOnFocus)
  }

  @Test("Early keystroke during the address handoff fade replaces the URL instead of prepending")
  func earlyKeystrokeDuringHandoffReplacesWholeUrl() {
    var gate = FocusSelectionGate()
    gate.hold()
    let plan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(plan == .hold)
    #expect(gate.canShowStart(isFirstResponder: true, text: "https://example.com", hasMarkedText: false))

    let first = gate.consumeHeldReplacement(isFirstResponder: true, text: "https://example.com", hasMarkedText: false, replacement: "a", maxLength: nil)
    #expect(first == .replace("a"))
    #expect(!gate.holdsSelection)
    #expect(!gate.canShowStart(isFirstResponder: true, text: "a", hasMarkedText: false))
    let released = gate.releaseSelection(isFirstResponder: true, text: "a", hasMarkedText: false)
    #expect(!released)

    let second = gate.consumeHeldReplacement(isFirstResponder: true, text: "a", hasMarkedText: false, replacement: "b", maxLength: nil)
    #expect(second == .passthrough)
  }

  @Test("Early backspace during held selection clears the full URL and maxLength checks replacement length")
  func earlyBackspaceAndMaxLengthDuringHeldSelection() {
    var gate = FocusSelectionGate()
    gate.hold()
    let gatePlan = gate.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(gatePlan == .hold)
    let backspace = gate.consumeHeldReplacement(isFirstResponder: true, text: "https://example.com", hasMarkedText: false, replacement: "", maxLength: 19)
    #expect(backspace == .replace(""))

    var limited = FocusSelectionGate()
    limited.hold()
    let limitedPlan = limited.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(limitedPlan == .hold)
    let tooLong = limited.consumeHeldReplacement(isFirstResponder: true, text: "https://example.com", hasMarkedText: false, replacement: "12345678901234567890", maxLength: 19)
    #expect(tooLong == .reject)
    #expect(limited.holdsSelection)
    let fits = limited.consumeHeldReplacement(isFirstResponder: true, text: "https://example.com", hasMarkedText: false, replacement: "a", maxLength: 19)
    #expect(fits == .replace("a"))
    #expect(!limited.holdsSelection)

    var guarded = FocusSelectionGate()
    guarded.hold()
    let guardedPlan = guarded.beginEditing(selectsAllOnFocus: true, text: "https://example.com")
    #expect(guardedPlan == .hold)
    let notResponder = guarded.consumeHeldReplacement(isFirstResponder: false, text: "https://example.com", hasMarkedText: false, replacement: "a", maxLength: nil)
    let marked = guarded.consumeHeldReplacement(isFirstResponder: true, text: "https://example.com", hasMarkedText: true, replacement: "a", maxLength: nil)
    let mismatched = guarded.consumeHeldReplacement(isFirstResponder: true, text: "other", hasMarkedText: false, replacement: "a", maxLength: nil)
    #expect(notResponder == .passthrough)
    #expect(marked == .passthrough)
    #expect(mismatched == .passthrough)
  }
}
