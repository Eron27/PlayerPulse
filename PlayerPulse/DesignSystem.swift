import SwiftUI

// Gemeinsame Bausteine (Phase 9.9) – einheitliche Karten, Status-Chips, Leer-/Fehlerzustände und das ⓘ-System.
// Bewusst kein finales Design: nur feste Maße an EINER Stelle, damit das spätere Redesign hier ansetzen kann.

enum Layout {
    static let cardRadius: CGFloat = 22
    static let cardPadding: CGFloat = 18
    static let cardSpacing: CGFloat = 14
    static let sectionSpacing: CGFloat = 12
    /// Abstand zwischen den Karten der Übersicht – etwas mehr als innerhalb einer Karte, damit Karten klar getrennt wirken.
    static let cardGap: CGFloat = 16
}

/// Karte im Dashboard. `showsChevron` nur, wenn die Karte wirklich in eine Detailansicht führt.
struct Card<Content: View>: View {
    let title: String
    let icon: String
    var showsChevron = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.cardSpacing) {
            HStack {
                Label(title, systemImage: icon)
                    .textCase(.uppercase)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .labelStyle(CardTitleStyle())
                Spacer(minLength: 4)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Layout.cardPadding)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: Layout.cardRadius))
    }
}

/// Symbol in Grün, Titel zurückhaltend – so bleibt der Inhalt die Hauptsache.
struct CardTitleStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(.green)
            configuration.title
        }
    }
}

extension View {
    /// Ganze Karte antippbar → Detailansicht; VoiceOver liest sie als einen Knopf.
    func cardLink<Destination: View>(@ViewBuilder to destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) { self }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet die Details")
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .padding(.top, Layout.sectionSpacing)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Großer Kennwert, skaliert mit der Systemschrift (Dynamic Type).
struct BigNumber: View {
    let value: String

    var body: some View {
        Text(value)
            .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// Hauptkennzahl einer Karte oder Detailansicht (Phase 11.1): großer Wert, optional Einheit/Skala, darunter bzw. daneben
/// Bezeichnung und Zeitraum – überall gleich aufgebaut. Bei großer Schrift untereinander statt abgeschnitten.
struct MetricHeader: View {
    let value: String
    /// z. B. „/ 100“ oder „km/h“ – kleiner, direkt am Wert.
    var unit: String?
    var title: String?
    var subtitle: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) { number; labels }
            VStack(alignment: .leading, spacing: 4) { number; labels }
        }
        .accessibilityElement(children: .combine)
    }

    private var number: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            BigNumber(value: value)
            if let unit { Text(unit).font(.title3).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var labels: some View {
        if title != nil || subtitle != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let title { Text(title).font(.headline) }
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

struct Stat: View {
    let label: String
    let value: String
    var highlight = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Große Schrift: umbrechen statt verkleinern – keine unlesbaren Mini-Zahlen (Phase 11.2).
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(highlight ? .green : .primary)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // VoiceOver: erst die Bezeichnung, dann der Wert.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// Mehrere Kennzahlen (`Stat`) nebeneinander – bei Bedienungshilfe-Schriftgrößen untereinander, damit nichts abgeschnitten
/// oder unlesbar klein wird. Ersetzt Grid/GridRow für Kennzahlzeilen (Phase 11.2).
struct StatRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout { content }
    }
}

/// Status immer mit Symbol UND Text – nie nur über die Farbe.
struct StatusChip: View {
    let title: String
    let symbol: String
    var color: Color = .secondary

    var body: some View {
        // HStack statt Label: In Listen rückt Label das Symbol in eine eigene Spalte und reißt den Chip auseinander.
        HStack(spacing: 4) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title)
        }
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            // Bei großer Schrift zweizeilig statt abgeschnitten; bei einer Zeile wirkt die Ecke wie eine Kapsel.
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .background(color.opacity(0.15), in: .rect(cornerRadius: 10))
    }
}

/// Status-Chips nebeneinander, bei großer Schrift untereinander – nie aus der Karte geschoben.
struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { content }
            VStack(alignment: .leading, spacing: 6) { content }
        }
    }
}

/// Einheitlicher leerer Zustand: was fehlt und was als Nächstes zu tun ist.
struct EmptyHint: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Einheitlicher Ladezustand: immer mit Text, was gerade lädt (VoiceOver liest ihn mit).
struct LoadingState: View {
    var text = "Lade Daten …"

    var body: some View {
        ProgressView(text)
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 60)
    }
}

/// Diagramm-Container: einheitliche Höhe je Stufe und immer ein Accessibility-Label (Charts sind sonst stumm).
enum ChartSize: CGFloat {
    case compact = 90, medium = 120, regular = 140, large = 160
}

extension View {
    func chartContainer(_ size: ChartSize = .regular, label: String) -> some View {
        frame(height: size.rawValue)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

/// Nutzerfreundliche Texte statt technischer Fehlermeldungen (E3: nichts verschweigen, aber verständlich).
enum UserMessage {
    static let healthLocked = "Apple Health ist gerade nicht lesbar – meist, weil das iPhone gesperrt ist. Entsperren und erneut öffnen."
    static let healthAccess = "PlayerPulse bekommt keine Daten aus Apple Health. Prüfe in der Health-App unter Profil › Apps › PlayerPulse, welche Daten freigegeben sind."
    static let noGPS = "Keine GPS-Route für diese Einheit – ohne Standortzugriff auf der Watch oder bei Workouts ohne Route gibt es keine Geschwindigkeit."
    static let tooLittleHistory = "Noch zu wenig Verlauf – der Wert entsteht, sobald mehr Einheiten bzw. Tage mit Daten vorliegen."

    /// Health-Fehler in Alltagssprache; die technische Meldung nur als Zusatz für Rückfragen.
    static func health(_ error: String) -> String {
        "\(healthAccess)\n\nTechnischer Hinweis: \(error)"
    }
}

// MARK: ⓘ-System

/// ⓘ neben einem Wert → Erklärung als Sheet (nie als Textwand im Dashboard).
struct InfoButton: View {
    let explanation: ScoreExplanation
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Image(systemName: "info.circle")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Erklärung: \(explanation.title)")
        .sheet(isPresented: $showing) {
            NavigationStack {
                ExplanationView(explanation: explanation)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showing = false } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

/// Eine Erklärung vollständig: Bedeutung, Berechnung, Daten, Einordnung, Einflüsse, Grenzen, Quellen.
struct ExplanationView: View {
    let explanation: ScoreExplanation

    var body: some View {
        List {
            Section {
                Text(explanation.meaning)
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
            Section("Wie wird er berechnet?") { Text(explanation.calculation).font(.subheadline) }
            if !explanation.used.isEmpty || !explanation.dataSources.isEmpty {
                Section("Welche Daten?") {
                    ForEach(explanation.used + explanation.dataSources, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            if !explanation.missing.isEmpty {
                Section("Fehlt gerade") {
                    ForEach(explanation.missing, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            Section("Einordnung") { Text(explanation.fluctuation).font(.subheadline) }
            if !explanation.influences.isEmpty {
                Section("Was beeinflusst ihn?") {
                    ForEach(explanation.influences, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            Section("Grenzen") {
                ForEach(explanation.limitations, id: \.self) { Text($0).font(.subheadline) }
            }
            if !explanation.references.isEmpty {
                Section("Wissenschaftliche Grundlage") {
                    ForEach(explanation.references, id: \.citation) { reference in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reference.supports).font(.subheadline)
                            Text(reference.citation).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(explanation.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
