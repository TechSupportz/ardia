import ArdiaDesign
import SwiftUI
import UIKit

struct StageAnchor: Equatable {
  var id: String
  var frame: CGRect
  var style: UIUserInterfaceStyle
}

struct StageFace {
  let anchor: StageAnchor
  let image: UIImage

  func fits(_ other: StageAnchor) -> Bool {
    anchor.id == other.id && anchor.style == other.style
      && abs(anchor.frame.width - other.frame.width) < 1 && abs(anchor.frame.height - other.frame.height) < 1
  }

  @MainActor
  func makeView() -> UIView {
    let face = UIImageView(image: image)
    face.frame = CGRect(origin: .zero, size: anchor.frame.size)
    face.isUserInteractionEnabled = false
    return face
  }
}

extension SearchStageView {
  func resolveAnchor() -> StageAnchor? {
    guard let id = anchorNativeId, let root = window, let view = Self.find(nativeId: id, in: root), view.window != nil else { return nil }
    let frame = view.convert(view.bounds, to: nil)
    let visibleBounds = bounds.isEmpty ? root.bounds : convert(bounds, to: nil)
    guard stageAnchorIsOnscreen(frame, in: visibleBounds) else { return nil }
    return StageAnchor(id: id, frame: frame, style: view.traitCollection.userInterfaceStyle)
  }

  var anchorMissReason: String {
    guard let id = anchorNativeId else { return "noAnchorId" }
    guard let root = window else { return "noWindow" }
    guard let view = Self.find(nativeId: id, in: root) else { return "anchorNotFound" }
    guard view.window != nil else { return "anchorOffWindow" }
    let frame = view.convert(view.bounds, to: nil)
    guard !frame.isEmpty else { return "anchorEmpty" }
    let visibleBounds = bounds.isEmpty ? root.bounds : convert(bounds, to: nil)
    if !stageAnchorIsOnscreen(frame, in: visibleBounds) { return "anchorOffscreen" }
    return "anchorEmpty"
  }

  func renderFace(of anchor: StageAnchor) -> StageFace? {
    guard let root = window, let view = Self.find(nativeId: faceNativeId ?? anchor.id, in: root), view.bounds.width > 0, view.bounds.height > 0 else { return nil }
    let size = anchor.frame.size
    let origin = view.convert(view.bounds, to: nil).origin
    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = false
    let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      let at = CGRect(x: origin.x - anchor.frame.minX, y: origin.y - anchor.frame.minY, width: view.bounds.width, height: view.bounds.height)
      UIGraphicsGetCurrentContext().map { context in
        context.translateBy(x: at.minX, y: at.minY)
        view.layer.render(in: context)
      }
    }
    return StageFace(anchor: anchor, image: image)
  }

  func renderPieces(of anchor: StageAnchor) -> (rest: UIView?, words: StageWords?) {
    guard let root = window, let faceView = Self.find(nativeId: faceNativeId ?? anchor.id, in: root) else { return (nil, nil) }
    var paragraphs: [UIView] = []
    Self.collectParagraphs(in: faceView, into: &paragraphs)
    let words = paragraphs.first.flatMap(renderWords(of:))
    let hidden = words == nil ? [] : paragraphs.filter { Self.text(of: $0)?.string == words?.text && !$0.layer.isHidden }
    hidden.forEach { $0.layer.isHidden = true }
    let rest = renderFace(of: anchor)?.makeView()
    hidden.forEach { $0.layer.isHidden = false }
    return (rest, words)
  }

  private func renderWords(of paragraph: UIView) -> StageWords? {
    guard let text = Self.text(of: paragraph), text.length > 0 else { return nil }
    let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
    let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    let bounds = paragraph.bounds
    let width = min(ceil(text.size().width), bounds.width)
    guard let font, width > 0, bounds.height > 0 else { return nil }
    let leading: CGFloat = switch style?.alignment {
    case .center: (bounds.width - width) / 2
    case .right: bounds.width - width
    default: 0
    }
    let size = CGSize(width: width, height: bounds.height)
    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = false
    format.scale = (window?.screen.scale ?? 3) * Self.wordsSharpness
    let single = NSMutableAttributedString(attributedString: text)
    let wordStyle = NSMutableParagraphStyle()
    wordStyle.lineBreakMode = style?.lineBreakMode ?? .byWordWrapping
    single.addAttribute(.paragraphStyle, value: wordStyle, range: NSRange(location: 0, length: single.length))
    let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      single.draw(with: CGRect(origin: .zero, size: CGSize(width: width + 1, height: bounds.height)), options: [.usesLineFragmentOrigin], context: nil)
    }
    let shown = convert(paragraph.convert(bounds, to: nil), from: nil)
    let frame = CGRect(x: shown.minX + leading, y: shown.minY, width: width, height: shown.height)
    return StageWords(image: image, text: text.string, size: size, frame: frame, pointSize: font.pointSize)
  }

  private static func text(of view: UIView) -> NSAttributedString? {
    guard NSStringFromClass(type(of: view)).contains("Paragraph"), view.responds(to: NSSelectorFromString("attributedText")) else { return nil }
    return view.value(forKey: "attributedText") as? NSAttributedString
  }

  private static func collectParagraphs(in view: UIView, into found: inout [UIView]) {
    guard !view.isHidden, view.alpha > 0.01 else { return }
    if let text = text(of: view), !text.string.trimmingCharacters(in: .whitespaces).isEmpty { found.append(view) }
    for child in view.subviews { collectParagraphs(in: child, into: &found) }
  }

  private static let wordsSharpness: CGFloat = 1.5

  var reduceMotionNow: Bool { reduceMotion }
  var isPresentedAndOpen: Bool { isShown && !isClosing }

  var stageField: CompletingFieldView? {
    guard let id = focusNativeId, let field = Self.find(nativeId: id, in: self) as? CompletingFieldView, field.window != nil else { return nil }
    return field
  }

  func focusField() {
    guard focusPending, isPresentedAndOpen, let field = stageField else { return }
    if lead?.hasActiveWords == true {
      field.holdSelection()
      watchFieldEdit(on: field)
    }
    field.focus()
    focusPending = false
    if PhoneTestBuild.isOn { NSLog("PAGELAB time stage focused %.0f", Date().timeIntervalSince1970 * 1000) }
  }

  func holdReveals() {
    let ids: [String?] = travelReveal.shouldHoldFieldReveal ? [revealNativeId, rowsRevealNativeId] : [rowsRevealNativeId]
    for id in ids.compactMap({ $0 }) {
      guard let view = Self.find(nativeId: id, in: self) else { continue }
      UIView.performWithoutAnimation {
        view.layer.removeAllAnimations()
        view.layer.opacity = 0
      }
    }
  }

  func fadeInReveals(from base: CFTimeInterval) {
    if let id = revealNativeId, let field = Self.find(nativeId: id, in: self) {
      UIView.performWithoutAnimation {
        field.layer.removeAllAnimations()
        field.layer.opacity = 1
      }
    }
    let fades: [(String?, CFTimeInterval)] = [(rowsRevealNativeId, Motion.stageRevealRowsDelay)]
    for (id, delay) in fades {
      guard let id, let view = Self.find(nativeId: id, in: self) else { continue }
      view.restartStageOpacityFade(to: 1, after: reduceMotionNow ? 0 : delay, from: base, curve: Motion.stageRevealCurve)
    }
  }

  static func find(nativeId: String, in view: UIView) -> UIView? {
    let selector = NSSelectorFromString("nativeId")
    if view.responds(to: selector), (view.value(forKey: "nativeId") as? String) == nativeId { return view }
    for child in view.subviews {
      if let found = find(nativeId: nativeId, in: child) { return found }
    }
    return nil
  }
}

@MainActor
final class StageMorph {
  let view: StageMorphView
  private(set) var hasFlown = false
  private let corners: StageCorners
  private let startsFromEmergence: Bool
  private var destination: CGRect?
  private var flight: UIViewPropertyAnimator?
  private var folding: [UIViewPropertyAnimator] = []
  private var fades: [UIViewPropertyAnimator] = []

  private static let landedTolerance: CGFloat = 0.17
  private static let contentLeaveShare: Double = 0.5
  private static let faceArrivalShare: Double = 0.3
  private static let offCentreTolerance: CGFloat = 8

  static func landsOffCentre(from start: CGRect, to target: CGRect) -> Bool {
    abs(start.midX - target.midX) > offCentreTolerance
  }
  private static let visiblyLandedWithin: CGFloat = 8

  struct Start {
    var frame: CGRect
    var radius: CGFloat
  }

  var hasDestination: Bool { destination != nil }
  var isShown: Bool { !view.isHidden }

  var shownShape: Start? {
    guard isShown, view.alpha > 0, let shown = view.layer.presentation(), !shown.frame.isEmpty else { return nil }
    return Start(frame: shown.frame, radius: min(view.shownRadius, shown.frame.height / 2))
  }

  var isVisiblyLanded: Bool {
    guard let destination, let shown = view.layer.presentation()?.frame else { return false }
    return Self.gap(between: shown, and: destination) <= Self.visiblyLandedWithin
  }

  var isMoving: Bool {
    guard let flight, flight.isRunning || folding.contains(where: \.isRunning) else { return false }
    guard let destination, let shown = view.layer.presentation()?.frame else { return true }
    return Self.gap(between: shown, and: destination) > Self.landedTolerance
  }

  init(card: CGRect, fieldCenter: CGFloat, corners: StageCorners, of tray: UIView, in stage: UIView, look: StageMorphLook, from start: Start?) {
    self.corners = corners
    startsFromEmergence = start != nil
    let cardFrame = tray.convert(card, to: stage).offsetBy(dx: 0, dy: Self.unfinishedTravel(of: tray))
    let snapshot = tray.resizableSnapshotView(from: card, afterScreenUpdates: false, withCapInsets: .zero)
    view = StageMorphView(look: look, contents: snapshot, cardSize: card.size, fieldCenter: fieldCenter)
    view.shape(to: start?.frame ?? cardFrame, radius: start?.radius ?? corners.panel)
    view.isHidden = true
    stage.addSubview(view)
  }

  @discardableResult
  func fly(to target: CGRect, style: UIUserInterfaceStyle, tint: UIColor? = nil, interactive: Bool = false, carrying face: StageFace?, timing: UITimingCurveProvider, duration: TimeInterval, direct: Bool = false) -> TimeInterval {
    guard !hasFlown else { return 0 }
    hasFlown = true
    destination = target
    appear()
    startFades(over: duration)
    if let face {
      UIView.performWithoutAnimation { view.carry(face.makeView()) }
      fades.append(Self.run(.easeOut(duration: duration * Self.faceArrivalShare), after: duration * (1 - Self.faceArrivalShare)) { [view] in view.faceSlot.alpha = 1 })
    }
    if direct {
      let travel = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
      let landed = corners.anchor(height: target.height)
      travel.addAnimations { [view] in
        view.shape(to: target, radius: landed)
        view.settle(style: style)
        view.tintGlass(tint, interactive: interactive)
      }
      travel.startAnimation()
      flight = travel
      folding = []
      return duration
    }
    let start = view.frame
    let radius = view.radius
    let dropped = CGRect(x: start.minX, y: target.midY - start.height / 2, width: start.width, height: start.height)
    let folded = CGRect(x: start.minX, y: target.midY - target.height / 2, width: start.width, height: target.height)
    let travel = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
    travel.addAnimations { [view] in
      view.shape(to: dropped, radius: radius)
      view.settle(style: style)
      view.tintGlass(tint, interactive: interactive)
    }
    let fold = UIViewPropertyAnimator(duration: Motion.stageFold.settlingDuration, timingParameters: Motion.stageFold.stageTimingParameters)
    let landed = corners.anchor(height: target.height)
    fold.addAnimations { [view] in view.shape(to: folded, radius: landed) }
    let narrow = UIViewPropertyAnimator(duration: Motion.stageWiden.settlingDuration, timingParameters: Motion.stageWiden.stageTimingParameters)
    narrow.addAnimations { [view] in view.shape(to: target, radius: landed) }
    travel.startAnimation()
    fold.startAnimation(afterDelay: Motion.stageFoldLag)
    narrow.startAnimation(afterDelay: Motion.stageFoldLag + Motion.stageFold.time(toReach: Motion.stageFoldBeforeNarrowing))
    flight = travel
    folding = [fold, narrow]
    let narrowing = Motion.stageFoldLag + Motion.stageFold.time(toReach: Motion.stageFoldBeforeNarrowing)
    return max(duration, narrowing + Motion.stageWiden.settlingDuration)
  }

  func vanish() {
    guard !hasFlown else { return }
    hasFlown = true
    appear()
    startFades(over: Motion.stageContentFade.duration * 2)
    flight = Self.run(Motion.stageHandOff) { [view] in view.alpha = 0 }
  }

  func handOff() {
    let fade = Self.run(Motion.stageHandOff) { [view] in view.alpha = 0 }
    fade.addCompletion { [weak self] _ in self?.remove() }
  }

  func remove() {
    folding.forEach { $0.stopAnimation(true) }
    flight?.stopAnimation(true)
    fades.forEach { $0.stopAnimation(true) }
    view.removeFromSuperview()
  }

  func appear() {
    UIView.performWithoutAnimation { view.isHidden = false }
  }

  func restart(fromCard card: CGRect, of tray: UIView, in stage: UIView) {
    guard !hasFlown, !startsFromEmergence else { return }
    let frame = Self.shownCard(card, of: tray, in: stage)
    guard !frame.isEmpty else { return }
    UIView.performWithoutAnimation { view.shape(to: frame, radius: min(view.radius, frame.height / 2)) }
  }

  private static func shownCard(_ card: CGRect, of tray: UIView, in stage: UIView) -> CGRect {
    let shown = (tray.layer.presentation() ?? tray.layer).convert(card, to: stage.layer.presentation() ?? stage.layer)
    guard shown.maxY > stage.bounds.maxY else { return shown }
    return CGRect(x: shown.minX, y: shown.minY, width: shown.width, height: max(stage.bounds.maxY - shown.minY, 0))
  }

  private func startFades(over duration: TimeInterval) {
    fades = [
      Self.run(.easeOut(duration: duration * Self.contentLeaveShare)) { [view] in view.contents.alpha = 0 },
      Self.run(Motion.stageTintFade) { [view] in view.tint.alpha = 0 },
    ]
  }

  private static func unfinishedTravel(of view: UIView) -> CGFloat {
    guard !(view.layer.animationKeys() ?? []).isEmpty, let shown = view.layer.presentation() else { return 0 }
    return shown.affineTransform().ty - view.transform.ty
  }

  private static func gap(between shown: CGRect, and target: CGRect) -> CGFloat {
    max(abs(shown.minX - target.minX), abs(shown.minY - target.minY), abs(shown.maxX - target.maxX), abs(shown.maxY - target.maxY))
  }

  @discardableResult
  private static func run(_ curve: ArdiaDesign.MotionCurve, after delay: TimeInterval = 0, _ changes: @escaping () -> Void) -> UIViewPropertyAnimator {
    let animator = curve.stageAnimator(changes)
    animator.startAnimation(afterDelay: delay)
    return animator
  }
}

final class StageMorphView: UIView {
  static let incognitoGlassTint = UIColor(
    red: SystemGlassRules.incognitoFallbackTintRed,
    green: SystemGlassRules.incognitoFallbackTintGreen,
    blue: SystemGlassRules.incognitoFallbackTintBlue,
    alpha: SystemGlassRules.incognitoFallbackTintAlpha
  )

  fileprivate let tint = UIView()
  fileprivate let contents = UIView()
  fileprivate let faceSlot = UIView()
  private let surface: UIView
  private let classicFill: UIColor?
  private let cardSize: CGSize
  private let fieldCenter: CGFloat
  private(set) var radius: CGFloat = 0

  init(look: StageMorphLook, contents snapshot: UIView?, cardSize: CGSize, fieldCenter: CGFloat) {
    self.cardSize = cardSize
    self.fieldCenter = fieldCenter
    let surfaceKind = stageMorphSurface(usesGlass: look.usesGlass, frosted: look.frosted, clarity: look.clarity, standardClarity: GlassClarity.standard)
    switch surfaceKind {
    case .clarityGlass:
      let glass = LiquidGlassSurface()
      glass.capsule = false
      glass.followsPresentation = true
      glass.label = "searchMorph"
      glass.clarity = look.clarity
      surface = glass
      classicFill = nil
    case .systemGlass:
      let effect = UIGlassEffect(style: .regular)
      if look.panelStyle == .dark { effect.tintColor = Self.incognitoGlassTint }
      let glass = UIVisualEffectView(effect: effect)
      glass.overrideUserInterfaceStyle = look.panelStyle
      surface = glass
      classicFill = nil
    case .frosted:
      let frost = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
      frost.contentView.backgroundColor = Self.readablePanel(look.classicPanel)
      frost.clipsToBounds = true
      frost.layer.cornerCurve = .continuous
      surface = frost
      classicFill = look.classicChrome.fill ?? UIColor.systemBackground
    case .classic:
      surface = UIView()
      surface.backgroundColor = look.classicPanel
      let edgeTraits = look.panelStyle == .unspecified ? UITraitCollection.current : UITraitCollection(userInterfaceStyle: look.panelStyle)
      surface.layer.borderWidth = CGFloat(look.classicChrome.edgeWidth)
      surface.layer.borderColor = look.classicChrome.edge?.resolvedColor(with: edgeTraits).cgColor
      surface.layer.cornerCurve = .continuous
      classicFill = look.classicChrome.fill ?? UIColor.systemBackground
    }
    super.init(frame: .zero)
    surface.layer.cornerCurve = .continuous
    isUserInteractionEnabled = false
    accessibilityElementsHidden = true
    contents.clipsToBounds = true
    contents.layer.cornerCurve = .continuous
    faceSlot.alpha = 0
    surface.overrideUserInterfaceStyle = look.panelStyle
    tint.backgroundColor = surfaceKind == .systemGlass ? .clear : look.panelTint
    tint.overrideUserInterfaceStyle = look.panelStyle
    tint.layer.cornerCurve = .continuous
    tint.clipsToBounds = true
    if let glass = surface as? LiquidGlassSurface {
      glass.presentedRadius = { [weak tint] in tint.map { $0.layer.presentation()?.cornerRadius ?? $0.layer.cornerRadius } }
    }
    let layers = look.usesGlass ? [tint, surface, contents, faceSlot] : [surface, tint, contents, faceSlot]
    layers.forEach(addSubview)
    if let snapshot {
      snapshot.frame = CGRect(origin: .zero, size: cardSize)
      contents.addSubview(snapshot)
    }
  }

  required init?(coder: NSCoder) { nil }

  private static func readablePanel(_ panel: UIColor) -> UIColor {
    func veiled(_ style: UIUserInterfaceStyle) -> UIColor {
      let veil = LiquidGlassRules.materialVeil(tint: GlassInk(panel.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))), dark: style == .dark)
      return UIColor(red: veil.red, green: veil.green, blue: veil.blue, alpha: veil.alpha)
    }
    let light = veiled(.light)
    let dark = veiled(.dark)
    return UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
  }

  var shownRadius: CGFloat {
    tint.layer.presentation()?.cornerRadius ?? radius
  }

  func carry(_ face: UIView, shown: Bool = false) {
    faceSlot.alpha = shown ? 1 : faceSlot.alpha
    faceSlot.subviews.forEach { $0.removeFromSuperview() }
    faceSlot.bounds = CGRect(origin: .zero, size: face.bounds.size)
    faceSlot.center = CGPoint(x: bounds.midX, y: bounds.midY)
    face.frame.origin = .zero
    faceSlot.addSubview(face)
  }

  func hideFace() { faceSlot.alpha = 0 }

  func tintGlass(_ color: UIColor?, interactive: Bool = false) {
    if let glass = surface as? LiquidGlassSurface {
      glass.tint = color
      return
    }
    guard let glass = surface as? UIVisualEffectView, let shown = glass.effect as? UIGlassEffect, shown.tintColor != color || shown.isInteractive != interactive else { return }
    let effect = UIGlassEffect(style: .regular)
    effect.tintColor = color
    effect.isInteractive = interactive
    glass.effect = effect
  }

  func shape(to frame: CGRect, radius: CGFloat) {
    self.radius = radius
    self.frame = frame
    let bounds = CGRect(origin: .zero, size: frame.size)
    for piece in [surface, tint, contents] {
      piece.frame = bounds
    }
    if let glass = surface as? LiquidGlassSurface {
      glass.cornerRadius = radius
    } else if let glass = surface as? UIVisualEffectView, glass.effect is UIGlassEffect {
      glass.cornerConfiguration = .uniformCorners(radius: .fixed(Double(radius)))
    } else {
      surface.layer.cornerRadius = radius
    }
    tint.layer.cornerRadius = radius
    contents.layer.cornerRadius = radius
    let anchor = CGPoint(x: bounds.midX, y: min(fieldCenter, bounds.height / 2))
    faceSlot.center = CGPoint(x: bounds.midX, y: bounds.midY)
    guard let snapshot = contents.subviews.first, cardSize.width > 0 else { return }
    let scale = frame.width / cardSize.width
    snapshot.transform = CGAffineTransform(scaleX: scale, y: scale)
    snapshot.center = CGPoint(x: anchor.x, y: anchor.y + (cardSize.height / 2 - fieldCenter) * scale)
  }

  func settle(style: UIUserInterfaceStyle) {
    surface.overrideUserInterfaceStyle = style
    guard let classicFill else { return }
    if let frost = surface as? UIVisualEffectView {
      frost.contentView.backgroundColor = classicFill
    } else {
      surface.backgroundColor = classicFill
    }
  }
}
