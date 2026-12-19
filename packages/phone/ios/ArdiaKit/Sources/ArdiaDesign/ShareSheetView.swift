#if canImport(UIKit)
  import SwiftUI
  import UIKit

  public struct ShareSheetView: View {
    @Bindable var model: ShareSheetModel
    let icon: UIImage?

    public init(model: ShareSheetModel, icon: UIImage? = nil) {
      self.model = model
      self.icon = icon
    }

    public var body: some View {
      NavigationStack {
        content
          .navigationTitle(title)
          .navigationBarTitleDisplayMode(.inline)
          .modifier(ShareMacMenu(
            macs: model.macs,
            selection: Binding(get: { model.macId }, set: model.selectMac),
            enabled: model.canInteract
          ))
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button(role: .close, action: model.cancel)
                .disabled(!model.canInteract)
            }
          }
      }
      .sensoryFeedback(.success, trigger: model.completions)
      .sensoryFeedback(.error, trigger: model.failures)
    }

    private var title: Text {
      guard model.item.url != nil else { return Text("Ardia") }
      guard model.phase == .ready, let mac = model.mac else { return Text("Send to Mac") }
      return Text("Send to \(ShareTargets.titleName(mac.name))")
    }

    @ViewBuilder
    private var content: some View {
      switch model.phase {
      case .loading:
        ProgressView()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      case .ready:
        if model.isSearchable {
          list.searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Spaces"))
        } else {
          list
        }
      }
    }

    private var list: some View {
      List {
        switch model.item.content {
        case .page:
          Section {
            SharePageHeader(item: model.item, icon: icon)
              .listRowInsets(EdgeInsets())
          }
          if model.couldNotSave { Section { ShareNoteRow(note: .couldNotSave) } }
          if let status = model.status { Section { ShareNoteRow(note: ShareNoteRow.Note(status)) } }
          macSection
          phoneSection
        case .links(let urls):
          Section {
            ForEach(urls, id: \.self) { url in
              Button { model.choose(url) } label: { ShareLinkRow(url: url) }
            }
          } header: {
            Text("Choose a Link")
          }
        case .search:
          if model.couldNotSave { Section { ShareNoteRow(note: .couldNotSave) } }
          Section {
            Button(action: model.openInArdia) {
              ShareTargetRow(title: Text("Search in Ardia"), done: false) { Image(systemName: "magnifyingglass") }
            }
          }
        case .refused:
          Section { ShareNoteRow(note: .refused) }
        case .nothing:
          Section { ShareNoteRow(note: .unsupported) }
        }
      }
      .listStyle(.insetGrouped)
      .listSectionSpacing(Spacing.page)
      .contentMargins(.top, Spacing.tight, for: .scrollContent)
      .allowsHitTesting(model.canInteract)
    }

    @ViewBuilder
    private var macSection: some View {
      if let mac = model.mac {
        Section {
          if model.spaces.isEmpty {
            Button { Task { await model.send(to: nil) } } label: {
              ShareTargetRow(title: Text(verbatim: mac.name), done: model.done == .mac(mac.id)) {
                Image(systemName: mac.device.symbol)
              }
            }
          } else {
            ForEach(model.visibleSpaces) { space in
              Button { Task { await model.send(to: space) } } label: {
                ShareTargetRow(title: Text(verbatim: space.name), done: model.done == .space(space.id)) {
                  ShareSpaceMark(space: space)
                }
              }
              .accessibilityHint(Text("Sends to \(mac.name)"))
            }
          }
        }
      }
    }

    private var phoneSection: some View {
      Section {
        if model.phoneSpaces.count > 1 {
          Menu {
            ForEach(model.phoneSpaces) { space in
              Button(space.name) { model.addToPhone(space) }
            }
          } label: {
            ShareTargetRow(title: Text("Add to iPhone"), done: model.done == .phone) { Image(systemName: "iphone") }
          }
        } else {
          Button { model.addToPhone(model.phoneSpaces.first) } label: {
            ShareTargetRow(title: Text("Add to iPhone"), done: model.done == .phone) { Image(systemName: "iphone") }
          }
        }
        Button(action: model.openInArdia) {
          ShareTargetRow(title: Text("Open in Ardia"), done: model.done == .open && model.opensLater) {
            Image(systemName: "arrow.up.forward.app")
          }
        }
      } footer: {
        if model.opensLater { Text("Opens when you open Ardia.") }
      }
    }
  }

  struct SharePageHeader: View {
    let item: SharedItem
    let icon: UIImage?
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 40

    var body: some View {
      HStack(alignment: .top, spacing: Spacing.page) {
        Group {
          if let icon {
            Image(uiImage: icon).resizable().interpolation(.high)
          } else {
            Image(systemName: "globe")
              .font(.system(size: side * 0.5, weight: .medium))
              .foregroundStyle(.secondary)
          }
        }
        .frame(width: side, height: side)
        .background(Color(.tertiarySystemFill), in: ConcentricRectangle(corners: .concentric, isUniform: true))
        .clipShape(ConcentricRectangle(corners: .concentric, isUniform: true))
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: item.displayTitle)
            .font(.headline)
            .lineLimit(3)
          if let host = item.host, host != item.displayTitle {
            Text(verbatim: host)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
      }
      .accessibilityElement(children: .combine)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(Spacing.page)
      .containerShape(.rect(cornerRadius: Radius.groupedSection, style: .continuous))
    }
  }

  struct ShareMacMenu: ViewModifier {
    let macs: [SystemMac]
    @Binding var selection: String?
    let enabled: Bool

    func body(content: Content) -> some View {
      if macs.count > 1 {
        content.toolbarTitleMenu {
          Picker(selection: $selection) {
            ForEach(macs) { mac in
              Label(mac.name, systemImage: mac.device.symbol).tag(Optional(mac.id))
            }
          } label: {
            Text("Mac")
          }
          .disabled(!enabled)
        }
      } else {
        content
      }
    }
  }

  struct ShareTargetRow<Mark: View>: View {
    let title: Text
    let done: Bool
    @ViewBuilder var mark: Mark
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 28

    var body: some View {
      HStack(spacing: Spacing.small) {
        mark
          .font(.system(size: min(side, 44) * 0.55, weight: .semibold))
          .foregroundStyle(.tint)
          .frame(width: min(side, 44), height: min(side, 44))
          .accessibilityHidden(true)
        title
          .foregroundStyle(Color.primary)
        Spacer(minLength: 0)
        if done {
          Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(.tint)
            .accessibilityLabel(Text("Done"))
        }
      }
      .contentShape(.rect)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(done ? .isSelected : [])
    }
  }

  struct ShareSpaceMark: View {
    let space: SystemSpace

    var body: some View {
      Circle()
        .fill(ProfileLook(colorName: space.color, themeColors: space.gradient ?? []).swatchColor)
        .overlay {
          if let icon = space.icon, icon.count == 1 {
            Text(verbatim: icon).font(.system(size: 14))
          } else if let icon = space.icon, UIImage(systemName: icon) != nil {
            Image(systemName: icon)
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(.white)
          } else if let initial = ShareTargets.initial(of: space.name) {
            Text(verbatim: initial)
              .font(.system(size: 13, weight: .semibold, design: .rounded))
              .foregroundStyle(.white)
          } else {
            Image(systemName: "square.on.square")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.white)
          }
        }
        .padding(2)
    }
  }

  struct ShareLinkRow: View {
    let url: URL

    var body: some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: url.host(percentEncoded: false) ?? url.absoluteString)
          .foregroundStyle(Color.primary)
        Text(verbatim: url.absoluteString)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
    }
  }

  struct ShareNoteRow: View {
    enum Note {
      case notPaired, macOffline, noNetwork, refused, unsupported, couldNotSave

      init(_ status: ShareSheetModel.Status) {
        switch status {
        case .notPaired: self = .notPaired
        case .macOffline: self = .macOffline
        case .noNetwork: self = .noNetwork
        }
      }

      var title: Text {
        switch self {
        case .notPaired: Text("No Mac Paired")
        case .macOffline: Text("Mac Offline")
        case .noNetwork: Text("No Network")
        case .refused: Text("Can’t Share This Link")
        case .unsupported: Text("No Web Page")
        case .couldNotSave: Text("Couldn’t Save")
        }
      }

      var detail: Text {
        switch self {
        case .notPaired: Text("Turn on Sync in Ardia to send pages to your Mac.")
        case .macOffline: Text("It sends when your Mac is back.")
        case .noNetwork: Text("It sends when you’re online.")
        case .refused: Text("Ardia only shares web pages.")
        case .unsupported: Text("Share a web page or a link.")
        case .couldNotSave: Text("Open Ardia, then try again.")
        }
      }

      var symbol: String {
        switch self {
        case .notPaired: "laptopcomputer.slash"
        case .macOffline: "moon.zzz"
        case .noNetwork: "wifi.slash"
        case .refused: "hand.raised"
        case .unsupported: "questionmark.circle"
        case .couldNotSave: "exclamationmark.triangle"
        }
      }
    }

    let note: Note

    var body: some View {
      Label {
        VStack(alignment: .leading, spacing: 2) {
          note.title.foregroundStyle(Color.primary)
          note.detail.font(.footnote).foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: note.symbol).foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
    }
  }

  extension SystemSnapshot {
    static let sharePreview: SystemSnapshot = {
      let macs = [
        SystemMac(id: "mac-1", name: "MacBook Pro", lastSeen: .now),
        SystemMac(id: "mac-2", name: "Studio", lastSeen: .now.addingTimeInterval(-3 * 86400)),
      ]
      let spaces = [
        SystemSpace(id: "personal", name: "Personal", color: "blue", isDefault: true, isSelected: true, receivers: ["mac-1", "mac-2"]),
        SystemSpace(id: "work", name: "Work", color: "orange", receivers: ["mac-1", "mac-2"]),
        SystemSpace(id: "travel", name: "Lisbon Trip", color: "green", receivers: ["mac-1"]),
      ]
      return SystemSnapshot(isSyncEnabled: true, spaces: spaces, macs: macs)
    }()
  }

  @MainActor
  private func previewModel(_ item: SharedItem, _ snapshot: SystemSnapshot = .sharePreview) -> ShareSheetModel {
    let model = ShareSheetModel(store: nil, open: { _, done in done(false) }, finish: {}, cancel: {})
    model.show(item, snapshot: snapshot)
    return model
  }

  private let lisbon = SharedItem(content: .page(URL(string: "https://en.wikipedia.org/wiki/Lisbon")!), title: "Lisbon - Wikipedia")

  #Preview("Spaces") { ShareSheetView(model: previewModel(lisbon)) }
  #Preview("Not Paired") { ShareSheetView(model: previewModel(lisbon, .empty)) }
  #Preview("Pick a Link") {
    ShareSheetView(model: previewModel(SharedItem(content: .links([URL(string: "https://swift.org/")!, URL(string: "https://example.com/a")!]))))
  }
  #Preview("Refused") { ShareSheetView(model: previewModel(SharedItem(content: .refused("javascript")))) }
#endif
