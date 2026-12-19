import ArdiaBrowser
import ExpoModulesCore
import Observation
import QuartzCore
import UIKit
import WebKit

extension Notification.Name {
  static let ardiaPageOpened = Notification.Name("ArdiaPhonePageOpened")
}

final class PageLoadingLineView: ExpoView {
  static let thickness: CGFloat = 8.0 / 3.0
  private static let fillKey = "fill"
  private static let fadeKey = "fade"

  var pageID: String? {
    didSet { if pageID != oldValue { MainActor.assumeIsolated { rebind() } } }
  }
  var color: UIColor = .tintColor {
    didSet { paint() }
  }
  var cornerRadius: CGFloat = 0 {
    didSet { if cornerRadius != oldValue { setNeedsLayout() } }
  }

  private let bar = CALayer()
  private var binding = PageLoadingBinding()
  private var track: PageLoadingFillTrack = .rest(0)
  private weak var page: WebTab?
  private var webViewWatch: [NSKeyValueObservation] = []
  private var watchGeneration = 0
  private var fadeGeneration = 0
  private var fadeBegins: CFTimeInterval = 0
  private var openedWatch: NSObjectProtocol?
  private var reduceMotionWatch: NSObjectProtocol?

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    isUserInteractionEnabled = false
    accessibilityElementsHidden = true
    layer.masksToBounds = true
    layer.cornerCurve = .continuous
    bar.anchorPoint = CGPoint(x: 0, y: 0.5)
    bar.opacity = 0
    bar.transform = CATransform3DMakeScale(0, 1, 1)
    layer.addSublayer(bar)
    paint()
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: PageLoadingLineView, _: UITraitCollection) in
      view.paint()
    }
    reduceMotionWatch = NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.reduceMotionChanged() }
    }
  }

  deinit {
    if let openedWatch { NotificationCenter.default.removeObserver(openedWatch) }
    if let reduceMotionWatch { NotificationCenter.default.removeObserver(reduceMotionWatch) }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let radius = min(cornerRadius, min(bounds.width, bounds.height) / 2)
    let strip = PageLoadingStripLayout.visible(
      width: Double(bounds.width),
      height: Double(bounds.height),
      cornerRadius: Double(radius),
      thickness: Double(Self.thickness)
    )
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.cornerRadius = radius
    bar.bounds = CGRect(x: 0, y: 0, width: CGFloat(strip.width), height: Self.thickness)
    bar.position = CGPoint(x: CGFloat(strip.x), y: bounds.height - Self.thickness / 2)
    CATransaction.commit()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    MainActor.assumeIsolated { rebind() }
  }

  private func paint() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    bar.backgroundColor = color.resolvedColor(with: traitCollection).cgColor
    CATransaction.commit()
  }

  @MainActor
  private func rebind() {
    watchGeneration += 1
    webViewWatch = []
    binding.detachSource()
    page = nil
    if let openedWatch {
      NotificationCenter.default.removeObserver(openedWatch)
      self.openedWatch = nil
    }
    guard window != nil, let pageID else {
      apply(binding.motion.show(loading: false, progress: 0, reduced: reduced))
      return
    }
    guard let page = PhonePages.shared.page(pageID) else {
      apply(binding.motion.show(loading: false, progress: 0, reduced: reduced))
      openedWatch = NotificationCenter.default.addObserver(forName: .ardiaPageOpened, object: nil, queue: .main) { [weak self] note in
        guard (note.userInfo?["pageId"] as? String) == pageID else { return }
        MainActor.assumeIsolated { self?.rebind() }
      }
      return
    }
    self.page = page
    watch(page, generation: watchGeneration)
  }

  @MainActor
  private func watch(_ page: WebTab, generation: Int) {
    let webView = withObservationTracking {
      page.webView
    } onChange: { [weak self, weak page] in
      Task { @MainActor [weak self, weak page] in
        guard let self, self.watchGeneration == generation, let page, self.page === page else { return }
        self.watch(page, generation: generation)
      }
    }
    attach(webView)
  }

  @MainActor
  private func attach(_ webView: WKWebView?) {
    switch binding.attach(
      webView,
      hasObservers: !webViewWatch.isEmpty,
      loading: webView?.isLoading ?? false,
      progress: webView?.estimatedProgress ?? 0,
      reduced: reduced
    ) {
    case .unchanged:
      return
    case .detach(let step):
      webViewWatch = []
      apply(step)
    case .attach(let step):
      webViewWatch = []
      apply(step)
      guard let webView else { return }
      webViewWatch = [
        webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
          MainActor.assumeIsolated { self?.loadingChanged(view) }
        },
        webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
          MainActor.assumeIsolated { self?.progressChanged(view) }
        },
      ]
    }
  }

  @MainActor
  private func loadingChanged(_ webView: WKWebView) {
    guard binding.source === webView else { return }
    apply(webView.isLoading ? binding.motion.began(progress: webView.estimatedProgress, reduced: reduced) : binding.motion.ended())
  }

  @MainActor
  private func progressChanged(_ webView: WKWebView) {
    guard binding.source === webView, webView.isLoading else { return }
    apply(binding.motion.progressed(webView.estimatedProgress, reduced: reduced))
  }

  @MainActor
  private func reduceMotionChanged() {
    let now = CACurrentMediaTime()
    let shown = track.fill(at: now)
    switch binding.motion.reduceMotionChanged(reduced: reduced, presented: shown) {
    case nil:
      return
    case .settle(let fill):
      bar.removeAnimation(forKey: Self.fillKey)
      setModel(fill: fill, opacity: 1)
      track = .rest(fill)
    case .resumeCreep(let from, let creep):
      fill(from: from, to: from, creep: creep, lead: 0, at: now)
    case .settleFinish:
      bar.removeAnimation(forKey: Self.fillKey)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      bar.transform = CATransform3DMakeScale(1, 1, 1)
      CATransaction.commit()
      track = .rest(1)
    }
  }

  private var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

  @MainActor
  private func apply(_ step: PageLoadingMotion.Step?) {
    guard let step else { return }
    let timing = PageLoadingTiming.standard
    let now = CACurrentMediaTime()
    switch step {
    case .rest(let fill, let shown):
      fadeGeneration += 1
      bar.removeAllAnimations()
      setModel(fill: fill, opacity: shown ? 1 : 0)
      track = .rest(fill)
    case .snap(let at, let creep):
      fadeGeneration += 1
      bar.removeAllAnimations()
      setModel(fill: at, opacity: 1)
      fill(from: at, to: at, creep: creep, lead: 0, at: now)
    case .start(let to, let creep):
      fadeGeneration += 1
      bar.removeAllAnimations()
      setModel(fill: 0, opacity: 1)
      fill(from: 0, to: to, creep: creep, lead: timing.start, at: now)
    case .advance(let to, let creep):
      advance(to: to, creep: creep, timing, from: track.fill(at: now), at: now)
    case .resume(let to, let creep):
      let shown = track.fill(at: now)
      guard PageLoadingMotion.canResume(now: now, fadeBegins: fadeBegins, presented: shown) else {
        return apply(.start(to: to, creep: creep))
      }
      fadeGeneration += 1
      bar.removeAnimation(forKey: Self.fadeKey)
      binding.motion.syncTarget(to: shown)
      setModel(fill: shown, opacity: 1)
      advance(to: to, creep: creep, timing, from: shown, at: now)
    case .finish:
      finish(timing, at: now)
    }
  }

  private func advance(to: Double, creep: Double, _ timing: PageLoadingTiming, from shown: Double, at now: CFTimeInterval) {
    let resumed = PageLoadingMotion.resumed(presented: shown, to: to, creep: creep, reduced: reduced)
    fill(from: shown, to: resumed.to, creep: resumed.creep, lead: timing.advance, at: now)
  }

  private func setModel(fill: Double, opacity: Float) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    bar.transform = CATransform3DMakeScale(CGFloat(fill), 1, 1)
    bar.opacity = opacity
    CATransaction.commit()
  }

  private func fill(from: Double, to: Double, creep: Double, lead: Double, at now: CFTimeInterval) {
    let end = max(creep, to)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    bar.transform = CATransform3DMakeScale(CGFloat(end), 1, 1)
    CATransaction.commit()
    guard !reduced, end > from else {
      bar.removeAnimation(forKey: Self.fillKey)
      track = .rest(end)
      return
    }
    let travels = to > from && lead > 0
    let creeps = end > to
    let creepDuration = creeps ? PageLoadingTiming.standard.creep : 0
    let leadDuration = travels ? lead : 0
    let total = leadDuration + creepDuration
    if travels, creeps {
      let animation = CAKeyframeAnimation(keyPath: "transform.scale.x")
      animation.values = [from, to, end]
      animation.keyTimes = [0, NSNumber(value: leadDuration / total), 1]
      animation.timingFunctions = [Self.easeOut, Self.creepCurve]
      animation.duration = total
      animation.isRemovedOnCompletion = true
      bar.add(animation, forKey: Self.fillKey)
    } else {
      let animation = CABasicAnimation(keyPath: "transform.scale.x")
      animation.fromValue = from
      animation.toValue = end
      animation.duration = total
      animation.timingFunction = travels ? Self.easeOut : Self.creepCurve
      animation.isRemovedOnCompletion = true
      bar.add(animation, forKey: Self.fillKey)
    }
    track = .moving(from: from, to: travels ? to : from, end: end, lead: leadDuration, creep: creepDuration, startedAt: now)
  }

  @MainActor
  private func finish(_ timing: PageLoadingTiming, at now: CFTimeInterval) {
    fadeGeneration += 1
    let generation = fadeGeneration
    let from = track.fill(at: now)
    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.fadeGeneration == generation else { return }
        self.binding.motion.faded()
        self.setModel(fill: 0, opacity: 0)
        self.track = .rest(0)
      }
    }
    CATransaction.setDisableActions(true)
    bar.transform = CATransform3DMakeScale(1, 1, 1)
    bar.opacity = 0
    if !reduced, from < 1 {
      let fill = CABasicAnimation(keyPath: "transform.scale.x")
      fill.fromValue = from
      fill.toValue = 1
      fill.duration = timing.finish
      fill.timingFunction = Self.easeOut
      bar.add(fill, forKey: Self.fillKey)
      track = .finishing(from: from, duration: timing.finish, startedAt: now)
    } else {
      bar.removeAnimation(forKey: Self.fillKey)
      track = .rest(1)
    }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1
    fade.toValue = 0
    let fadeDelay = reduced ? 0 : (from < 1 ? timing.finish : 0) + timing.hold
    fadeBegins = now + fadeDelay
    fade.beginTime = bar.convertTime(now, from: nil) + fadeDelay
    fade.duration = timing.fade
    fade.fillMode = .backwards
    fade.timingFunction = Self.easeOut
    bar.add(fade, forKey: Self.fadeKey)
    CATransaction.commit()
  }

  private static func timingFunction(_ curve: PageLoadingCurve) -> CAMediaTimingFunction {
    CAMediaTimingFunction(controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2))
  }

  private static let easeOut = timingFunction(.easeOut)
  private static let creepCurve = timingFunction(.creep)
}

public final class PageLoadingModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ArdiaPhonePageLoading")

    View(PageLoadingLineView.self) {
      Prop("pageId") { (view: PageLoadingLineView, value: String?) in
        view.pageID = value
      }
      Prop("color") { (view: PageLoadingLineView, value: UIColor?) in
        view.color = value ?? .tintColor
      }
      Prop("cornerRadius") { (view: PageLoadingLineView, value: Double?) in
        view.cornerRadius = CGFloat(max(value ?? 0, 0))
      }
    }
  }
}
