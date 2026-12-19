import CoreGraphics
import Foundation

public struct VideoClock: Equatable, Sendable {
  public var position: Double
  public var duration: Double?
  public var playing: Bool

  public init(position: Double, duration: Double?, playing: Bool) {
    self.position = position
    self.duration = duration
    self.playing = playing
  }
}

public enum VideoGestureMath {
  public enum Side: Equatable, Sendable {
    case start
    case middle
    case end
  }

  public static let edge: Double = 32
  public static let sideShare: Double = 0.4
  public static let verticalTravelShare: Double = 0.8
  public static let shortestSeekSpan: Double = 30
  public static let longestSeekSpan: Double = 180
  public static let dimmest: Double = 0.01

  public static func side(_ x: Double, width: Double) -> Side {
    guard width > 0 else { return .middle }
    if x < width * sideShare { return .start }
    if x > width * (1 - sideShare) { return .end }
    return .middle
  }

  public static func level(from start: Double, travelled: Double, height: Double) -> Double {
    guard height > 0 else { return start }
    return min(1, max(0, start + travelled / (height * verticalTravelShare)))
  }

  public static func seekSpan(_ duration: Double) -> Double {
    min(longestSeekSpan, max(shortestSeekSpan, duration))
  }

  public static func seekTarget(from position: Double, duration: Double, travelled: Double, width: Double) -> Double {
    guard width > 0 else { return position }
    return min(duration, max(0, position + travelled / width * seekSpan(duration)))
  }

  public static func fillsWindow(frame: CGRect, window: CGRect, slack: CGFloat = 2) -> Bool {
    guard window.width > 0, window.height > 0 else { return false }
    return frame.width >= window.width - slack && frame.height >= window.height - slack
  }

  public static func time(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    let hours = whole / 3600, minutes = whole % 3600 / 60, rest = whole % 60
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
  }

  public static func change(_ seconds: Double) -> String {
    (seconds < 0 ? "−" : "+") + time(seconds.magnitude)
  }
}
