import Foundation
import Testing

@testable import ArdiaDesign

struct SystemLinkKeyTests {
  let directory = URL.temporaryDirectory.appending(path: "SystemLinkKeyTests-\(UUID().uuidString)", directoryHint: .isDirectory)

  @Test func `the first reader makes one key and every later reader, in any process, gets the same one`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = try #require(SystemLinkKey.stored(in: directory))
    #expect(first.count == 64)
    #expect(SystemLinkKey.stored(in: directory) == first)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).sorted() == [".\(SystemLinkKey.fileName).lock", SystemLinkKey.fileName])
  }

  @Test(arguments: [false, true])
  func `racing readers agree on the key after creation or repair`(damaged: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let folder = directory
    if damaged {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("damaged".utf8).write(to: folder.appending(path: SystemLinkKey.fileName))
    }
    let keys = await withTaskGroup(of: String?.self) { group in
      for _ in 0..<16 { group.addTask { SystemLinkKey.stored(in: folder) } }
      return await group.reduce(into: Set<String?>()) { $0.insert($1) }
    }
    let stored = try #require(SystemLinkKey.stored(in: folder))
    #expect(keys == [stored])
  }

  @Test func `a damaged key file is replaced instead of trusting it`() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("guess".utf8).write(to: directory.appending(path: SystemLinkKey.fileName))
    let key = try #require(SystemLinkKey.stored(in: directory))
    #expect(key != "guess")
    #expect(SystemLinkKey.stored(in: directory) == key)
  }

  @Test(arguments: [SystemLink.voiceSearch, .incognito, .search(query: "red + pandas & otters"), .search(query: nil)])
  func `a signed link still parses to itself and keeps the key private`(link: SystemLink) throws {
    let key = String(repeating: "ab", count: 32)
    let signed = link.url(signedWith: key)
    #expect(SystemLink(signed) == link)
    #expect(!signed.absoluteString.contains(key))
    #expect(SystemLinkKey.isSigned(signed, by: key))
  }

  @Test func `a signature only verifies for its command and parameters`() throws {
    let key = String(repeating: "ab", count: 32)
    let signed = SystemLink.search(query: "red pandas").url(signedWith: key)
    let original = try #require(URLComponents(url: signed, resolvingAgainstBaseURL: false))
    let signature = try #require(original.queryItems?.first { $0.name == "sig" })
    var changed = original
    changed.host = "incognito"
    #expect(!SystemLinkKey.isSigned(try #require(changed.url), by: key))
    changed = original
    changed.queryItems = [URLQueryItem(name: "q", value: "otters"), signature]
    #expect(!SystemLinkKey.isSigned(try #require(changed.url), by: key))
    changed.queryItems = (original.queryItems ?? []) + [signature]
    #expect(!SystemLinkKey.isSigned(try #require(changed.url), by: key))
    #expect(!SystemLinkKey.isSigned(signed, by: String(repeating: "cd", count: 32)))
    #expect(!SystemLinkKey.isSigned(SystemLink.voiceSearch.url, by: key))
    #expect(!SystemLinkKey.isSigned(try #require(URL(string: "ardia://voice?key=\(key)")), by: key))
  }

  @Test func `UTF-8 link bytes and UTF-16 text cutoffs keep whole scalars`() throws {
    let prefix = "https://example.com/"
    let full = prefix + String(repeating: "a", count: SystemInputLimits.longestLink - prefix.utf8.count - 7) + "界🦦"
    #expect(SystemInputLimits.fitsLink(full))
    #expect(!SystemInputLimits.fitsLink(full + "a"))
    #expect(!SystemInputLimits.fitsLink(prefix + String(repeating: "界", count: 12_000)))
    #expect(SystemInputLimits.pageTitle(String(repeating: "a", count: 1025)).utf16.count == 1024)
    let title = String(repeating: "界", count: 1023)
    #expect(SystemInputLimits.pageTitle(title + "🦦") == title)
    #expect(SystemInputLimits.pageTitle(String(repeating: "🦦", count: 513)).utf16.count == 1024)

    let query = String(repeating: "界", count: SystemInputLimits.longestQuery - 1)
    let link = SystemInputLimits.sharedSearch(query + String(repeating: "🦦", count: 4000))
    let key = String(repeating: "ab", count: 32)
    let signed = link.url(signedWith: key)
    #expect(SystemInputLimits.fitsLink(signed.absoluteString))
    #expect(SystemLink(signed) == .search(query: query))
    #expect(SystemLinkKey.isSigned(signed, by: key))
  }

  @Test func `no key on this device means no link is trusted`() throws {
    #expect(!SystemLinkKey.isSigned(SystemLink.voiceSearch.url(signedWith: "abc"), by: nil))
  }

  @Test func `encoding a shared page can exceed the URL intake limit`() throws {
    let url = try #require(URL(string: "https://example.com/?x=" + String(repeating: "&", count: 12_000) + "z"))
    #expect(SystemInputLimits.fitsLink(url.absoluteString))
    #expect(!SystemInputLimits.fitsLink(SystemLink.open(url).url.absoluteString))
  }
}
