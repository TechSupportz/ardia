import Foundation

@MainActor
public enum ShareOpenHandoff {
  public typealias Open = @MainActor (URL, @escaping @MainActor (Bool) -> Void) -> Void

  public enum Result: Equatable, Sendable {
    case opened
    case queued
    case failed
  }

  public static func open(_ item: SystemInboxItem, store: SystemStore?, using open: Open, done: @escaping @MainActor (Result) -> Void) {
    guard item.action == .open, let url = SharedLink.sendable(item.url) else { return done(.failed) }
    let saved = store?.enqueue(item) == true
    let key = store.flatMap { SystemLinkKey.stored(in: $0.directory) }
    if saved && key == nil { return done(.queued) }
    open(link(to: url, id: item.id, key: key)) { succeeded in
      if succeeded {
        if saved, let store, store.hasConsumedShareOpen(item.id) { store.removeFromInbox(item.id) }
        done(.opened)
      } else {
        done(saved ? .queued : .failed)
      }
    }
  }

  static func link(to url: URL, id: UUID, key: String?) -> URL {
    let link = SystemLink.open(url).url
    guard let key, var components = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return link }
    components.queryItems = (components.queryItems ?? []) + [
      URLQueryItem(name: "share", value: "1"),
      URLQueryItem(name: "id", value: id.uuidString),
    ]
    return SystemLinkKey.sign(components.url ?? link, with: key)
  }

  public nonisolated static func requestID(_ url: URL) -> UUID? {
    guard case .open? = SystemLink(url),
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
      items.contains(URLQueryItem(name: "share", value: "1")),
      let id = items.first(where: { $0.name == "id" })?.value
    else { return nil }
    return UUID(uuidString: id)
  }
}

#if canImport(UIKit)
  import ObjectiveC
  import UIKit

  @MainActor
  public enum ContainingApp {
    public static func open(_ url: URL, from responder: UIResponder, done: @escaping @MainActor (Bool) -> Void) {
      guard SystemInputLimits.fitsLink(url.absoluteString) else { return done(false) }
      let selector = NSSelectorFromString("openURL:options:completionHandler:")
      var current: UIResponder? = responder
      while let candidate = current {
        if let application = candidate as? UIApplication,
          let method = class_getInstanceMethod(type(of: application), selector)
        {
          typealias Completion = @convention(block) (Bool) -> Void
          typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, Completion?) -> Void
          let open = unsafeBitCast(method_getImplementation(method), to: OpenURL.self)
          let completion: Completion = { succeeded in
            Task { @MainActor in done(succeeded) }
          }
          open(application, selector, url as NSURL, NSDictionary(), completion)
          return
        }
        current = candidate.next
      }
      done(false)
    }
  }
#endif
