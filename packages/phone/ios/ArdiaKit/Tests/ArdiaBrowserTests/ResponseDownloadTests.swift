import Foundation
import Testing
@testable import ArdiaBrowser

@Suite struct ResponseDownloadTests {
  let page = URL(string: "https://files.example/reports")

  @Test func `a response the page can't show downloads, in any frame`() {
    #expect(ResponseDownload.wanted(canShow: false, mainFrame: true, disposition: nil, response: URL(string: "https://files.example/a.zip"), page: page))
    #expect(ResponseDownload.wanted(canShow: false, mainFrame: false, disposition: nil, response: URL(string: "https://ads.example/a.zip"), page: page))
  }

  @Test func `an attachment the page opens itself downloads`() {
    #expect(ResponseDownload.wanted(canShow: true, mainFrame: true, disposition: "attachment; filename=\"a.pdf\"", response: URL(string: "https://other.example/a.pdf"), page: page))
  }

  @Test func `an attachment in a frame from the page's own site downloads, as a hidden frame download`() {
    #expect(ResponseDownload.wanted(canShow: true, mainFrame: false, disposition: " Attachment; filename=\"a.pdf\"", response: URL(string: "https://FILES.example/fast/a.pdf"), page: page))
  }

  @Test func `an attachment in a frame from another site shows in the frame instead of downloading`() {
    #expect(!ResponseDownload.wanted(canShow: true, mainFrame: false, disposition: "attachment", response: URL(string: "https://ads.example/a.pdf"), page: page))
    #expect(!ResponseDownload.wanted(canShow: true, mainFrame: false, disposition: "attachment", response: nil, page: page))
  }

  @Test func `a response that is inline stays on the page`() {
    #expect(!ResponseDownload.wanted(canShow: true, mainFrame: true, disposition: "inline", response: page, page: page))
    #expect(!ResponseDownload.wanted(canShow: true, mainFrame: true, disposition: nil, response: page, page: page))
  }

  @Test func `the prompt names the file the server suggests`() {
    #expect(ResponseDownload.shownName(suggested: "Report Q3.pdf", url: URL(string: "https://files.example/d?id=7")) == "Report Q3.pdf")
  }

  @Test func `without a suggested name the prompt uses the link's last path part, decoded`() {
    #expect(ResponseDownload.shownName(suggested: nil, url: URL(string: "https://files.example/a/My%20Notes.zip")) == "My Notes.zip")
    #expect(ResponseDownload.shownName(suggested: "  ", url: URL(string: "https://files.example/")) == "files.example")
  }

  @Test func `a site can't put line breaks, control characters or a right-to-left override in the prompt`() {
    #expect(ResponseDownload.shownName(suggested: "a\nb\u{202E}c.txt", url: nil) == "abc.txt")
    #expect(ResponseDownload.shownName(suggested: "a\u{0007}b.txt", url: nil) == "ab.txt")
    #expect(ResponseDownload.shownName(suggested: "a\u{2066}b\u{2069}\u{2028}c.pdf", url: nil) == "abc.pdf")
    #expect(ResponseDownload.shownName(suggested: nil, url: URL(string: "https://files.example/a/doc%E2%80%AEfdp.exe")) == "docfdp.exe")
    #expect(ResponseDownload.shownName(suggested: nil, url: URL(string: "https://files.example/a/safe.pdf%0A%0AEvil")) == "safe.pdfEvil")
  }

  @Test func `path traversal, dot segments, and data URL payloads are sanitized`() {
    #expect(ResponseDownload.shownName(suggested: "../../etc/passwd", url: nil) == "passwd")
    #expect(ResponseDownload.shownName(suggested: "a\\..\\evil.exe", url: nil) == "evil.exe")
    #expect(ResponseDownload.shownName(suggested: "..", url: URL(string: "https://files.example/")) == "files.example")
    #expect(ResponseDownload.shownName(suggested: nil, url: URL(string: "https://files.example/a/%2E%2E")) == "files.example")
    #expect(ResponseDownload.shownName(suggested: nil, url: URL(string: "data:application/octet-stream;base64,AAAA")) == "this file")
  }

  @Test func `a long name is shortened and keeps its extension`() {
    let name = ResponseDownload.shownName(suggested: String(repeating: "x", count: 200) + ".dmg", url: nil)
    #expect(name.count == ResponseDownload.longestShownName)
    #expect(name.hasSuffix("….dmg"))
  }

  @Test func `action download schemes allow only web, blob and data`() {
    #expect(ResponseDownload.allowsScheme(URL(string: "https://files.example/a.zip")!))
    #expect(ResponseDownload.allowsScheme(URL(string: "http://files.example/a.zip")!))
    #expect(ResponseDownload.allowsScheme(URL(string: "blob:https://files.example/1234")!))
    #expect(ResponseDownload.allowsScheme(URL(string: "data:text/plain;base64,SGk=")!))
    #expect(!ResponseDownload.allowsScheme(URL(string: "file:///etc/passwd")!))
    #expect(!ResponseDownload.allowsScheme(URL(string: "javascript:alert(1)")!))
    #expect(!ResponseDownload.allowsScheme(URL(string: "tel:5551234")!))
    #expect(!ResponseDownload.allowsScheme(URL(string: "mailto:a@example.com")!))
    #expect(!ResponseDownload.allowsScheme(URL(string: "ardia-browse://home")!))
  }

  @Test func `superseded or cancelled download prompts never view or download`() {
    #expect(ResponseDownload.responseDecision(answer: .accepted, canView: true, superseded: false) == .download)
    #expect(ResponseDownload.responseDecision(answer: .dismissed, canView: true, superseded: false) == .view)
    #expect(ResponseDownload.responseDecision(answer: .dismissed, canView: false, superseded: false) == .cancel)
    #expect(ResponseDownload.responseDecision(answer: .cancelled, canView: true, superseded: false) == .cancel)
    #expect(ResponseDownload.responseDecision(answer: .accepted, canView: true, superseded: true) == .cancel)
    #expect(ResponseDownload.responseDecision(answer: .dismissed, canView: true, superseded: true) == .cancel)
    #expect(ResponseDownload.allowsActionDownload(answer: .accepted, superseded: false))
    #expect(!ResponseDownload.allowsActionDownload(answer: .accepted, superseded: true))
    #expect(!ResponseDownload.allowsActionDownload(answer: .cancelled, superseded: false))
    #expect(!ResponseDownload.allowsActionDownload(answer: .dismissed, superseded: false))
  }

  @Test func `saved download filenames strip traversal, control and bidi chars and stay bounded`() {
    let dir = URL(fileURLWithPath: "/tmp/ardia-download-name-test", isDirectory: true)
    #expect(DownloadManager.uniqueURL(in: dir, for: "../../secret\u{202E}fdp.exe").lastPathComponent == "secretfdp.exe")
    #expect(DownloadManager.uniqueURL(in: dir, for: "folder\\sub\\a:b\nc.pdf").lastPathComponent == "a-bc.pdf")
    #expect(DownloadManager.uniqueURL(in: dir, for: "..").lastPathComponent == "Download")
    #expect(DownloadManager.uniqueURL(in: dir, for: "...").lastPathComponent == "Download")
    let long = DownloadManager.uniqueURL(in: dir, for: String(repeating: "é", count: 200) + ".pdf").lastPathComponent
    #expect(long.utf8.count <= 200)
    #expect(long.hasSuffix(".pdf"))
    #expect(!long.hasPrefix("."))
  }

  @Test func `separators followed by joining or combining scalars never escape the downloads directory`() {
    let dir = URL(fileURLWithPath: "/tmp/ardia-download-name-test", isDirectory: true)
    let variants = [
      "../\u{200D}../\u{200D}outside.pdf",
      "../\u{0301}../\u{0301}outside.pdf",
      "..\\\u{0301}..\\\u{0301}outside.pdf",
      "..\\\u{200D}..\\\u{200D}outside.pdf",
      "a/\u{0301}b.pdf",
      "a\\\u{0301}b.pdf",
      "../\u{200D}..",
      "../\u{0301}",
      "dir/sub/file.pdf/",
    ]
    #expect(ResponseDownload.sanitizedFileName("../\u{200D}../\u{200D}outside.pdf") == "outside.pdf")
    #expect(ResponseDownload.sanitizedFileName("../\u{200D}..") == "")
    #expect(ResponseDownload.sanitizedFileName("dir/sub/file.pdf/") == "")
    for raw in variants {
      let sanitized = ResponseDownload.sanitizedFileName(raw)
      #expect(!sanitized.unicodeScalars.contains("/"), "slash remained for \(raw)")
      #expect(!sanitized.unicodeScalars.contains("\\"), "backslash remained for \(raw)")
      let dest = DownloadManager.uniqueURL(in: dir, for: raw)
      #expect(dest.standardizedFileURL.deletingLastPathComponent() == dir.standardizedFileURL, "escaped dir for \(raw)")
    }
  }
}

@Suite struct FailedLoadTests {
  let previous = URL(string: "https://previous.example/")
  let pending = URL(string: "https://pending.example/path")

  @Test func `a load that fails before commit retries the address that failed, not the page before it`() {
    let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://failed.example/a")!])
    #expect(FailedLoad.address(of: error, provisional: true, committed: previous) == URL(string: "https://failed.example/a"))
  }

  @Test func `a provisional failure reads string failing URLs and never falls back to the previous committed page`() {
    let stringError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: ["NSErrorFailingURLStringKey": "https://failed-str.example/a"])
    #expect(FailedLoad.address(of: stringError, provisional: true, committed: previous, pending: pending) == URL(string: "https://failed-str.example/a"))
    #expect(FailedLoad.errorAddress(of: stringError) == URL(string: "https://failed-str.example/a"))

    let missingURL = NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted, userInfo: [:])
    #expect(FailedLoad.errorAddress(of: missingURL) == nil)
    #expect(FailedLoad.address(of: missingURL, provisional: true, committed: previous, pending: nil) == nil)
    #expect(FailedLoad.address(of: missingURL, provisional: true, committed: previous, pending: pending) == pending)

    let blankError = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "about:blank")!])
    #expect(FailedLoad.errorAddress(of: blankError) == nil)
    #expect(FailedLoad.address(of: blankError, provisional: true, committed: previous, pending: pending) == pending)
  }

  @Test func `a load that fails after commit retries the committed page and skips about blank`() {
    let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://cdn.example/x.js")!])
    #expect(FailedLoad.address(of: error, provisional: false, committed: previous) == previous)
    #expect(FailedLoad.address(of: error, provisional: false, committed: URL(string: "about:blank"), pending: pending) == pending)
  }
}
