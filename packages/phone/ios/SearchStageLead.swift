import ArdiaDesign
import SwiftUI
import UIKit

struct StageWords {
  let image: UIImage
  let text: String
  let size: CGSize
  let frame: CGRect
  let pointSize: CGFloat

  @MainActor
  func makeView() -> UIImageView {
    let view = UIImageView(image: image)
    view.bounds = CGRect(origin: .zero, size: size)
    view.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
    view.isUserInteractionEnabled = false
    return view
  }
}

struct StageWordsLanding {
  var leading: CGFloat
  var midY: CGFloat
  var pointSize: CGFloat
}

final class StageLead: UIView {
  private let shape: StageMorphView
  private let rest: UIView?
  let words: UIImageView?
  let wordsText: String?
  private let wordsSize: CGFloat
  private let start: CGRect
  private let landedTint: UIColor?
  private var growth: UIViewPropertyAnimator?
  private var aim: UIViewPropertyAnimator?
  private var restFade: UIViewPropertyAnimator?
  private var handOffFade: UIViewPropertyAnimator?
  private(set) var target: CGRect
  private var targetRadius: CGFloat
  private(set) var aimed = false
  private(set) var wordsEnded = false

  var hasActiveWords: Bool { wordsText != nil && !wordsEnded }

  static let restFade = ArdiaDesign.MotionCurve.easeOut(duration: 0.12)
  static let travel = Motion.stageDeepen

  init(look: StageMorphLook, from start: CGRect, radius: CGFloat, tint: UIColor?, interactive: Bool, rest: UIView?, words: StageWords?) {
    shape = StageMorphView(look: look, contents: nil, cardSize: start.size, fieldCenter: start.height / 2)
    self.rest = rest
    self.start = start
    landedTint = look.panelStyle == .dark ? StageMorphView.incognitoGlassTint : nil
    target = start
    targetRadius = radius
    self.words = words?.makeView()
    wordsText = words?.text
    wordsSize = words?.pointSize ?? 0
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    accessibilityElementsHidden = true
    addSubview(shape)
    UIView.performWithoutAnimation {
      shape.tintGlass(tint ?? landedTint, interactive: interactive)
      shape.shape(to: start, radius: radius)
      if let rest { shape.carry(rest, shown: true) }
      if let view = self.words, let words {
        view.layer.position = CGPoint(x: words.frame.minX, y: words.frame.midY)
        addSubview(view)
      }
    }
  }

  required init?(coder: NSCoder) { nil }

  var anchorMidY: CGFloat { start.midY }

  var shownShape: StageMorph.Start? {
    guard let shown = shape.layer.presentation(), !shown.frame.isEmpty else { return nil }
    let lift = (layer.presentation() ?? layer).affineTransform().ty
    return StageMorph.Start(frame: shown.frame.offsetBy(dx: 0, dy: lift), radius: min(shape.shownRadius, shown.frame.height / 2))
  }

  var isMoving: Bool {
    if growth?.isRunning == true || aim?.isRunning == true { return true }
    return [layer, shape.layer].contains { !($0.animationKeys() ?? []).isEmpty }
  }

  func grow(to frame: CGRect, radius: CGFloat) {
    let centred = CGRect(x: frame.minX, y: start.midY - frame.height / 2, width: frame.width, height: frame.height)
    guard centred != target || radius != targetRadius || growth == nil else { return }
    target = centred
    targetRadius = radius
    let growth = UIViewPropertyAnimator(duration: 0, timingParameters: Self.travel.stageTimingParameters)
    growth.addAnimations { [shape, landedTint] in
      shape.shape(to: centred, radius: radius)
      shape.tintGlass(landedTint, interactive: false)
    }
    growth.startAnimation()
    self.growth = growth
    guard restFade == nil, rest != nil else { return }
    let fade = Self.restFade.stageAnimator { [shape] in shape.hideFace() }
    fade.startAnimation()
    restFade = fade
  }

  func aimWords(at landing: StageWordsLanding) {
    guard hasActiveWords, let words, wordsSize > 0, !aimed else { return }
    aimed = true
    let scale = landing.pointSize / wordsSize
    let aim = UIViewPropertyAnimator(duration: 0, timingParameters: Self.travel.stageTimingParameters)
    aim.addAnimations {
      words.layer.position = CGPoint(x: landing.leading, y: landing.midY)
      words.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
    aim.startAnimation()
    self.aim = aim
  }

  func dropWords() {
    guard !wordsEnded else { return }
    wordsEnded = true
    aim?.stopAnimation(true)
    aim = nil
    UIView.performWithoutAnimation {
      words?.alpha = 0
      words?.isHidden = true
    }
  }

  func lift(to fieldMidY: CGFloat) {
    transform = CGAffineTransform(translationX: 0, y: fieldMidY - start.midY)
  }

  private var shownFrame: CGRect { (shape.layer.presentation() ?? shape.layer).frame }
  private var shownHeight: CGFloat { shownFrame.height }
  private var shownLift: CGFloat { (layer.presentation() ?? layer).affineTransform().ty }

  var bottomAfterRide: CGFloat { start.midY + shownHeight / 2 + shownLift }

  var followsKeyboard: Bool { layer.animation(forKey: "transform") != nil }

  func ride(bottom: CGFloat) {
    let shown = shownLift
    let lift = min(0, shown, bottom - (start.midY + shownHeight / 2))
    UIView.performWithoutAnimation {
      layer.removeAllAnimations()
      transform = CGAffineTransform(translationX: 0, y: lift)
    }
  }

  func rests(at rest: CGRect, within: CGFloat) -> Bool {
    guard growth?.isRunning != true else { return false }
    let frame = shownFrame
    let targetLift = rest.midY - start.midY
    return abs(frame.width - rest.width) < within
      && abs(frame.height - rest.height) < within
      && abs(frame.midX - rest.midX) < within
      && abs(shownLift - targetLift) < within
      && abs(transform.ty - targetLift) < within
  }

  func handOff(wordsFade: ArdiaDesign.MotionCurve, then done: @escaping () -> Void) {
    UIView.performWithoutAnimation { shape.isHidden = true }
    guard let words else {
      end()
      done()
      return
    }
    let fade = wordsFade.stageAnimator { words.alpha = 0 }
    fade.addCompletion { [weak self] position in
      guard position == .end else { return }
      self?.end()
      done()
    }
    handOffFade = fade
    fade.startAnimation()
  }

  func end() {
    growth?.stopAnimation(true)
    aim?.stopAnimation(true)
    restFade?.stopAnimation(true)
    handOffFade?.stopAnimation(true)
    handOffFade = nil
    removeFromSuperview()
  }
}

extension SearchStageView {
  var isCommandBar: Bool { commandTop != nil }
  var safeBottom: CGFloat { window?.safeAreaInsets.bottom ?? 0 }
  var lead: StageLead? { subviews.lazy.compactMap { $0 as? StageLead }.first }

  func startLead(from start: CGRect, radius: CGFloat, tint: UIColor?, interactive: Bool = false, rest: UIView?, words: StageWords?) {
    endLead()
    travelReveal = StageTravelReveal(wordsCaptured: words != nil)
    let lead = StageLead(look: look, from: start, radius: radius, tint: tint, interactive: interactive, rest: rest, words: words)
    if let panel { insertSubview(lead, belowSubview: panel) } else { addSubview(lead) }
    lead.grow(to: estimatedField(from: start), radius: corners.field(height: estimatedField(from: start).height))
  }

  func estimatedField(from start: CGRect) -> CGRect {
    let side = safeAreaInsets.left + cardPlace.cardInset
    let width = max(bounds.width - side - safeAreaInsets.right - cardPlace.cardInset, start.width)
    let height = max(fieldCenter * 2, start.height)
    return CGRect(x: side, y: start.midY - height / 2, width: width, height: height)
  }

  func takeLeadShape() -> StageMorph.Start? {
    let shown = lead?.shownShape
    endLead()
    return shown
  }

  func endLead() {
    lead?.end()
  }
}
