import QuartzCore
import UIKit
import WebKit

@MainActor
final class PageBarEdge {
  static let shared = PageBarEdge()
  static let barIdentifier = "pageBar"

  private weak var bar: UIView?
  private var missedAt: CFTimeInterval = -.infinity
  private var retriedMissAt: CFTimeInterval = -.infinity
  private weak var retryPage: PageView?
  private var retryTask: Task<Void, Never>?

  func bar(near page: UIView, force: Bool = false) -> UIView? {
    guard let window = page.window else { return nil }
    if let bar, bar.window === window { return bar }
    let now = CACurrentMediaTime()
    guard force || now - missedAt > 1 else { return nil }
    let found = Self.find(in: window, skipping: page)
    bar = found
    if found == nil { missedAt = now }
    return found
  }

  func detach(_ scrollView: UIScrollView) {
    guard #available(iOS 26.0, *), let bar else { return }
    for case let interaction as UIScrollEdgeElementContainerInteraction in bar.interactions where interaction.scrollView === scrollView {
      interaction.scrollView = nil
    }
  }

  func needsReattach(for scrollView: UIScrollView, in window: UIWindow) -> Bool {
    guard #available(iOS 26.0, *) else { return false }
    if PageScrollEdge.hasActiveGroup(in: window) { return PageScrollEdge.current !== scrollView }
    if let bar, bar.window === window {
      guard let interaction = bar.interactions.lazy.compactMap({ $0 as? UIScrollEdgeElementContainerInteraction }).first else { return true }
      return interaction.scrollView !== scrollView
    }
    return CACurrentMediaTime() - missedAt > 1
  }

  func scheduleRetry(for page: PageView) {
    guard retriedMissAt != missedAt else { return }
    retriedMissAt = missedAt
    retryTask?.cancel()
    retryPage = page
    retryTask = Task { @MainActor [weak self, weak page] in
      try? await Task.sleep(for: .milliseconds(50))
      guard !Task.isCancelled, let self, let page else { return }
      if self.retryPage === page {
        self.retryPage = nil
        self.retryTask = nil
      }
      page.applyScrollEdges(allowRetry: false)
    }
  }

  func cancelRetry(for page: PageView) {
    guard retryPage === page else { return }
    retryTask?.cancel()
    retryTask = nil
    retryPage = nil
  }

  private static func find(in root: UIView, skipping skipped: UIView) -> UIView? {
    var queue: [UIView] = [root]
    var index = 0
    while index < queue.count {
      let view = queue[index]
      index += 1
      if view.accessibilityIdentifier == barIdentifier { return view }
      for child in view.subviews where child !== skipped { queue.append(child) }
    }
    return nil
  }
}

extension PageView {
  var runsUnderBars: Bool { obscuredInsets != .zero || obscuresSafeTop }

  @MainActor
  func detachScrollEdges() {
    PageBarEdge.shared.cancelRetry(for: self)
    PageScrollEdge.withdraw(self)
    if let scrollView = hostedWebView?.scrollView { PageBarEdge.shared.detach(scrollView) }
  }

  @MainActor
  func syncScrollEdgesIfNeeded() {
    guard runsUnderBars, !parked, !primed, let window, let scrollView = hostedWebView?.scrollView,
          PageBarEdge.shared.needsReattach(for: scrollView, in: window) else { return }
    applyScrollEdges(allowRetry: false)
  }

  @MainActor
  func applyScrollEdges(allowRetry: Bool = true) {
    guard #available(iOS 26.0, *), let hostedWebView, hostedWebView.superview === self else { return }
    let scrollView = hostedWebView.scrollView
    guard runsUnderBars else {
      detachScrollEdges()
      let automatic = UIScrollEdgeEffect.Style.automatic
      if scrollView.topEdgeEffect.style !== automatic { scrollView.topEdgeEffect.style = automatic }
      if scrollView.bottomEdgeEffect.style !== automatic { scrollView.bottomEdgeEffect.style = automatic }
      if scrollView.bottomEdgeEffect.isHidden { scrollView.bottomEdgeEffect.isHidden = false }
      return
    }
    let soft = UIScrollEdgeEffect.Style.soft
    if scrollView.topEdgeEffect.style !== soft { scrollView.topEdgeEffect.style = soft }
    if scrollView.bottomEdgeEffect.style !== soft { scrollView.bottomEdgeEffect.style = soft }
    if !scrollView.bottomEdgeEffect.isHidden { scrollView.bottomEdgeEffect.isHidden = true }
    guard !parked, !primed, let window else {
      detachScrollEdges()
      return
    }
    PageScrollEdge.offer(scrollView, from: self)
    if PageScrollEdge.hasActiveGroup(in: window) {
      PageBarEdge.shared.cancelRetry(for: self)
      PageBarEdge.shared.detach(scrollView)
      return
    }
    guard let bar = PageBarEdge.shared.bar(near: self, force: !allowRetry) else {
      if allowRetry { PageBarEdge.shared.scheduleRetry(for: self) }
      return
    }
    PageBarEdge.shared.cancelRetry(for: self)
    let container = bar.interactions.lazy.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first ?? {
      let made = UIScrollEdgeElementContainerInteraction()
      made.edge = .bottom
      bar.addInteraction(made)
      return made
    }()
    if container.scrollView !== scrollView { container.scrollView = scrollView }
  }
}
