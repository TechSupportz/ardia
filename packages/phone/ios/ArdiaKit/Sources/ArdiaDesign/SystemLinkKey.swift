import CryptoKit
import Darwin
import Foundation
import Security

public enum SystemLinkKey {
  private static let signatureName = "sig"
  static let fileName = "link-signing-key"
  static let byteCount = 32

  public static var shared: String? {
    SystemStore.shared.flatMap { stored(in: $0.directory) }
  }

  public static func stored(in directory: URL) -> String? {
    let file = directory.appending(path: fileName)
    if let existing = read(file) { return existing }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let lock = directory.appending(path: ".\(fileName).lock")
      let fd = lock.withUnsafeFileSystemRepresentation { path in
        path.map { Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, 0o600) } ?? -1
      }
      guard fd >= 0 else { return nil }
      defer { Darwin.close(fd) }
      while flock(fd, LOCK_EX) != 0 {
        guard errno == EINTR else { return nil }
      }
      if let existing = read(file) { return existing }
      guard let fresh = generate() else { return nil }
      try Data(fresh.utf8).write(to: file, options: .atomic)
      return fresh
    } catch {
      return nil
    }
  }

  public static func isSigned(_ url: URL, by key: String?) -> Bool {
    guard let key, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
    let items = components.queryItems ?? []
    let signatures = items.filter { $0.name == signatureName }
    guard signatures.count == 1, let encoded = signatures[0].value, let signature = Data(base64Encoded: encoded) else { return false }
    let unsigned = items.filter { $0.name != signatureName }
    components.queryItems = unsigned.isEmpty ? nil : unsigned
    guard let payload = components.string else { return false }
    return HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: Data(payload.utf8), using: SymmetricKey(data: Data(key.utf8)))
  }

  static func sign(_ url: URL, with key: String?) -> URL {
    guard let key, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
    let items = components.queryItems ?? []
    components.queryItems = items.isEmpty ? nil : items
    guard let payload = components.string else { return url }
    let signature = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: SymmetricKey(data: Data(key.utf8)))
    components.queryItems = items + [URLQueryItem(name: signatureName, value: Data(signature).base64EncodedString())]
    return components.url ?? url
  }

  static func read(_ file: URL) -> String? {
    guard let data = try? Data(contentsOf: file), data.count == byteCount * 2,
      let text = String(data: data, encoding: .ascii), text.allSatisfy(\.isHexDigit)
    else { return nil }
    return text
  }

  static func generate() -> String? {
    var bytes = [UInt8](repeating: 0, count: byteCount)
    guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else { return nil }
    return bytes.map { String(format: "%02x", $0) }.joined()
  }
}

extension SystemLink {
  public func url(signedWith key: String?) -> URL {
    SystemLinkKey.sign(url, with: key)
  }

  public var signedURL: URL { url(signedWith: SystemLinkKey.shared) }
}
