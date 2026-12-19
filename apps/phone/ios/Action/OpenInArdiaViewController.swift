import ArdiaDesign
import SwiftUI
import UIKit

final class OpenInArdiaViewController: UIViewController {
  private var didStart = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !didStart else { return }
    didStart = true
    let request = ShareInput.request(from: extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? [])
    Task { await openPage(request) }
  }

  private func openPage(_ request: sending ShareInput.Request) async {
    let item = await ShareInput.read(request)
    guard let url = item.url else {
      show(OpenFallbackView(message: String(localized: "There’s no web page to open."), done: finish))
      return
    }
    let queued = SystemInboxItem(action: .open, url: url.absoluteString, title: item.title)
    ShareOpenHandoff.open(queued, store: SystemStore.shared, using: { url, done in
      ContainingApp.open(url, from: self, done: done)
    }) { [weak self] result in
      guard let self else { return }
      switch result {
      case .opened: finish()
      case .queued:
        show(OpenFallbackView(message: String(localized: "This page opens the next time you open Ardia."), done: finish))
      case .failed:
        show(OpenFallbackView(message: String(localized: "Couldn’t open Ardia."), done: finish))
      }
    }
  }

  private func show(_ content: OpenFallbackView) {
    let host = UIHostingController(rootView: content)
    host.view.backgroundColor = .clear
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
  }

  private func finish() {
    extensionContext?.completeRequest(returningItems: nil)
  }
}

struct OpenFallbackView: View {
  let message: String
  let done: () -> Void

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.opacity(0.32)
        .ignoresSafeArea()
        .onTapGesture(perform: done)
        .accessibilityHidden(true)
      card
    }
  }

  private var card: some View {
    VStack(spacing: Spacing.medium) {
      ArdiaLogoMark()
        .frame(width: 64, height: 52)
      Text(message)
        .font(.headline)
        .multilineTextAlignment(.center)
        .foregroundStyle(BrowsePalette.foregroundPrimary)
      Button(action: done) {
        Text("Done")
          .font(.headline)
          .frame(maxWidth: .infinity, minHeight: 50)
      }
      .buttonStyle(LiquidGlassButtonStyle(prominent: true, label: Palette.onPrimaryAction))
      .tint(Palette.primaryAction)
    }
    .padding(Spacing.large)
    .frame(maxWidth: .infinity)
    .background {
      UnevenRoundedRectangle(topLeadingRadius: Radius.sheet, topTrailingRadius: Radius.sheet, style: .continuous)
        .fill(BrowsePalette.popover)
        .ignoresSafeArea(edges: .bottom)
    }
  }
}

#Preview("Fallback") {
  OpenFallbackView(message: "This page opens the next time you open Ardia.", done: {})
}
