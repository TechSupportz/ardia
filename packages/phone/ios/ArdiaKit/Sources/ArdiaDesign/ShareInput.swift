import Foundation
import Synchronization
import UniformTypeIdentifiers

public struct SharedItem: Equatable, Sendable {
  public enum Content: Equatable, Sendable {
    case page(URL)
    case links([URL])
    case search(String)
    case refused(String)
    case nothing
  }

  public var content: Content
  public var title: String

  public init(content: Content, title: String = "") {
    self.content = content
    self.title = title
  }

  public static let loading = SharedItem(content: .nothing)

  public var url: URL? {
    if case .page(let url) = content { return url }
    return nil
  }

  public var host: String? {
    url?.host(percentEncoded: false).map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
  }

  public var displayTitle: String {
    title.isEmpty ? (host ?? "") : title
  }

  public func choosing(_ url: URL) -> SharedItem {
    SharedItem(content: .page(url), title: "")
  }
}

public enum ShareInput {
  public static let textLimit = 64 * 1024
  public static let rawTextLimit = 1024 * 1024
  public static let providerLimit = 16
  public static let linkLimit = 10
  public static let deadline: Duration = .seconds(3)
  static let safariURLLimit = 8192
  public static let preprocessingKey = "NSExtensionJavaScriptPreprocessingResultsKey"

  public enum Loaded: Equatable, Sendable {
    case page(url: String, title: String)
    case oversizedPage
    case url(URL)
    case text(String)
  }

  public struct Request {
    public var providers: [NSItemProvider]
    public var contextTitle: String

    public init(providers: [NSItemProvider], contextTitle: String) {
      self.providers = providers
      self.contextTitle = contextTitle
    }
  }

  public static func request(from items: [NSExtensionItem]) -> Request {
    let providers = Array(items.flatMap { $0.attachments ?? [] }.prefix(providerLimit))
    let title = items.lazy.compactMap { $0.attributedContentText?.string ?? $0.attributedTitle?.string }.first ?? ""
    return Request(providers: providers, contextTitle: title)
  }

  @concurrent
  public static func read(_ request: sending Request, deadline: Duration = deadline) async -> SharedItem {
    let work = DispatchQueue.global(qos: .userInitiated)
    let seconds = Double(deadline.components.seconds) + Double(deadline.components.attoseconds) / 1e18
    let end = DispatchTime.now() + seconds
    return await read(request, endingAt: end, now: { .now() }, scheduleExpiry: { expire in
      work.asyncAfter(deadline: end, execute: expire)
    })
  }

  @concurrent
  static func read(
    _ request: sending Request,
    endingAt deadline: DispatchTime,
    now: @escaping @Sendable () -> DispatchTime,
    scheduleExpiry: @Sendable (@escaping @Sendable () -> Void) -> Void
  ) async -> SharedItem {
    let loaded = await load(request.providers, endingAt: deadline, now: now, scheduleExpiry: scheduleExpiry)
    return resolve(loaded, contextTitle: request.contextTitle)
  }

  public static func resolve(_ loaded: [Loaded], contextTitle: String) -> SharedItem {
    var web: [URL] = []
    var page: URL?
    var refused: String?
    var title = ""
    var texts: [String] = []
    func take(_ url: URL) {
      switch SharedLink.check(url.absoluteString) {
      case .success(let clean):
        if !web.contains(clean) { web.append(clean) }
      case .failure:
        if refused == nil { refused = url.scheme?.lowercased() ?? "" }
      }
    }
    for item in loaded {
      switch item {
      case .oversizedPage:
        return SharedItem(content: .refused("https"))
      case .page(let url, let pageTitle):
        if let clean = SharedLink.sendable(url) {
          if page == nil { page = clean }
          if page == clean && title.isEmpty { title = pageTitle }
        } else if let parsed = URL(string: url) {
          take(parsed)
        }
      case .url(let url):
        take(url)
      case .text(let text):
        texts.append(text)
      }
    }
    if let page {
      let cleanTitle = sanitizedTitle(title.isEmpty ? contextTitle : title)
      return SharedItem(content: .page(page), title: cleanTitle == page.absoluteString ? "" : cleanTitle)
    }
    for text in texts where web.count < linkLimit {
      for link in links(in: text) { take(link) }
      if let scheme = refusedScheme(in: text), refused == nil { refused = scheme }
    }
    if title.isEmpty { title = contextTitle }
    if title.isEmpty, web.count == 1, let text = texts.first, links(in: text).count <= 1 {
      let stripped = text.replacingOccurrences(of: web[0].absoluteString, with: "")
      title = stripped
    }
    let cleanTitle = sanitizedTitle(title)
    switch web.count {
    case 0:
      if let refused { return SharedItem(content: .refused(refused)) }
      if let query = texts.lazy.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) {
        return SharedItem(content: .search(query))
      }
      return SharedItem(content: .nothing)
    case 1:
      return SharedItem(content: .page(web[0]), title: cleanTitle == web[0].absoluteString ? "" : cleanTitle)
    default:
      return SharedItem(content: .links(Array(web.prefix(linkLimit))))
    }
  }

  static func sanitizedTitle(_ title: String) -> String {
    guard title.utf8.count <= textLimit else { return "" }
    return SharedLink.title(title)
  }

  static func links(in text: String) -> [URL] {
    let bounded = String(text.prefix(textLimit))
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
    let range = NSRange(bounded.startIndex..., in: bounded)
    var found: [URL] = []
    for match in detector.matches(in: bounded, range: range) {
      guard let url = match.url, SharedLink.sendable(url.absoluteString) != nil, !found.contains(url) else { continue }
      found.append(url)
      if found.count > linkLimit { break }
    }
    return found
  }

  static func refusedScheme(in text: String) -> String? {
    let trimmed = text.prefix(textLimit).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    for scheme in ["javascript", "file", "data"] where trimmed.hasPrefix(scheme + ":") { return scheme }
    return nil
  }

  private static func load(
    _ providers: [NSItemProvider],
    endingAt deadline: DispatchTime,
    now: @escaping @Sendable () -> DispatchTime,
    scheduleExpiry: @Sendable (@escaping @Sendable () -> Void) -> Void
  ) async -> [Loaded] {
    guard !providers.isEmpty else { return [] }
    let work = DispatchQueue.global(qos: .userInitiated)
    let metadata = providers.indices.filter { providers[$0].hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) }
    let gather = Gather(expected: providers.count, metadata: Set(metadata), deadline: deadline, now: now)
    return await withCheckedContinuation { continuation in
      gather.start(continuation)
      scheduleExpiry { gather.expire() }
      for (index, item) in providers.enumerated() {
        nonisolated(unsafe) let provider = item
        work.async {
          loadOne(provider, active: { gather.isActive }, metadataFailed: { gather.metadataFailed(at: index) }) { loaded, finished in
            gather.put(loaded, at: index, finished: finished)
          }
        }
      }
    }
  }

  static func loadOne(
    _ item: NSItemProvider,
    active: @escaping @Sendable () -> Bool,
    metadataFailed: @escaping @Sendable () -> Void,
    put: @escaping @Sendable (Loaded?, Bool) -> Void
  ) {
    nonisolated(unsafe) let provider = item
    let loadText: @Sendable (URL?) -> Void = { fallback in
      guard active() else { return }
      let preferred = fallback.map(Loaded.url)
      guard provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) else { return put(preferred, true) }
      _ = provider.loadObject(ofClass: String.self) { raw, error in
        guard active() else { return }
        guard error == nil, let raw, let loaded = Self.text(from: raw) else { return put(preferred, true) }
        if let fallback {
          guard case .text(let bounded) = loaded else { return put(preferred, true) }
          let trimmed = bounded.trimmingCharacters(in: .whitespacesAndNewlines)
          if case .failure(.notWeb) = SharedLink.check(fallback.absoluteString) {
            guard !trimmed.isEmpty, URL(string: trimmed) != fallback else { return put(preferred, true) }
          } else {
            guard bounded == raw, URL(string: trimmed) == fallback,
              links(in: bounded).count > 1
            else { return put(preferred, true) }
          }
        }
        put(loaded, true)
      }
    }
    let loadURL: @Sendable () -> Void = {
      guard active() else { return }
      guard provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) else { return loadText(nil) }
      _ = provider.loadObject(ofClass: URL.self) { url, error in
        guard active() else { return }
        guard error == nil, let url else { return loadText(nil) }
        let raw = url.absoluteString
        let unshareable = SharedLink.check(raw) == .failure(.notWeb)
        let mayContainSeveralLinks = raw.utf8.count <= SharedLink.urlLimit
          && raw.removingPercentEncoding?.range(of: #"\s+https?://"#, options: [.regularExpression, .caseInsensitive]) != nil
        if unshareable || mayContainSeveralLinks {
          put(.url(url), false)
          loadText(url)
        } else {
          put(.url(url), true)
        }
      }
    }
    guard active() else { return }
    guard provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) else { return loadURL() }
    provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, error in
      guard active() else { return }
      if error == nil, let page = page(from: item) { put(page, true) }
      else {
        metadataFailed()
        loadURL()
      }
    }
  }

  static func page(from item: (any NSSecureCoding)?) -> Loaded? {
    guard let dictionary = item as? [String: Any],
      let results = dictionary[preprocessingKey] as? [String: Any], let url = results["url"] as? String
    else { return nil }
    if results["oversized"] as? Bool == true || url.utf16.count > safariURLLimit { return .oversizedPage }
    guard url.utf8.count <= SharedLink.urlLimit, URL(string: url)?.scheme != nil else { return nil }
    let title = sanitizedTitle(results["title"] as? String ?? "")
    return .page(url: url, title: title)
  }

  static func text(from raw: String) -> Loaded? {
    guard !raw.isEmpty, raw.utf8.count <= rawTextLimit else { return nil }
    let bytes = raw.utf8
    var end = bytes.prefix(textLimit).endIndex
    if end != bytes.endIndex {
      while bytes[end] & 0b1100_0000 == 0b1000_0000 { bytes.formIndex(before: &end) }
    }
    return .text(String(decoding: bytes[..<end], as: UTF8.self))
  }

  final class Gather: Sendable {
    struct State {
      var slots: [Loaded?]
      var remaining: Int
      var metadata: Set<Int>
      var finished: Set<Int> = []
      var continuation: CheckedContinuation<[Loaded], Never>?
    }

    private let state: Mutex<State>
    private let deadline: DispatchTime
    private let now: @Sendable () -> DispatchTime

    var isActive: Bool {
      now() < deadline && state.withLock { $0.continuation != nil }
    }

    init(expected: Int, metadata: Set<Int>, deadline: DispatchTime, now: @escaping @Sendable () -> DispatchTime = { .now() }) {
      self.deadline = deadline
      self.now = now
      state = Mutex(State(slots: Array(repeating: nil, count: expected), remaining: expected, metadata: metadata, continuation: nil))
    }

    func start(_ continuation: CheckedContinuation<[Loaded], Never>) {
      state.withLock { $0.continuation = continuation }
    }

    func metadataFailed(at index: Int) {
      state.withLock { state in
        guard now() < deadline, state.continuation != nil else { return }
        state.metadata.remove(index)
      }
    }

    func put(_ loaded: Loaded?, at index: Int, finished: Bool) {
      let finished: (CheckedContinuation<[Loaded], Never>, [Loaded])? = state.withLock { state in
        guard now() < deadline, state.continuation != nil, !state.finished.contains(index) else { return nil }
        state.slots[index] = loaded
        guard finished else { return nil }
        state.metadata.remove(index)
        state.finished.insert(index)
        state.remaining -= 1
        guard state.remaining == 0, let continuation = state.continuation else { return nil }
        state.continuation = nil
        return (continuation, state.slots.compactMap(\.self))
      }
      if let finished { finished.0.resume(returning: finished.1) }
    }

    func expire() {
      let finished: (CheckedContinuation<[Loaded], Never>, [Loaded])? = state.withLock { state in
        guard let continuation = state.continuation else { return nil }
        state.continuation = nil
        let loaded = state.slots.compactMap(\.self)
        if !state.metadata.isEmpty && loaded.contains(where: {
          guard case .url(let url) = $0 else { return false }
          return url.absoluteString.utf16.count > safariURLLimit
        }) {
          return (continuation, [.oversizedPage])
        }
        return (continuation, loaded)
      }
      if let finished { finished.0.resume(returning: finished.1) }
    }
  }
}
