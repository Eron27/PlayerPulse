import Foundation
import Testing
@testable import PlayerPulse

// Design System (Phase 12.1, E50): Farben nach WCAG AA lesbar – Text in Marken-, Status- und Messgrößenfarbe auf der Karte
// und auf dem getönten Chip-Hintergrund, dunkel wie hell. Prüft die Hex-Paare der Token, nicht die Darstellung.

private func luminance(_ hex: UInt32) -> Double {
    func channel(_ shift: UInt32) -> Double {
        let c = Double((hex >> shift) & 0xFF) / 255
        return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
}

private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
    let (la, lb) = (luminance(a), luminance(b))
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

/// Farbe mit Deckkraft über einem Hintergrund (Chip-Tönung).
private func blend(_ color: UInt32, over background: UInt32, alpha: Double) -> UInt32 {
    func mix(_ shift: UInt32) -> UInt32 {
        let f = Double((color >> shift) & 0xFF), b = Double((background >> shift) & 0xFF)
        return UInt32((f * alpha + b * (1 - alpha)).rounded()) << shift
    }
    return mix(16) | mix(8) | mix(0)
}

/// Kartenflächen der Systemgruppen (secondarySystemGroupedBackground): dunkel #1C1C1E, hell #FFFFFF.
private let darkCard: UInt32 = 0x1C1C1E
private let lightCard: UInt32 = 0xFFFFFF
/// Chip-Tönung wie in `StatusChip` (0,15).
private let chipAlpha = 0.15

private let pairs: [(String, ColorPair)] = [("Marke", Palette.brandPair)]
    + StatusLevel.allCases.map { ("Status \($0)", $0.pair) }
    + MetricKind.allCases.map { ("Messgröße \($0)", $0.pair) }

struct DesignTokenContrastTests {
    @Test(arguments: pairs.map(\.0))
    func textOnCardMeetsAA(name: String) throws {
        let pair = try #require(pairs.first { $0.0 == name }).1
        #expect(contrast(pair.dark, darkCard) >= 4.5, "\(name) dunkel")
        #expect(contrast(pair.light, lightCard) >= 4.5, "\(name) hell")
    }

    @Test(arguments: StatusLevel.allCases)
    func chipTextOnTintMeetsAA(status: StatusLevel) {
        let pair = status.pair
        #expect(contrast(pair.dark, blend(pair.dark, over: darkCard, alpha: chipAlpha)) >= 4.5)
        #expect(contrast(pair.light, blend(pair.light, over: lightCard, alpha: chipAlpha)) >= 4.5)
    }

    /// Text auf einer Fläche in Markenfarbe (primäre Buttons).
    @Test func onBrandIsReadable() {
        #expect(contrast(0x0B0D10, Palette.brandPair.dark) >= 4.5)
        #expect(contrast(0xFFFFFF, Palette.brandPair.light) >= 4.5)
    }
}

struct DesignTokenSemanticsTests {
    /// Marke ist kein Status: Lime taucht in keiner Statusstufe auf.
    @Test func brandIsNotAStatus() {
        #expect(!StatusLevel.allCases.contains { $0.pair == Palette.brandPair })
    }

    /// Messgrößen untereinander verschieden und keine ist eine Statusfarbe – außer Belastung = Marke (bewusst, E50).
    /// Phase 12.3: Performance hat eine eigene Farbe, nicht Status „gut“ und nicht Bereitschaft (Erholung).
    @Test func metricColorsAreDistinctAndNotStatus() {
        let metrics = MetricKind.allCases.map(\.pair)
        #expect(Set(metrics.map(\.dark)).count == MetricKind.allCases.count)
        for metric in MetricKind.allCases {
            #expect(!StatusLevel.allCases.contains { $0.pair == metric.pair }, "\(metric)")
        }
        #expect(MetricKind.performance.pair != MetricKind.recovery.pair)
    }

    /// Jede Statusstufe hat ein eigenes Symbol – Status nie nur über die Farbe.
    @Test func statusSymbolsAreDistinct() {
        #expect(Set(StatusLevel.allCases.map(\.symbol)).count == StatusLevel.allCases.count)
    }

    /// HF-Zonen: Z1–Z5 verschieden, außerhalb geklemmt.
    @Test func heartRateZonesAreDistinct() {
        let zones = (1...5).map(HeartRateZonePalette.pair)
        #expect(Set(zones.map(\.dark)).count == 5)
        #expect(HeartRateZonePalette.pair(0) == HeartRateZonePalette.pair(1))
        #expect(HeartRateZonePalette.pair(9) == HeartRateZonePalette.pair(5))
    }

    /// 4er-Raster.
    @Test func spacingIsOnTheFourGrid() {
        for value in [Spacing.xxs, Spacing.xs, Spacing.s, Spacing.m, Spacing.l, Spacing.xl] {
            #expect(value.truncatingRemainder(dividingBy: 4) == 0)
        }
        #expect(TouchTarget.minimum >= 44)
    }
}
