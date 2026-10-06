import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Design-Token (Phase 12.1, E50): EINE Stelle für Farben, Typografie, Abstände, Radien und Größen – iPhone und (ab der
// Watch-Phase) Watch sprechen dieselbe Sprache. Bedeutung vor Farbe: Marke ≠ Status ≠ Messgröße.
// Kontraste nach WCAG AA geprüft (Text ≥ 4,5:1 auf Karte und auf getöntem Chip, dunkel wie hell).

extension Color {
    /// Hex wie „#C8F53C“ – nur für die Token hier.
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// Dunkel/Hell-Paar. Die Watch ist immer dunkel.
    static func adaptive(dark: UInt32, light: UInt32) -> Color {
        #if os(iOS)
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .light ? light : dark
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
        #else
        Color(hex: dark)
        #endif
    }
}

/// Dunkel/Hell-Paar als Hex – prüfbar (Kontrasttest in `DesignTokenTests`), daraus die Farbe.
nonisolated struct ColorPair: Equatable, Sendable {
    let dark: UInt32
    let light: UInt32

    var color: Color { .adaptive(dark: dark, light: light) }
}

/// Farben nach Rolle. Nie eine Farbe nach Aussehen wählen („grün“), immer nach Bedeutung.
nonisolated enum Palette {
    // MARK: Marke & Interaktion – Lime bedeutet NUR Marke, primäre Aktion, aktive/ausgewählte Bedienelemente.
    // Im hellen Modus ein dunkles Oliv (Lime auf Weiß wäre unlesbar).
    static let brandPair = ColorPair(dark: 0xC8F53C, light: 0x4A6400)
    static let brand = brandPair.color
    /// Text/Symbol auf einer Fläche in Markenfarbe.
    static let onBrand = Color.adaptive(dark: 0x0B0D10, light: 0xFFFFFF)

    // MARK: Flächen – den System-Gruppenfarben folgend, damit Karten und Listen ohne Sonderwege gleich aussehen.
    #if os(iOS)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let divider = Color(uiColor: .separator)
    #else
    static let background = Color.black
    static let surface = Color(hex: 0x1C1C1E)
    static let divider = Color(hex: 0x38383A)
    #endif
    /// Hervorgehobene Fläche (Hero) – eine Stufe heller als die Karte bzw. im hellen Modus weiß mit Rand.
    static let surfaceElevated = Color.adaptive(dark: 0x262B33, light: 0xFFFFFF)

    // MARK: Text & Linien
    static let textPrimary = Color.primary
    static let textSecondary = Color.secondary
    /// Gitterlinien in Diagrammen – bewusst leiser als Trennlinien.
    static let chartGrid = Color.secondary.opacity(0.25)
    /// Vergangene, nicht hervorgehobene Werte in Diagrammen.
    static let chartHistory = Color.adaptive(dark: 0x5C636D, light: 0xB4BAC2)
}

/// Statusstufen – nur für Bewertungen („gut“, „auffällig“ …), nie dekorativ. Immer mit Symbol UND Text (StatusChip).
nonisolated enum StatusLevel: Sendable, CaseIterable {
    case good, moderate, attention, info
    /// Unbekannt, fehlend oder bewusst ohne Wertung (z. B. „vorläufig“, „etwa gleich“).
    case neutral

    var pair: ColorPair {
        switch self {
        case .good: ColorPair(dark: 0x2ED47A, light: 0x14773F)
        case .moderate: ColorPair(dark: 0xF5B83D, light: 0x8A5A00)
        case .attention: ColorPair(dark: 0xFF6B57, light: 0xB0321F)
        case .info: ColorPair(dark: 0x4DA3FF, light: 0x1A63C2)
        case .neutral: ColorPair(dark: 0x9AA1AA, light: 0x5F6670)
        }
    }

    var color: Color { pair.color }

    /// Standardsymbol, falls die Stelle kein fachlich passenderes hat.
    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .moderate: "minus.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        case .neutral: "circle.dashed"
        }
    }
}

/// Messgrößen – Farben für Diagramme und Symbole einer Größe. KEINE Statusfarben: Eine korallene HF-Linie heißt nicht „schlecht“.
nonisolated enum MetricKind: Sendable, CaseIterable {
    case load, heartRate, speed, recovery, wellness
    /// Athletic Performance Index (Phase 12.3): eigene Rolle – Rosé, unverwechselbar mit Bereitschaft (Indigo), Status
    /// „gut“ (Smaragd), Belastung (Lime) und Herzfrequenz (Koralle).
    case performance

    var pair: ColorPair {
        switch self {
        case .load: Palette.brandPair // Belastung ist die Kerngröße der App – deshalb Lime
        case .heartRate: ColorPair(dark: 0xFF8A70, light: 0xB8432E)
        case .speed: ColorPair(dark: 0x3DD6E8, light: 0x006F7A)
        case .recovery: ColorPair(dark: 0x8F8CFF, light: 0x4B48C4)
        case .wellness: ColorPair(dark: 0xC38BFA, light: 0x7D3BC4)
        case .performance: ColorPair(dark: 0xF472B6, light: 0xB0306E)
        }
    }

    var color: Color { pair.color }
}

/// HF-Zonen Z1–Z5 – auf iPhone und Watch dieselbe Skala (die Watch übernimmt sie in ihrer eigenen Phase).
nonisolated enum HeartRateZonePalette {
    static func pair(_ zone: Int) -> ColorPair {
        switch zone {
        case ...1: ColorPair(dark: 0x9AA1AA, light: 0x6B727C)
        case 2: StatusLevel.info.pair
        case 3: StatusLevel.good.pair
        case 4: StatusLevel.moderate.pair
        default: ColorPair(dark: 0xFF5A4E, light: 0xB3261E)
        }
    }

    static func color(_ zone: Int) -> Color { pair(zone).color }
}

/// Rasen der Spielfeld-Darstellung (E61) – fest, nicht hell/dunkel-abhängig: Das Spielfeld ist ein Bild, kein Hintergrund.
nonisolated enum PitchPalette {
    /// Bisherige, entsättigte Darstellung („Klassisch“) – die Heatmap soll sich abheben, nicht der Platz.
    static let classic = Color(red: 0.11, green: 0.17, blue: 0.14)
    /// Heller Rasen („Hell“) mit weißen Linien.
    static let light = Color(hex: 0x4F9A45)
    /// Linien.
    static let lines = Color.white
}

/// 4er-Raster.
nonisolated enum Spacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
}

nonisolated enum Radius {
    static let chip: CGFloat = 8
    static let tile: CGFloat = 16
    static let card: CGFloat = 20
    static let hero: CGFloat = 28
}

nonisolated enum IconSize {
    static let small: CGFloat = 16
    static let regular: CGFloat = 24
    static let large: CGFloat = 32
}

/// Mindest-Trefferfläche (Apple HIG).
nonisolated enum TouchTarget {
    static let minimum: CGFloat = 44
}

/// Textstufen – alle skalieren mit Dynamic Type (Textstile, keine Pixelgrößen). Zahlen gerundet und gleich breit.
extension Font {
    /// Hauptkennzahl einer Ansicht (Bereitschaft, Index, Belastung).
    static let ppHero = Font.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit()
    /// Kennzahl in einer Karte.
    static let ppMetric = Font.system(.title2, design: .rounded).weight(.semibold).monospacedDigit()
    /// Kennzahl in Kachel bzw. Kennzahlzeile.
    static let ppTileMetric = Font.system(.headline, design: .rounded).weight(.semibold).monospacedDigit()
    static let ppTitle = Font.headline
    static let ppBody = Font.body
    static let ppSecondary = Font.subheadline
    static let ppFootnote = Font.caption
}
