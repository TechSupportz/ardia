import ArdiaDesign
import Network
import SwiftUI
import UIKit

final class ShareViewController: UIViewController {
  private var model: ShareSheetModel?
  private var pathMonitor: NWPathMonitor?

  override func viewDidLoad() {
    super.viewDidLoad()
    let model = ShareSheetModel(
      store: SystemStore.shared,
      open: { [weak self] url, done in
        guard let self else { return done(false) }
        ContainingApp.open(url, from: self, done: done)
      },
      finish: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) },
      cancel: { [weak self] in
        self?.extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
      }
    )
    self.model = model
    let request = ShareInput.request(from: extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? [])
    let host = UIHostingController(rootView: ShareSheetHost(model: model))
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
    watchNetwork(model)
    Task { await model.load(request) }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    pathMonitor?.cancel()
  }

  private func watchNetwork(_ model: ShareSheetModel) {
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
      let offline = path.status != .satisfied
      Task { @MainActor in model.setOffline(offline) }
    }
    monitor.start(queue: .global(qos: .utility))
    pathMonitor = monitor
  }
}

struct ShareSheetHost: View {
  let model: ShareSheetModel
  @State private var icon: UIImage?

  var body: some View {
    ShareSheetView(model: model, icon: icon)
      .task(id: model.item.url) {
        guard let host = model.item.url.flatMap({ SystemTab(title: "", url: $0.absoluteString).host }) else { return }
        icon = await ShareIcon.cached(forHost: host)
      }
  }
}
