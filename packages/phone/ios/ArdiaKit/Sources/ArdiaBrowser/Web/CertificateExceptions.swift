import Foundation
import Security

public struct UntrustedSite: Hashable, Sendable {
  public let host: String
  public let port: Int
  public let certificate: Data

  public init?(url: URL?, certificate: Data?) {
    guard let url, url.scheme?.lowercased() == "https", let rawHost = url.host(), let host = Self.normalizedHost(rawHost), let certificate, !certificate.isEmpty else { return nil }
    self.host = host
    port = Self.normalizedPort(url.port)
    self.certificate = certificate
  }

  init?(host rawHost: String, port: Int, certificate: Data) {
    guard let host = Self.normalizedHost(rawHost), !certificate.isEmpty else { return nil }
    self.host = host
    self.port = Self.normalizedPort(port)
    self.certificate = certificate
  }

  public static func leafCertificate(of trust: Any?) -> Data? {
    guard let trust, CFGetTypeID(trust as CFTypeRef) == SecTrustGetTypeID() else { return nil }
    let chain = SecTrustCopyCertificateChain(trust as! SecTrust) as? [SecCertificate]
    return chain?.first.map { SecCertificateCopyData($0) as Data }
  }

  static func normalizedHost(_ raw: String) -> String? {
    var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if host.hasPrefix("["), host.hasSuffix("]") {
      host = String(host.dropFirst().dropLast())
    }
    return host.isEmpty ? nil : host
  }

  static func normalizedPort(_ port: Int?) -> Int {
    guard let port, port > 0 else { return 443 }
    return port
  }
}

public struct CertificateRefusal: Equatable, Sendable {
  public let token: String
  public let site: UntrustedSite
  public let address: URL
  public let navigationGeneration: Int

  public init?(url: URL?, certificate: Data?, navigationGeneration: Int, token: String = UUID().uuidString) {
    guard let url, let site = UntrustedSite(url: url, certificate: certificate), !token.isEmpty else { return nil }
    self.token = token
    self.site = site
    self.address = url
    self.navigationGeneration = navigationGeneration
  }
}

public struct CertificateExceptions: Sendable {
  private struct Key: Hashable, Sendable {
    let site: UntrustedSite
    let isPrivate: Bool
  }

  private var allowed: Set<Key> = []

  public init() {}

  public mutating func allow(_ site: UntrustedSite, isPrivate: Bool) {
    allowed.insert(Key(site: site, isPrivate: isPrivate))
  }

  public mutating func approve(_ refusal: CertificateRefusal?, token: String, navigationGeneration: Int, isPrivate: Bool) -> URL? {
    guard let refusal, !token.isEmpty, refusal.token == token, refusal.navigationGeneration == navigationGeneration else { return nil }
    allow(refusal.site, isPrivate: isPrivate)
    return refusal.address
  }

  public func allows(host: String, port: Int, certificate: Data?, isPrivate: Bool) -> Bool {
    guard let certificate, let site = UntrustedSite(host: host, port: port, certificate: certificate) else { return false }
    return allowed.contains(Key(site: site, isPrivate: isPrivate))
  }

  public func serverTrustDecision(for challenge: URLAuthenticationChallenge, isPrivate: Bool) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    let space = challenge.protectionSpace
    guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
          let trust = space.serverTrust,
          allows(host: space.host, port: space.port, certificate: UntrustedSite.leafCertificate(of: trust), isPrivate: isPrivate)
    else { return (.performDefaultHandling, nil) }
    return (.useCredential, URLCredential(trust: trust))
  }

  public func covers(_ url: URL?, certificate: Data?, isPrivate: Bool) -> Bool {
    guard let url, url.scheme?.lowercased() == "https", let rawHost = url.host(), let host = UntrustedSite.normalizedHost(rawHost) else { return false }
    let port = UntrustedSite.normalizedPort(url.port)
    if let certificate {
      return allows(host: host, port: port, certificate: certificate, isPrivate: isPrivate)
    }
    return allowed.contains { $0.isPrivate == isPrivate && $0.site.host == host && $0.site.port == port }
  }

  public mutating func forgetPrivate() {
    allowed = allowed.filter { !$0.isPrivate }
  }
}
