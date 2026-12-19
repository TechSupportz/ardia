import ArdiaDesign
import ExpoModulesCore
import SwiftUI
import UIKit

struct SystemGlassShape: Equatable {
  var radius: CGFloat?
  var squareBottom = false
  var concentric = false

  func corners(radius override: CGFloat? = nil, height: CGFloat) -> UICornerConfiguration {
    if override == nil, concentric { return .corners(radius: .containerConcentric(minimum: Double(radius ?? height / 2))) }
    guard let resolved = override ?? radius else { return .capsule() }
    let top = UICornerRadius.fixed(Double(min(resolved, height / 2)))
    return squareBottom ? .uniformEdges(topRadius: top, bottomRadius: .fixed(0)) : .uniformCorners(radius: top)
  }
}

final class SystemGlassView: ExpoView {
  private static let restyleDuration: TimeInterval = 0.3
  private static let incognitoFallbackTint = UIColor(
    red: SystemGlassRules.incognitoFallbackTintRed,
    green: SystemGlassRules.incognitoFallbackTintGreen,
    blue: SystemGlassRules.incognitoFallbackTintBlue,
    alpha: SystemGlassRules.incognitoFallbackTintAlpha
  )

  let glass = UIVisualEffectView(effect: nil)
  var shape = SystemGlassShape() { didSet { if shape != oldValue { setNeedsLayout() } } }
  var incognito = false { didSet { if incognito != oldValue { restyle() } } }
  var dark: Bool? { didSet { if dark != oldValue { restyle() } } }
  var tint: UIColor? { didSet { if tint != oldValue { restyle() } } }
  var interactive = false { didSet { if interactive != oldValue { restyle() } } }
  var backdrop = false { didSet { if backdrop != oldValue { restyle() } } }
  var clear = false { didSet { if clear != oldValue { restyle() } } }
  var shown = true
  var shownMs: Double = 0
  let onInkChange = EventDispatcher()
  private var effectShown = false
  private var materializesOnWindow = false
  private var toldInkDark: Bool?
  private var held: (frame: CGRect, radius: CGFloat)?
  private var emerging: UIViewPropertyAnimator?

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    accessibilityElementsHidden = true
    addSubview(glass)
    restyle()
    glass.contentView.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIView, _: UITraitCollection) in
      self?.tellInk()
    }
  }

  override func mountChildComponentView(_ childComponentView: UIView, index: Int) {
    accessibilityElementsHidden = false
    glass.contentView.insertSubview(childComponentView, at: index)
  }

  override func unmountChildComponentView(_ childComponentView: UIView, index: Int) {
    childComponentView.removeFromSuperview()
    accessibilityElementsHidden = glass.contentView.subviews.isEmpty
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard !isHidden, alpha > 0.01 else { return nil }
    for child in glass.contentView.subviews.reversed() {
      if let hit = child.hitTest(convert(point, to: child), with: event) { return hit }
    }
    return interactive && effectShown && glass.frame.contains(point) ? glass : nil
  }

  private func tellInk() {
    let dark = glass.contentView.traitCollection.userInterfaceStyle == .dark
    guard dark != toldInkDark else { return }
    toldInkDark = dark
    onInkChange(["dark": dark])
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard emerging == nil, held == nil else { return }
    UIView.performWithoutAnimation {
      glass.frame = bounds
      glass.cornerConfiguration = shape.corners(height: bounds.height)
    }
  }

  func propsDidUpdate() {
    guard shown != effectShown else { return }
    effectShown = shown
    guard shownMs > 0 else {
      materializesOnWindow = false
      UIView.performWithoutAnimation { glass.effect = shown ? makeEffect() : nil }
      return
    }
    guard window != nil else {
      materializesOnWindow = true
      return
    }
    materialize()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { tellInk() }
    guard window != nil, materializesOnWindow else { return }
    materializesOnWindow = false
    materialize()
  }

  private func materialize() {
    let effect = effectShown ? makeEffect() : nil
    guard SystemGlassRules.animates(inWindow: window != nil, duration: shownMs / 1000, reduceMotion: UIAccessibility.isReduceMotionEnabled) else {
      UIView.performWithoutAnimation { glass.effect = effect }
      return
    }
    UIView.animate(springDuration: shownMs / 1000, bounce: 0) { [glass] in glass.effect = effect }
  }

  func hold(at frame: CGRect, radius: CGFloat) {
    emerging?.stopAnimation(true)
    emerging = nil
    held = (frame, radius)
    UIView.performWithoutAnimation {
      glass.frame = frame
      glass.cornerConfiguration = shape.corners(radius: radius, height: frame.height)
    }
  }

  func emerge(on timing: Spring) {
    guard held != nil else { return }
    held = nil
    let target = bounds
    let corners = shape.corners(height: target.height)
    let animator = UIViewPropertyAnimator(duration: 0, timingParameters: UISpringTimingParameters(duration: timing.duration, bounce: timing.bounce))
    animator.addAnimations { [glass] in
      glass.frame = target
      glass.cornerConfiguration = corners
    }
    animator.addCompletion { [weak self] _ in
      self?.emerging = nil
      self?.setNeedsLayout()
    }
    emerging = animator
    animator.startAnimation()
  }

  func release() {
    held = nil
    emerging?.stopAnimation(true)
    emerging = nil
    setNeedsLayout()
  }

  private func restyle() {
    glass.overrideUserInterfaceStyle = Self.interfaceStyle(for: SystemGlassRules.appearance(incognito: incognito, dark: dark))
    glass.isUserInteractionEnabled = interactive
    if window != nil { tellInk() }
    guard effectShown else { return }
    let effect = makeEffect()
    guard SystemGlassRules.animates(inWindow: window != nil, duration: Self.restyleDuration, reduceMotion: UIAccessibility.isReduceMotionEnabled) else {
      UIView.performWithoutAnimation { glass.effect = effect }
      return
    }
    UIView.animate(springDuration: Self.restyleDuration, bounce: 0) { [glass] in glass.effect = effect }
  }

  private static func interfaceStyle(for appearance: SystemGlassAppearance) -> UIUserInterfaceStyle {
    switch appearance {
    case .unspecified: return .unspecified
    case .light: return .light
    case .dark: return .dark
    }
  }

  private func makeEffect() -> UIVisualEffect {
    if backdrop { return UIBlurEffect(style: .systemThickMaterial) }
    let effect = UIGlassEffect(style: clear ? .clear : .regular)
    effect.tintColor = SystemGlassRules.usesIncognitoFallbackTint(incognito: incognito, hasExplicitTint: tint != nil, backdrop: backdrop) ? Self.incognitoFallbackTint : tint
    effect.isInteractive = interactive
    return effect
  }
}

public final class SystemGlassModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ArdiaPhoneSystemGlass")

    View(SystemGlassView.self) {
      ViewName("SystemGlass")
      Prop("incognito") { (view: SystemGlassView, value: Bool?) in view.incognito = value ?? false }
      Prop("dark") { (view: SystemGlassView, value: Bool?) in view.dark = value }
      Prop("tint") { (view: SystemGlassView, value: UIColor?) in view.tint = value }
      Prop("interactive") { (view: SystemGlassView, value: Bool?) in view.interactive = value ?? false }
      Prop("backdrop") { (view: SystemGlassView, value: Bool?) in view.backdrop = value ?? false }
      Prop("clear") { (view: SystemGlassView, value: Bool?) in view.clear = value ?? false }
      Prop("radius") { (view: SystemGlassView, value: Double?) in view.shape.radius = value.map { CGFloat($0) } }
      Prop("squareBottom") { (view: SystemGlassView, value: Bool?) in view.shape.squareBottom = value ?? false }
      Prop("concentric") { (view: SystemGlassView, value: Bool?) in view.shape.concentric = value ?? false }
      Events("onInkChange")
      Prop("shown") { (view: SystemGlassView, value: Bool?) in view.shown = value ?? true }
      Prop("shownMs") { (view: SystemGlassView, value: Double?) in view.shownMs = value ?? 0 }
      OnViewDidUpdateProps { (view: SystemGlassView) in
        MainActor.assumeIsolated { view.propsDidUpdate() }
      }
    }
  }
}

extension UIView {
  func firstSystemGlass() -> SystemGlassView? {
    if let glass = self as? SystemGlassView, !glass.backdrop { return glass }
    for child in subviews {
      if let found = child.firstSystemGlass() { return found }
    }
    return nil
  }
}
