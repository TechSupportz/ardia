import ArdiaDesign
import SwiftUI
import UIKit

@MainActor
final class StageEmergence {
  private let pill: CGRect
  private let pillRadius: CGFloat?
  private let corners: StageCorners
  private let place: StageCardPlace
  private let fieldCenter: CGFloat
  private let mask = CALayer()
  private let cardLens = CALayer()
  private let fieldLens = CALayer()
  private let shadowLens = CALayer()
  private let face: UIView?
  private let glass: SystemGlassView?
  private var isOpening = false
  private var settling: Task<Void, Never>?

  private struct Span<Value> {
    let from: Value
    let to: Value
  }

  private static let shadowRoom: CGFloat = 18
  private static let fieldClearance: CGFloat = 1
  private static let settlePoll: Duration = .milliseconds(16)
  private static let settleDeadline: Duration = .seconds(1)

  private var isSettled: Bool {
    let lensesIdle = [cardLens, fieldLens, shadowLens].allSatisfy { ($0.animationKeys() ?? []).isEmpty }
    guard isOpening, lensesIdle else { return false }
    guard let face else { return true }
    return face.layer.opacity == 0 && (face.layer.animationKeys() ?? []).isEmpty
  }

  init(pill: CGRect, pillRadius: CGFloat? = nil, fieldCenter: CGFloat, corners: StageCorners, place: StageCardPlace, face: UIView?, on tray: UIView) {
    self.pill = pill
    self.pillRadius = pillRadius
    self.corners = corners
    self.place = place
    self.fieldCenter = fieldCenter
    self.face = face
    glass = tray.firstSystemGlass()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for lens in [shadowLens, cardLens, fieldLens] {
      lens.backgroundColor = UIColor.black.cgColor
      lens.cornerCurve = .continuous
      mask.addSublayer(lens)
    }
    shadowLens.opacity = 0
    mask.frame = tray.bounds
    tray.layer.mask = mask
    CATransaction.commit()
    if let face { tray.addSubview(face) }
  }

  func restingOffset(trayHeight: CGFloat, stageBottom: CGFloat) -> CGFloat {
    pill.midY - fieldCenter + trayHeight - stageBottom
  }

  func place(on tray: UIView, in stage: UIView, card: CGRect, isOpen: Bool) {
    let closed = stage.convert(pill, to: tray)
    let cardWindow = isOpen ? card : closed
    let field = isOpen ? fieldFrame(in: card) : closed
    let before = (card: cardLens.frame, field: fieldLens.frame, radius: cardLens.cornerRadius)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    mask.frame = tray.bounds
    cardLens.frame = cardWindow
    cardLens.cornerRadius = isOpen ? corners.panel : closedRadius(height: closed.height)
    fieldLens.frame = field
    fieldLens.cornerRadius = isOpen ? corners.field(height: field.height) : closedRadius(height: field.height)
    shadowLens.frame = card.insetBy(dx: -Self.shadowRoom, dy: -Self.shadowRoom)
    shadowLens.cornerRadius = corners.panel + Self.shadowRoom
    CATransaction.commit()
    UIView.performWithoutAnimation { face?.center = CGPoint(x: closed.midX, y: fieldCenter) }
    if !isOpen, let glass { glass.hold(at: tray.convert(closed, to: glass), radius: closedRadius(height: closed.height)) }
    guard isOpen, !isOpening else { return }
    isOpening = true
    glass?.emerge(on: Motion.stageDeepen)
    unfold(card: Span(from: before.card, to: cardWindow), field: Span(from: before.field, to: field), radius: Span(from: before.radius, to: cardLens.cornerRadius))
  }

  func whenSettled(_ settled: @escaping @MainActor () -> Void) {
    guard settling == nil else { return }
    settling = Task { [weak self] in
      guard await StageSettlePoll.until(every: Self.settlePoll, within: Self.settleDeadline, { self?.isSettled != false }) else { return }
      settled()
    }
  }

  func fadeFace(from base: CFTimeInterval) {
    guard let face, face.layer.opacity > 0 else { return }
    face.restartStageOpacityFade(to: 0, after: Motion.stageRevealFieldDelay - Motion.stageFaceLead, from: base, curve: Motion.stageFaceFade)
  }

  func shownSurface(of tray: UIView, card: CGRect, in stage: UIView) -> StageMorph.Start {
    let cardNow = (cardLens.presentation() ?? cardLens).frame
    let fieldNow = (fieldLens.presentation() ?? fieldLens).frame
    let shown = tray.layer.presentation() ?? tray.layer
    let window = cardNow.union(fieldNow).intersection(card)
    let frame = shown.convert(window.isNull ? card : window, to: stage.layer.presentation() ?? stage.layer)
    let radiusNow = (cardLens.presentation() ?? cardLens).cornerRadius
    return StageMorph.Start(frame: frame, radius: min(radiusNow, frame.height / 2))
  }

  func end(on tray: UIView) {
    settling?.cancel()
    settling = nil
    if tray.layer.mask === mask {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      tray.layer.mask = nil
      CATransaction.commit()
    }
    face?.removeFromSuperview()
    glass?.release()
  }

  private func closedRadius(height: CGFloat) -> CGFloat {
    min(pillRadius ?? corners.anchor(height: height), height / 2)
  }

  private func fieldFrame(in card: CGRect) -> CGRect {
    let height = 2 * (fieldCenter - place.fieldTop) + 2 * Self.fieldClearance
    return CGRect(
      x: card.minX + place.fieldInset - Self.fieldClearance,
      y: fieldCenter - height / 2,
      width: card.width - 2 * place.fieldInset + 2 * Self.fieldClearance,
      height: height
    )
  }

  private func unfold(card: Span<CGRect>, field: Span<CGRect>, radius: Span<CGFloat>) {
    let needed = card.to.width > card.from.width ? (field.to.width - card.from.width) / (card.to.width - card.from.width) : 0
    let deepenAt = glass == nil ? min(Motion.stageOpenWiden.time(toReach: needed), 0.02) : 0
    let widen = glass == nil ? Motion.stageOpenWiden : Motion.stageDeepen
    Self.group(on: fieldLens, [
      Self.spring("bounds.size.width", field.from.width, field.to.width, on: Motion.stageOpenWiden),
      Self.spring("position.x", field.from.midX, field.to.midX, on: Motion.stageOpenWiden),
      Self.spring("bounds.size.height", field.from.height, field.to.height, on: Motion.stageOpenWiden),
      Self.spring("position.y", field.from.midY, field.to.midY, on: Motion.stageOpenWiden),
      Self.spring("cornerRadius", closedRadius(height: field.from.height), corners.field(height: field.to.height), on: Motion.stageOpenWiden),
    ])
    Self.group(on: cardLens, [
      Self.spring("bounds.size.width", card.from.width, card.to.width, on: widen),
      Self.spring("position.x", card.from.midX, card.to.midX, on: widen),
      Self.spring("bounds.size.height", card.from.height, card.to.height, on: Motion.stageDeepen, after: deepenAt),
      Self.spring("position.y", card.from.midY, card.to.midY, on: Motion.stageDeepen, after: deepenAt),
      Self.deepeningRadius(heights: Span(from: card.from.height, to: card.to.height), radii: radius, on: Motion.stageDeepen, after: deepenAt),
    ])
    let shadowFade = CABasicAnimation(keyPath: "opacity")
    shadowFade.fromValue = 0
    shadowFade.toValue = 1
    shadowFade.beginTime = deepenAt + 0.06
    shadowFade.duration = Motion.stageShadowIn.duration
    shadowFade.timingFunction = Motion.stageShadowIn.stageTimingFunction
    shadowFade.fillMode = .backwards
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shadowLens.opacity = 1
    CATransaction.commit()
    Self.group(on: shadowLens, [shadowFade])
  }

  private static func spring(_ keyPath: String, _ from: CGFloat, _ to: CGFloat, on timing: Spring, after delay: CFTimeInterval = 0) -> CAAnimation {
    let spring = CASpringAnimation(perceptualDuration: timing.duration, bounce: timing.bounce)
    spring.keyPath = keyPath
    spring.fromValue = from
    spring.toValue = to
    spring.duration = spring.settlingDuration
    spring.beginTime = delay
    spring.fillMode = .backwards
    return spring
  }

  private static func deepeningRadius(heights: Span<CGFloat>, radii: Span<CGFloat>, on timing: Spring, after delay: CFTimeInterval) -> CAAnimation {
    let steps = max(Int(timing.settlingDuration * 120), 2)
    var values: [CGFloat] = []
    var keyTimes: [NSNumber] = []
    for step in 0...steps {
      let fraction = Double(step) / Double(steps)
      let progress = timing.criticalProgress(at: fraction * timing.settlingDuration)
      let height = heights.from + (heights.to - heights.from) * CGFloat(progress)
      let radius = radii.from + (radii.to - radii.from) * CGFloat(progress)
      values.append(min(height / 2, radius))
      keyTimes.append(NSNumber(value: fraction))
    }
    let animation = CAKeyframeAnimation(keyPath: "cornerRadius")
    animation.values = values
    animation.keyTimes = keyTimes
    animation.calculationMode = .linear
    animation.duration = timing.settlingDuration
    animation.beginTime = delay
    animation.fillMode = .backwards
    return animation
  }

  private static func group(on layer: CALayer, _ animations: [CAAnimation]) {
    let group = CAAnimationGroup()
    group.animations = animations
    group.duration = animations.map { $0.beginTime + $0.duration }.max() ?? 0
    layer.add(group, forKey: "unfold")
  }
}
