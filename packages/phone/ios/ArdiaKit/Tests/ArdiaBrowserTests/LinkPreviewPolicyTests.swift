import Foundation
import Testing
import WebKit
@testable import ArdiaBrowser

@Suite struct LinkPreviewPolicyTests {
  @Test func `initial previews allow only http and https web links`() {
    #expect(LinkPreviewPolicy.allowsInitial(URL(string: "https://example.com/article")!))
    #expect(LinkPreviewPolicy.allowsInitial(URL(string: "http://example.com/")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "file:///etc/passwd")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "javascript:alert(1)")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "vbscript:msgbox(1)")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "data:text/html,<h1>hi</h1>")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "blob:https://example.com/1234")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "about:blank")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "ardia-browse://settings")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "tel:5551234")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "mailto:a@example.com")!))
    #expect(!LinkPreviewPolicy.allowsInitial(URL(string: "https://apps.apple.com/us/app/id123")!))
  }

  @Test func `context menu preserves blob and data links without live previews while hiding blocked and external links`() {
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "https://example.com/article")!) == .menuWithPreview)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "http://example.com/")!) == .menuWithPreview)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "blob:https://example.com/1234")!) == .menuOnly)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "data:text/html,<h1>hi</h1>")!) == .menuOnly)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "about:blank")!) == .menuOnly)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "file:///etc/passwd")!) == .menuOnly)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "\(BrowserURL.browseScheme)://settings")!) == .menuOnly)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "ardia-browse://settings")!) == .none)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "javascript:alert(1)")!) == .none)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "vbscript:msgbox(1)")!) == .none)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "tel:5551234")!) == .none)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "mailto:a@example.com")!) == .none)
    #expect(LinkPreviewPolicy.contextMenu(for: URL(string: "https://apps.apple.com/us/app/id123")!) == .none)
  }

  @Test func `preview navigations block unsafe redirects, downloads, popups and non-web subframes`() {
    #expect(LinkPreviewPolicy.allowsNavigation(URL(string: "https://redirect.example/target")!, isMainFrame: true, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "https://redirect.example/target")!, isMainFrame: true, hasTargetFrame: false, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "https://redirect.example/a.zip")!, isMainFrame: true, hasTargetFrame: true, isDownload: true))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "file:///etc/passwd")!, isMainFrame: true, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "javascript:alert(1)")!, isMainFrame: true, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "https://apps.apple.com/us/app/id123")!, isMainFrame: true, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "tel:5551234")!, isMainFrame: true, hasTargetFrame: true, isDownload: false))

    #expect(LinkPreviewPolicy.allowsNavigation(URL(string: "https://embed.example/frame")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
    #expect(LinkPreviewPolicy.allowsNavigation(URL(string: "about:blank")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
    #expect(LinkPreviewPolicy.allowsNavigation(URL(string: "about:srcdoc")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "javascript:alert(1)")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "file:///etc/passwd")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "data:text/html,hi")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
    #expect(!LinkPreviewPolicy.allowsNavigation(URL(string: "ardia-browse://home")!, isMainFrame: false, hasTargetFrame: true, isDownload: false))
  }

  @Test func `preview responses refuse downloads and all attachment headers across frames and origins`() {
    let page = URL(string: "https://example.com/")
    let crossOrigin = URL(string: "https://ads.other.example/frame.pdf")
    #expect(LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: true, disposition: nil, response: page, page: page))
    #expect(LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: true, disposition: "inline", response: page, page: page))
    #expect(LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: false, disposition: "inline", response: crossOrigin, page: page))
    #expect(!LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: true, disposition: "attachment; filename=\"a.html\"", response: page, page: page))
    #expect(!LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: false, disposition: "attachment; filename=\"a.pdf\"", response: page, page: page))
    #expect(!LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: false, disposition: "attachment; filename=\"a.pdf\"", response: crossOrigin, page: page))
    #expect(!LinkPreviewPolicy.allowsResponse(canShow: true, mainFrame: false, disposition: " Attachment", response: nil, page: page))
    #expect(!LinkPreviewPolicy.allowsResponse(canShow: false, mainFrame: true, disposition: nil, response: page, page: page))
    #expect(!LinkPreviewPolicy.allowsResponse(canShow: false, mainFrame: false, disposition: nil, response: crossOrigin, page: page))
  }

  @MainActor
  @Test func `installing blocker on a preview controller registers consent scripts with a separate counter`() throws {
    let suite = "ardia.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let directory = URL.temporaryDirectory.appending(path: "ardia-preview-blocker-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let blocker = ContentBlocker(settings: BlockingSettings(defaults: defaults), directory: directory, defaults: defaults)
    let previewController = WKUserContentController()
    let tabCounter = BlockedResourceCounter()
    let previewCounter = BlockedResourceCounter()
    blocker.install(on: previewController, counter: previewCounter)
    blocker.prepareNavigation(of: previewController, toHost: "example.com", isPrivate: false)
    #expect(previewController.userScripts.count >= 2)
    #expect(previewController.userScripts.contains { $0.source == BlockingScripts.consent })
    #expect(tabCounter.count == 0)
  }
}
