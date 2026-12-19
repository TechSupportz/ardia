import Testing
@testable import ArdiaBrowser

@MainActor
@Suite struct PageRequestTests {
  private func signIn(realm: String?, failedBefore: Bool = false, isSecure: Bool) -> PageRequest {
    PageRequest(kind: .httpAuthentication(realm: realm, isProxy: false, failedBefore: failedBefore, isSecure: isSecure), host: "intranet.example") { _ in }
  }

  @Test func plainHTTPSignInNeverPromisesASecureSend() {
    let insecure = signIn(realm: "Staff", isSecure: false)
    #expect(insecure.message == "Your password will be sent unencrypted.")
    #expect(insecure.message?.contains("securely") == false)
    #expect(signIn(realm: nil, isSecure: false).message == "Your password will be sent unencrypted.")
  }

  @Test func secureSignInNamesTheRealm() {
    #expect(signIn(realm: "Staff", isSecure: true).message == "Your login information will be sent securely to “Staff”.")
    #expect(signIn(realm: nil, isSecure: true).message == nil)
  }

  @Test func aFailedAttemptSaysSoEitherWay() {
    for isSecure in [true, false] {
      #expect(signIn(realm: "Staff", failedBefore: true, isSecure: isSecure).message == "The user name or password you entered isn’t correct. Try again.")
    }
  }

  @Test func aDownloadAsksWithTheFileName() {
    let request = PageRequest(kind: .download(fileName: "a.zip", canView: false), host: "files.example") { _ in }
    #expect(request.title == "Download “a.zip”?")
    #expect(request.message == nil)
  }

  @Test func cancelAndDeinitDeliverCancelledInsteadOfDismissed() {
    var answers: [PageRequest.Answer] = []
    let cancelled = PageRequest(kind: .download(fileName: "a.pdf", canView: true), host: "files.example") { answers.append($0) }
    cancelled.cancel()
    cancelled.dismiss()
    #expect(answers.count == 1)
    if case .cancelled = answers.first {} else { Issue.record("Expected .cancelled") }

    var deinitAnswer: PageRequest.Answer?
    do {
      _ = PageRequest(kind: .download(fileName: "b.pdf", canView: true), host: "files.example") { deinitAnswer = $0 }
    }
    if case .cancelled = deinitAnswer {} else { Issue.record("Expected .cancelled on deinit") }
  }
}
