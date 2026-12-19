import Testing
@testable import ArdiaBrowser

@Suite struct PullRefreshHoldTests {
  @Test func `the spinner holds until the reload commits`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 4, committed: 4, loading: false)
    let beforeStart = hold.ends(loading: false, started: 4, committed: 4)
    let provisional = hold.ends(loading: true, started: 5, committed: 4)
    let committed = hold.ends(loading: true, started: 5, committed: 5)
    #expect(!beforeStart, "the old document's state must not end the pull")
    #expect(!provisional)
    #expect(committed)
    #expect(!hold.isHolding)
  }

  @Test func `a reload that stops without committing ends the pull`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 2, committed: 2, loading: false)
    let started = hold.ends(loading: true, started: 3, committed: 2)
    let stopped = hold.ends(loading: false, started: 3, committed: 2)
    #expect(!started)
    #expect(stopped)
    #expect(!hold.isHolding)
  }

  @Test func `a reload that fails before the first loading observation ends the pull`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 2, committed: 2, loading: false)
    let failed = hold.ends(loading: false, started: 3, committed: 2)
    #expect(failed)
    #expect(!hold.isHolding)
  }

  @Test func `a cached reload that commits and finishes together ends the pull`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 2, committed: 2, loading: false)
    let finished = hold.ends(loading: false, started: 3, committed: 3)
    #expect(finished)
    #expect(!hold.isHolding)
  }

  @Test func `a server redirect holds until the final document commits`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 3, committed: 3, loading: false)
    let started = hold.ends(loading: true, started: 4, committed: 3)
    let redirected = hold.ends(loading: true, started: 4, committed: 3)
    let committed = hold.ends(loading: true, started: 4, committed: 4)
    #expect(!started)
    #expect(!redirected)
    #expect(committed)
    #expect(!hold.isHolding)
  }

  @Test func `pulling while already loading ignores the old load stopping and waits for the new reload`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 5, committed: 5, loading: true)
    let oldStillLoading = hold.ends(loading: true, started: 5, committed: 5)
    let oldCancelled = hold.ends(loading: false, started: 5, committed: 5)
    let newStarted = hold.ends(loading: true, started: 6, committed: 5)
    let newCommitted = hold.ends(loading: true, started: 6, committed: 6)
    #expect(!oldStillLoading)
    #expect(!oldCancelled, "cancelling the in-flight load must not end the new pull")
    #expect(!newStarted)
    #expect(newCommitted)
    #expect(!hold.isHolding)
  }

  @Test func `a loading flip before didStartNavigation still transitions to loading`() {
    var hold = PullRefreshHold()
    hold.pulled(started: 2, committed: 2, loading: false)
    let loading = hold.ends(loading: true, started: 2, committed: 2)
    let stopped = hold.ends(loading: false, started: 2, committed: 2)
    #expect(!loading)
    #expect(stopped)
    #expect(!hold.isHolding)
  }

  @Test func `a rapid second pull invalidates the first pull start grace token`() {
    var hold = PullRefreshHold()
    let first = hold.pulled(started: 1, committed: 1, loading: false)
    let second = hold.pulled(started: 1, committed: 1, loading: false)
    let staleGrace = hold.endsUnstarted(token: first)
    let stillHoldingAfterStale = hold.isHolding
    let currentGrace = hold.endsUnstarted(token: second)
    #expect(!staleGrace)
    #expect(stillHoldingAfterStale)
    #expect(currentGrace)
    #expect(!hold.isHolding)
  }

  @Test func `load changes without a pull end nothing`() {
    var hold = PullRefreshHold()
    let ended = hold.ends(loading: false, started: 9, committed: 9)
    #expect(!ended)
  }

  @Test func `the start grace only ends a pull whose reload never began`() {
    var started = PullRefreshHold()
    let startedToken = started.pulled(started: 1, committed: 1, loading: false)
    let startedLoading = started.ends(loading: true, started: 2, committed: 1)
    let startedEnds = started.endsUnstarted(token: startedToken)
    var stalled = PullRefreshHold()
    let stalledToken = stalled.pulled(started: 1, committed: 1, loading: false)
    let stalledEnds = stalled.endsUnstarted(token: stalledToken)
    var released = PullRefreshHold()
    let releasedToken = released.pulled(started: 1, committed: 1, loading: false)
    released.release()
    let releasedEnds = released.endsUnstarted(token: releasedToken)
    #expect(!startedLoading)
    #expect(!startedEnds)
    #expect(started.isHolding)
    #expect(stalledEnds)
    #expect(!stalled.isHolding)
    #expect(!releasedEnds)
  }

  @Test func `start timeout consent window excludes private tabs and disabled sharing`() {
    #expect(PullRefreshHold.consentWindow(isPrivate: false, sharing: true, generation: 7) == 7)
    #expect(PullRefreshHold.consentWindow(isPrivate: true, sharing: true, generation: 7) == nil)
    #expect(PullRefreshHold.consentWindow(isPrivate: false, sharing: false, generation: 7) == nil)
    #expect(PullRefreshHold.consentWindow(isPrivate: true, sharing: false, generation: 7) == nil)
  }
}
