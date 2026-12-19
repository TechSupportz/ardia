import ExpoModulesCore
import UIKit

final class IncognitoEyesView: ExpoView {
  private let eyes = UIImageView()
  private let lidView = UIView()
  private let lids = CAShapeLayer()
  private let haptic = UIImpactFeedbackGenerator(style: .light)
  private var closingHaptic: Task<Void, Never>?

  var closed = false { didSet { if closed != oldValue { show(animated: window != nil) } } }
  var pointSize: CGFloat = 17 { didSet { if pointSize != oldValue { refresh() } } }
  var weight: UIImage.SymbolWeight = .regular { didSet { if weight != oldValue { refresh() } } }
  var color: UIColor? { didSet { paint() } }

  private static let squash: TimeInterval = 0.14
  private static let lidFade: TimeInterval = 0.06
  private static let opening: TimeInterval = 0.2
  private static let reducedFade: TimeInterval = 0.15
  private static let shut: CGFloat = 0.08
  private static let lidReach: CGFloat = 0.16
  private static let lidDip: CGFloat = 0.2
  private static let eyeCenters: [CGFloat] = [0.27, 0.73]
  private static let lineShare: CGFloat = 0.09

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    eyes.contentMode = .center
    addSubview(eyes)
    lids.fillColor = nil
    lids.lineCap = .round
    lids.lineJoin = .round
    lidView.layer.addSublayer(lids)
    addSubview(lidView)
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.paint() }
    refresh()
    show(animated: false)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      closingHaptic?.cancel()
      closingHaptic = nil
    }
  }

  private func refresh() {
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    eyes.image = UIImage(systemName: "eyes", withConfiguration: configuration)
    paint()
    setNeedsLayout()
  }

  private func paint() {
    let ink = color ?? .label
    eyes.tintColor = ink
    lids.strokeColor = ink.resolvedColor(with: traitCollection).cgColor
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let transform = eyes.transform
    eyes.transform = .identity
    eyes.frame = bounds
    eyes.transform = transform
    lidView.frame = bounds
    lids.frame = lidView.bounds
    let glyph = eyes.image?.size ?? bounds.size
    let box = CGRect(x: bounds.midX - glyph.width / 2, y: bounds.midY - glyph.height / 2, width: glyph.width, height: glyph.height)
    let path = UIBezierPath()
    for share in Self.eyeCenters {
      let center = CGPoint(x: box.minX + box.width * share, y: box.midY)
      let reach = box.width * Self.lidReach
      path.move(to: CGPoint(x: center.x - reach, y: center.y))
      path.addQuadCurve(to: CGPoint(x: center.x + reach, y: center.y), controlPoint: CGPoint(x: center.x, y: center.y + box.height * Self.lidDip * 2))
    }
    lids.path = path.cgPath
    lids.lineWidth = max(pointSize * Self.lineShare, 1)
  }

  private func rest() {
    eyes.transform = closed ? CGAffineTransform(scaleX: 1, y: Self.shut) : .identity
    eyes.alpha = closed ? 0 : 1
    lidView.alpha = closed ? 1 : 0
  }

  private func show(animated: Bool) {
    closingHaptic?.cancel()
    guard animated else {
      UIView.performWithoutAnimation { rest() }
      return
    }
    if UIAccessibility.isReduceMotionEnabled {
      UIView.performWithoutAnimation { eyes.transform = .identity }
      UIView.animate(withDuration: Self.reducedFade, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) { [self] in
        eyes.alpha = closed ? 0 : 1
        lidView.alpha = closed ? 1 : 0
      }
      if closed { haptic.impactOccurred() }
      return
    }
    if closed {
      haptic.prepare()
      UIView.animate(withDuration: Self.squash, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) { [self] in
        eyes.transform = CGAffineTransform(scaleX: 1, y: Self.shut)
      }
      UIView.animate(withDuration: Self.lidFade, delay: Self.squash - Self.lidFade, options: [.beginFromCurrentState, .curveEaseOut]) { [self] in
        lidView.alpha = 1
        eyes.alpha = 0
      }
      closingHaptic = Task { [weak self] in
        try? await Task.sleep(for: .seconds(Self.squash))
        guard let self, !Task.isCancelled, self.closed else { return }
        self.haptic.impactOccurred()
      }
    } else {
      UIView.animate(withDuration: Self.lidFade, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) { [self] in
        lidView.alpha = 0
        eyes.alpha = 1
      }
      UIView.animate(withDuration: Self.opening, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.beginFromCurrentState]) { [self] in
        eyes.transform = .identity
      }
    }
  }
}

public final class IncognitoEyesModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ArdiaPhoneIncognitoEyes")

    View(IncognitoEyesView.self) {
      Prop("closed") { (view: IncognitoEyesView, value: Bool?) in
        view.closed = value ?? false
      }

      Prop("pointSize") { (view: IncognitoEyesView, value: Double?) in
        view.pointSize = CGFloat(value ?? 17)
      }

      Prop("weight") { (view: IncognitoEyesView, value: String?) in
        view.weight = value == "medium" ? .medium : value == "light" ? .light : .regular
      }

      Prop("color") { (view: IncognitoEyesView, value: UIColor?) in
        view.color = value
      }
    }
  }
}
