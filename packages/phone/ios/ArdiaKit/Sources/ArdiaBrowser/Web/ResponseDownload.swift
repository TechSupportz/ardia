import Foundation

enum ResponseDownload {
  enum ResponseDecision: Equatable {
    case download
    case view
    case cancel
  }

  static func isAttachment(_ disposition: String?) -> Bool {
    guard let disposition else { return false }
    return disposition.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("attachment")
  }

  static func wanted(canShow: Bool, mainFrame: Bool, disposition: String?, response: URL?, page: URL?) -> Bool {
    if !canShow { return true }
    guard isAttachment(disposition) else { return false }
    if mainFrame { return true }
    guard let host = PageHost.key(response) else { return false }
    return host == PageHost.key(page)
  }

  static func responseDecision(answer: PageRequest.Answer, canView: Bool, superseded: Bool) -> ResponseDecision {
    guard !superseded else { return .cancel }
    switch answer {
    case .accepted:
      return .download
    case .dismissed:
      return canView ? .view : .cancel
    case .cancelled, .text, .credential:
      return .cancel
    }
  }

  static func allowsActionDownload(answer: PageRequest.Answer, superseded: Bool) -> Bool {
    guard !superseded else { return false }
    if case .accepted = answer { return true }
    return false
  }
}

extension ResponseDownload {
  static let longestShownName = 80
  static let downloadSchemes: Set<String> = ["http", "https", "blob", "data"]

  static func allowsScheme(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased() else { return false }
    return downloadSchemes.contains(scheme)
  }

  static func sanitizedFileName(_ raw: String) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in raw.unicodeScalars {
      if scalar == "/" || scalar == "\\" {
        scalars.removeAll()
        continue
      }
      switch scalar.properties.generalCategory {
      case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
        continue
      default:
        scalars.append(scalar == ":" ? "-" : scalar)
      }
    }
    let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty || cleaned == "." || cleaned == ".." || cleaned.allSatisfy({ $0 == "." || $0.isWhitespace }) { return "" }
    return cleaned
  }

  static func shownName(suggested: String?, url: URL?) -> String {
    let named = suggested.map(sanitizedFileName) ?? ""
    let fromPath: String = if let url, url.scheme?.lowercased() != "data" {
      url.lastPathComponent == "/" ? "" : sanitizedFileName(url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent)
    } else {
      ""
    }
    let fromHost = url.flatMap { PageHost.key($0) }.map(sanitizedFileName) ?? ""
    let name = !named.isEmpty ? named : !fromPath.isEmpty ? fromPath : !fromHost.isEmpty ? fromHost : String(localized: "this file")
    guard name.count > longestShownName else { return name }
    let ext = (name as NSString).pathExtension
    let keep = longestShownName - ext.count - 2
    let safeExt = !ext.isEmpty && ext.count <= 8 && keep > 0 && !ext.contains(where: \.isWhitespace)
    return safeExt ? String(name.prefix(keep)) + "…." + ext : String(name.prefix(longestShownName - 1)) + "…"
  }
}
