import UIKit

@MainActor
enum PageScrollEdge {
  private static weak var scrollView: UIScrollView?
  private static weak var owner: PageView?
  private static let groups = NSHashTable<GlassGroupView>.weakObjects()

  static var current: UIScrollView? { scrollView }

  static func hasActiveGroup(in window: UIWindow) -> Bool {
    groups.allObjects.contains { $0.followsPageEdge && $0.window === window }
  }

  static func offer(_ offered: UIScrollView, from offeredBy: PageView) {
    guard scrollView !== offered || owner !== offeredBy else { return }
    scrollView = offered
    owner = offeredBy
    tellGroups()
  }

  static func withdraw(_ withdrawnBy: PageView) {
    guard owner === withdrawnBy else { return }
    scrollView = nil
    owner = nil
    tellGroups()
  }

  static func follow(_ group: GlassGroupView) {
    groups.add(group)
    group.pageScrollViewChanged()
  }

  static func groupVisibilityChanged(in window: UIWindow?) {
    if let window, hasActiveGroup(in: window), let scrollView {
      PageBarEdge.shared.detach(scrollView)
      return
    }
    owner?.applyScrollEdges(allowRetry: false)
  }

  private static func tellGroups() {
    for group in groups.allObjects { group.pageScrollViewChanged() }
  }
}
