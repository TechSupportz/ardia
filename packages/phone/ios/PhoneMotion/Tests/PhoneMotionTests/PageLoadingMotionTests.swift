import Testing
@testable import PhoneMotion

private func creep(_ target: Double) -> Double { PageLoadingMotion.creep(from: target, reduced: false) }

@Suite struct PageLoadingMotionTests {
  @Test func `a navigation shows a sliver at once, before WebKit reports any progress`() {
    var motion = PageLoadingMotion()
    #expect(motion.began(progress: 0, reduced: false) == .start(to: PageLoadingMotion.startShare, creep: creep(PageLoadingMotion.startShare)))
    #expect(motion.phase == .loading)
  }

  @Test func `the line never moves backwards when WebKit's estimate drops on a redirect`() {
    var motion = PageLoadingMotion()
    _ = motion.began(progress: 0.1, reduced: false)
    #expect(motion.progressed(0.6, reduced: false) == .advance(to: 0.6, creep: creep(0.6)))
    #expect(motion.progressed(0.1, reduced: false) == nil, "a redirect restarts WebKit's estimate at 0.1")
    #expect(motion.progressed(0.6, reduced: false) == nil)
    #expect(motion.target == 0.6)
  }

  @Test func `a new navigation starts from the sliver even when WebKit still reports the last page's progress`() {
    var motion = PageLoadingMotion()
    #expect(motion.began(progress: 0.5, reduced: false) == .start(to: PageLoadingMotion.startShare, creep: creep(PageLoadingMotion.startShare)))
    #expect(motion.progressed(0.3, reduced: false) == .advance(to: 0.3, creep: creep(0.3)))
  }

  @Test func `a restart while still loading keeps the line where it is`() {
    var motion = PageLoadingMotion()
    _ = motion.began(progress: 0, reduced: false)
    _ = motion.progressed(0.5, reduced: false)
    #expect(motion.began(progress: 0.1, reduced: false) == .advance(to: 0.5, creep: creep(0.5)))
  }

  @Test func `finishing, stopping and failing all fill the line and fade it once`() {
    var motion = PageLoadingMotion()
    _ = motion.began(progress: 0.3, reduced: false)
    #expect(motion.ended() == .finish)
    #expect(motion.ended() == nil)
    #expect(motion.progressed(1, reduced: false) == nil, "progress after the end does not restart the line")
    motion.faded()
    #expect(motion.phase == .idle)
  }

  @Test func `a new navigation while the line finishes resumes it, so a failure followed by its error page reads as one load`() {
    var motion = PageLoadingMotion()
    _ = motion.began(progress: 0.3, reduced: false)
    _ = motion.ended()
    #expect(motion.began(progress: 0.1, reduced: false) == .resume(to: PageLoadingMotion.startShare, creep: creep(PageLoadingMotion.startShare)))
    motion.faded()
    #expect(motion.phase == .loading, "the old fade finishing does not hide the new load")
  }

  @Test func `an end with no load in flight does nothing`() {
    var motion = PageLoadingMotion()
    #expect(motion.ended() == nil)
    #expect(motion.progressed(0.5, reduced: false) == nil)
  }

  @Test func `showing a tab mid-load snaps to its progress and creeps, and an idle tab shows nothing`() {
    var motion = PageLoadingMotion()
    #expect(motion.show(loading: true, progress: 0.42) == .snap(fill: 0.42, creep: creep(0.42)))
    #expect(motion.show(loading: true, progress: 0.42, reduced: true) == .snap(fill: 0.42, creep: 0.42))
    #expect(motion.show(loading: true, progress: 0) == .snap(fill: PageLoadingMotion.startShare, creep: creep(PageLoadingMotion.startShare)))
    #expect(motion.show(loading: false, progress: 1) == .rest(fill: 0, shown: false))
    #expect(motion.phase == .idle)
  }

  @Test func `Reduce Motion drops the creep, and the creep never passes the ceiling`() {
    #expect(PageLoadingMotion.creep(from: 0.5, reduced: true) == 0.5)
    #expect(PageLoadingMotion.creep(from: 0.95, reduced: false) == 0.95)
    #expect(PageLoadingMotion.creep(from: 0.8, reduced: false) < PageLoadingMotion.creepCeiling)
    var motion = PageLoadingMotion()
    #expect(motion.began(progress: 0, reduced: true) == .start(to: PageLoadingMotion.startShare, creep: PageLoadingMotion.startShare))
    #expect(motion.progressed(0.4, reduced: true) == .advance(to: 0.4, creep: 0.4))
  }

  @Test func `an advance that lands behind the creep resumes from where the line is shown`() {
    let resumed = PageLoadingMotion.resumed(presented: 0.45, to: 0.4, creep: creep(0.4), reduced: false)
    #expect(resumed.to == 0.45)
    #expect(resumed.creep == creep(0.45))
    #expect(PageLoadingMotion.resumed(presented: 0.2, to: 0.4, creep: creep(0.4), reduced: false) == (to: 0.4, creep: creep(0.4)))
  }

  @Test func `bad estimates from WebKit are clamped`() {
    var motion = PageLoadingMotion()
    _ = motion.began(progress: .nan, reduced: false)
    #expect(motion.target == PageLoadingMotion.startShare)
    #expect(motion.progressed(7, reduced: false) == .advance(to: 1, creep: 1))
  }

  @Test func `canResume carries on during the finish sweep and starts fresh once full or fading`() {
    #expect(PageLoadingMotion.canResume(now: 10.05, fadeBegins: 10.26, presented: 0.65) == true)
    #expect(PageLoadingMotion.canResume(now: 10.20, fadeBegins: 10.26, presented: 1.0) == false)
    #expect(PageLoadingMotion.canResume(now: 10.26, fadeBegins: 10.26, presented: 0.5) == false)
    #expect(PageLoadingMotion.canResume(now: 10.30, fadeBegins: 10.26, presented: 0.5) == false)
  }

  @Test func `syncTarget raises target to the resumed position so lower progress ticks do not retrigger advances`() {
    var motion = PageLoadingMotion()
    _ = motion.began(progress: 0.2, reduced: false)
    _ = motion.ended()
    _ = motion.began(progress: 0.1, reduced: false)
    motion.syncTarget(to: 0.65)
    #expect(motion.target == 0.65)
    #expect(motion.progressed(0.3, reduced: false) == nil)
    #expect(motion.progressed(0.65, reduced: false) == nil)
    #expect(motion.progressed(0.8, reduced: false) == .advance(to: 0.8, creep: creep(0.8)))
  }

  @Test func `the easing curves run from 0 to 1 monotonically and clamp bad inputs`() {
    for curve in [PageLoadingCurve.easeOut, PageLoadingCurve.creep] {
      #expect(curve.value(at: -1) == 0)
      #expect(curve.value(at: 0) == 0)
      #expect(curve.value(at: .nan) == 0)
      #expect(curve.value(at: 1) == 1)
      #expect(curve.value(at: 2) == 1)
      var previous = 0.0
      for step in 1...20 {
        let current = curve.value(at: Double(step) / 20)
        #expect(current >= previous)
        previous = current
      }
    }
    #expect(PageLoadingCurve.easeOut.value(at: 0.5) > 0.8)
  }

  @Test func `fill track evaluates travel, creep, snap and finish without depending on CALayer presentation`() {
    let start = PageLoadingFillTrack.moving(from: 0, to: 0.08, end: creep(0.08), lead: 0.22, creep: 7, startedAt: 100)
    #expect(start.fill(at: 100) == 0)
    let midTravel = start.fill(at: 100.11)
    #expect(midTravel > 0 && midTravel < 0.08)
    #expect(abs(start.fill(at: 100.22) - 0.08) < 1e-6)
    let midCreep = start.fill(at: 102)
    #expect(midCreep > 0.08 && midCreep < creep(0.08))
    #expect(abs(start.fill(at: 110) - creep(0.08)) < 1e-6)

    let snapped = PageLoadingFillTrack.moving(from: 0.42, to: 0.42, end: creep(0.42), lead: 0, creep: 7, startedAt: 200)
    #expect(snapped.fill(at: 200) == 0.42)
    #expect(snapped.fill(at: 201) > 0.42)
    #expect(abs(snapped.fill(at: 207) - creep(0.42)) < 1e-6)

    let finishing = PageLoadingFillTrack.finishing(from: 0.4, duration: 0.14, startedAt: 300)
    #expect(finishing.fill(at: 300) == 0.4)
    let midFinish = finishing.fill(at: 300.05)
    #expect(midFinish > 0.4 && midFinish < 1)
    #expect(finishing.fill(at: 300.14) == 1)
  }

  @Test func `rebinding from a loading live tab to a non-live page hides and resets the loading line immediately`() {
    final class FakeWebView {}
    let liveWebView = FakeWebView()
    var binding = PageLoadingBinding()

    #expect(
      binding.attach(liveWebView, hasObservers: false, loading: true, progress: 0.35)
        == .attach(.snap(fill: 0.35, creep: creep(0.35)))
    )
    #expect(binding.motion.phase == .loading)
    #expect(binding.motion.target == 0.35)
    #expect(binding.source === liveWebView)

    binding.detachSource()
    #expect(binding.attach(nil, hasObservers: false, loading: false, progress: 0) == .detach(.rest(fill: 0, shown: false)))
    #expect(binding.motion.phase == .idle)
    #expect(binding.motion.target == 0)
    #expect(binding.source == nil)

    _ = binding.attach(liveWebView, hasObservers: false, loading: true, progress: 0.5)
    _ = binding.motion.ended()
    #expect(binding.motion.phase == .finishing)
    binding.detachSource()
    #expect(binding.attach(nil, hasObservers: false, loading: false, progress: 0) == .detach(.rest(fill: 0, shown: false)))
    #expect(binding.motion.phase == .idle)
    #expect(binding.motion.target == 0)
  }

  @Test func `discarding a live tab webView resets the line while re-observing the same live webView stays unchanged`() {
    final class FakeWebView {}
    let first = FakeWebView()
    let second = FakeWebView()
    var binding = PageLoadingBinding()

    #expect(
      binding.attach(first, hasObservers: false, loading: true, progress: 0.25)
        == .attach(.snap(fill: 0.25, creep: creep(0.25)))
    )
    #expect(binding.attach(first, hasObservers: true, loading: true, progress: 0.8) == .unchanged)
    #expect(binding.motion.target == 0.25)

    #expect(binding.attach(nil, hasObservers: true, loading: false, progress: 0) == .detach(.rest(fill: 0, shown: false)))
    #expect(binding.motion.phase == .idle)
    #expect(binding.source == nil)

    #expect(
      binding.attach(second, hasObservers: false, loading: false, progress: 1)
        == .attach(.rest(fill: 0, shown: false))
    )
    #expect(binding.source === second)
  }

  @Test func `visible strip layout starts past the corner clip so the 8 percent sliver stays visible on narrow folded pills`() {
    let thickness = 8.0 / 3.0
    let narrowPill = PageLoadingStripLayout.visible(width: 70, height: 30, cornerRadius: 15, thickness: thickness)
    let cornerClip = 15 - (2 * 15 * thickness - thickness * thickness).squareRoot()
    #expect(abs(narrowPill.x - cornerClip) < 1e-6)
    #expect(abs(narrowPill.width - (70 - 2 * cornerClip)) < 1e-6)
    let startRightEdge = narrowPill.x + narrowPill.width * PageLoadingMotion.startShare
    #expect(startRightEdge > cornerClip + 4)
    #expect(abs((narrowPill.x + narrowPill.width) - (70 - cornerClip)) < 1e-6)

    let square = PageLoadingStripLayout.visible(width: 70, height: 30, cornerRadius: 0, thickness: thickness)
    #expect(square == PageLoadingStripLayout(x: 0, width: 70))

    let shallowCorner = PageLoadingStripLayout.visible(width: 70, height: 30, cornerRadius: 2, thickness: thickness)
    #expect(shallowCorner == PageLoadingStripLayout(x: 0, width: 70))

    let empty = PageLoadingStripLayout.visible(width: 0, height: 30, cornerRadius: 15, thickness: thickness)
    #expect(empty == PageLoadingStripLayout(x: 0, width: 0))
  }

  @Test func `toggling Reduce Motion settles a running finish sweep immediately and toggles loading creep cleanly`() {
    var motion = PageLoadingMotion()
    #expect(motion.reduceMotionChanged(reduced: true, presented: 0) == nil)

    _ = motion.began(progress: 0.2, reduced: false)
    _ = motion.progressed(0.4, reduced: false)
    #expect(motion.reduceMotionChanged(reduced: true, presented: 0.52) == .settle(fill: 0.52))
    #expect(motion.target == 0.52)
    #expect(motion.reduceMotionChanged(reduced: false, presented: 0.52) == .resumeCreep(from: 0.52, creep: creep(0.52)))

    _ = motion.ended()
    #expect(motion.phase == .finishing)
    #expect(motion.reduceMotionChanged(reduced: false, presented: 0.7) == nil)
    #expect(motion.reduceMotionChanged(reduced: true, presented: 0.7) == .settleFinish)
    #expect(motion.phase == .finishing)
    motion.faded()
    #expect(motion.phase == .idle)
  }
}
