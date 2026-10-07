import Charts
import SwiftUI

/// Kopf der Leistungstests (Phase 12.3): wie viele Testreihen Daten haben, der jüngste gültige Test und seine
/// Veränderung in seiner Reihe. Rein und testbar – nur Darstellung vorhandener Reihen (E40), nichts neu bewertet.
nonisolated struct TestHubSummary {
    /// Je Testart die aktuelle Reihe (neueste Methode/Protokoll) – nur Arten mit mindestens einem gültigen Ergebnis.
    let current: [PerformanceTestType: TestSeries]

    init(_ tests: [PerformanceTest]) {
        var current: [PerformanceTestType: TestSeries] = [:]
        for type in PerformanceTestType.allCases {
            if let series = TestSeries.make(tests.filter { $0.type == type }).first, series.latest?.result != nil {
                current[type] = series
            }
        }
        self.current = current
    }

    /// Testarten mit Daten in fester Reihenfolge.
    var withData: [PerformanceTestType] { PerformanceTestType.allCases.filter { current[$0] != nil } }
    var withoutData: [PerformanceTestType] { PerformanceTestType.allCases.filter { current[$0] == nil } }

    /// Jüngster gültiger Test über alle Reihen.
    var latest: (series: TestSeries, test: PerformanceTest)? {
        current.values.compactMap { series in series.latest.map { (series, $0) } }.max { $0.test.date < $1.test.date }
    }
}

/// Leistungstests (E40, Phase 12.3): oben Übersicht und „Test erfassen“, darunter die Reihen mit Daten, dann die übrigen
/// Tests als Einstieg – nur innerhalb einer Reihe verglichen.
struct PerformanceTestsView: View {
    /// Für den GPS-Vergleich beim Sprint.
    let sessions: [ActivitySession]
    @State private var newTest: PerformanceTestType?

    var body: some View {
        let store = PerformanceTestStore.shared
        let summary = TestHubSummary(Array(store.tests.values))
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    if let latest = summary.latest, let result = latest.test.result {
                        MetricHeader(value: latest.test.type.format(result), title: String(localized: "Letzter Test · \(latest.test.type.title)"),
                                     subtitle: "\(latest.test.date.formatted(date: .abbreviated, time: .omitted)) · \(latest.test.date.formatted(.relative(presentation: .named)))")
                        ChipRow {
                            if let change = latest.series.previous { ChangeChip(type: latest.test.type, change: change) }
                            StatusChip(title: String(localized: "\(summary.withData.count) von \(PerformanceTestType.allCases.count) Testreihen mit Daten"), symbol: "list.bullet")
                        }
                    } else {
                        EmptyHint(.noData, title: String(localized: "Noch kein Leistungstest"),
                                  message: String(localized: "30-m-Sprint, Submax-Lauf oder Yo-Yo-Test – standardisiert gemessen, nur mit dir selbst verglichen."))
                    }
                    // Erfassen sichtbar oben statt unter langen Inhalten.
                    newTestMenu
                }
                .padding(.vertical, Spacing.xxs)
            } footer: {
                Text("Verglichen wird nur mit dir selbst und nur bei gleichem Test, gleicher Protokollversion und gleicher Messmethode. Den Submax-Lauf startest du auf der Apple Watch: Leistungstest › Submax-Lauf – das Ergebnis erscheint hier automatisch.")
            }
            if !summary.withData.isEmpty {
                Section("Deine Testreihen") {
                    ForEach(summary.withData) { type in
                        let all = store.tests(type)
                        NavigationLink {
                            TestTypeView(type: type, sessions: sessions)
                        } label: {
                            TestSummaryRow(type: type, series: TestSeries.make(all))
                        }
                    }
                }
            }
            if !summary.withoutData.isEmpty {
                Section {
                    ForEach(summary.withoutData) { type in
                        NavigationLink {
                            TestTypeView(type: type, sessions: sessions)
                        } label: {
                            // Ein Symbol, ein Titel, ein Satz – kein zweites Leer-Symbol.
                            VStack(alignment: .leading, spacing: 2) {
                                Label(type.title, systemImage: type.symbol).font(.ppTitle)
                                Text(store.tests(type).isEmpty ? String(localized: "Noch kein Test – Protokoll und Erklärung ansehen") : String(localized: "Noch kein vollständiger Test"))
                                    .font(.ppFootnote)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                } header: {
                    Text(summary.withData.isEmpty ? String(localized: "Tests") : String(localized: "Weitere Tests"))
                }
            }
        }
        .navigationTitle("Leistungstests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            InfoButton(explanation: PerformanceTestType.overviewExplanation)
            newTestMenu.labelStyle(.iconOnly)
        }
        .sheet(item: $newTest) { type in
            NavigationStack { TestForm(test: PerformanceTest(type: type)) }
        }
    }

    /// Alle bisherigen Erfassungswege in einem Menü.
    private var newTestMenu: some View {
        Menu {
            ForEach(PerformanceTestType.allCases) { type in
                Button(type == .submaxRun ? String(localized: "Submax-Lauf manuell eintragen") : "\(type.title) eintragen", systemImage: type.symbol) {
                    newTest = type
                }
            }
        } label: {
            Label("Test erfassen", systemImage: "plus.circle.fill").frame(minHeight: TouchTarget.minimum)
        }
    }
}

/// Eine Testreihe in der Übersicht (Phase 11.3/12.3): letzter Wert als Hauptwert, wann getestet, Veränderung, Reihe
/// (Methode + Protokoll), Bestwert, Anzahl und die Bedingungen des letzten Tests. Nur Arten mit Daten.
private struct TestSummaryRow: View {
    let type: PerformanceTestType
    let series: [TestSeries]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label(type.title, systemImage: type.symbol).font(.ppTitle)
            if let current = series.first, let latest = current.latest, let result = latest.result {
                MetricHeader(value: type.format(result), title: String(localized: "Letzter Test"),
                             subtitle: "\(latest.date.formatted(date: .abbreviated, time: .omitted)) · \(latest.date.formatted(.relative(presentation: .named)))")
                ChipRow {
                    if let change = current.previous { ChangeChip(type: type, change: change) }
                    SeriesChip(series: current)
                }
                StatRow {
                    Stat(label: type.bestTitle, value: current.best?.result.map(type.format) ?? "–")
                    Stat(label: String(localized: "Gültige Tests"), value: "\(current.tests.count)")
                }
                if let conditions = TestConditions.summary(latest) {
                    Label(conditions, systemImage: "cloud.sun").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                }
                if series.count > 1 {
                    Text("+ \(series.count - 1) weitere Reihe\(series.count == 2 ? "" : "n") (andere Methode oder Protokollversion)")
                        .font(.caption2)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

/// Veränderung als Chip – dieselbe Einordnung und Farbe wie `ChangeLabel`, mit Symbol statt nur Farbe.
private struct ChangeChip: View {
    let type: PerformanceTestType
    let change: TestSeries.Change

    var body: some View {
        StatusChip(status: ChangeLabel.status(type: type, change: change), title: "\(type.formatDelta(change.delta)) · \(change.assessment.title(for: type))",
                   symbol: type == .submaxRun ? "arrow.left.arrow.right" : change.assessment == .same ? "equal" : change.assessment == .better ? "arrow.up.right" : "arrow.down.right")
    }
}

/// Vergleichbar nur innerhalb dieser Reihe: gleiche Messmethode und Protokollversion (E40).
private struct SeriesChip: View {
    let series: TestSeries

    var body: some View {
        StatusChip(title: String(localized: "\(series.method.title) · Protokoll v\(series.protocolVersion)"), symbol: "ruler")
    }
}

/// Bedingungen eines Tests in einer Zeile – nur was eingetragen ist; nil ohne Angaben.
enum TestConditions {
    static func summary(_ test: PerformanceTest) -> String? {
        let parts = [test.surface?.title, test.wind?.title, test.temperature.map { "\($0) °C" },
                     test.rested.map { $0 ? String(localized: "ausgeruht") : String(localized: "nicht ausgeruht") }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Veränderung mit Einordnung – innerhalb der Messgenauigkeit ausdrücklich „im Bereich der Messgenauigkeit“.
private struct ChangeLabel: View {
    let type: PerformanceTestType
    let change: TestSeries.Change

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(type.formatDelta(change.delta)).font(.subheadline.monospacedDigit())
            Text(change.assessment.title(for: type)).font(.caption2)
        }
        .foregroundStyle(Self.color(type: type, change: change))
    }

    static func color(type: PerformanceTestType, change: TestSeries.Change) -> Color {
        status(type: type, change: change).color
    }

    /// Einordnung als Status: gleich/Submax ohne Wertung, besser gut, schlechter auffällig (wie bisher, nur zentral).
    static func status(type: PerformanceTestType, change: TestSeries.Change) -> StatusLevel {
        change.assessment == .same || type == .submaxRun ? .neutral : change.assessment == .better ? .good : .attention
    }
}

/// Alle Reihen und Tests einer Art, Protokoll, Vergleichbarkeit und Erklärung.
struct TestTypeView: View {
    let type: PerformanceTestType
    let sessions: [ActivitySession]
    @State private var newTest: PerformanceTest?

    var body: some View {
        let all = PerformanceTestStore.shared.tests(type)
        List {
            if all.isEmpty {
                Section {
                    EmptyHint(icon: type.symbol, title: String(localized: "Noch kein \(type.title)"),
                              message: String(localized: "Protokoll und Erklärung stehen unten. Eingetragen wird oben über „+“."))
                }
            }
            ForEach(TestSeries.make(all)) { series in
                Section {
                    SeriesStats(series: series)
                    if series.tests.count >= 2 {
                        SeriesChart(series: series)
                    } else {
                        Text("Verlauf ab 2 gültigen Tests dieser Reihe.").font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(series.title)
                } footer: {
                    Text("Verglichen wird nur innerhalb dieser Reihe – gleiche Messmethode und Protokollversion.")
                }
            }
            if !all.isEmpty {
                Section("Alle Tests") {
                    ForEach(all.reversed()) { test in
                        NavigationLink {
                            TestDetailView(testID: test.id, sessions: sessions)
                        } label: {
                            TestRow(test: test)
                        }
                    }
                }
            }
            Section {
                ForEach(Array(type.protocolSteps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)").font(.subheadline)
                }
            } header: {
                Text("Protokoll v\(type.protocolVersion)")
            } footer: {
                Text(type.comparabilityHint)
            }
            ExplanationSection(explanation: type.explanation)
        }
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Eintragen", systemImage: "plus") { newTest = PerformanceTest(type: type) }
        }
        .sheet(item: $newTest) { test in
            NavigationStack { TestForm(test: test) }
        }
    }
}

/// Kennzahlen einer Reihe: letzter Wert, Bestwert, 30/90 Tage, langfristig, Anzahl.
private struct SeriesStats: View {
    let series: TestSeries

    var body: some View {
        let type = series.type
        if let latest = series.latest, let result = latest.result {
            VStack(alignment: .leading, spacing: 10) {
                MetricHeader(value: type.format(result), title: String(localized: "Letzter Test"),
                             subtitle: "\(latest.date.formatted(date: .abbreviated, time: .omitted)) · \(latest.date.formatted(.relative(presentation: .named)))")
                ChipRow {
                    QualityLabel(quality: latest.quality)
                    SeriesChip(series: series)
                }
                if let conditions = TestConditions.summary(latest) {
                    Label(conditions, systemImage: "cloud.sun").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            if let speed = latest.meanSpeed {
                LabeledContent("Ø über 30 m", value: Format.kmh(speed) + " km/h")
            }
            if let drop = latest.validRecoveryDrop {
                LabeledContent("HF-Erholung", value: String(localized: "\(Int(drop.rounded())) bpm"))
            }
        }
        if let best = series.best, let value = best.result {
            LabeledContent(type.bestTitle, value: "\(type.format(value)) · \(best.date.formatted(date: .abbreviated, time: .omitted))")
        }
        ForEach([(30, String(localized: "Seit ~30 Tagen")), (90, String(localized: "Seit ~90 Tagen"))], id: \.0) { days, title in
            LabeledContent(title) {
                if let change = series.change(days: days) {
                    ChangeLabel(type: type, change: change)
                } else {
                    Text("kein Vergleichstest").foregroundStyle(.secondary)
                }
            }
        }
        if let change = series.longTerm {
            LabeledContent("Seit dem ersten Test (\(change.reference.date.formatted(.dateTime.month().year())))") {
                ChangeLabel(type: type, change: change)
            }
        }
        LabeledContent("Gültige Tests", value: "\(series.tests.count)")
    }
}

/// Verlauf einer Reihe – beim Sprint oben = schneller.
private struct SeriesChart: View {
    let series: TestSeries

    var body: some View {
        Chart(series.tests.filter { $0.result != nil }) { test in
            LineMark(x: .value(String(localized: "Datum"), test.date), y: .value(series.type.resultTitle, test.result ?? 0))
                .foregroundStyle(MetricKind.performance.color)
            PointMark(x: .value(String(localized: "Datum"), test.date), y: .value(series.type.resultTitle, test.result ?? 0))
                .foregroundStyle(MetricKind.performance.color)
        }
        .chartYScale(domain: .automatic(includesZero: false, reversed: series.type == .sprint30))
        .chartContainer(.regular, label: String(localized: "Verlauf \(series.type.title), \(series.title)"))
    }
}

private struct TestRow: View {
    let test: PerformanceTest

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(test.result.map(test.type.format) ?? "–").font(.subheadline.bold().monospacedDigit())
                Spacer()
                Text(test.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
            }
            Text(test.incompleteReason.map { String(localized: "Nicht im Vergleich: \($0)") } ?? "\(test.method.title) · \(test.quality.level.title)")
                .font(.caption)
                .foregroundStyle(test.isComparable ? Palette.textSecondary : StatusLevel.moderate.color)
            if let conditions = TestConditions.summary(test) {
                Text(conditions).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// Ein Test: Ergebnis, Bedingungen, Qualität, Vergleich mit früheren Tests derselben Reihe, beim Sprint die GPS-Spitze.
struct TestDetailView: View {
    let testID: UUID
    let sessions: [ActivitySession]
    @State private var editing: PerformanceTest?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let store = PerformanceTestStore.shared
        if let test = store.tests[testID] {
            let type = test.type
            let series = TestSeries.make(store.tests(type)).first { $0.id == test.seriesKey }
            let earlier = series?.tests.filter { $0.date < test.date } ?? []
            List {
                // 1. Aktueller Wert
                Section {
                    MetricHeader(value: test.result.map(type.format) ?? "–", title: type.resultTitle,
                                 subtitle: test.date.formatted(date: .abbreviated, time: .shortened))
                        .padding(.vertical, Spacing.xxs)
                    switch type {
                    case .sprint30:
                        ForEach(Array(test.attempts.enumerated()), id: \.offset) { index, time in
                            LabeledContent("Versuch \(index + 1)",
                                           value: time.formatted(.number.precision(.fractionLength(2))) + " s"
                                               + (PerformanceTest.attemptRange.contains(time) ? "" : String(localized: " – nicht gewertet")))
                        }
                        if let typical = test.typicalAttempt {
                            LabeledContent("Typischer Versuch (Median)", value: type.format(typical))
                        }
                        if let speed = test.meanSpeed {
                            LabeledContent("Ø über 30 m", value: Format.kmh(speed) + " km/h")
                        }
                    case .submaxRun:
                        LabeledContent("HF-Erholung (60 s)", value: test.validRecoveryDrop.map { String(localized: "\(Int($0.rounded())) bpm") } ?? "–")
                    case .yoyoIR1, .yoyoIR2:
                        if let level = test.level, !level.isEmpty { LabeledContent("Stufe", value: level) }
                    }
                } footer: {
                    if let reason = test.incompleteReason { Text("Nicht im Vergleich: \(reason)").foregroundStyle(StatusLevel.moderate.color) }
                }
                // 2. Verlauf der Reihe
                if let series, series.tests.count >= 2 {
                    Section("Verlauf – \(series.title)") { SeriesChart(series: series) }
                }
                // 3. Vergleich – nur gleiche Reihe
                Section {
                    if let previous = earlier.last, test.isComparable, let series {
                        let partial = TestSeries(type: type, protocolVersion: series.protocolVersion, method: series.method,
                                                 tests: earlier + [test])
                        if let change = partial.previous {
                            LabeledContent("Gegenüber \(previous.date.formatted(date: .abbreviated, time: .omitted))") {
                                ChangeLabel(type: type, change: change)
                            }
                        }
                        // HF-Erholung schwankt stark (typischer Fehler ~25 %): nur nebeneinander, ohne Bewertung.
                        if type == .submaxRun, let now = test.validRecoveryDrop, let old = previous.validRecoveryDrop {
                            LabeledContent("HF-Erholung", value: String(localized: "\(Int(now.rounded())) statt \(Int(old.rounded())) bpm · schwankt stark"))
                        }
                    }
                    if let best = series?.best, let value = best.result {
                        LabeledContent(type.bestTitle, value: best.id == test.id ? String(localized: "dieser Test") : "\(type.format(value)) · \(best.date.formatted(date: .abbreviated, time: .omitted))")
                    }
                    ForEach(earlier.suffix(5).reversed()) { old in
                        LabeledContent(old.date.formatted(date: .abbreviated, time: .omitted), value: old.result.map(type.format) ?? "–")
                    }
                    if series == nil || earlier.isEmpty {
                        Text("Noch kein früherer Test in dieser Reihe (\(test.method.title), Protokoll v\(test.protocolVersion)).")
                            .font(.ppFootnote)
                            .foregroundStyle(Palette.textSecondary)
                    }
                } header: {
                    Text("Vergleich – nur gleiche Reihe")
                } footer: {
                    Text(type.comparabilityHint)
                }
                // 4. Bedingungen
                if test.surface != nil || test.wind != nil || test.temperature != nil || test.rested != nil || !(test.note ?? "").isEmpty {
                    Section("Bedingungen") {
                        if let surface = test.surface { LabeledContent("Untergrund", value: surface.title) }
                        if let wind = test.wind { LabeledContent("Wind", value: wind.title) }
                        if let temperature = test.temperature { LabeledContent("Temperatur", value: "\(temperature) °C") }
                        if let rested = test.rested { LabeledContent("Ausgeruht", value: rested ? String(localized: "ja") : String(localized: "nein")) }
                        if let note = test.note, !note.isEmpty { Text(note).font(.ppSecondary) }
                    }
                }
                // 5. Messmethode und Qualität
                Section("Messmethode") {
                    LabeledContent("Protokoll", value: "v\(test.protocolVersion)")
                    LabeledContent("Messung", value: test.method.title + (test.method.isAutomatic ? String(localized: " · automatisch") : String(localized: " · manuell eingetragen")))
                    QualityLabel(quality: test.quality)
                    ForEach(test.quality.reasons, id: \.self) { Text($0).font(.ppFootnote) }
                }
                if type == .sprint30 { GPSComparison(test: test, sessions: sessions) }
                // 6. Erklärung / Methodik – dieselbe wie in der Testreihe.
                ExplanationSection(explanation: type.explanation)
                Section {
                    Button("Test löschen", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(type.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Bearbeiten") { editing = test } }
            .sheet(item: $editing) { test in
                NavigationStack { TestForm(test: test) }
            }
            .confirmationDialog("Test löschen?", isPresented: $confirmDelete) {
                Button("Löschen", role: .destructive) {
                    store.delete(testID)
                    dismiss()
                }
            } message: {
                Text(test.method.isAutomatic ? String(localized: "Das Workout bleibt in Apple Health; der Test wird nicht erneut übernommen.") : String(localized: "Das lässt sich nicht rückgängig machen."))
            }
        } else {
            EmptyHint(.noData, title: String(localized: "Test gelöscht"), message: String(localized: "Dieser Test existiert nicht mehr.")).padding()
        }
    }
}

/// Höchste GPS-Geschwindigkeit von Fußball-Aufzeichnungen am selben Tag – nur nebeneinander: keine Differenz, kein Prozentwert,
/// nie zur Korrektur oder Umrechnung (E40).
private struct GPSComparison: View {
    let test: PerformanceTest
    let sessions: [ActivitySession]

    var body: some View {
        let sameDay = sessions.filter { $0.kind.isFootball && Calendar.current.isDate($0.start, inSameDayAs: test.date) }
            .compactMap { session in
                session.workoutID.flatMap { SprintStore.shared.current($0)?.maxSpeed }.map { (session: session, speed: $0) }
            }
        if !sameDay.isEmpty {
            Section {
                ForEach(sameDay, id: \.session.id) { item in
                    LabeledContent("Höchste GPS-Geschwindigkeit dieser Aufzeichnung (\(item.session.title), \(item.session.start.formatted(date: .omitted, time: .shortened)))",
                                   value: Format.kmh(item.speed) + " km/h")
                }
                if let speed = test.meanSpeed {
                    LabeledContent("Test: Ø über 30 m", value: Format.kmh(speed) + " km/h")
                }
            } header: {
                Text("PlayerPulse-GPS am selben Tag")
            } footer: {
                Text("Andere Messgröße: GPS-Spitze aus 1-Hz-Positionen, der Test misst den Durchschnitt über 30 m aus dem Stand. Die Spitze stammt nicht sicher aus einem Testlauf (auch Steigerungsläufe zählen). Nur zur Orientierung – PlayerPulse rechnet GPS nie in Sprintzeiten um.")
            }
        }
    }
}

struct QualityLabel: View {
    let quality: TestQuality

    var body: some View {
        // Gemeinsamer Status-Chip (Symbol + Text, nie nur Farbe).
        StatusChip(status: quality.level == .standardized ? .good : .moderate, title: quality.level.title, symbol: quality.level.symbol)
    }
}

/// Kurzfassung der Erklärung; die ganze Erklärung im gemeinsamen ⓘ-System (Phase 12.6, `ExplanationView`).
private struct ExplanationSection: View {
    let explanation: ScoreExplanation

    var body: some View {
        Section("Erklärung") {
            Text(explanation.meaning).font(.subheadline)
            NavigationLink("Ganze Erklärung: Aussage, Nutzung, Bedingungen") {
                ExplanationView(explanation: explanation)
            }
        }
    }
}

/// Eintragen und Bearbeiten. Zahlen als Text (Komma oder Punkt), übernommen erst beim Sichern; Watch-Messwerte bleiben fest.
struct TestForm: View {
    @State var test: PerformanceTest
    @State private var attempts: [String] = []
    @State private var exerciseHR = ""
    @State private var recoveryDrop = ""
    @State private var distance = ""
    @State private var temperature = ""
    @State private var note = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let type = test.type
        let automatic = test.method.isAutomatic
        Form {
            Section {
                DatePicker("Datum", selection: $test.date, in: ...Date.now)
                if automatic {
                    LabeledContent("Messung", value: test.method.title)
                } else {
                    Picker("Messmethode", selection: $test.method) {
                        ForEach(type.methods.filter { !$0.isAutomatic }, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            } footer: {
                if type == .sprint30, test.method == .handTimed {
                    Text("Handzeiten bilden eine eigene Reihe und zählen nicht im Performance Index.")
                }
            }
            switch type {
            case .sprint30:
                Section {
                    ForEach(attempts.indices, id: \.self) { index in
                        TextField("Versuch \(index + 1) (s)", text: $attempts[index]).keyboardType(.decimalPad)
                        if let value = Self.number(attempts[index]), !PerformanceTest.attemptRange.contains(value) {
                            Text("Außerhalb 3,5–8 s – wird nicht gewertet.").font(.caption).foregroundStyle(StatusLevel.attention.color)
                        }
                    }
                } header: {
                    Text("Zeiten über 30 m")
                } footer: {
                    Text("3 Versuche mit je mindestens 3 min Pause; mindestens 2 gültige für den Vergleich. Gewertet wird die Bestzeit.")
                }
            case .submaxRun:
                Section {
                    TextField("Belastungs-HF (Ø letzte 60 s, bpm)", text: $exerciseHR).keyboardType(.numberPad).disabled(automatic)
                    TextField("HF-Erholung nach 60 s (bpm, optional)", text: $recoveryDrop).keyboardType(.numberPad).disabled(automatic)
                } footer: {
                    Text(automatic ? String(localized: "Von der Watch gemessen – nicht änderbar.") : String(localized: "Eigene Messung (z. B. Brustgurt) – als „manuell erfasst“ eigene Reihe."))
                }
            case .yoyoIR1, .yoyoIR2:
                Section {
                    TextField("Distanz (m)", text: $distance).keyboardType(.numberPad)
                    TextField("Stufe (optional, z. B. 17.2)", text: Binding(get: { test.level ?? "" }, set: { test.level = $0.isEmpty ? nil : $0 }))
                }
            }
            Section("Bedingungen (optional)") {
                Picker("Untergrund", selection: $test.surface) {
                    Text("–").tag(TestSurface?.none)
                    ForEach(TestSurface.allCases, id: \.self) { Text($0.title).tag(TestSurface?.some($0)) }
                }
                if type == .sprint30 {
                    Picker("Wind", selection: $test.wind) {
                        Text("–").tag(TestWind?.none)
                        ForEach(TestWind.allCases, id: \.self) { Text($0.title).tag(TestWind?.some($0)) }
                    }
                }
                TextField("Temperatur (°C)", text: $temperature).keyboardType(.numbersAndPunctuation)
                if let value = Self.number(temperature), !PerformanceTest.temperatureRange.contains(value) {
                    Text("Außerhalb −30…50 °C – wird nicht gespeichert.").font(.caption).foregroundStyle(StatusLevel.attention.color)
                }
                Picker("Ausgeruht", selection: $test.rested) {
                    Text("–").tag(Bool?.none)
                    Text("Ja").tag(Bool?.some(true))
                    Text("Nein, nach Training/Spiel").tag(Bool?.some(false))
                }
            }
            Section {
                Toggle("Vollständig durchgeführt", isOn: $test.completed)
                TextField("Notiz", text: $note, axis: .vertical)
            } footer: {
                Text(type.comparabilityHint)
            }
        }
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Speichern") {
                    PerformanceTestStore.shared.save(filled)
                    dismiss()
                }
                .disabled(!test.method.isAutomatic && filled.result == nil && filled.attempts.isEmpty)
            }
        }
        .onAppear(perform: fill)
    }

    /// Eingaben übernehmen; leere Felder bleiben nil (nie 0).
    private var filled: PerformanceTest {
        var result = test
        if !test.method.isAutomatic {
            result.attempts = test.type == .sprint30 ? attempts.compactMap(Self.number) : []
            result.exerciseHR = test.type == .submaxRun ? Self.number(exerciseHR) : nil
            result.recoveryDrop = test.type == .submaxRun ? Self.number(recoveryDrop) : nil
            result.distance = test.type.higherIsBetter ? Self.number(distance) : nil
        }
        // Bereich vor der Umwandlung prüfen – riesige Eingaben würden Int(_:) abstürzen lassen.
        result.temperature = Self.number(temperature).flatMap { PerformanceTest.temperatureRange.contains($0) ? Int($0.rounded()) : nil }
        result.note = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        return result
    }

    private func fill() {
        guard attempts.isEmpty else { return }
        func text(_ value: Double?, digits: Int = 0) -> String {
            value.map { $0.formatted(.number.precision(.fractionLength(digits)).grouping(.never)) } ?? ""
        }
        attempts = (0..<max(PerformanceTest.plannedAttempts, test.attempts.count)).map { index in
            index < test.attempts.count ? text(test.attempts[index], digits: 2) : ""
        }
        exerciseHR = text(test.exerciseHR)
        recoveryDrop = text(test.recoveryDrop)
        distance = text(test.distance)
        temperature = test.temperature.map(String.init) ?? ""
        note = test.note ?? ""
    }

    /// „4,38“ oder „4.38“ → 4.38; leer oder unlesbar → nil.
    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil }
    }
}
