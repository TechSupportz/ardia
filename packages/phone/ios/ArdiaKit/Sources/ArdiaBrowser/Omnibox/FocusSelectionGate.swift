import Foundation

public enum FocusSelectionPlan: Equatable, Sendable {
  case none
  case hold
  case selectAsync(UInt64)
}

public enum HeldReplacement: Equatable, Sendable {
  case passthrough
  case replace(String)
  case reject
}

public struct FocusSelectionGate: Equatable, Sendable {
  private struct Pending: Equatable, Sendable {
    var expectedText: String
    var generation: UInt64
  }

  public private(set) var holdsSelection = false
  public private(set) var didSelectAllOnFocus = false
  private var generation: UInt64 = 0
  private var pending: Pending?

  public init() {}

  public mutating func hold() {
    holdsSelection = true
  }

  public mutating func cancelHold() {
    holdsSelection = false
    pending = nil
    generation &+= 1
  }

  public mutating func beginEditing(selectsAllOnFocus: Bool, text: String) -> FocusSelectionPlan {
    guard selectsAllOnFocus, !didSelectAllOnFocus, !text.isEmpty else { return .none }
    didSelectAllOnFocus = true
    generation &+= 1
    pending = Pending(expectedText: text, generation: generation)
    return holdsSelection ? .hold : .selectAsync(generation)
  }

  public mutating func requestReplaceSelection(text: String) -> FocusSelectionPlan {
    generation &+= 1
    guard !text.isEmpty else {
      pending = nil
      return .none
    }
    didSelectAllOnFocus = true
    pending = Pending(expectedText: text, generation: generation)
    return holdsSelection ? .hold : .selectAsync(generation)
  }

  public mutating func noteEdit() {
    generation &+= 1
    pending = nil
    holdsSelection = false
    didSelectAllOnFocus = true
  }

  public mutating func noteExternalReset() {
    generation &+= 1
    pending = nil
  }

  public mutating func noteEndEditing() {
    generation &+= 1
    pending = nil
  }

  public func canShowStart(isFirstResponder: Bool, text: String, hasMarkedText: Bool) -> Bool {
    guard holdsSelection, let pending, isFirstResponder, !hasMarkedText, !text.isEmpty else { return false }
    return pending.expectedText == text
  }

  public mutating func shouldSelectAsync(generation token: UInt64, isFirstResponder: Bool, text: String, hasMarkedText: Bool) -> Bool {
    guard let pending, pending.generation == token else { return false }
    self.pending = nil
    guard !holdsSelection, isFirstResponder, !hasMarkedText, !text.isEmpty else { return false }
    return pending.expectedText == text
  }

  public mutating func releaseSelection(isFirstResponder: Bool, text: String, hasMarkedText: Bool) -> Bool {
    holdsSelection = false
    let waited = pending
    pending = nil
    guard let waited, isFirstResponder, !hasMarkedText, !text.isEmpty else { return false }
    return waited.expectedText == text
  }

  public mutating func consumeHeldReplacement(isFirstResponder: Bool, text: String, hasMarkedText: Bool, replacement: String, maxLength: Int?) -> HeldReplacement {
    guard holdsSelection, let pending, isFirstResponder, !hasMarkedText, !text.isEmpty, pending.expectedText == text else { return .passthrough }
    if let maxLength, !replacement.isEmpty, replacement.utf16.count > maxLength { return .reject }
    noteEdit()
    return .replace(replacement)
  }
}
