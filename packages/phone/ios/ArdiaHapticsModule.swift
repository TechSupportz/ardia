import ExpoModulesCore
import QuartzCore
import UIKit

public final class ArdiaHapticsModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ArdiaPhoneHaptics")

    Function("fire") { (name: String, sentAt: Double?, via: String?) in
      HapticVoice.strike(name, sentAt: sentAt, via: via ?? "rn")
    }

    Function("prepare") { (name: String) in
      HapticVoice.ready(name)
    }

    Function("voice") { () -> HapticVoice in
      HapticVoice.shared
    }

    Class(HapticVoice.self) {
      Function("fire") { (_: HapticVoice, name: String, sentAt: Double?, via: String?) in
        HapticVoice.strike(name, sentAt: sentAt, via: via ?? "ui")
      }

      Function("prepare") { (_: HapticVoice, name: String) in
        HapticVoice.ready(name)
      }
    }
  }
}

public final class HapticVoice: SharedObject {
  static let shared = HapticVoice()

  static func strike(_ name: String, sentAt: Double?, via: String) {
    guard let event = HapticEvent(rawValue: name) else { return }
    let calledOnMain = Thread.isMainThread
    onMain { HapticEngine.shared.fire(event, calledOnMain: calledOnMain, sentAt: sentAt, via: via) }
  }

  static func ready(_ name: String) {
    guard let event = HapticEvent(rawValue: name) else { return }
    onMain { HapticEngine.shared.prepare(event) }
  }
}

enum HapticEvent: String, CaseIterable {
  case detent
  case thresholdArm
  case thresholdDisarm
  case land
  case lift
  case success
  case warning
  case error
}

@MainActor
final class HapticEngine {
  static let shared = HapticEngine()

  private enum Voice: Hashable {
    case selection
    case impact(UIImpactFeedbackGenerator.FeedbackStyle)
    case notification
  }

  private struct Strike {
    let voice: Voice
    let intensity: CGFloat
    let notification: UINotificationFeedbackGenerator.FeedbackType?
  }

  private weak var anchor: UIView?
  private var generators: [Voice: UIFeedbackGenerator] = [:]
  private let frames = HapticLabFrames()

  private static func strike(for event: HapticEvent) -> Strike {
    switch event {
    case .detent: Strike(voice: .selection, intensity: 1, notification: nil)
    case .thresholdArm: Strike(voice: .impact(.rigid), intensity: 0.7, notification: nil)
    case .thresholdDisarm: Strike(voice: .impact(.soft), intensity: 0.4, notification: nil)
    case .land: Strike(voice: .impact(.light), intensity: 1, notification: nil)
    case .lift: Strike(voice: .impact(.medium), intensity: 0.8, notification: nil)
    case .success: Strike(voice: .notification, intensity: 1, notification: .success)
    case .warning: Strike(voice: .notification, intensity: 1, notification: .warning)
    case .error: Strike(voice: .notification, intensity: 1, notification: .error)
    }
  }

  func prepare(_ event: HapticEvent) {
    generator(for: Self.strike(for: event).voice)?.prepare()
    if PhoneTestBuild.isOn { frames.watch() }
  }

  func fire(_ event: HapticEvent, calledOnMain: Bool, sentAt: Double?, via: String) {
    let strike = Self.strike(for: event)
    guard let generator = generator(for: strike.voice) else { return }
    switch generator {
    case let selection as UISelectionFeedbackGenerator:
      selection.selectionChanged()
    case let impact as UIImpactFeedbackGenerator:
      impact.impactOccurred(intensity: strike.intensity)
    case let notification as UINotificationFeedbackGenerator:
      notification.notificationOccurred(strike.notification ?? .success)
    default:
      break
    }
    generator.prepare()
    if PhoneTestBuild.isOn { frames.log(event: event.rawValue, calledOnMain: calledOnMain, sentAt: sentAt, via: via) }
  }

  private func generator(for voice: Voice) -> UIFeedbackGenerator? {
    guard let window = Self.window() else { return nil }
    if anchor !== window {
      anchor = window
      generators.removeAll()
    }
    if let made = generators[voice] { return made }
    let made = Self.make(voice, in: window)
    generators[voice] = made
    return made
  }

  private static func make(_ voice: Voice, in window: UIWindow) -> UIFeedbackGenerator {
    switch voice {
    case .selection: return UISelectionFeedbackGenerator(view: window)
    case .impact(let style): return UIImpactFeedbackGenerator(style: style, view: window)
    case .notification: return UINotificationFeedbackGenerator(view: window)
    }
  }

  private static func window() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    return windows.first { $0.isKeyWindow } ?? windows.first
  }
}

@MainActor
final class HapticLabFrames: NSObject {
  private var link: CADisplayLink?
  private var frame = 0
  private var vsync: CFTimeInterval = 0
  private var nextVsync: CFTimeInterval = 0
  private var lastUse: CFTimeInterval = 0
  private static let idleAfter: CFTimeInterval = 3

  func watch() {
    lastUse = CACurrentMediaTime()
    if link == nil {
      let made = CADisplayLink(target: self, selector: #selector(tick(_:)))
      made.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
      made.add(to: .main, forMode: .common)
      link = made
    }
  }

  func log(event: String, calledOnMain: Bool, sentAt: Double?, via: String) {
    watch()
    let now = CACurrentMediaTime()
    let lag = sentAt.map { Date().timeIntervalSince1970 * 1000 - $0 } ?? -1
    NSLog(
      "PAGELAB haptic %@ via=%@ main=%d lag=%.1fms frame=%d sinceVsync=%.1fms untilNextVsync=%.1fms",
      event, via, calledOnMain ? 1 : 0, lag, frame, (now - vsync) * 1000, (nextVsync - now) * 1000)
  }

  @objc private func tick(_ link: CADisplayLink) {
    frame += 1
    vsync = link.timestamp
    nextVsync = link.targetTimestamp
    if link.timestamp - lastUse > Self.idleAfter {
      link.invalidate()
      self.link = nil
    }
  }
}
