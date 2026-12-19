#if canImport(UIKit)
import Foundation
import Observation
import UIKit
import WebKit

public enum PageSecurity: Sendable, Equatable {
  case none
  case secure
  case mixed
  case insecure
}

public enum PageLoadFailure: Sendable, Equatable {
  case crashed
  case network(title: String, message: String)
}

public enum PageNetworkReason: String, Sendable, Equatable {
  case offline
  case hostNotFound
  case timedOut
  case connectionLost
  case notPrivate
  case other

  public init(_ error: NSError) {
    guard error.domain == NSURLErrorDomain else {
      self = .other
      return
    }
    switch error.code {
    case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive:
      self = .offline
    case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
      self = .hostNotFound
    case NSURLErrorTimedOut:
      self = .timedOut
    case NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost:
      self = .connectionLost
    case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
         NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
         NSURLErrorClientCertificateRequired:
      self = .notPrivate
    default:
      self = .other
    }
  }
}

@MainActor
@Observable
public final class WebTab: DiscardablePage, Identifiable {
  public nonisolated static let zoomLevels: [Double] = [0.5, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2, 2.5, 3]

  public let id: UUID
  public private(set) var webView: WKWebView?
  public private(set) var url: URL?
  public private(set) var title = ""
  public private(set) var progress = 0.0
  public private(set) var isLoading = false
  public private(set) var canGoBack = false
  public private(set) var canGoForward = false
  public private(set) var themeColor: UIColor?
  public private(set) var underPageBackgroundColor: UIColor?
  public private(set) var security: PageSecurity = .none
  public private(set) var scrollDirection: ScrollDirection = .up
  public private(set) var isScrolledToTop = true
  public private(set) var failure: PageLoadFailure? {
    didSet {
      if failure == nil {
        failureReason = nil
        failedAddress = nil
        refusedCertificate = nil
      }
    }
  }
  public private(set) var failureReason: PageNetworkReason?
  @ObservationIgnored private var failedAddress: URL?
  @ObservationIgnored private var committedAddress: String?
  @ObservationIgnored private var provisionalAddress: URL?
  @ObservationIgnored private var provisionalNavigation: WKNavigation?
  private var refusedCertificate: CertificateRefusal?
  public private(set) var pageZoom = 1.0
  public private(set) var isFindingInPage = false
  public private(set) var navigationGeneration = 0
  public private(set) var startedNavigations = 0
  public private(set) var endedLoads = 0
  public private(set) var committedDocuments = 0
  public private(set) var isSyntheticDocument = false
  public private(set) var hasSyntheticHistory = false
  public private(set) var passwordDocumentFailed = false
  public private(set) var sameDocumentNavigations = 0
  public static var labScrollCountsAsTouch = false
  public private(set) var hasCommittedLoad = true
  public var request: PageRequest?
  public let blockedResources = BlockedResourceCounter()

  public var isLive: Bool { webView != nil }
  public var awaitsProcessReload: Bool { processRecovery.awaitsReload }
  public let isPrivate: Bool
  public var host: String? { url.flatMap { BrowserURL.host(of: $0.absoluteString) } }

  @ObservationIgnored weak var engine: WebEngine?
  @ObservationIgnored private var capturingOrigins: [String: Set<SitePermission>] = [:]
  @ObservationIgnored private var popupConfiguration: WKWebViewConfiguration?
  @ObservationIgnored private var coordinator: WebTabCoordinator?
  @ObservationIgnored private var observations: [NSKeyValueObservation] = []
  @ObservationIgnored private var progressThrottle = ProgressThrottle()
  @ObservationIgnored private var scrollTracker = ScrollDirectionTracker()
  @ObservationIgnored private var pendingNavigationType: WKNavigationType?
  @ObservationIgnored private var restoringState = false
  @ObservationIgnored private var lastVisit: Visit?
  @ObservationIgnored private var lastCommit = Date.distantPast
  @ObservationIgnored private var processRecovery = PageProcessRecovery()
  @ObservationIgnored private var revivingForPerson = false
  @ObservationIgnored private var historyAwaitsRestore = false
  @ObservationIgnored private var snapshotTask: Task<Void, Never>?
  @ObservationIgnored private var desktopRefreshTask: Task<Void, Never>?
  @ObservationIgnored private var pendingDesktopRefresh: (committed: Int, remaining: Int)?
  @ObservationIgnored private var syntheticNavigation: WKNavigation?
  @ObservationIgnored private var syntheticHistory: [WKBackForwardListItem] = []
  @ObservationIgnored private var pendingURL: URL?
  @ObservationIgnored private var swipeSnapshots: [ObjectIdentifier: UIImage] = [:]
  @ObservationIgnored private var swipeSnapshotOrder: [ObjectIdentifier] = []
  @ObservationIgnored private var refreshesVisibleContentAfterLoad = false

  init(id: UUID, engine: WebEngine, url: URL?, popupConfiguration: WKWebViewConfiguration? = nil) {
    self.id = id
    self.engine = engine
    self.url = url
    self.popupConfiguration = popupConfiguration
    self.isPrivate = engine.tabs.isPrivate(id)
    if let tab = engine.tabs.tab(id) { title = tab.title }
  }

  public func load(_ url: URL) {
    cancelDownloadRequest()
    failure = nil
    provisionalNavigation = nil
    provisionalAddress = url
    processRecovery.personOpened()
    guard webView != nil else {
      pendingURL = url
      self.url = url
      return
    }
    processRecovery.reloadStarted()
    navigate { $0.load(URLRequest(url: url)) }
  }

  @discardableResult
  public func navigate(_ navigation: (WKWebView) -> Void) -> Bool {
    guard let webView else { return false }
    navigationGeneration += 1
    if webView.backForwardList.currentItem == nil, let session = engine?.tabs.tab(id)?.interactionState {
      historyAwaitsRestore = false
      PageSession.restore(session, into: webView, then: navigation)
    } else {
      navigation(webView)
    }
    return true
  }

  public func loadHTML(_ html: String, baseURL: URL) -> Bool {
    isSyntheticDocument = true
    hasSyntheticHistory = true
    engine?.tabs.saveInteractionState(nil, for: id)
    navigationGeneration += 1
    return navigate { syntheticNavigation = $0.loadHTMLString(html, baseURL: baseURL) }
  }

  public func snapshotForSwipe(_ direction: SwipeNavigationDirection) -> UIImage? {
    guard let list = webView?.backForwardList else { return nil }
    let item = direction == .back ? list.backItem : list.forwardItem
    return item.flatMap { swipeSnapshots[ObjectIdentifier($0)] }
  }

  public func snapshotForSwipe(to item: WKBackForwardListItem) -> UIImage? {
    swipeSnapshots[ObjectIdentifier(item)]
  }

  public var blockersEnabled: Bool {
    !(engine?.blocker.settings.isExempt(host, isPrivate: isPrivate) ?? false)
  }

  @discardableResult
  public func setBlockersEnabled(_ enabled: Bool) -> String? {
    guard let engine, let host else { return nil }
    engine.blocker.settings.setExempt(host, !enabled, isPrivate: isPrivate)
    if let controller = webView?.configuration.userContentController {
      engine.blocker.prepareNavigation(of: controller, toHost: host, isPrivate: isPrivate)
    }
    reload()
    return enabled ? String(localized: "Blockers enabled for \(host)") : String(localized: "Blockers disabled for \(host)")
  }

  func applyNightShade(_ mode: NightShadeMode) {
    webView?.evaluateJavaScript("window.__ardiaNightShade && window.__ardiaNightShade(\"\(mode.rawValue)\")", in: nil, in: ReadableContent.world)
  }

  func applyPageStyle(_ style: UIUserInterfaceStyle) {
    if let webView, webView.overrideUserInterfaceStyle != style { webView.overrideUserInterfaceStyle = style }
  }

  func applySwipeNavigation(_ mode: SwipeNavigationMode) {
    webView?.allowsBackForwardNavigationGestures = mode == .screenEdges
  }

  private func rememberSwipeSnapshot() {
    guard let webView, webView.window != nil, let item = webView.backForwardList.currentItem else { return }
    let key = ObjectIdentifier(item)
    let configuration = WKSnapshotConfiguration()
    configuration.afterScreenUpdates = false
    webView.takeSnapshot(with: configuration) { [weak self] image, _ in
      MainActor.assumeIsolated {
        guard let self, let image else { return }
        self.swipeSnapshots[key] = image
        self.swipeSnapshotOrder.removeAll { $0 == key }
        self.swipeSnapshotOrder.append(key)
        while self.swipeSnapshotOrder.count > 8 { self.swipeSnapshots[self.swipeSnapshotOrder.removeFirst()] = nil }
      }
    }
  }

  @discardableResult
  public func goBack() -> Bool {
    navigateHistory(by: -1)
  }

  @discardableResult
  public func goForward() -> Bool {
    navigateHistory(by: 1)
  }

  private func navigateHistory(by step: Int) -> Bool {
    cancelDownloadRequest()
    failure = nil
    clearProvisionalLoad()
    processRecovery.personReloaded()
    guard let webView = webViewForNavigation() else { return false }
    let went: Bool
    if historyAwaitsRestore, let session = engine?.tabs.tab(id)?.interactionState {
      historyAwaitsRestore = false
      went = PageSession.restore(session, into: webView, goingBy: step)
    } else {
      went = (step < 0 ? webView.goBack() : webView.goForward()) != nil
    }
    guard went else { return false }
    navigationGeneration += 1
    processRecovery.reloadStarted()
    return true
  }

  public var certificateVisitToken: String? { failure == nil ? nil : refusedCertificate?.token }
  public var canVisitDespiteCertificate: Bool { certificateVisitToken != nil }

  @discardableResult
  public func visitDespiteCertificate(token: String) -> Bool {
    guard failure != nil, let webView,
          let address = engine?.certificateExceptions.approve(refusedCertificate, token: token, navigationGeneration: navigationGeneration, isPrivate: isPrivate)
    else { return false }
    cancelDownloadRequest()
    failure = nil
    navigationGeneration += 1
    provisionalNavigation = nil
    provisionalAddress = address
    processRecovery.reloadStarted()
    webView.load(URLRequest(url: address))
    return true
  }

  public func reload() {
    let retrying = failure == nil ? nil : failedAddress
    cancelDownloadRequest()
    failure = nil
    processRecovery.personReloaded()
    guard let webView else {
      if let retrying { pendingURL = retrying }
      reviveForPerson()
      return
    }
    if let retrying {
      navigationGeneration += 1
      provisionalNavigation = nil
      provisionalAddress = retrying
      processRecovery.reloadStarted()
      webView.load(URLRequest(url: retrying))
      return
    }
    restartAfterProcessEnded(in: webView)
  }

  private func webViewForNavigation() -> WKWebView? {
    if webView == nil { reviveForPerson() }
    return webView
  }

  private func reviveForPerson() {
    revivingForPerson = true
    defer { revivingForPerson = false }
    engine?.revive(self)
  }

  private func restartAfterProcessEnded(in webView: WKWebView) {
    navigationGeneration += 1
    failure = nil
    guard webView.backForwardList.currentItem != nil else {
      loadContent(into: webView)
      return
    }
    processRecovery.reloadStarted()
    if webView.url == nil, let url { webView.load(URLRequest(url: url)) } else { webView.reload() }
  }

  var isShownToUser: Bool {
    guard let engine, engine.shownTabID == id, let webView, webView.window != nil else { return false }
    return UIApplication.shared.applicationState == .active
  }

  public func pageShown() {
    resumePendingDesktopRefreshIfNeeded()
    guard processRecovery.pageShown() == .reload, isShownToUser, let webView else { return }
    restartAfterProcessEnded(in: webView)
  }

  public func resumePendingDesktopRefreshIfNeeded() {
    guard desktopRefreshTask == nil, let pending = pendingDesktopRefresh, pending.committed == committedDocuments, pending.remaining > 0 else { return }
    scheduleDesktopRefresh(for: pending.committed, passes: pending.remaining)
  }

  public func stopLoading() {
    processRecovery.loadFailed()
    endedLoads += 1
    webView?.stopLoading()
    cancelProvisionalLoad()
  }

  public func setDesktopSite(_ desktop: Bool) {
    desktopRefreshTask?.cancel()
    desktopRefreshTask = nil
    pendingDesktopRefresh = nil
    webView?.customUserAgent = desktop ? BrowserUserAgent.desktop : nil
    refreshesVisibleContentAfterLoad = true
    reload()
  }

  private func scheduleDesktopRefresh(for committed: Int, passes: Int = 2) {
    desktopRefreshTask?.cancel()
    pendingDesktopRefresh = (committed: committed, remaining: passes)
    let delays: [Duration] = passes >= 2 ? [.milliseconds(300), .milliseconds(700)] : [.milliseconds(150)]
    desktopRefreshTask = Task { [weak self] in
      defer { if let self, self.committedDocuments == committed { self.desktopRefreshTask = nil } }
      for delay in delays {
        try? await Task.sleep(for: delay)
        guard let self, !Task.isCancelled, self.committedDocuments == committed else { return }
        var waited = 0
        while !Task.isCancelled, self.committedDocuments == committed {
          guard let webView = self.webView else { return }
          if PageEditingState.isScrollActive(webView) {
            try? await Task.sleep(for: .milliseconds(100))
            continue
          }
          if webView.window != nil, !PageEditingState.shared.isEditing(webView) { break }
          guard waited < 50 else { return }
          waited += 1
          try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled, self.committedDocuments == committed, let webView = self.webView,
              webView.window != nil, !Self.isUserInteracting(with: webView) else { return }
        self.refreshVisibleContent(for: committed)
        if let pending = self.pendingDesktopRefresh, pending.committed == committed {
          let left = max(pending.remaining - 1, 0)
          self.pendingDesktopRefresh = left > 0 ? (committed: committed, remaining: left) : nil
        }
      }
    }
  }

  private func refreshVisibleContent(for committed: Int) {
    guard committedDocuments == committed, let webView, webView.window != nil, !Self.isUserInteracting(with: webView) else { return }
    let frame = webView.frame
    webView.frame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - 0.5)
    webView.layoutIfNeeded()
    webView.frame = frame
    webView.layoutIfNeeded()
  }

  private static func isUserInteracting(with webView: WKWebView) -> Bool {
    PageEditingState.isScrollActive(webView) || PageEditingState.shared.isEditing(webView)
  }

  public func presentFindInPage() {
    webView?.findInteraction?.presentFindNavigator(showingReplace: false)
  }

  public func dismissFindInPage() {
    guard let interaction = webView?.findInteraction, interaction.isFindNavigatorVisible else { return }
    interaction.dismissFindNavigator()
  }

  @discardableResult
  public func setPageZoom(_ zoom: Double, expectedURL: String? = nil, expectedGeneration: Int? = nil) -> Double? {
    if let expectedURL, let provisionalAddress, provisionalAddress.absoluteString != expectedURL { return nil }
    let clamped = min(max(zoom, Self.zoomLevels.first!), Self.zoomLevels.last!)
    if let engine {
      guard engine.preferences.updatePageZoom(clamped, url: url, expectedURL: expectedURL, generation: navigationGeneration, expectedGeneration: expectedGeneration, isPrivate: isPrivate) else { return nil }
    } else if expectedURL != nil || expectedGeneration != nil {
      return nil
    }
    pageZoom = clamped
    webView?.pageZoom = clamped
    return clamped
  }

  public func zoomIn() {
    if let next = Self.zoomLevels.first(where: { $0 > pageZoom + 0.001 }) { setPageZoom(next) }
  }

  public func zoomOut() {
    if let next = Self.zoomLevels.last(where: { $0 < pageZoom - 0.001 }) { setPageZoom(next) }
  }

  public func readableContent() async throws -> ReadableContent {
    guard let webView, !processRecovery.awaitsReload else { throw ReadableContentError.pageNotLoaded }
    return try await ReadableContent.extract(from: webView)
  }

  public func captureSnapshot() async {
    guard let webView, webView.window != nil, !webView.bounds.isEmpty, let engine, url != nil else { return }
    let generation = navigationGeneration
    let ticket = engine.snapshots.beginCapture(for: id)
    let configuration = WKSnapshotConfiguration()
    configuration.snapshotWidth = NSNumber(value: Double(min(webView.bounds.width, TabSnapshotStore.pointWidth)))
    configuration.afterScreenUpdates = false
    guard let image = try? await webView.takeSnapshot(configuration: configuration), let cgImage = image.cgImage else { return }
    guard !Task.isCancelled, self.webView === webView, navigationGeneration == generation, engine.snapshots.isCurrentCapture(ticket, for: id) else { return }
    let tabID = id
    if isPrivate {
      engine.tabs.update(tabID, snapshotFileName: engine.snapshots.keepInMemory(cgImage, for: tabID))
      return
    }
    if let name = await engine.snapshots.save(cgImage, scale: image.scale, for: tabID, ticket: ticket) {
      guard !Task.isCancelled, self.webView === webView, navigationGeneration == generation, engine.snapshots.isCurrentCapture(ticket, for: tabID) else { return }
      engine.tabs.update(tabID, snapshotFileName: name)
    }
  }

  public func makeLive() {
    makeLive { FindReportingWebView(frame: .zero, configuration: $0) }
  }

  func makeLive(makeWebView: (WKWebViewConfiguration) -> FindReportingWebView) {
    guard webView == nil, let engine, popupConfiguration != nil || engine.canMakeWebViews() else { return }
    let isPopup = popupConfiguration != nil
    let configuration = popupConfiguration ?? Self.makeConfiguration(dataStore: isPrivate ? engine.privateDataStore() : .default())
    popupConfiguration = nil
    PagePasswordFields.install(on: configuration.userContentController)
    let webView = makeWebView(configuration)
    webView.overrideUserInterfaceStyle = engine.pageStyleForNewPage()
    webView.onFindSessionChange = { [weak self] active in self?.isFindingInPage = active }
    let coordinator = WebTabCoordinator(tab: self)
    self.coordinator = coordinator
    webView.navigationDelegate = coordinator
    webView.uiDelegate = coordinator
    webView.scrollView.delegate = coordinator
    webView.allowsBackForwardNavigationGestures = engine.preferences.swipeNavigation == .screenEdges
    webView.allowsLinkPreview = true
    webView.isFindInteractionEnabled = true
    webView.scrollView.contentInsetAdjustmentBehavior = .always
    webView.isInspectable = engine.isInspectable
    engine.blocker.install(on: configuration.userContentController, counter: blockedResources)
    engine.installPageScripts(on: configuration.userContentController, host: host, isPrivate: isPrivate)
    let loads = !isPopup && processRecovery.loadsWhenMadeLive(shown: engine.shownTabID == id || revivingForPerson)
    historyAwaitsRestore = !isPopup && !loads && engine.tabs.tab(id)?.interactionState != nil
    self.webView = webView
    observe(webView)
    if let zoom = engine.preferences.settings(for: host, isPrivate: isPrivate).pageZoom {
      pageZoom = zoom
      webView.pageZoom = zoom
    }
    guard loads else { return }
    loadContent(into: webView)
  }

  private func loadContent(into webView: WKWebView) {
    historyAwaitsRestore = false
    processRecovery.reloadStarted()
    if let pendingURL {
      self.pendingURL = nil
      navigate { $0.load(URLRequest(url: pendingURL)) }
    } else if let state = engine?.tabs.tab(id)?.interactionState {
      restoringState = true
      webView.interactionState = state
    } else if let url, url.scheme != BrowserURL.browseScheme {
      webView.load(URLRequest(url: url))
    }
  }

  public func discard() {
    guard let webView else { return }
    saveState()
    dismissFindInPage()
    isFindingInPage = false
    if webView.fullscreenState == .enteringFullscreen || webView.fullscreenState == .inFullscreen {
      webView.closeAllMediaPresentations(completionHandler: nil)
    }
    snapshotTask?.cancel()
    snapshotTask = nil
    desktopRefreshTask?.cancel()
    desktopRefreshTask = nil
    pendingDesktopRefresh = nil
    engine?.snapshots.invalidateCapture(for: id)
    swipeSnapshots = [:]
    observations.forEach { $0.invalidate() }
    observations = []
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    webView.scrollView.delegate = nil
    webView.removeFromSuperview()
    request?.cancel()
    request = nil
    clearProvisionalLoad()
    committedAddress = nil
    coordinator = nil
    self.webView = nil
    isLoading = false
    progress = 0
  }

  func saveState() {
    if hasSyntheticHistory {
      engine?.tabs.saveInteractionState(nil, for: id)
      return
    }
    guard let engine, let session = PageSession.toSave(from: webView, stored: nil) else { return }
    engine.tabs.saveInteractionState(session, for: id)
  }

  static func makeConfiguration(dataStore: WKWebsiteDataStore) -> WKWebViewConfiguration {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = dataStore
    configuration.userContentController = WKUserContentController()
    configuration.applicationNameForUserAgent = BrowserUserAgent.applicationName
    configuration.defaultWebpagePreferences.preferredContentMode = .mobile
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    configuration.allowsInlineMediaPlayback = true
    configuration.allowsPictureInPictureMediaPlayback = true
    configuration.allowsAirPlayForMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = .audio
    configuration.upgradeKnownHostsToHTTPS = true
    configuration.preferences.isFraudulentWebsiteWarningEnabled = true
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    configuration.preferences.isElementFullscreenEnabled = true
    configuration.dataDetectorTypes = [.phoneNumber, .address, .calendarEvent, .trackingNumber, .flightNumber]
    return configuration
  }

  private func observe(_ webView: WKWebView) {
    func watch<Value>(_ keyPath: KeyPath<WKWebView, Value>, _ update: @escaping @MainActor (WebTab, WKWebView) -> Void) {
      observations.append(webView.observe(keyPath, options: [.initial, .new]) { [weak self] view, _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          update(self, view)
        }
      })
    }
    watch(\.url) { tab, view in tab.urlChanged(view.url) }
    watch(\.title) { tab, view in tab.titleChanged(view.title ?? "") }
    watch(\.estimatedProgress) { tab, view in
      if let value = tab.progressThrottle.offer(view.estimatedProgress, at: .now) { tab.progress = value }
    }
    watch(\.isLoading) { tab, view in
      if view.isLoading, !tab.isLoading { tab.navigationGeneration += 1 }
      let ended = tab.isLoading && !view.isLoading
      let committed = PageLoadCommit.after(loading: view.isLoading, wasLoading: tab.isLoading, committed: tab.hasCommittedLoad)
      if committed != tab.hasCommittedLoad { tab.hasCommittedLoad = committed }
      if tab.isLoading != view.isLoading { tab.isLoading = view.isLoading }
      if ended { tab.endedLoads += 1 }
      if !view.isLoading {
        tab.progressThrottle.reset()
        tab.progress = 0
        tab.persistThemeColor()
      }
    }
    watch(\.canGoBack) { tab, view in if !tab.historyAwaitsRestore, tab.canGoBack != view.canGoBack { tab.canGoBack = view.canGoBack } }
    watch(\.canGoForward) { tab, view in if !tab.historyAwaitsRestore, tab.canGoForward != view.canGoForward { tab.canGoForward = view.canGoForward } }
    watch(\.themeColor) { tab, view in tab.colorsChanged(theme: view.themeColor, underPage: view.underPageBackgroundColor) }
    watch(\.underPageBackgroundColor) { tab, view in tab.colorsChanged(theme: view.themeColor, underPage: view.underPageBackgroundColor) }
    watch(\.hasOnlySecureContent) { tab, view in tab.securityChanged(view) }
    watch(\.serverTrust) { tab, view in tab.securityChanged(view) }
  }

  private func urlChanged(_ newURL: URL?) {
    guard let newURL else {
      if let webView { securityChanged(webView) }
      return
    }
    if newURL == url {
      if let webView { securityChanged(webView) }
      return
    }
    let previous = url
    url = newURL
    navigationGeneration += 1
    if let webView { securityChanged(webView) }
    engine?.tabs.update(id, url: newURL.absoluteString)
    if !isPrivate, let language = PageTranslation.chosenLanguage(in: newURL) { engine?.preferences.rememberTranslation(into: language) }
    let sameDocument = PageLoadCommit.sameDocument(loading: webView?.isLoading ?? false, hadURL: previous != nil)
    engine?.snapshots.invalidateCapture(for: id)
    if sameDocument {
      let address = newURL.absoluteString
      if let committedAddress, BrowserURL.host(of: committedAddress) == BrowserURL.host(of: address) {
        self.committedAddress = address
      }
      sameDocumentNavigations += 1
      scheduleSnapshot()
    }
    if sameDocument, let previous, Self.withoutFragment(previous) != Self.withoutFragment(newURL) {
      lastVisit = engine?.tabs.recordVisit(url: newURL.absoluteString, title: title, transition: .link, fromTab: id)
      engine?.onVisit?(id, PageVisit(url: newURL.absoluteString, title: title, kind: .sameDocument))
    }
  }

  private func titleChanged(_ newTitle: String) {
    guard !newTitle.isEmpty, newTitle != title else { return }
    title = newTitle
    engine?.tabs.update(id, title: newTitle)
    if let lastVisit, lastVisit.url == url?.absoluteString { engine?.tabs.amend(lastVisit, title: newTitle) }
  }

  private func colorsChanged(theme: UIColor?, underPage: UIColor?) {
    if themeColor != theme { themeColor = theme }
    if underPageBackgroundColor != underPage { underPageBackgroundColor = underPage }
    persistThemeColor()
  }

  private func persistThemeColor() {
    guard let webView, !webView.isLoading, webView.url != nil else { return }
    if let hex = (themeColor ?? underPageBackgroundColor)?.hexString { engine?.tabs.update(id, themeColorHex: hex) }
  }

  private func securityChanged(_ webView: WKWebView) {
    let next: PageSecurity
    switch webView.url?.scheme?.lowercased() {
    case "https": next = engine?.certificateExceptions.covers(webView.url, certificate: UntrustedSite.leafCertificate(of: webView.serverTrust), isPrivate: isPrivate) == true ? .insecure : webView.hasOnlySecureContent ? .secure : .mixed
    case "http": next = .insecure
    default: next = .none
    }
    if security != next { security = next }
  }

  fileprivate func decidePolicy(for action: WKNavigationAction, preferences: WKWebpagePreferences) -> WKNavigationActionPolicy {
    guard let target = action.request.url else { return .cancel }
    let isMainFrame = action.targetFrame?.isMainFrame ?? true
    if action.shouldPerformDownload { return .cancel }
    switch ExternalLinks.route(target, isMainFrame: isMainFrame) {
    case .blocked:
      if isMainFrame { clearUnstartedLoad(to: target) }
      return .cancel
    case .external(let app):
      if isMainFrame { clearUnstartedLoad(to: target) }
      if action.navigationType == .other && !isMainFrame { return .cancel }
      askToOpenExternal(target, app: app)
      return .cancel
    case .web:
      break
    }
    if isMainFrame, action.targetFrame != nil {
      pendingNavigationType = action.navigationType
      provisionalAddress = target
      if action.navigationType != .reload { rememberSwipeSnapshot() }
      let targetHost = BrowserURL.host(of: target.absoluteString)
      if let controller = webView?.configuration.userContentController {
        engine?.blocker.prepareNavigation(of: controller, toHost: targetHost, isPrivate: isPrivate)
        engine?.prepareNightShade(of: controller, toHost: targetHost, isPrivate: isPrivate)
      }
      applySavedPageZoom(for: targetHost)
    }
    return .allow
  }

  fileprivate func decidePolicy(for response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
    let wanted = ResponseDownload.wanted(
      canShow: response.canShowMIMEType, mainFrame: response.isForMainFrame, disposition: disposition, response: response.response.url, page: webView?.url
    )
    guard wanted else { return .allow }
    let canView = response.canShowMIMEType && response.isForMainFrame
    let name = ResponseDownload.shownName(suggested: response.response.suggestedFilename, url: response.response.url)
    let source = BrowserURL.host(of: response.response.url?.absoluteString ?? "") ?? host ?? ""
    let generation = navigationGeneration
    let answer = await askToDownload(name, canView: canView, from: source)
    let current = navigationGeneration == generation
    let decision = ResponseDownload.responseDecision(answer: answer, canView: canView, superseded: !current)
    if response.isForMainFrame, current, decision != .view { clearProvisionalLoad() }
    switch decision {
    case .download: return .download
    case .view: return .allow
    case .cancel: return .cancel
    }
  }

  fileprivate func askToDownload(_ name: String, canView: Bool, from source: String) async -> PageRequest.Answer {
    await withCheckedContinuation { continuation in
      handle(PageRequest(kind: .download(fileName: name, canView: canView), host: source) { continuation.resume(returning: $0) })
    }
  }

  private func cancelDownloadRequest() {
    guard case .download = request?.kind else { return }
    request?.cancel()
    request = nil
  }

  fileprivate func didStartNavigation(_ navigation: WKNavigation?) {
    cancelDownloadRequest()
    provisionalNavigation = navigation
    passwordDocumentFailed = false
    navigationGeneration += 1
    startedNavigations += 1
    failure = nil
    failedAddress = nil
    refusedCertificate = nil
    snapshotTask?.cancel()
    snapshotTask = nil
    engine?.snapshots.invalidateCapture(for: id)
    engine?.onDocumentEvent?(id, .started)
  }

  func noteCapture(_ permissions: Set<SitePermission>, origin: String) {
    capturingOrigins[origin, default: []].formUnion(permissions)
  }

  func endCapture(_ permissions: Set<SitePermission>, origin: String) {
    guard let active = capturingOrigins[origin]?.intersection(permissions), !active.isEmpty else { return }
    capturingOrigins[origin]?.subtract(active)
    if active.contains(.camera) { webView?.setCameraCaptureState(.none, completionHandler: nil) }
    if active.contains(.microphone) { webView?.setMicrophoneCaptureState(.none, completionHandler: nil) }
    if active.contains(.location) { webView?.reload() }
  }

  fileprivate func didCommit(_ navigation: WKNavigation?) {
    let synthetic = navigation != nil && navigation === syntheticNavigation
    if synthetic, let item = webView?.backForwardList.currentItem { syntheticHistory.append(item) }
    let current = webView?.backForwardList.currentItem
    isSyntheticDocument = synthetic || current.map { item in syntheticHistory.contains { $0 === item } } == true
    if let list = webView?.backForwardList {
      let items = list.backList + (list.currentItem.map { [$0] } ?? []) + list.forwardList
      syntheticHistory.removeAll { saved in !items.contains { $0 === saved } }
    }
    syntheticNavigation = nil
    committedAddress = webView?.url?.absoluteString
    clearProvisionalLoad()
    if let webView { securityChanged(webView) }
    processRecovery.pageCommitted(host: PageHost.key(webView?.url))
    hasCommittedLoad = true
    committedDocuments += 1
    desktopRefreshTask?.cancel()
    desktopRefreshTask = nil
    pendingDesktopRefresh = nil
    engine?.onDocumentEvent?(id, .committed)
    engine?.blocker.countScriptletPage(toHost: webView?.url.flatMap { BrowserURL.host(of: $0.absoluteString) }, isPrivate: isPrivate)
    capturingOrigins = [:]
    blockedResources.reset()
    scrollTracker.reset()
    if scrollDirection != .up { scrollDirection = .up }
    let type = pendingNavigationType
    pendingNavigationType = nil
    let now = Date.now
    defer { lastCommit = now }
    if restoringState {
      restoringState = false
      if let restored = committedAddress { engine?.onVisit?(id, PageVisit(url: restored, title: webView?.title ?? "", kind: .restored)) }
      return
    }
    guard let engine, let committed = committedAddress else { return }
    if type == .reload { return }
    if type == .other, now.timeIntervalSince(lastCommit) < 1.5, lastVisit != nil || isPrivate && lastCommit != .distantPast {
      if let lastVisit { engine.tabs.amend(lastVisit, url: committed) }
      engine.onVisit?(id, PageVisit(url: committed, title: webView?.title ?? "", kind: .redirect))
      return
    }
    let transition: VisitTransition = switch type {
    case .linkActivated: .link
    case .formSubmitted, .formResubmitted: .formSubmit
    case .backForward: .backForward
    case nil: .restored
    default: engine.tabs.tab(id)?.origin == .typed && lastVisit == nil ? .typed : .link
    }
    lastVisit = engine.tabs.recordVisit(url: committed, title: webView?.title ?? "", transition: transition, fromTab: id)
    engine.onVisit?(id, PageVisit(url: committed, title: webView?.title ?? "", kind: PageVisitKind(transition)))
  }

  fileprivate func didFinish() {
    if let webView { securityChanged(webView) }
    engine?.onDocumentEvent?(id, .finished)
    if let outcome = processRecovery.loadFinished(at: ProcessInfo.processInfo.systemUptime) { engine?.onPageProcess?(id, outcome, isPrivate) }
    if refreshesVisibleContentAfterLoad {
      refreshesVisibleContentAfterLoad = false
      scheduleDesktopRefresh(for: committedDocuments)
    }
    fetchFavicon()
    scheduleSnapshot()
  }

  fileprivate func clearUnstartedLoad(to address: URL) {
    if provisionalNavigation == nil, provisionalAddress == address { clearProvisionalLoad() }
  }

  private func clearProvisionalLoad() {
    provisionalAddress = nil
    provisionalNavigation = nil
  }

  private func cancelProvisionalLoad() {
    let wasProvisional = provisionalAddress != nil || provisionalNavigation != nil
    clearProvisionalLoad()
    guard wasProvisional, let committedAddress else { return }
    applySavedPageZoom(for: BrowserURL.host(of: committedAddress))
  }

  private func applySavedPageZoom(for host: String?) {
    let zoom = engine?.preferences.settings(for: host, isPrivate: isPrivate).pageZoom ?? 1
    if pageZoom != zoom { pageZoom = zoom }
    if let webView, webView.pageZoom != zoom { webView.pageZoom = zoom }
  }

  fileprivate func didFail(_ error: Error, navigation: WKNavigation?, provisional: Bool) {
    endedLoads += 1
    let error = error as NSError
    let errorURL = FailedLoad.errorAddress(of: error)
    let pendingAddress = provisionalAddress
    if provisional, navigation === provisionalNavigation || (provisionalNavigation == nil && errorURL == pendingAddress) {
      cancelProvisionalLoad()
    }
    if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
    if error.domain == WKError.errorDomain && error.code == 102 { return }
    if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
    passwordDocumentFailed = true
    processRecovery.loadFailed()
    let reason = PageNetworkReason(error)
    failedAddress = FailedLoad.address(of: error, provisional: provisional, committed: webView?.url, pending: provisional ? pendingAddress : url)
    refusedCertificate = reason == .notPrivate && provisional
      ? CertificateRefusal(url: errorURL, certificate: UntrustedSite.leafCertificate(of: error.userInfo[NSURLErrorFailingURLPeerTrustErrorKey]), navigationGeneration: navigationGeneration)
      : nil
    let host = BrowserURL.host(of: (reason == .notPrivate ? errorURL : failedAddress)?.absoluteString ?? "")
    failureReason = reason
    failure = .network(title: Self.title(for: reason), message: Self.message(for: error, host: host))
  }

  fileprivate func processTerminated() {
    clearProvisionalLoad()
    passwordDocumentFailed = true
    engine?.onPageProcess?(id, .gone, isPrivate)
    request?.cancel()
    request = nil
    snapshotTask?.cancel()
    snapshotTask = nil
    desktopRefreshTask?.cancel()
    desktopRefreshTask = nil
    pendingDesktopRefresh = nil
    engine?.snapshots.invalidateCapture(for: id)
    switch processRecovery.processEnded(shown: isShownToUser, at: ProcessInfo.processInfo.systemUptime) {
    case .reload:
      if let webView { restartAfterProcessEnded(in: webView) }
    case .showFailure:
      failedAddress = nil
      refusedCertificate = nil
      failure = .crashed
      engine?.onPageProcess?(id, .failed, isPrivate)
    case .wait:
      break
    }
  }

  fileprivate func handle(_ request: PageRequest) {
    self.request?.cancel()
    self.request = request
  }

  fileprivate func handleScroll(_ scrollView: UIScrollView) {
    let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
    let atTop = offset <= 1
    if atTop != isScrolledToTop { isScrolledToTop = atTop }
    guard scrollView.isTracking || scrollView.isDecelerating || Self.labScrollCountsAsTouch else { return }
    let velocity = scrollView.isTracking ? -scrollView.panGestureRecognizer.velocity(in: scrollView).y : 0
    if let next = scrollTracker.offer(offset: offset, contentHeight: scrollView.contentSize.height, viewportHeight: scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom, velocity: velocity) {
      scrollDirection = next
    }
  }

  fileprivate func scrolledToTop() {
    scrollTracker.reset()
    if scrollDirection != .up { scrollDirection = .up }
  }

  private func askToOpenExternal(_ target: URL, app: ExternalApp) {
    handle(PageRequest(kind: .openExternal(target, app: app), host: host ?? "") { [weak self] answer in
      guard case .accepted = answer else { return }
      self?.engine?.openExternalURL?(target)
    })
  }

  private func scheduleSnapshot() {
    snapshotTask?.cancel()
    guard engine?.tabs.selectedTabID == id else { return }
    let generation = navigationGeneration
    snapshotTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1))
      while let self, !Task.isCancelled {
        guard self.navigationGeneration == generation, self.engine?.tabs.selectedTabID == self.id else { return }
        guard let webView = self.webView else { return }
        if !Self.isUserInteracting(with: webView) { break }
        try? await Task.sleep(for: .milliseconds(250))
      }
      guard let self, !Task.isCancelled, self.navigationGeneration == generation else { return }
      await self.captureSnapshot()
    }
  }

  private func fetchFavicon() {
    guard let webView, let pageURL = webView.url, pageURL.scheme?.hasPrefix("http") == true else { return }
    let script = """
    const links = [...document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"], link[rel="apple-touch-icon-precomposed"], link[rel="shortcut icon"]')];
    const scored = links.filter(l => l.href).map(l => {
      const rel = (l.getAttribute('rel') || '').toLowerCase();
      const size = parseInt((l.getAttribute('sizes') || '').split('x')[0], 10) || (rel.includes('apple') ? 180 : 16);
      const svg = (l.getAttribute('type') || '').includes('svg') || l.href.endsWith('.svg');
      return { href: l.href, score: svg ? 0 : Math.abs(96 - size) };
    }).sort((a, b) => a.score - b.score);
    return scored.length ? scored[0].href : null;
    """
    let tabID = id
    Task { [weak self] in
      let found = try? await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: ReadableContent.world)
      guard let self, let engine = self.engine else { return }
      let fallback = URL(string: "/favicon.ico", relativeTo: pageURL)?.absoluteString
      if let icon = (found as? String) ?? fallback { engine.tabs.update(tabID, faviconURL: icon) }
    }
  }

  static func withoutFragment(_ url: URL) -> String {
    let string = url.absoluteString
    return string.firstIndex(of: "#").map { String(string[..<$0]) } ?? string
  }

  static func title(for reason: PageNetworkReason) -> String {
    reason == .notPrivate ? String(localized: "This Connection Is Not Private") : String(localized: "This Webpage Couldn’t Load")
  }

  static func message(for error: NSError, host: String? = nil) -> String {
    if PageNetworkReason(error) == .notPrivate, let host, !host.isEmpty {
      return String(localized: "This website may be impersonating “\(host)” to steal your personal or financial information. You should go back to the previous page.")
    }
    guard error.domain == NSURLErrorDomain else { return String(localized: "Something went wrong while loading this page. Try again.") }
    switch error.code {
    case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
      return String(localized: "Your iPhone isn’t connected to the internet.")
    case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
      return String(localized: "The server can’t be found. Check the address and try again.")
    case NSURLErrorTimedOut:
      return String(localized: "The server took too long to respond. Try again later.")
    case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
      return String(localized: "The server stopped responding. Try again later.")
    case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
         NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorSecureConnectionFailed, NSURLErrorClientCertificateRejected,
         NSURLErrorClientCertificateRequired:
      return String(localized: "This website may be impersonating the site you asked for to steal your personal or financial information. You should go back to the previous page.")
    case NSURLErrorAppTransportSecurityRequiresSecureConnection:
      return String(localized: "This page needs a secure connection, and the site doesn’t offer one.")
    default:
      return String(localized: "Something went wrong while loading this page. Try again.")
    }
  }
}

@MainActor
final class WebTabCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIScrollViewDelegate {
  weak var tab: WebTab?

  init(tab: WebTab) {
    self.tab = tab
  }

  private func current(_ webView: WKWebView) -> WebTab? {
    WebViewCallbackRoute.owner(tab, of: webView) { $0.webView }
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
    guard let tab = current(webView) else { return (.cancel, preferences) }
    if let engine = tab.engine, let target = navigationAction.request.url, navigationAction.navigationType == .linkActivated,
       navigationAction.targetFrame?.isMainFrame ?? true, let targetHost = BrowserURL.host(of: target.absoluteString), targetHost != tab.host,
       engine.preferences.appLinks(for: targetHost, isPrivate: tab.isPrivate) == .app, let open = engine.openUniversalLink, await open(target) {
      return (.cancel, preferences)
    }
    guard current(webView) === tab else { return (.cancel, preferences) }
    if navigationAction.shouldPerformDownload {
      guard let target = navigationAction.request.url else { return (.cancel, preferences) }
      if navigationAction.targetFrame?.isMainFrame ?? true { tab.clearUnstartedLoad(to: target) }
      guard ResponseDownload.allowsScheme(target) else { return (.cancel, preferences) }
      let generation = tab.navigationGeneration
      let name = ResponseDownload.shownName(suggested: nil, url: target)
      let answer = await tab.askToDownload(name, canView: false, from: BrowserURL.host(of: target.absoluteString) ?? tab.host ?? "")
      guard current(webView) === tab, ResponseDownload.allowsActionDownload(answer: answer, superseded: tab.navigationGeneration != generation) else {
        return (.cancel, preferences)
      }
      return (.download, preferences)
    }
    return (tab.decidePolicy(for: navigationAction, preferences: preferences), preferences)
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    guard let tab = current(webView) else { return .cancel }
    let policy = await tab.decidePolicy(for: navigationResponse)
    return current(webView) === tab ? policy : .cancel
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    current(webView)?.didStartNavigation(navigation)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    current(webView)?.didCommit(navigation)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    current(webView)?.didFinish()
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
    current(webView)?.didFail(error, navigation: navigation, provisional: true)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
    current(webView)?.didFail(error, navigation: navigation, provisional: false)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    current(webView)?.processTerminated()
  }

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
    guard let tab = current(webView) else { return }
    tab.engine?.downloads.track(download, isPrivate: tab.isPrivate)
  }

  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
    guard let tab = current(webView) else { return }
    tab.engine?.downloads.track(download, isPrivate: tab.isPrivate)
  }

  func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    let method = challenge.protectionSpace.authenticationMethod
    if method == NSURLAuthenticationMethodServerTrust {
      guard let tab = current(webView), let engine = tab.engine else { return (.performDefaultHandling, nil) }
      return engine.certificateExceptions.serverTrustDecision(for: challenge, isPrivate: tab.isPrivate)
    }
    guard let tab = current(webView), [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(method) else {
      return (.performDefaultHandling, nil)
    }
    let space = challenge.protectionSpace
    let answer: PageRequest.Answer = await withCheckedContinuation { continuation in
      tab.handle(PageRequest(kind: .httpAuthentication(realm: space.realm, isProxy: space.isProxy(), failedBefore: challenge.previousFailureCount > 0, isSecure: space.receivesCredentialSecurely), host: space.host) { answer in
        continuation.resume(returning: answer)
      })
    }
    guard case .credential(let user, let password) = answer else { return (.cancelAuthenticationChallenge, nil) }
    return (.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
  }

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    guard let tab = current(webView), let engine = tab.engine, let url = navigationAction.request.url else { return nil }
    if case .external(let app) = ExternalLinks.route(url) {
      tab.handle(PageRequest(kind: .openExternal(url, app: app), host: tab.host ?? "") { [weak engine] answer in
        if case .accepted = answer { engine?.openExternalURL?(url) }
      })
      return nil
    }
    return engine.openPopup(from: tab, url: url, configuration: configuration)
  }

  func webViewDidClose(_ webView: WKWebView) {
    guard let tab = current(webView), let engine = tab.engine else { return }
    if let onCloseRequested = engine.onCloseRequested { onCloseRequested(tab.id) } else { engine.tabs.close(tab.id) }
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
    guard let tab = current(webView) else { return }
    await withCheckedContinuation { continuation in
      tab.handle(PageRequest(kind: .alert(message: message), host: frame.securityOrigin.host) { _ in continuation.resume() })
    }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
    guard let tab = current(webView) else { return false }
    let answer: PageRequest.Answer = await withCheckedContinuation { continuation in
      tab.handle(PageRequest(kind: .confirm(message: message), host: frame.securityOrigin.host) { continuation.resume(returning: $0) })
    }
    if case .accepted = answer { return true }
    return false
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
    guard let tab = current(webView) else { return nil }
    let answer: PageRequest.Answer = await withCheckedContinuation { continuation in
      tab.handle(PageRequest(kind: .prompt(message: prompt, defaultText: defaultText ?? ""), host: frame.securityOrigin.host) { continuation.resume(returning: $0) })
    }
    if case .text(let text) = answer { return text }
    return nil
  }

  func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
    guard let tab = current(webView), let engine = tab.engine else { return .deny }
    let site = SitePermissions.origin(scheme: origin.protocol, host: origin.host, port: origin.port)
    let kind: MediaCaptureKind = switch type {
    case .camera: .camera
    case .microphone: .microphone
    default: .cameraAndMicrophone
    }
    let needed: Set<SitePermission> = switch kind {
    case .camera: [.camera]
    case .microphone: [.microphone]
    case .cameraAndMicrophone: [.camera, .microphone]
    }
    if engine.isCaptureGranted(needed, origin: site, isPrivate: tab.isPrivate) {
      tab.noteCapture(needed, origin: site)
      return .grant
    }
    let answer: PageRequest.Answer = await withCheckedContinuation { continuation in
      tab.handle(PageRequest(kind: .mediaCapture(kind), host: origin.host) { continuation.resume(returning: $0) })
    }
    guard case .accepted = answer else { return .deny }
    guard tab.webView === webView else { return .deny }
    engine.grantCapture(needed, origin: site, host: origin.host, isPrivate: tab.isPrivate)
    tab.noteCapture(needed, origin: site)
    return .grant
  }

  func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision {
    guard let tab = current(webView), let engine = tab.engine else { return .deny }
    let site = SitePermissions.origin(scheme: origin.protocol, host: origin.host, port: origin.port)
    if engine.isCaptureGranted([.location], origin: site, isPrivate: tab.isPrivate) {
      tab.noteCapture([.location], origin: site)
      return .grant
    }
    let answer: PageRequest.Answer = await withCheckedContinuation { continuation in
      tab.handle(PageRequest(kind: .location, host: origin.host) { continuation.resume(returning: $0) })
    }
    guard case .accepted = answer else { return .deny }
    guard tab.webView === webView else { return .deny }
    engine.grantCapture([.location], origin: site, host: origin.host, isPrivate: tab.isPrivate)
    tab.noteCapture([.location], origin: site)
    return .grant
  }

  func webView(_ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? {
    guard let tab = current(webView), let engine = tab.engine, let link = elementInfo.linkURL else { return nil }
    let menuMode = LinkPreviewPolicy.contextMenu(for: link)
    guard menuMode != .none else { return nil }
    let tabID = tab.id
    let preview: UIContextMenuContentPreviewProvider?
    if menuMode == .menuWithPreview {
      let isPrivate = tab.isPrivate
      let dataStore = isPrivate && webView.configuration.websiteDataStore.isPersistent ? engine.privateDataStore() : webView.configuration.websiteDataStore
      let pageStyle = engine.pageStyle
      preview = { [weak engine] in
        LinkPreviewController(
          link: link,
          dataStore: dataStore,
          pageStyle: pageStyle,
          install: { controller, counter in
            engine?.blocker.install(on: controller, counter: counter)
          },
          prepare: { controller, targetHost in
            engine?.blocker.prepareNavigation(of: controller, toHost: targetHost, isPrivate: isPrivate)
          }
        )
      }
    } else {
      preview = nil
    }
    return UIContextMenuConfiguration(identifier: preview == nil ? nil : link as NSURL, previewProvider: preview) { [weak engine] suggested in
      let open = UIMenu(options: .displayInline, children: [
        UIAction(title: String(localized: "Open in New Tab"), image: UIImage(systemName: "plus.square.on.square")) { _ in
          engine?.openLink(link, from: tabID, inBackground: false)
        },
        UIAction(title: String(localized: "Open in Background"), image: UIImage(systemName: "square.on.square")) { _ in
          engine?.openLink(link, from: tabID, inBackground: true)
        },
      ])
      let share = UIMenu(options: .displayInline, children: [
        UIAction(title: String(localized: "Copy Link"), image: UIImage(systemName: "link")) { _ in
          engine?.copyLink(link)
        },
        UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
          engine?.share(link)
        },
        UIAction(title: String(localized: "Download Linked File"), image: UIImage(systemName: "arrow.down.circle")) { _ in
          engine?.download(link, from: tabID)
        },
      ])
      let duplicates = ["open", "copy link", "share", "reading list", "hide link preview", "show link preview"]
      let extra = suggested.filter { element in
        let title = element.title.lowercased()
        return !duplicates.contains { title.hasPrefix($0) || title.contains("reading list") }
      }
      return UIMenu(children: [open, share] + (extra.isEmpty ? [] : [UIMenu(options: .displayInline, children: extra)]))
    }
  }

  func webView(_ webView: WKWebView, contextMenuForElement elementInfo: WKContextMenuElementInfo, willCommitWithAnimator animator: any UIContextMenuInteractionCommitAnimating) {
    guard let link = elementInfo.linkURL, LinkPreviewPolicy.allowsInitial(link) else { return }
    animator.preferredCommitStyle = .pop
    animator.addCompletion { [weak self] in
      guard let tab = self?.current(webView) else { return }
      tab.load(link)
    }
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    tab?.handleScroll(scrollView)
  }

  func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
    tab?.scrolledToTop()
  }
}

extension UIColor {
  var hexString: String? {
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    guard getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
    return ColorHex.string(red: Double(red), green: Double(green), blue: Double(blue))
  }
}
#endif
