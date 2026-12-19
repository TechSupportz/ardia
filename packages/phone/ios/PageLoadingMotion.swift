import Foundation

struct PageLoadingStripLayout: Equatable {
  let x: Double
  let width: Double

  static func visible(width: Double, height: Double, cornerRadius: Double, thickness: Double) -> PageLoadingStripLayout {
    guard width.isFinite, width > 0 else { return PageLoadingStripLayout(x: 0, width: 0) }
    let validHeight = height.isFinite ? max(height, 0) : 0
    let validRadius = cornerRadius.isFinite ? max(cornerRadius, 0) : 0
    let validThickness = thickness.isFinite ? max(thickness, 0) : 0
    let radius = min(validRadius, min(width, validHeight) / 2)
    guard validThickness > 0, validThickness < radius else {
      return PageLoadingStripLayout(x: 0, width: width)
    }
    let inset = radius - sqrt(max(0, 2 * radius * validThickness - validThickness * validThickness))
    return PageLoadingStripLayout(x: inset, width: max(0, width - 2 * inset))
  }
}

struct PageLoadingTiming: Equatable {
  var start: Double = 0.22
  var advance: Double = 0.35
  var creep: Double = 7
  var finish: Double = 0.14
  var hold: Double = 0.12
  var fade: Double = 0.24

  static let standard = PageLoadingTiming()
}

struct PageLoadingCurve: Equatable {
  let x1: Double
  let y1: Double
  let x2: Double
  let y2: Double

  static let easeOut = PageLoadingCurve(x1: 0.23, y1: 1, x2: 0.32, y2: 1)
  static let creep = PageLoadingCurve(x1: 0.1, y1: 0.6, x2: 0.3, y2: 1)

  func value(at t: Double) -> Double {
    guard t.isFinite else { return 0 }
    if t <= 0 { return 0 }
    if t >= 1 { return 1 }
    let cx = 3 * x1
    let bx = 3 * (x2 - x1) - cx
    let ax = 1 - cx - bx
    var lo = 0.0
    var hi = 1.0
    for _ in 0..<20 {
      let mid = (lo + hi) * 0.5
      let x = ((ax * mid + bx) * mid + cx) * mid
      if x < t { lo = mid } else { hi = mid }
    }
    let u = (lo + hi) * 0.5
    let cy = 3 * y1
    let by = 3 * (y2 - y1) - cy
    let ay = 1 - cy - by
    return ((ay * u + by) * u + cy) * u
  }
}

enum PageLoadingFillTrack: Equatable {
  case rest(Double)
  case moving(from: Double, to: Double, end: Double, lead: Double, creep: Double, startedAt: Double)
  case finishing(from: Double, duration: Double, startedAt: Double)

  func fill(at now: Double) -> Double {
    switch self {
    case .rest(let value):
      return PageLoadingMotion.unit(value)
    case .moving(let from, let to, let end, let lead, let creep, let startedAt):
      let elapsed = max(now - startedAt, 0)
      if lead > 0, elapsed < lead {
        let share = PageLoadingCurve.easeOut.value(at: elapsed / lead)
        return PageLoadingMotion.unit(from + (to - from) * share)
      }
      if creep > 0, end > to {
        let share = PageLoadingCurve.creep.value(at: min((elapsed - lead) / creep, 1))
        return PageLoadingMotion.unit(to + (end - to) * share)
      }
      return PageLoadingMotion.unit(end)
    case .finishing(let from, let duration, let startedAt):
      guard duration > 0 else { return 1 }
      let elapsed = max(now - startedAt, 0)
      let share = PageLoadingCurve.easeOut.value(at: min(elapsed / duration, 1))
      return PageLoadingMotion.unit(from + (1 - from) * share)
    }
  }
}

struct PageLoadingMotion: Equatable {
  enum Phase: Equatable {
    case idle
    case loading
    case finishing
  }

  enum Step: Equatable {
    case rest(fill: Double, shown: Bool)
    case snap(fill: Double, creep: Double)
    case start(to: Double, creep: Double)
    case advance(to: Double, creep: Double)
    case resume(to: Double, creep: Double)
    case finish
  }

  enum ReduceMotionStep: Equatable {
    case settle(fill: Double)
    case resumeCreep(from: Double, creep: Double)
    case settleFinish
  }

  static let startShare = 0.08
  static let creepCeiling = 0.9
  static let creepReach = 0.3
  static let resumeFullThreshold = 0.999

  private(set) var phase: Phase = .idle
  private(set) var target: Double = 0

  static func unit(_ value: Double) -> Double {
    value.isFinite ? min(max(value, 0), 1) : 0
  }

  static func creep(from target: Double, reduced: Bool) -> Double {
    guard !reduced, target < creepCeiling else { return target }
    return target + (creepCeiling - target) * creepReach
  }

  static func resumed(presented: Double, to: Double, creep: Double, reduced: Bool) -> (to: Double, creep: Double) {
    let start = max(unit(presented), to)
    return (start, max(creep, Self.creep(from: start, reduced: reduced)))
  }

  static func canResume(now: Double, fadeBegins: Double, presented: Double) -> Bool {
    now < fadeBegins && unit(presented) < resumeFullThreshold
  }

  mutating func syncTarget(to presented: Double) {
    guard phase == .loading else { return }
    target = max(target, Self.unit(presented))
  }

  mutating func show(loading: Bool, progress: Double, reduced: Bool = false) -> Step {
    guard loading else {
      phase = .idle
      target = 0
      return .rest(fill: 0, shown: false)
    }
    phase = .loading
    target = max(Self.unit(progress), Self.startShare)
    return .snap(fill: target, creep: Self.creep(from: target, reduced: reduced))
  }

  mutating func began(progress: Double, reduced: Bool) -> Step {
    if phase == .loading { return progressed(progress, reduced: reduced) ?? .advance(to: target, creep: Self.creep(from: target, reduced: reduced)) }
    let wasFinishing = phase == .finishing
    phase = .loading
    target = Self.startShare
    let creep = Self.creep(from: target, reduced: reduced)
    return wasFinishing ? .resume(to: target, creep: creep) : .start(to: target, creep: creep)
  }

  mutating func progressed(_ progress: Double, reduced: Bool) -> Step? {
    guard phase == .loading else { return nil }
    let next = Self.unit(progress)
    guard next > target else { return nil }
    target = next
    return .advance(to: target, creep: Self.creep(from: target, reduced: reduced))
  }

  mutating func ended() -> Step? {
    guard phase == .loading else { return nil }
    phase = .finishing
    target = 1
    return .finish
  }

  mutating func faded() {
    guard phase == .finishing else { return }
    phase = .idle
    target = 0
  }

  mutating func reduceMotionChanged(reduced: Bool, presented: Double) -> ReduceMotionStep? {
    let shown = Self.unit(presented)
    switch phase {
    case .idle:
      return nil
    case .loading:
      if reduced {
        let settled = max(target, shown)
        target = settled
        return .settle(fill: settled)
      }
      return .resumeCreep(from: shown, creep: Self.creep(from: shown, reduced: false))
    case .finishing:
      return reduced ? .settleFinish : nil
    }
  }
}

struct PageLoadingBinding {
  enum Attachment: Equatable {
    case unchanged
    case detach(PageLoadingMotion.Step)
    case attach(PageLoadingMotion.Step)
  }

  private(set) weak var source: AnyObject?
  var motion = PageLoadingMotion()

  mutating func detachSource() {
    source = nil
  }

  mutating func attach(_ next: AnyObject?, hasObservers: Bool, loading: Bool, progress: Double, reduced: Bool = false) -> Attachment {
    guard let next else {
      source = nil
      return .detach(motion.show(loading: false, progress: 0, reduced: reduced))
    }
    if source === next, hasObservers { return .unchanged }
    source = next
    return .attach(motion.show(loading: loading, progress: progress, reduced: reduced))
  }
}
