import ArdiaShared
import Foundation

public enum PageVideoButtonScript {
  public static let source: String = {
    guard let url = SharedResources.bundle.url(forResource: "ardia-video-button", withExtension: "js", subdirectory: "Scripts/PageMedia"),
          let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
    return text.replacingOccurrences(of: "__ARDIA_NATIVE_FLOAT__", with: "false")
  }()
}
