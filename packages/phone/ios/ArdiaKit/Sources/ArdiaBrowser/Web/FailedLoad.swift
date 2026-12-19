import Foundation

enum FailedLoad {
  static func usable(_ url: URL?) -> URL? {
    guard let url, url.scheme?.lowercased() != "about" else { return nil }
    return url
  }

  static func errorAddress(of error: NSError) -> URL? {
    if let failing = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL, let clean = usable(failing) { return clean }
    if let raw = error.userInfo["NSErrorFailingURLStringKey"] as? String, let parsed = URL(string: raw), let clean = usable(parsed) { return clean }
    return nil
  }

  static func address(of error: NSError, provisional: Bool, committed: URL?, pending: URL? = nil) -> URL? {
    if provisional { return errorAddress(of: error) ?? usable(pending) }
    return usable(committed) ?? usable(pending)
  }
}
