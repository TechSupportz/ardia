import Foundation

enum LinkContextMenuDecision: Equatable, Sendable {
  case none
  case menuOnly
  case menuWithPreview
}

enum LinkPreviewPolicy {
  static func contextMenu(for url: URL) -> LinkContextMenuDecision {
    guard ExternalLinks.route(url, isMainFrame: true) == .web else { return .none }
    return allowsInitial(url) ? .menuWithPreview : .menuOnly
  }

  static func allowsInitial(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
    return ExternalLinks.route(url, isMainFrame: true) == .web
  }

  static func allowsNavigation(_ url: URL, isMainFrame: Bool, hasTargetFrame: Bool, isDownload: Bool) -> Bool {
    guard !isDownload, hasTargetFrame, let scheme = url.scheme?.lowercased() else { return false }
    if isMainFrame { return allowsInitial(url) }
    if scheme == "about" {
      let lower = url.absoluteString.lowercased()
      return lower == "about:blank" || lower == "about:srcdoc"
    }
    return (scheme == "http" || scheme == "https") && ExternalLinks.route(url, isMainFrame: false) == .web
  }

  static func allowsResponse(canShow: Bool, mainFrame: Bool, disposition: String?, response: URL?, page: URL?) -> Bool {
    canShow && !ResponseDownload.isAttachment(disposition)
  }
}

#if canImport(UIKit)
import UIKit
import WebKit

@MainActor
final class LinkPreviewController: UIViewController, WKNavigationDelegate {
  private let link: URL
  private let configuration: WKWebViewConfiguration
  private let pageStyle: UIUserInterfaceStyle
  private let blockedResources = BlockedResourceCounter()
  private let prepare: (WKUserContentController, String?) -> Void
  private var webView: WKWebView?

  init(
    link: URL,
    dataStore: WKWebsiteDataStore,
    pageStyle: UIUserInterfaceStyle = .unspecified,
    install: (WKUserContentController, BlockedResourceCounter) -> Void,
    prepare: @escaping (WKUserContentController, String?) -> Void
  ) {
    self.link = link
    self.pageStyle = pageStyle
    self.prepare = prepare
    configuration = WebTab.makeConfiguration(dataStore: dataStore)
    configuration.allowsInlineMediaPlayback = false
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    configuration.allowsPictureInPictureMediaPlayback = false
    configuration.allowsAirPlayForMediaPlayback = false
    configuration.dataDetectorTypes = []
    install(configuration.userContentController, blockedResources)
    prepare(configuration.userContentController, BrowserURL.host(of: link.absoluteString))
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func loadView() {
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.overrideUserInterfaceStyle = pageStyle
    webView.navigationDelegate = self
    webView.uiDelegate = nil
    webView.allowsLinkPreview = false
    webView.isUserInteractionEnabled = false
    webView.backgroundColor = .systemBackground
    webView.load(URLRequest(url: link))
    self.webView = webView
    view = webView
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    webView?.stopLoading()
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
    guard let target = navigationAction.request.url else { return .cancel }
    let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
    guard LinkPreviewPolicy.allowsNavigation(target, isMainFrame: isMainFrame, hasTargetFrame: navigationAction.targetFrame != nil, isDownload: navigationAction.shouldPerformDownload) else {
      return .cancel
    }
    if isMainFrame {
      prepare(webView.configuration.userContentController, BrowserURL.host(of: target.absoluteString))
    }
    return .allow
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
    return LinkPreviewPolicy.allowsResponse(
      canShow: navigationResponse.canShowMIMEType,
      mainFrame: navigationResponse.isForMainFrame,
      disposition: disposition,
      response: navigationResponse.response.url,
      page: webView.url
    ) ? .allow : .cancel
  }

  func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
      return (.performDefaultHandling, nil)
    }
    return (.cancelAuthenticationChallenge, nil)
  }

  isolated deinit {
    webView?.stopLoading()
    webView?.navigationDelegate = nil
    configuration.userContentController.removeAllContentRuleLists()
    configuration.userContentController.removeAllUserScripts()
    configuration.userContentController.removeScriptMessageHandler(forName: BlockingScripts.handlerName, contentWorld: ContentBlocker.world)
  }
}
#endif
