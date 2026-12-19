import Foundation

public enum SystemGlassAppearance: Equatable, Sendable {
  case unspecified
  case light
  case dark
}

public enum SystemGlassRules {
  public static let incognitoFallbackTintRed: Double = 28.0 / 255.0
  public static let incognitoFallbackTintGreen: Double = 29.0 / 255.0
  public static let incognitoFallbackTintBlue: Double = 34.0 / 255.0
  public static let incognitoFallbackTintAlpha: Double = 0.72

  public static func appearance(incognito: Bool, dark: Bool?) -> SystemGlassAppearance {
    if incognito { return .dark }
    guard let dark else { return .unspecified }
    return dark ? .dark : .light
  }

  public static func animates(inWindow: Bool, duration: Double, reduceMotion: Bool) -> Bool {
    inWindow && duration > 0 && !reduceMotion
  }

  public static func usesIncognitoFallbackTint(incognito: Bool, hasExplicitTint: Bool, backdrop: Bool) -> Bool {
    incognito && !hasExplicitTint && !backdrop
  }
}
