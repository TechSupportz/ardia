public struct PullRefreshHold: Equatable, Sendable {
  public static let startGrace: Duration = .seconds(2)

  private enum Phase: Equatable, Sendable {
    case idle
    case waiting(token: Int, started: Int, committed: Int, wasLoading: Bool)
    case loading(token: Int, committed: Int)
  }

  private var phase: Phase = .idle
  private var nextToken = 0

  public init() {}

  public var isHolding: Bool { phase != .idle }

  @discardableResult
  public mutating func pulled(started: Int, committed: Int, loading: Bool) -> Int {
    nextToken += 1
    phase = .waiting(token: nextToken, started: started, committed: committed, wasLoading: loading)
    return nextToken
  }

  public mutating func release() {
    phase = .idle
  }

  public mutating func ends(loading: Bool, started: Int, committed: Int) -> Bool {
    switch phase {
    case .idle:
      return false
    case .waiting(let token, let pulledStarted, let pulledCommitted, let wasLoading):
      if committed > pulledCommitted {
        phase = .idle
        return true
      }
      let newLoadStarted = started > pulledStarted || (!wasLoading && loading)
      guard newLoadStarted else { return false }
      if !loading {
        phase = .idle
        return true
      }
      phase = .loading(token: token, committed: pulledCommitted)
      return false
    case .loading(_, let pulledCommitted):
      guard committed > pulledCommitted || !loading else { return false }
      phase = .idle
      return true
    }
  }

  public mutating func endsUnstarted(token: Int) -> Bool {
    guard case .waiting(let active, _, _, _) = phase, active == token else { return false }
    phase = .idle
    return true
  }

  public static func consentWindow(isPrivate: Bool, sharing: Bool, generation: Int) -> Int? {
    !isPrivate && sharing ? generation : nil
  }
}
