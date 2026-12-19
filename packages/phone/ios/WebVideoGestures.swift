import ArdiaBrowser
import AVFoundation
import AVKit
import MediaPlayer
import UIKit

@MainActor
final class WebVideoGestures: NSObject, UIGestureRecognizerDelegate {
  private enum Mode {
    case brightness
    case volume
    case seek
  }

  private static let lookForPlayerTries = 30
  private static let hudLinger: Duration = .milliseconds(700)

  private weak var media: WebMedia?
  private var pageID: String?
  private weak var surface: UIView?
  private var pan: UIPanGestureRecognizer?
  private var doubleTap: UITapGestureRecognizer?
  private var peek: UITapGestureRecognizer?
  private var extras: UIStackView?
  private var shield: UIView?
  private var unlockButton: UIButton?
  private var extrasTask: Task<Void, Never>?

  private var hud: VideoGestureHUD?
  private var volumeView: MPVolumeView?
  private weak var screen: UIScreen?
  private var brightnessBefore: CGFloat?
  private var mode: Mode?
  private var startLevel: Double = 0
  private var seekFrom: VideoClock?
  private var seekTarget: Double = 0
  private var search = 0
  private var hideTask: Task<Void, Never>?

  init(media: WebMedia) {
    self.media = media
  }

  func follow(_ next: String?) {
    guard next != pageID else { return }
    detach()
    pageID = next
    guard next != nil else { return }
    search += 1
    let attempt = search
    Task { @MainActor [weak self] in
      for _ in 0..<Self.lookForPlayerTries {
        guard let self, self.search == attempt, self.pageID != nil else { return }
        if let surface = Self.fullscreenSurface() {
          self.attach(to: surface)
          return
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
      WebMedia.trace("video gestures found no fullscreen player")
    }
  }

  static func fullscreenSurface() -> UIView? {
    func hasPlayer(_ controller: UIViewController?) -> Bool {
      guard let controller else { return false }
      return controller is AVPlayerViewController || controller.children.contains(where: hasPlayer) || hasPlayer(controller.presentedViewController)
    }
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .filter { !$0.isHidden && $0.alpha > 0 && hasPlayer($0.rootViewController) }
    let surfaces = windows.enumerated().compactMap { order, window -> (view: UIView, window: UIWindow, order: Int)? in
      var top = window.rootViewController
      while let presented = top?.presentedViewController { top = presented }
      guard let view = top?.viewIfLoaded, view.window === window else { return nil }
      let frame = view.convert(view.bounds, to: window)
      guard VideoGestureMath.fillsWindow(frame: frame, window: window.bounds) else { return nil }
      return (view, window, order)
    }
    WebMedia.trace("video gestures found \(windows.count) player windows, \(surfaces.count) full screen")
    return surfaces.max { a, b in
      a.window.windowLevel.rawValue != b.window.windowLevel.rawValue ? a.window.windowLevel.rawValue < b.window.windowLevel.rawValue : a.order < b.order
    }?.view
  }

  private func used(_ action: String) {
    guard let pageID else { return }
    media?.videoAssistant(action, pageID: pageID)
  }

  private func attach(to view: UIView) {
    surface = view
    used("opened")
    let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = self
    view.addGestureRecognizer(pan)
    self.pan = pan
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
    doubleTap.numberOfTapsRequired = 2
    doubleTap.delegate = self
    view.addGestureRecognizer(doubleTap)
    self.doubleTap = doubleTap
    let peek = UITapGestureRecognizer(target: self, action: #selector(peeked))
    peek.cancelsTouchesInView = false
    peek.delegate = self
    view.addGestureRecognizer(peek)
    self.peek = peek
    let extras = UIStackView(arrangedSubviews: [
      Self.roundButton("rotate.right", label: "Rotate", target: self, action: #selector(rotateTapped)),
      Self.roundButton("lock.fill", label: "Lock screen", target: self, action: #selector(lockTapped)),
    ])
    extras.axis = .vertical
    extras.spacing = 14
    extras.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(extras)
    NSLayoutConstraint.activate([
      extras.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      extras.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
    self.extras = extras
    showExtras()
    let hud = VideoGestureHUD()
    view.addSubview(hud)
    NSLayoutConstraint.activate([
      hud.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      hud.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
    self.hud = hud
    let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))
    volumeView.alpha = 0.01
    volumeView.isUserInteractionEnabled = false
    view.addSubview(volumeView)
    self.volumeView = volumeView
    screen = view.window?.windowScene?.screen
    brightnessBefore = screen?.brightness
    WebMedia.trace("video gestures attached to \(type(of: view)) in \(String(describing: view.window.map { type(of: $0) }))")
  }

  private func detach() {
    search += 1
    hideTask?.cancel()
    hideTask = nil
    if let pan { pan.view?.removeGestureRecognizer(pan) }
    if let doubleTap { doubleTap.view?.removeGestureRecognizer(doubleTap) }
    if let peek { peek.view?.removeGestureRecognizer(peek) }
    extrasTask?.cancel()
    extras?.removeFromSuperview()
    shield?.removeFromSuperview()
    if VideoOrientationLock.mask != nil { VideoOrientationLock.lock(nil, in: screenScene) }
    peek = nil
    extras = nil
    shield = nil
    unlockButton = nil
    hud?.removeFromSuperview()
    volumeView?.removeFromSuperview()
    if let brightnessBefore, let screen { screen.brightness = brightnessBefore }
    if surface != nil { WebMedia.trace("video gestures detached") }
    pan = nil
    doubleTap = nil
    hud = nil
    volumeView = nil
    screen = nil
    brightnessBefore = nil
    surface = nil
    mode = nil
    seekFrom = nil
  }

  func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    if recognizer === pan { WebMedia.trace("video gesture touch on \(touch.view.map { String(describing: type(of: $0)) } ?? "nothing")") }
    guard let surface, !(touch.view is UISlider), !(touch.view is UIButton) else { return false }
    if recognizer === peek { return true }
    let point = touch.location(in: surface)
    let edge = VideoGestureMath.edge
    let bounds = surface.bounds
    guard point.x > edge, point.x < bounds.width - edge, point.y > edge, point.y < bounds.height - edge else { return false }
    if recognizer === doubleTap { return VideoGestureMath.side(point.x, width: bounds.width) != .middle }
    return true
  }

  func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
    guard recognizer === pan, let pan, let surface else { return recognizer === doubleTap || recognizer === peek }
    let velocity = pan.velocity(in: surface)
    let start = pan.location(in: surface).x - pan.translation(in: surface).x
    mode = nil
    WebMedia.trace("video gesture begins? velocity \(Int(velocity.x)),\(Int(velocity.y)) from x \(Int(start)) of \(Int(surface.bounds.width))")
    if abs(velocity.y) > abs(velocity.x) * 1.2 {
      switch VideoGestureMath.side(start, width: surface.bounds.width) {
      case .start:
        mode = .brightness
        startLevel = Double(screen?.brightness ?? 0.5)
      case .end:
        mode = .volume
        startLevel = Double(AVAudioSession.sharedInstance().outputVolume)
      case .middle:
        return false
      }
      return true
    }
    if abs(velocity.x) > abs(velocity.y) * 1.2, let pageID, let clock = media?.clock(pageID), (clock.duration ?? 0) > 0 {
      mode = .seek
      seekFrom = clock
      seekTarget = clock.position
      return true
    }
    return false
  }

  func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
    guard recognizer !== peek, let surface, let otherView = other.view, other !== pan, other !== doubleTap, other !== peek else { return false }
    return otherView.isDescendant(of: surface) || surface.isDescendant(of: otherView)
  }

  func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
    recognizer === peek || other === peek
  }

  private var screenScene: UIWindowScene? { surface?.window?.windowScene }

  private static func roundButton(_ symbol: String, label: String, target: Any, action: Selector) -> UIButton {
    var configuration = UIButton.Configuration.filled()
    configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
    configuration.baseBackgroundColor = UIColor.black.withAlphaComponent(0.45)
    configuration.baseForegroundColor = .white
    configuration.cornerStyle = .capsule
    let button = UIButton(configuration: configuration)
    button.accessibilityLabel = label
    button.addTarget(target, action: action, for: .touchUpInside)
    NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 44), button.heightAnchor.constraint(equalToConstant: 44)])
    return button
  }

  @objc private func peeked() {
    if shield != nil { flashUnlock() } else { showExtras() }
  }

  private func showExtras() {
    guard let extras else { return }
    extras.superview?.bringSubviewToFront(extras)
    UIView.animate(withDuration: 0.2) { extras.alpha = 1 }
    extrasTask?.cancel()
    extrasTask = Task { @MainActor [weak extras] in
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled else { return }
      UIView.animate(withDuration: 0.25) { extras?.alpha = 0 }
    }
  }

  @objc private func rotateTapped() {
    used("control")
    guard let scene = screenScene else { return }
    let landscape = scene.effectiveGeometry.interfaceOrientation.isLandscape
    let next: UIInterfaceOrientationMask = landscape ? .portrait : .landscapeRight
    VideoOrientationLock.lock(next, in: scene)
    WebMedia.trace("video rotate to \(landscape ? "portrait" : "landscape")")
    showExtras()
  }

  @objc private func lockTapped() {
    used("control")
    guard let surface, shield == nil else { return }
    let shield = UIView(frame: surface.bounds)
    shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    shield.backgroundColor = .clear
    shield.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(flashUnlock)))
    let unlock = Self.roundButton("lock.open.fill", label: "Unlock screen", target: self, action: #selector(unlockTapped))
    unlock.translatesAutoresizingMaskIntoConstraints = false
    shield.addSubview(unlock)
    NSLayoutConstraint.activate([
      unlock.trailingAnchor.constraint(equalTo: shield.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      unlock.centerYAnchor.constraint(equalTo: shield.centerYAnchor),
    ])
    surface.addSubview(shield)
    self.shield = shield
    unlockButton = unlock
    pan?.isEnabled = false
    doubleTap?.isEnabled = false
    extras?.alpha = 0
    flashUnlock()
    WebMedia.trace("video locked")
  }

  @objc private func flashUnlock() {
    guard let unlockButton else { return }
    UIView.animate(withDuration: 0.2) { unlockButton.alpha = 1 }
    extrasTask?.cancel()
    extrasTask = Task { @MainActor [weak unlockButton] in
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      UIView.animate(withDuration: 0.25) { unlockButton?.alpha = 0 }
    }
  }

  @objc private func unlockTapped() {
    used("control")
    shield?.removeFromSuperview()
    shield = nil
    unlockButton = nil
    pan?.isEnabled = true
    doubleTap?.isEnabled = true
    showExtras()
    WebMedia.trace("video unlocked")
  }

  @objc private func panned(_ pan: UIPanGestureRecognizer) {
    guard let surface, let mode else { return }
    let travelled = pan.translation(in: surface)
    switch pan.state {
    case .began, .changed:
      hideTask?.cancel()
      moved(mode, travelled: travelled, in: surface.bounds.size)
    case .ended:
      if mode == .seek { commitSeek() } else { used("gesture") }
      finish()
    case .cancelled, .failed:
      finish()
    default:
      break
    }
  }

  private func moved(_ mode: Mode, travelled: CGPoint, in size: CGSize) {
    switch mode {
    case .brightness:
      let level = VideoGestureMath.level(from: startLevel, travelled: -travelled.y, height: size.height)
      screen?.brightness = CGFloat(max(VideoGestureMath.dimmest, level))
      hud?.show(symbol: "sun.max.fill", title: "\(Int((level * 100).rounded()))%", detail: "Brightness", fraction: level)
    case .volume:
      let level = VideoGestureMath.level(from: startLevel, travelled: -travelled.y, height: size.height)
      volumeSlider()?.setValue(Float(level), animated: false)
      volumeSlider()?.sendActions(for: .valueChanged)
      hud?.show(symbol: level <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", title: "\(Int((level * 100).rounded()))%", detail: "Volume", fraction: level)
    case .seek:
      guard let from = seekFrom, let duration = from.duration else { return }
      seekTarget = VideoGestureMath.seekTarget(from: from.position, duration: duration, travelled: travelled.x, width: size.width)
      hud?.show(
        symbol: seekTarget < from.position ? "backward.fill" : "forward.fill",
        title: "\(VideoGestureMath.time(seekTarget)) / \(VideoGestureMath.time(duration))",
        detail: VideoGestureMath.change(seekTarget - from.position),
        fraction: seekTarget / duration
      )
    }
  }

  private func volumeSlider() -> UISlider? {
    volumeView?.subviews.lazy.compactMap { $0 as? UISlider }.first
  }

  private func commitSeek() {
    guard let pageID, let media else { return }
    let target = seekTarget
    Task { @MainActor in
      let sent = await media.command(pageID, PageMediaCommand.seek.rawValue, seconds: target, fullscreen: true)
      if sent { media.videoAssistant("gesture", pageID: pageID) }
      WebMedia.trace("video gesture seek \(Int(target.rounded())) sent=\(sent)")
    }
  }

  @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
    guard let surface, let pageID, let media else { return }
    let forward: Bool
    switch VideoGestureMath.side(tap.location(in: surface).x, width: surface.bounds.width) {
    case .start: forward = false
    case .end: forward = true
    case .middle: return
    }
    let skip = media.settings.skipSeconds
    hideTask?.cancel()
    hud?.show(symbol: forward ? "goforward.\(skip)" : "gobackward.\(skip)", title: "\(skip)s", detail: nil, fraction: nil)
    lingerThenHide()
    Task { @MainActor in
      let sent = await media.command(pageID, PageMediaCommand.skip.rawValue, seconds: Double(forward ? skip : -skip), fullscreen: true)
      if sent { media.videoAssistant("gesture", pageID: pageID) }
      WebMedia.trace("video gesture skip \(forward ? "+" : "-")\(skip) sent=\(sent)")
    }
  }

  private func finish() {
    if mode != nil { lingerThenHide() }
    mode = nil
    seekFrom = nil
  }

  private func lingerThenHide() {
    hideTask?.cancel()
    hideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.hudLinger)
      guard !Task.isCancelled else { return }
      self?.hud?.hide()
    }
  }
}

final class VideoGestureHUD: UIVisualEffectView {
  private let symbol = UIImageView()
  private let title = UILabel()
  private let detail = UILabel()
  private let bar = UIProgressView(progressViewStyle: .default)

  init() {
    super.init(effect: UIBlurEffect(style: .systemThinMaterialDark))
    translatesAutoresizingMaskIntoConstraints = false
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    layer.cornerRadius = 20
    layer.cornerCurve = .continuous
    clipsToBounds = true
    alpha = 0
    symbol.tintColor = .white
    symbol.contentMode = .scaleAspectFit
    symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold)
    title.font = .monospacedDigitSystemFont(ofSize: 20, weight: .bold)
    title.textColor = .white
    title.textAlignment = .center
    detail.font = .systemFont(ofSize: 14, weight: .medium)
    detail.textColor = UIColor.white.withAlphaComponent(0.8)
    detail.textAlignment = .center
    bar.progressTintColor = .white
    bar.trackTintColor = UIColor.white.withAlphaComponent(0.3)
    let stack = UIStackView(arrangedSubviews: [symbol, title, detail, bar])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
      stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
      bar.widthAnchor.constraint(equalToConstant: 160),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func show(symbol name: String, title text: String, detail line: String?, fraction: Double?) {
    symbol.image = UIImage(systemName: name)
    title.text = text
    detail.text = line
    detail.isHidden = line == nil
    bar.isHidden = fraction == nil
    if let fraction { bar.progress = Float(min(1, max(0, fraction))) }
    superview?.bringSubviewToFront(self)
    alpha = 1
  }

  func hide() {
    UIView.animate(withDuration: 0.2) { self.alpha = 0 }
  }
}
