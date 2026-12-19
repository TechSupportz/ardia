import ArdiaBrowser
import CoreGraphics
import Testing

struct VideoGestureMathTests {
  @Test func theLeftAndRightFifthsAreSidesAndTheMiddleIsNeither() {
    #expect(VideoGestureMath.side(100, width: 1000) == .start)
    #expect(VideoGestureMath.side(500, width: 1000) == .middle)
    #expect(VideoGestureMath.side(900, width: 1000) == .end)
  }

  @Test func aSwipeUpRaisesTheLevelAndItStaysBetweenEmptyAndFull() {
    #expect(abs(VideoGestureMath.level(from: 0.5, travelled: 200, height: 1000) - 0.75) < 0.001)
    #expect(VideoGestureMath.level(from: 0.9, travelled: 5000, height: 1000) == 1)
    #expect(VideoGestureMath.level(from: 0.1, travelled: -5000, height: 1000) == 0)
  }

  @Test func aFullWidthDragSeeksAtMostThreeMinutesAndStaysInsideTheVideo() {
    #expect(VideoGestureMath.seekSpan(3600) == 180)
    #expect(VideoGestureMath.seekSpan(10) == 30)
    #expect(abs(VideoGestureMath.seekTarget(from: 100, duration: 3600, travelled: 500, width: 1000) - 190) < 0.001)
    #expect(VideoGestureMath.seekTarget(from: 5, duration: 3600, travelled: -1000, width: 1000) == 0)
    #expect(VideoGestureMath.seekTarget(from: 9, duration: 10, travelled: 1000, width: 1000) == 10)
  }

  @Test func timesReadAsMinutesOrHours() {
    #expect(VideoGestureMath.time(7.2) == "0:07")
    #expect(VideoGestureMath.time(245) == "4:05")
    #expect(VideoGestureMath.time(3661) == "1:01:01")
    #expect(VideoGestureMath.change(-15) == "−0:15")
  }

  @Test func onlyAPlayerThatFillsItsWindowCountsAsFullScreen() {
    let window = CGRect(x: 0, y: 0, width: 402, height: 874)
    #expect(VideoGestureMath.fillsWindow(frame: window, window: window))
    #expect(VideoGestureMath.fillsWindow(frame: CGRect(x: 0, y: 0, width: 401, height: 873), window: window))
    #expect(!VideoGestureMath.fillsWindow(frame: CGRect(x: 16, y: 120, width: 370, height: 208), window: window))
    #expect(!VideoGestureMath.fillsWindow(frame: window, window: .zero))
  }
}
