import Foundation
import Testing
@testable import ArdiaBrowser

@MainActor
struct SwipeNavigationDefaultTests {
  @Test func aProfileThatNeverChoseSwipesFromTheScreenEdgesAndAChosenModeIsKept() {
    let suite = "ardia.swipedefault.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(BrowsingPreferences(defaults: defaults).swipeNavigation == .screenEdges)
    #expect(defaults.string(forKey: "browsing.swipeNavigation") == nil)
    defaults.set("anywhere", forKey: "browsing.swipeNavigation")
    #expect(BrowsingPreferences(defaults: defaults).swipeNavigation == .anywhere)
    defaults.set("disabled", forKey: "browsing.swipeNavigation")
    #expect(BrowsingPreferences(defaults: defaults).swipeNavigation == .disabled)
  }
}
