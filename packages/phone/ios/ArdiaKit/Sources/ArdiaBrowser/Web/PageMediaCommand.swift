import Foundation

public enum PageMediaCommand: String, CaseIterable, Sendable {
  case play
  case pause
  case skip
  case seek
  case previous
  case next
  case pictureInPicture
  case leavePictureInPicture
  case leave
  case returned
  case keepPlaying
  case depart
  case sync

  public static let skipChoices: [Int] = [10, 15, 30]
  public static let standardSkip = 15

  public static func skipSeconds(_ value: Double?) -> Int? {
    guard let value, let choice = skipChoices.first(where: { Double($0) == value.magnitude }) else { return nil }
    return value < 0 ? -choice : choice
  }

  public static let longestSeek = 7.0 * 24 * 3600

  public static func seekSecond(_ value: Double?) -> Int? {
    guard let value, value.isFinite, value >= 0, value <= longestSeek else { return nil }
    return Int(value.rounded())
  }

  public var carriesGeneration: Bool { self == .depart || self == .returned || self == .pictureInPicture }

  public func script(token: String, seconds: Int?, stamp: Int = 0, clock: Int = PageMediaDeparture.clock(), leftAt: Int = 0, fullscreen: Bool = false) -> String? {
    guard PageMediaMessage.token(token) != nil else { return nil }
    if self == .skip || self == .seek, seconds == nil { return nil }
    let argument = self == .skip || self == .seek || self == .keepPlaying || self == .depart ? String(seconds ?? 0) : "0"
    if fullscreen, stamp <= 0 || ![Self.play, .pause, .skip, .seek].contains(self) { return nil }
    let name = fullscreen ? "fullscreen:\(rawValue)" : rawValue
    let generation = carriesGeneration || fullscreen ? max(stamp, 0) : 0
    let call = "window.\(PageMediaScript.commandName)(\"\(token)\", \"\(name)\", \(argument), \(generation), \(max(clock, 0))\(self == .depart ? ", \(max(leftAt, 0))" : ""))"
    if self == .depart { return "typeof window.\(PageMediaScript.commandName) === \"function\" ? (Number(\(call)) || 0) : 0" }
    return "typeof window.\(PageMediaScript.commandName) === \"function\" && \(call) === true"
  }
}
