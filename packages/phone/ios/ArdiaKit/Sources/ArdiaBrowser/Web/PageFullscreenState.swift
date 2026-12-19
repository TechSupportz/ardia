public struct PageFullscreenState: Equatable, Sendable {
  public struct Transition: Equatable, Sendable {
    public let isFullscreen: Bool
    public let countsEntry: Bool

    public init(isFullscreen: Bool, countsEntry: Bool) {
      self.isFullscreen = isFullscreen
      self.countsEntry = countsEntry
    }
  }

  public private(set) var isFullscreen = false

  public init() {}

  public mutating func update(active: Bool, isPrivate: Bool) -> Transition? {
    guard active != isFullscreen else { return nil }
    isFullscreen = active
    return Transition(isFullscreen: active, countsEntry: active && !isPrivate)
  }

  public mutating func clear() -> Bool {
    guard isFullscreen else { return false }
    isFullscreen = false
    return true
  }

  public mutating func handleProcessOutcome(_ outcome: PageProcessOutcome) -> Bool {
    guard outcome.clearsFullscreen else { return false }
    return clear()
  }
}
