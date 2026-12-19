import Foundation
import Testing
@testable import ArdiaBrowser

@Suite struct CertificateExceptionsTests {
  let leaf = Data([1, 2, 3])
  let other = Data([9, 9, 9])
  let page = URL(string: "https://Self-Signed.example:8443/a")

  @Test func `a site is let through only with the certificate it was refused with`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: page, certificate: leaf)), isPrivate: false)
    #expect(exceptions.allows(host: "self-signed.example", port: 8443, certificate: leaf, isPrivate: false))
    #expect(!exceptions.allows(host: "self-signed.example", port: 8443, certificate: other, isPrivate: false))
    #expect(!exceptions.allows(host: "self-signed.example", port: 8443, certificate: nil, isPrivate: false))
  }

  @Test func `another port or host isn't covered`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: page, certificate: leaf)), isPrivate: false)
    #expect(!exceptions.allows(host: "self-signed.example", port: 443, certificate: leaf, isPrivate: false))
    #expect(!exceptions.allows(host: "www.self-signed.example", port: 8443, certificate: leaf, isPrivate: false))
    #expect(exceptions.covers(page, certificate: leaf, isPrivate: false))
    #expect(!exceptions.covers(URL(string: "https://self-signed.example/a"), certificate: leaf, isPrivate: false))
  }

  @Test func `an Incognito exception never reaches normal tabs, and goes with the Incognito session`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: page, certificate: leaf)), isPrivate: true)
    #expect(!exceptions.allows(host: "self-signed.example", port: 8443, certificate: leaf, isPrivate: false))
    #expect(exceptions.allows(host: "self-signed.example", port: 8443, certificate: leaf, isPrivate: true))
    exceptions.forgetPrivate()
    #expect(!exceptions.allows(host: "self-signed.example", port: 8443, certificate: leaf, isPrivate: true))
  }

  @Test func `only an https page with a certificate can be let through`() {
    #expect(UntrustedSite(url: URL(string: "http://self-signed.example/"), certificate: leaf) == nil)
    #expect(UntrustedSite(url: page, certificate: Data()) == nil)
    #expect(UntrustedSite(url: nil, certificate: leaf) == nil)
    var exceptions = CertificateExceptions()
    #expect(!exceptions.allows(host: "", port: 443, certificate: leaf, isPrivate: false))
    #expect(!exceptions.allows(host: "self-signed.example", port: 8443, certificate: Data(), isPrivate: false))
    exceptions.allow(UntrustedSite(url: URL(string: "https://[::1]:8443/a"), certificate: leaf)!, isPrivate: false)
    #expect(exceptions.allows(host: "::1", port: 8443, certificate: leaf, isPrivate: false))
    #expect(exceptions.allows(host: "[::1]", port: 8443, certificate: leaf, isPrivate: false))
    #expect(exceptions.covers(URL(string: "https://[::1]:8443/b"), certificate: leaf, isPrivate: false))
    #expect(!exceptions.covers(URL(string: "https://[::1]/a"), certificate: leaf, isPrivate: false))
  }

  @Test func `default port and non-positive protection-space port normalize to 443`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: URL(string: "https://default-port.example/a"), certificate: leaf)), isPrivate: false)
    #expect(exceptions.allows(host: "default-port.example", port: 443, certificate: leaf, isPrivate: false))
    #expect(exceptions.allows(host: "default-port.example", port: 0, certificate: leaf, isPrivate: false))
    #expect(!exceptions.allows(host: "default-port.example", port: 8443, certificate: leaf, isPrivate: false))
    #expect(exceptions.covers(URL(string: "https://default-port.example:443/b"), certificate: leaf, isPrivate: false))
    #expect(!exceptions.covers(URL(string: "https://default-port.example:8443/b"), certificate: leaf, isPrivate: false))
  }

  @Test func `covers keeps Incognito and normal exceptions apart`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: page, certificate: leaf)), isPrivate: true)
    #expect(!exceptions.covers(page, certificate: leaf, isPrivate: false))
    #expect(exceptions.covers(page, certificate: leaf, isPrivate: true))
    #expect(!exceptions.covers(page, certificate: nil, isPrivate: false))
    #expect(exceptions.covers(page, certificate: nil, isPrivate: true))
    exceptions.forgetPrivate()
    #expect(!exceptions.covers(page, certificate: leaf, isPrivate: true))
    #expect(!exceptions.covers(page, certificate: nil, isPrivate: true))
  }

  @Test func `covers matches only the approved leaf certificate when trust is available`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: page, certificate: leaf)), isPrivate: false)
    #expect(exceptions.covers(page, certificate: leaf, isPrivate: false))
    #expect(!exceptions.covers(page, certificate: other, isPrivate: false))
    #expect(!exceptions.covers(page, certificate: Data(), isPrivate: false))
    #expect(exceptions.covers(page, certificate: nil, isPrivate: false))
    #expect(!exceptions.covers(URL(string: "https://self-signed.example/a"), certificate: nil, isPrivate: false))
    #expect(!exceptions.covers(URL(string: "http://self-signed.example:8443/a"), certificate: leaf, isPrivate: false))
  }

  @Test func `approve authorizes only the exact refusal token and navigation generation`() throws {
    var exceptions = CertificateExceptions()
    let siteA = URL(string: "https://site-a.example:8443/login")!
    let siteB = URL(string: "https://site-b.example:8443/pay")!
    let refusalA = try #require(CertificateRefusal(url: siteA, certificate: leaf, navigationGeneration: 3, token: "tok-a"))
    let replacement = try #require(CertificateRefusal(url: siteB, certificate: other, navigationGeneration: 4, token: "tok-b"))

    #expect(exceptions.approve(replacement, token: refusalA.token, navigationGeneration: 4, isPrivate: false) == nil)
    #expect(!exceptions.allows(host: "site-b.example", port: 8443, certificate: other, isPrivate: false))
    #expect(!exceptions.allows(host: "site-a.example", port: 8443, certificate: leaf, isPrivate: false))

    let sameHostReplacement = try #require(CertificateRefusal(url: siteA, certificate: other, navigationGeneration: 3, token: "tok-a2"))
    #expect(exceptions.approve(sameHostReplacement, token: refusalA.token, navigationGeneration: 3, isPrivate: false) == nil)
    #expect(!exceptions.allows(host: "site-a.example", port: 8443, certificate: other, isPrivate: false))

    #expect(exceptions.approve(refusalA, token: refusalA.token, navigationGeneration: 4, isPrivate: false) == nil)
    #expect(exceptions.approve(refusalA, token: "", navigationGeneration: 3, isPrivate: false) == nil)
    #expect(exceptions.approve(nil, token: refusalA.token, navigationGeneration: 3, isPrivate: false) == nil)
    #expect(!exceptions.allows(host: "site-a.example", port: 8443, certificate: leaf, isPrivate: false))

    let approved = exceptions.approve(refusalA, token: refusalA.token, navigationGeneration: 3, isPrivate: false)
    #expect(approved == siteA)
    #expect(exceptions.allows(host: "site-a.example", port: 8443, certificate: leaf, isPrivate: false))
    #expect(!exceptions.allows(host: "site-a.example", port: 8443, certificate: leaf, isPrivate: true))
  }

  @Test func `non server-trust challenges fall back to default handling`() throws {
    var exceptions = CertificateExceptions()
    exceptions.allow(try #require(UntrustedSite(url: page, certificate: leaf)), isPrivate: false)
    let space = URLProtectionSpace(
      host: "self-signed.example",
      port: 8443,
      protocol: NSURLProtectionSpaceHTTPS,
      realm: "auth",
      authenticationMethod: NSURLAuthenticationMethodHTTPBasic
    )
    final class DummySender: NSObject, URLAuthenticationChallengeSender {
      func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
      func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
      func cancel(_ challenge: URLAuthenticationChallenge) {}
    }
    let challenge = URLAuthenticationChallenge(
      protectionSpace: space,
      proposedCredential: nil,
      previousFailureCount: 0,
      failureResponse: nil,
      error: nil,
      sender: DummySender()
    )
    let decision = exceptions.serverTrustDecision(for: challenge, isPrivate: false)
    #expect(decision.0 == .performDefaultHandling)
    #expect(decision.1 == nil)
  }
}
