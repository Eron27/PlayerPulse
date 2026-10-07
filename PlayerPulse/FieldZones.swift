import Foundation

/// Punkte im Platzrahmen mit Zeitgewicht – EINE Stelle für Heatmap, Feldzonen und Aufenthaltszentrum (E37/E38):
/// Punkte im Toleranzstreifen an den Rand geklemmt, weiter draußen nur als Zeit außerhalb; Punkte in `rotated`
/// (Seitenwechsel, normalisierte Angriffsrichtung) um 180° gedreht.
nonisolated struct PitchSamples: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        let position: PitchPosition
        let seconds: Double
    }

    let onPitch: [Sample]
    let outsideSeconds: Double

    init(track: PositionTrack, pitch: Pitch, rotated: [DateInterval] = []) {
        var onPitch: [Sample] = []
        var outside = 0.0
        for sample in track.samples {
            let position = PitchGeometry.position(sample.point.position, pitch: pitch)
            guard PitchGeometry.placement(position, pitch: pitch) != .outside else {
                outside += sample.seconds
                continue
            }
            let shown = Self.isRotated(sample.point.date, rotated) ? position.rotated : position
            onPitch.append(Sample(position: shown.clamped, seconds: sample.seconds))
        }
        self.onPitch = onPitch
        outsideSeconds = outside
    }

    var onPitchSeconds: Double { onPitch.reduce(0) { $0 + $1.seconds } }

    static func isRotated(_ date: Date, _ intervals: [DateInterval]) -> Bool {
        intervals.contains { date >= $0.start && date < $0.end }
    }
}

/// Objektive Feldzonen (E38) auf den 0…1-Platzkoordinaten – unabhängig von der Nordausrichtung. Drittel über die Länge,
/// fünf Korridore über die Breite: Flügel außerhalb der Strafraumbreite, Halbräume zwischen Strafraum- und Torraumbreite,
/// Zentrum = Torraumbreite (Großfeld-Normmaße 40,32 m und 18,32 m bei 68 m Breite, auf jede Breite skaliert).
/// Grenzen halboffen: Ein Punkt genau auf einer Grenze gehört zur Zone danach (Richtung Tor B bzw. rechts). Nur Lage,
/// keine Bewertung.
nonisolated enum FieldZones {
    enum Third: Int, CaseIterable, Sendable {
        /// Tor A bzw. – normalisiert – eigenes Tor.
        case low, middle, high

        func title(oriented: Bool) -> String {
            switch self {
            case .low: oriented ? String(localized: "eigenes Drittel") : String(localized: "Drittel Tor A")
            case .middle: String(localized: "mittleres Drittel")
            case .high: oriented ? String(localized: "Angriffsdrittel") : String(localized: "Drittel Tor B")
            }
        }
    }

    /// Links/rechts mit Blick auf Tor B – normalisiert also aus Sicht der eigenen Angriffsrichtung.
    enum Lane: Int, CaseIterable, Sendable {
        case left, leftHalfSpace, center, rightHalfSpace, right

        var title: String {
            switch self {
            case .left: String(localized: "linker Flügel")
            case .leftHalfSpace: String(localized: "linker Halbraum")
            case .center: String(localized: "Mitte")
            case .rightHalfSpace: String(localized: "rechter Halbraum")
            case .right: String(localized: "rechter Flügel")
            }
        }
    }

    static let thirdBounds = [1.0 / 3, 2.0 / 3]
    static let laneBounds = [13.84 / 68, 24.84 / 68, 43.16 / 68, 54.16 / 68]

    static func third(_ position: PitchPosition) -> Third {
        Third(rawValue: thirdBounds.filter { position.y >= $0 }.count)!
    }

    static func lane(_ position: PitchPosition) -> Lane {
        Lane(rawValue: laneBounds.filter { position.x >= $0 }.count)!
    }
}

/// Zeitanteile je Feldzone und Aufenthaltszentrum (E38) – aus denselben Punkten wie die Heatmap (nur gültige GPS-Zeit
/// im gewählten Zeitraum, ohne Pausen). Beschreibt ausschließlich die GPS-Verteilung.
nonisolated struct ZoneStats: Equatable, Sendable {
    /// s je Drittel (Tor A/eigenes → Tor B/Angriff) bzw. Korridor (links → rechts).
    let thirds: [Double]
    let lanes: [Double]
    /// s im Platzrahmen.
    let seconds: Double
    /// Schwerpunkt: zeitgewichteter Mittelwert der Punkte im Platzrahmen – kann zwischen zwei Bereichen liegen, beschreibt
    /// keine „Position“. Ohne Drehung über beide Halbzeiten sinnlos (Seitenwechsel heben sich auf); nil ohne Punkte.
    let center: PitchPosition?

    init(samples: PitchSamples) {
        var thirds = Array(repeating: 0.0, count: FieldZones.Third.allCases.count)
        var lanes = Array(repeating: 0.0, count: FieldZones.Lane.allCases.count)
        var x = 0.0, y = 0.0, total = 0.0
        for sample in samples.onPitch {
            thirds[FieldZones.third(sample.position).rawValue] += sample.seconds
            lanes[FieldZones.lane(sample.position).rawValue] += sample.seconds
            x += sample.position.x * sample.seconds
            y += sample.position.y * sample.seconds
            total += sample.seconds
        }
        self.thirds = thirds
        self.lanes = lanes
        seconds = total
        center = total > 0 ? PitchPosition(x: x / total, y: y / total) : nil
    }

    func share(_ third: FieldZones.Third) -> Double? {
        seconds > 0 ? thirds[third.rawValue] / seconds : nil
    }

    func share(_ lane: FieldZones.Lane) -> Double? {
        seconds > 0 ? lanes[lane.rawValue] / seconds : nil
    }

    /// Anzeige gerundet – feiner wäre Scheingenauigkeit: Drittel (~35 m) in 5-%-, Korridore (Halbraum nur 11 m) in
    /// 10-%-Schritten bei GPS ±3–10 m.
    static func rounded(_ share: Double, step: Int = 5) -> Int {
        Int((share * 100 / Double(step)).rounded()) * step
    }

    static let laneStep = 10

    /// Gerundete Anteile, die zusammen genau 100 % ergeben (größter Rest) – einzeln gerundet käme z. B. 3 × ⅓ auf
    /// 35 + 35 + 35 = 105 %. `step` muss 100 teilen.
    static func rounded(_ values: [Double], step: Int = 5) -> [Int] {
        let total = values.reduce(0, +)
        guard total > 0 else { return values.map { _ in 0 } }
        let units = 100 / step
        let exact = values.map { $0 / total * Double(units) }
        var result = exact.map { Int($0.rounded(.down)) }
        let remainders = exact.indices.sorted { exact[$0] - Double(result[$0]) > exact[$1] - Double(result[$1]) }
        for index in remainders.prefix(units - result.reduce(0, +)) { result[index] += 1 }
        return result.map { $0 * step }
    }

    /// Anzeige-Prozente je Drittel (Tor A/eigenes → Tor B/Angriff) bzw. Korridor (links → rechts), zusammen 100 %.
    var thirdPercents: [Int] { Self.rounded(thirds) }
    var lanePercents: [Int] { Self.rounded(lanes, step: Self.laneStep) }
}

extension PlayIntervals {
    /// Halbzeit, die für die normalisierte Angriffsrichtung gedreht wird (Angriff Richtung Tor A). nil = nicht
    /// normalisierbar: Angriffsrichtung unbestätigt oder nicht beide Halbzeiten erfasst – dann wird nichts geraten.
    nonisolated func rotated(attack: AttackDirection?) -> [DateInterval]? {
        guard let attack, let firstHalf, let secondHalf else { return nil }
        return [attack == .towardB ? secondHalf : firstHalf]
    }
}

/// 1. HZ, 2. HZ und gesamt – immer normalisiert, sonst wären die Halbzeiten nach dem Seitenwechsel nicht vergleichbar.
/// Nur mit bestätigter Angriffsrichtung und beiden Halbzeiten, sonst nil (nichts geschätzt).
nonisolated struct HalfComparison: Sendable {
    struct Side: Sendable {
        let heatmap: Heatmap
        let zones: ZoneStats
        let quality: RouteQuality
    }

    let first: Side
    let second: Side
    let total: Side

    @concurrent static func compute(points: [RoutePoint], pauses: [DateInterval], recording: DateInterval, pitch: Pitch,
                                    play: PlayIntervals, attack: AttackDirection?) async -> HalfComparison? {
        guard let rotated = play.rotated(attack: attack), let firstHalf = play.firstHalf, let secondHalf = play.secondHalf else {
            return nil
        }
        func side(_ intervals: [DateInterval]) -> Side {
            let track = PositionTrack(points: points, intervals: intervals.compactMap { $0.intersection(with: recording) }, pauses: pauses)
            let samples = PitchSamples(track: track, pitch: pitch, rotated: rotated)
            return Side(heatmap: Heatmap(samples: samples, pitch: pitch), zones: ZoneStats(samples: samples), quality: RouteQuality(track: track))
        }
        return HalfComparison(first: side([firstHalf]), second: side([secondHalf]), total: side([firstHalf, secondHalf]))
    }
}

extension Pitch {
    /// Großfeld: nur dort gibt es Normmarkierungen – und nur dort sind Korridore breiter als der GPS-Fehler.
    nonisolated var isFullSize: Bool { length >= 90 && width >= 45 }
}

/// Inhalt des Trainer-Bilds (E38) – bewusst nur Bewegungsverteilung: keine Gesundheitswerte (HF, HRV, Schlaf …), keine
/// Koordinaten, keine Bewertung. nil bei unzureichender GPS-Qualität oder ohne Punkte im Platzrahmen.
nonisolated struct TrainerShareCard: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let label: String
        /// 5-%-Schritte.
        let percent: Int
    }

    static let disclaimer = String(localized: "GPS-basierte Bewegungsverteilung (Apple Watch, 1 Hz, ±3–10 m): wo und wie lange – keine exakte Position, keine Bewertung.")
    /// Was im Bild steckt – vor dem Teilen gezeigt (der Platzname ist frei und kann einen Ort verraten).
    static let contents = String(localized: "Enthält Datum und Uhrzeit, Platzname, ggf. Gegner und Position, Heatmap und Zeitanteile – keine GPS-Koordinaten, keine Herz- oder Gesundheitswerte.")

    let title: String
    let date: String
    let pitchName: String
    let position: String?
    let orientation: String
    /// Beschriftung über/unter dem Spielfeld – „eigenes/gegnerisches Tor“ nur bei bestätigter Richtung.
    let top: String
    let bottom: String
    let minutes: Int
    let thirds: [Row]
    let lanes: [Row]
    let quality: String

    init?(session: ActivitySession, pitch: Pitch, zones: ZoneStats, quality: RouteQuality, oriented: Bool, period: String) {
        guard quality.rating != .insufficient, zones.seconds > 0 else { return nil }
        minutes = Int((zones.seconds / 60).rounded())
        let opponent = session.football?.opponent?.trimmingCharacters(in: .whitespaces).nilIfEmptyShare.map { " gegen \($0)" } ?? ""
        title = (session.kind.isFootball ? session.kind.sessionType.title : session.title) + opponent + String(localized: " · \(period) · \(minutes) min")
        date = session.start.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())
        pitchName = pitch.name
        position = session.football?.position?.trimmingCharacters(in: .whitespaces).nilIfEmptyShare
            .map { code in PlayerProfile.positionTitles[code].map { "\(code) · \($0)" } ?? code }
        orientation = oriented ? String(localized: "Angriff nach oben, beide Halbzeiten gleich ausgerichtet") : String(localized: "Platz wie kalibriert (Tor B oben), links/rechts mit Blick auf Tor B")
        top = oriented ? String(localized: "gegnerisches Tor · Angriff ↑") : String(localized: "Tor B")
        bottom = oriented ? String(localized: "eigenes Tor") : String(localized: "Tor A")
        thirds = FieldZones.Third.allCases.reversed().map { Row(label: $0.title(oriented: oriented), percent: zones.thirdPercents[$0.rawValue]) }
        // Korridore nur auf dem Großfeld (auf kleineren Plätzen schmaler als der GPS-Fehler).
        lanes = pitch.isFullSize
            ? FieldZones.Lane.allCases.map { Row(label: $0.title, percent: zones.lanePercents[$0.rawValue]) }
            : []
        self.quality = String(localized: "GPS-Qualität \(quality.rating.title)")
    }
}

private extension String {
    var nilIfEmptyShare: String? { isEmpty ? nil : self }
}
