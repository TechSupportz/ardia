import Foundation
import Testing
@testable import PhoneMotion

@Suite("SystemGlassRules")
struct SystemGlassRulesTests {
  @Test func appearanceLocksDarkForIncognitoAndRespectsExplicitLightOrDark() {
    #expect(SystemGlassRules.appearance(incognito: true, dark: nil) == .dark)
    #expect(SystemGlassRules.appearance(incognito: true, dark: false) == .dark)
    #expect(SystemGlassRules.appearance(incognito: false, dark: nil) == .unspecified)
    #expect(SystemGlassRules.appearance(incognito: false, dark: false) == .light)
    #expect(SystemGlassRules.appearance(incognito: false, dark: true) == .dark)
  }

  @Test func reduceMotionAndOffWindowChangesSnapWithoutAnimation() {
    #expect(SystemGlassRules.animates(inWindow: true, duration: 0.3, reduceMotion: false))
    #expect(!SystemGlassRules.animates(inWindow: true, duration: 0.3, reduceMotion: true))
    #expect(!SystemGlassRules.animates(inWindow: false, duration: 0.3, reduceMotion: false))
    #expect(!SystemGlassRules.animates(inWindow: true, duration: 0, reduceMotion: false))
  }

  @Test func incognitoFallbackTintAppliesOnlyToUntintedNonBackdropGlassAndClearsWcagOnWhite() {
    #expect(SystemGlassRules.usesIncognitoFallbackTint(incognito: true, hasExplicitTint: false, backdrop: false))
    #expect(!SystemGlassRules.usesIncognitoFallbackTint(incognito: true, hasExplicitTint: true, backdrop: false))
    #expect(!SystemGlassRules.usesIncognitoFallbackTint(incognito: true, hasExplicitTint: false, backdrop: true))
    #expect(!SystemGlassRules.usesIncognitoFallbackTint(incognito: false, hasExplicitTint: false, backdrop: false))

    let alpha = SystemGlassRules.incognitoFallbackTintAlpha
    let r = SystemGlassRules.incognitoFallbackTintRed * alpha + (1 - alpha)
    let g = SystemGlassRules.incognitoFallbackTintGreen * alpha + (1 - alpha)
    let b = SystemGlassRules.incognitoFallbackTintBlue * alpha + (1 - alpha)
    let bgLum = 0.2126 * pow(r, 2.2) + 0.7152 * pow(g, 2.2) + 0.0722 * pow(b, 2.2)
    let inkAlpha = 0.8
    let ir = inkAlpha + r * (1 - inkAlpha)
    let ig = inkAlpha + g * (1 - inkAlpha)
    let ib = inkAlpha + b * (1 - inkAlpha)
    let fgLum = 0.2126 * pow(ir, 2.2) + 0.7152 * pow(ig, 2.2) + 0.0722 * pow(ib, 2.2)
    let contrast = (fgLum + 0.05) / (bgLum + 0.05)
    #expect(contrast >= 4.5)
  }
}
