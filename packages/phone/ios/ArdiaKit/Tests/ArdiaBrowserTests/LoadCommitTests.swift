import Foundation
import Testing
#if canImport(UIKit)
import WebKit
#endif
@testable import ArdiaBrowser

@Suite struct LoadCommitTests {
  @Test func `a load that starts has not committed until WebKit commits it`() {
    #expect(!PageLoadCommit.after(loading: true, wasLoading: false, committed: true))
    #expect(!PageLoadCommit.after(loading: true, wasLoading: true, committed: false))
    #expect(PageLoadCommit.after(loading: true, wasLoading: true, committed: true), "the commit came during the load")
  }

  @Test func `a load that stops or fails before it commits leaves the page it was showing committed`() {
    #expect(PageLoadCommit.after(loading: false, wasLoading: true, committed: false))
    #expect(PageLoadCommit.after(loading: false, wasLoading: false, committed: true))
  }

  #if canImport(UIKit)
  @MainActor
  @Test(arguments: [true, false])
  func `ending a provisional load restores the committed page zoom`(stop: Bool) async throws {
    let fixture = try NightShadeEngineFixture()
    defer { fixture.cleanUp() }
    let committed = try #require(URL(string: "https://committed.example/"))
    let pending = try #require(URL(string: "\(BrowserURL.browseScheme)://pending/hold"))
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let responses = HeldResponses()
    configuration.setURLSchemeHandler(responses, forURLScheme: BrowserURL.browseScheme)
    let tab = fixture.engine.tabs.open(.url(committed), isPrivate: false)
    let page = WebTab(id: tab.id, engine: fixture.engine, url: committed, popupConfiguration: configuration)
    page.makeLive { DeferredStopWebView(frame: .zero, configuration: $0) }
    defer { page.discard() }

    #expect(page.loadHTML("<p>Committed page</p>", baseURL: committed))
    try await NightShadePages.waitUntil("committed page finished") { page.committedDocuments == 1 && !page.isLoading }
    let webView = try #require(page.webView as? DeferredStopWebView)
    #expect(page.setPageZoom(1.5, expectedURL: committed.absoluteString, expectedGeneration: page.navigationGeneration) == 1.5)
    page.load(pending)
    try #require(await responses.waitUntilHolding(within: .seconds(5)))
    #expect(page.pageZoom == 1)
    #expect(webView.pageZoom == 1)
    #expect(page.setPageZoom(1.15, expectedURL: committed.absoluteString, expectedGeneration: page.navigationGeneration) == nil)

    if stop {
      webView.defersStop = true
      page.stopLoading()
      #expect(webView.url == pending)
      #expect(page.pageZoom == 1.5)
      #expect(webView.pageZoom == 1.5)
      let endedLoads = page.endedLoads
      webView.defersStop = false
      webView.stopLoading()
      try await NightShadePages.waitUntil("provisional cancellation reported") {
        webView.url == committed && page.endedLoads >= endedLoads + 2
      }
    } else {
      responses.release(failing: URLError(.cannotConnectToHost))
      try await NightShadePages.waitUntil("provisional page failed") { page.failure != nil }
    }

    #expect(page.pageZoom == 1.5)
    #expect(webView.pageZoom == 1.5)
    page.zoomIn()
    #expect(page.pageZoom == 1.75)
    #expect(webView.pageZoom == 1.75)
    #expect(fixture.engine.preferences.settings(for: "committed.example").pageZoom == 1.75)
  }
  #endif

  @Test func `a URL change while nothing loads is a same-document route, and one during a load is not`() {
    #expect(PageLoadCommit.sameDocument(loading: false, hadURL: true), "pushState, replaceState or a hash route")
    #expect(!PageLoadCommit.sameDocument(loading: true, hadURL: true), "a provisional load keeps the page it shows until it commits")
    #expect(!PageLoadCommit.sameDocument(loading: false, hadURL: false), "the first URL")
  }
}

#if canImport(UIKit)
private final class DeferredStopWebView: FindReportingWebView {
  var defersStop = false

  override func stopLoading() {
    if !defersStop { super.stopLoading() }
  }
}
#endif
