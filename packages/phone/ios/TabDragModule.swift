import ExpoModulesCore
import UIKit

struct TabLandingRecord: Record {
  @Field var x: Double = 0
  @Field var y: Double = 0
  @Field var width: Double = 0
}

final class TabDropView: ExpoView, UIDropInteractionDelegate {
  let onTabDragMove = EventDispatcher()
  let onTabDragExit = EventDispatcher()
  let onTabDrop = EventDispatcher()
  let onTabDropEnd = EventDispatcher()

  var landing: TabLandingRecord?

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    addInteraction(UIDropInteraction(delegate: self))
  }

  private static func token(in session: any UIDropSession) -> TabDragToken? {
    guard session.localDragSession != nil, session.items.count == 1 else { return nil }
    return session.items.first?.localObject as? TabDragToken
  }

  func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
    Self.token(in: session) != nil
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
    guard let token = Self.token(in: session) else { return UIDropProposal(operation: .cancel) }
    let point = session.location(in: self)
    onTabDragMove(["id": token.id, "x": point.x, "y": point.y])
    return UIDropProposal(operation: .move)
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) {
    onTabDragExit([:])
  }

  func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
    guard let token = Self.token(in: session) else { return }
    let point = session.location(in: self)
    onTabDrop(["id": token.id, "x": point.x, "y": point.y])
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) {
    onTabDropEnd([:])
  }

  func dropInteraction(_ interaction: UIDropInteraction, previewForDropping item: UIDragItem, withDefault defaultPreview: UITargetedDragPreview) -> UITargetedPreview? {
    guard window != nil, let landing, landing.x.isFinite, landing.y.isFinite, landing.width.isFinite, landing.width > 0, defaultPreview.size.width > 0 else { return nil }
    let scale = CGFloat(landing.width) / defaultPreview.size.width
    let target = UIDragPreviewTarget(container: self, center: CGPoint(x: landing.x, y: landing.y), transform: CGAffineTransform(scaleX: scale, y: scale))
    return defaultPreview.retargetedPreview(with: target)
  }
}

public final class TabDragModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ArdiaPhoneTabDrag")

    Constant("available") { true }

    View(TabDropView.self) {
      Events("onTabDragMove", "onTabDragExit", "onTabDrop", "onTabDropEnd")

      Prop("landing") { (view: TabDropView, value: TabLandingRecord?) in
        view.landing = value
      }
    }
  }
}
