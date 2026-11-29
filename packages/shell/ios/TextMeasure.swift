import AppKit
import CoreText
import ObjectiveC

enum TextMeasure {
  static let maxSpecs = 512
  static let maxBytes = 256 * 1024
  static let maxTextLength = 4096
  static let maxTotalTextLength = 32_768
  static let maxWidth: CGFloat = 10_000
  static let fontSizes: ClosedRange<CGFloat> = 1...200
  static let maxLines = 1_000
  static let fontWeights: Set<String> = ["normal", "bold", "100", "200", "300", "400", "500", "600", "700", "800", "900"]
  static let systemFamilies: Set<String> = ["System", "SystemCondensed"]

  private static let lock = NSLock()

  private typealias UpdateFont = @convention(c) (AnyClass, Selector, NSFont?, NSString?, NSNumber?, NSString?, NSString?, NSArray?, CGFloat) -> NSFont?

  private static let updateFontSelector = NSSelectorFromString("updateFont:withFamily:size:weight:style:variant:scaleMultiplier:")

  private static let reactFont: (owner: AnyClass, update: UpdateFont)? = {
    guard let owner = NSClassFromString("RCTFont"), let method = class_getClassMethod(owner, updateFontSelector) else { return nil }
    guard method_getNumberOfArguments(method) == 9, let encoding = method_getTypeEncoding(method) else { return nil }
    guard String(cString: encoding).filter({ !$0.isNumber }) == "@@:@@@@@@d" else { return nil }
    return (owner, unsafeBitCast(method_getImplementation(method), to: UpdateFont.self))
  }()

  private struct Spec {
    let text: String
    let fontSize: CGFloat
    let fontWeight: String?
    let fontFamily: String?
    let lineHeight: CGFloat?
    let letterSpacing: CGFloat?
    let width: CGFloat?
    let maxLines: Int
  }

  private enum Field<Value> {
    case missing
    case valid(Value)
    case invalid

    var value: Value? {
      if case .valid(let value) = self { return value }
      return nil
    }

    var isInvalid: Bool {
      if case .invalid = self { return true }
      return false
    }
  }

  private static let specKeys: Set<String> = ["text", "fontSize", "fontWeight", "fontFamily", "lineHeight", "letterSpacing", "width", "maxLines"]

  private static func number(_ raw: [String: Any], _ key: String, _ allowed: (Double) -> Bool) -> Field<Double> {
    guard let value = raw[key] else { return .missing }
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return .invalid }
    let double = number.doubleValue
    return double.isFinite && allowed(double) ? .valid(double) : .invalid
  }

  private static func string(_ raw: [String: Any], _ key: String, limit: Int) -> Field<String> {
    guard let value = raw[key] else { return .missing }
    guard let string = value as? String, (string as NSString).length <= limit, !string.contains("\u{0}") else { return .invalid }
    return .valid(string)
  }

  private static func spec(_ value: Any) -> Spec? {
    guard let raw = value as? [String: Any], Set(raw.keys).isSubset(of: specKeys) else { return nil }
    guard case .valid(let text) = string(raw, "text", limit: maxTextLength) else { return nil }
    guard case .valid(let fontSize) = number(raw, "fontSize", { fontSizes.contains(CGFloat($0)) }) else { return nil }
    let width = number(raw, "width") { $0 > 0 && $0 <= Double(maxWidth) }
    let lineHeight = number(raw, "lineHeight") { $0 > 0 && $0 <= Double(fontSizes.upperBound) * 4 }
    let letterSpacing = number(raw, "letterSpacing") { abs($0) <= Double(fontSizes.upperBound) }
    let lines = number(raw, "maxLines") { $0 >= 0 && $0 <= Double(maxLines) && $0.rounded() == $0 }
    let weight = string(raw, "fontWeight", limit: 16)
    let family = string(raw, "fontFamily", limit: 256)
    guard !width.isInvalid, !lineHeight.isInvalid, !letterSpacing.isInvalid, !lines.isInvalid, !weight.isInvalid, !family.isInvalid else { return nil }
    if let weight = weight.value, !fontWeights.contains(weight) { return nil }
    return Spec(
      text: text,
      fontSize: CGFloat(fontSize),
      fontWeight: weight.value,
      fontFamily: family.value,
      lineHeight: lineHeight.value.map { CGFloat($0) },
      letterSpacing: letterSpacing.value.map { CGFloat($0) },
      width: width.value.map { CGFloat($0) },
      maxLines: lines.value.map { Int($0) } ?? 0
    )
  }

  private static func shallow(_ bytes: Data) -> Bool {
    var depth = 0
    var inString = false
    var escaped = false
    for byte in bytes {
      if inString {
        if escaped {
          escaped = false
        } else if byte == UInt8(ascii: "\\") {
          escaped = true
        } else if byte == UInt8(ascii: "\"") {
          inString = false
        }
        continue
      }
      switch byte {
      case UInt8(ascii: "\""): inString = true
      case UInt8(ascii: "["), UInt8(ascii: "{"):
        depth += 1
        if depth > 2 { return false }
      case UInt8(ascii: "]"), UInt8(ascii: "}"): depth -= 1
      default: break
      }
    }
    return true
  }

  private static func knownFamily(_ family: String, among installed: () -> Set<String>) -> String? {
    if systemFamilies.contains(family) || installed().contains(family) { return family }
    let named = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: family] as CFDictionary)
    return CTFontDescriptorCreateMatchingFontDescriptor(named, Set([kCTFontNameAttribute as String]) as CFSet) == nil ? nil : family
  }

  private static func font(_ spec: Spec, family: String?) -> NSFont {
    if let reactFont, let font = reactFont.update(reactFont.owner, updateFontSelector, nil, family as NSString?, NSNumber(value: Double(spec.fontSize)), spec.fontWeight as NSString?, nil, nil, 1) {
      return font
    }
    return NSFont.systemFont(ofSize: spec.fontSize)
  }

  private static func ceilPixel(_ value: CGFloat, _ scale: CGFloat) -> CGFloat { ceil(value * scale) / scale }

  private static func fontLineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender + abs(font.descender) + font.leading) }

  private static func size(_ spec: Spec, font: NSFont, scale: CGFloat) -> [Double] {
    var attributes: [NSAttributedString.Key: Any] = [.font: font]
    if let letterSpacing = spec.letterSpacing { attributes[.kern] = letterSpacing }
    if let lineHeight = spec.lineHeight {
      let paragraph = NSMutableParagraphStyle()
      paragraph.minimumLineHeight = lineHeight
      paragraph.maximumLineHeight = lineHeight
      attributes[.paragraphStyle] = paragraph
      let natural = fontLineHeight(font)
      if lineHeight >= natural { attributes[.baselineOffset] = lineHeight / 2 - natural / 2 }
    }
    let maximum = CGSize(width: spec.width ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    let container = NSTextContainer(size: maximum)
    container.lineFragmentPadding = 0
    container.lineBreakMode = spec.maxLines > 0 ? .byTruncatingTail : .byClipping
    container.maximumNumberOfLines = spec.maxLines
    let manager = NSLayoutManager()
    manager.usesFontLeading = false
    manager.addTextContainer(container)
    let storage = NSTextStorage(string: spec.text, attributes: attributes)
    storage.addLayoutManager(manager)
    manager.ensureLayout(for: container)
    var used = manager.usedRect(for: container).size
    if let letterSpacing = spec.letterSpacing, letterSpacing < 0 { used.width -= letterSpacing }
    return [Double(min(ceilPixel(used.width, scale), maximum.width)), Double(min(ceilPixel(used.height, scale), maximum.height))]
  }

  static func measure(_ json: String) -> [[Double]]? {
    guard json.utf8.count <= maxBytes else { return nil }
    let bytes = Data(json.utf8)
    guard shallow(bytes), let list = (try? JSONSerialization.jsonObject(with: bytes)) as? [Any], list.count <= maxSpecs else { return nil }
    var specs: [Spec] = []
    var total = 0
    for item in list {
      guard let spec = spec(item) else { return nil }
      total += (spec.text as NSString).length
      guard total <= maxTotalTextLength else { return nil }
      specs.append(spec)
    }
    lock.lock()
    defer { lock.unlock() }
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    var families: [String: String?] = [:]
    var installedFamilies: Set<String>?
    let installed = {
      if let installedFamilies { return installedFamilies }
      let names = Set((CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? [])
      installedFamilies = names
      return names
    }
    var fonts: [String: NSFont] = [:]
    return specs.map { spec in
      var family: String?
      if let asked = spec.fontFamily {
        let resolved = families[asked] ?? knownFamily(asked, among: installed)
        families[asked] = resolved
        family = resolved
      }
      let key = "\(family ?? "")\u{0}\(spec.fontSize)\u{0}\(spec.fontWeight ?? "")"
      let face = fonts[key] ?? font(spec, family: family)
      fonts[key] = face
      return size(spec, font: face, scale: scale)
    }
  }
}
