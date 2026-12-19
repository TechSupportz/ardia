import ArdiaSync
import Foundation

public struct SystemSpace: Codable, Equatable, Hashable, Identifiable, Sendable {
  public static let nameLimit = 64
  public static let idLimit = 128
  public static let iconLimit = 64
  public static let gradientLimit = 4

  public var id: String
  public var name: String
  public var color: String?
  public var gradient: [String]?
  public var icon: String?
  public var isDefault: Bool
  public var isSelected: Bool
  public var receivers: [String]

  public init(id: String, name: String, color: String? = nil, gradient: [String]? = nil, icon: String? = nil, isDefault: Bool = false, isSelected: Bool = false, receivers: [String] = []) {
    self.id = id
    self.name = name
    self.color = color
    self.gradient = gradient
    self.icon = icon
    self.isDefault = isDefault
    self.isSelected = isSelected
    self.receivers = receivers
  }

  func sanitized(knownMacs: Set<String>) -> SystemSpace? {
    guard let id = SystemText.identifier(id, limit: Self.idLimit) else { return nil }
    let name = SystemText.label(name, limit: Self.nameLimit)
    return SystemSpace(
      id: id,
      name: name.isEmpty ? String(localized: "Space") : name,
      color: color.flatMap(SystemText.color),
      gradient: gradient.map { Array($0.compactMap(SystemText.hexColor).prefix(Self.gradientLimit)) },
      icon: icon.map { SystemText.label($0, limit: Self.iconLimit) }.flatMap { $0.isEmpty ? nil : $0 },
      isDefault: isDefault,
      isSelected: isSelected,
      receivers: SystemText.unique(receivers.filter(knownMacs.contains))
    )
  }
}

public struct SystemMac: Codable, Equatable, Hashable, Identifiable, Sendable {
  public static let nameLimit = 64

  public var id: String
  public var name: String
  public var kind: SystemDevice.Kind
  public var lastSeen: Date?

  public init(id: String, name: String, kind: SystemDevice.Kind = .mac, lastSeen: Date? = nil) {
    self.id = id
    self.name = name
    self.kind = kind
    self.lastSeen = lastSeen
  }

  public var device: SystemDevice { SystemDevice(id: id, name: name, kind: kind) }

  func sanitized() -> SystemMac? {
    guard let id = SystemText.identifier(id, limit: SystemSpace.idLimit) else { return nil }
    let name = SystemText.label(name, limit: Self.nameLimit)
    return SystemMac(id: id, name: name.isEmpty ? String(localized: "Mac") : name, kind: kind, lastSeen: lastSeen)
  }
}

enum SystemText {
  static func label(_ text: String, limit: Int) -> String {
    let visible = text.unicodeScalars.prefix(limit * 4).filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) }
    let joined = String(String.UnicodeScalarView(visible)).trimmingCharacters(in: .whitespacesAndNewlines)
    return String(joined.prefix(limit))
  }

  static func identifier(_ text: String, limit: Int) -> String? {
    guard !text.isEmpty, text.utf8.count <= limit,
          text.unicodeScalars.allSatisfy({ $0.isASCII && !CharacterSet.controlCharacters.contains($0) && $0 != "/" && $0 != "\\" })
    else { return nil }
    return text
  }

  static func hexColor(_ text: String) -> String? {
    guard text.count == 7, text.hasPrefix("#"), UInt32(text.dropFirst(), radix: 16) != nil else { return nil }
    return text.uppercased()
  }

  static func color(_ text: String) -> String? {
    if let hex = hexColor(text) { return hex }
    let lower = text.lowercased()
    guard (1...16).contains(lower.count), lower.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
    return lower
  }

  static func unique(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return values.filter { seen.insert($0).inserted }
  }
}
