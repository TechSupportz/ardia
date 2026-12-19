import UIKit

@MainActor
public enum VideoOrientationLock {
  public static var mask: UIInterfaceOrientationMask?

  static func lock(_ next: UIInterfaceOrientationMask?, in scene: UIWindowScene?) {
    mask = next
    guard let scene else { return }
    for window in scene.windows {
      window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
      window.rootViewController?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
    if let next { scene.requestGeometryUpdate(.iOS(interfaceOrientations: next)) { error in WebMedia.trace("video rotate refused: \(error.localizedDescription)") } }
  }
}
