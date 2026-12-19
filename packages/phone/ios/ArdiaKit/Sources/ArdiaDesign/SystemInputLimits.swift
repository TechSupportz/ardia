public enum SystemInputLimits {
  public static let longestLink = 32 * 1024
  public static let longestTitle = 1024
  public static let longestQuery = 2048

  public static func fitsLink(_ value: String) -> Bool {
    value.utf8.count <= longestLink
  }

  public static func pageTitle(_ title: String) -> String {
    clamp(title, to: longestTitle)
  }

  public static func sharedSearch(_ text: String) -> SystemLink {
    .search(query: clamp(text, to: longestQuery))
  }

  private static func clamp(_ text: String, to limit: Int) -> String {
    let units = text.utf16
    guard units.count > limit else { return text }
    let prefix = units.prefix(limit)
    if let last = prefix.last, (0xd800...0xdbff).contains(last) {
      return String(decoding: prefix.dropLast(), as: UTF16.self)
    }
    return String(decoding: prefix, as: UTF16.self)
  }
}
