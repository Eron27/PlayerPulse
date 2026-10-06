import Foundation

/// ⓘ-Erklärungen (Phase 9.9) – dieselbe Struktur wie der Performance Index (`ScoreExplanation`). Zahlen kommen aus den
/// Konstanten der jeweiligen Berechnung, damit Text und Rechnung nie auseinanderlaufen.
nonisolated enum Explanations {
    private static func percent(_ kind: RecoveryFactor.Kind) -> Int { Readiness.weights[kind, default: 0] }

    static func readiness(_ readiness: Readiness?) -> ScoreExplanation {
        ScoreExplanation(
            title: "Bereitschaft",
            meaning: "Wie bereit bist du heute für Training? Eine Tageseinschätzung von 0 bis 100 aus Belastung, Schlaf, Ruhepuls, HRV, Wellness und deinem Empfinden – jeweils gegen deine eigenen Normalwerte. Für die Trainingssteuerung, nicht für Gesundheitsfragen.",
            calculation: "Jeder verfügbare Faktor bekommt 0–100 Punkte gegen deinen Normalwert. Gewichte: Belastung \(percent(.load)) %, Schlaf \(percent(.sleep)) %, Ruhepuls \(percent(.restingHR)) %, HRV \(percent(.hrv)) %, Wellness \(percent(.wellness)) %, Empfinden \(percent(.feel)) %. Fehlende Faktoren fallen weg, die übrigen werden anteilig gewichtet; unter \(Readiness.minimumCoverage) % verfügbarer Gewichte gibt es keinen Wert. Ist ein Faktor auffällig, bleibt der Wert höchstens bei \(Readiness.attentionCap) („mittel“) – ein Ausreißer verschwindet nicht im Mittel. Ein Spiel in den letzten 72 h zählt zusätzlich je nach seiner Belastung.",
            used: readiness?.factors.map { "\($0.title): \($0.summary) – \($0.detail)" } ?? [],
            missing: readiness?.missing.map(\.title) ?? [],
            influences: ["Training der letzten 7 Tage gegenüber deinem Wochenschnitt", "Schlafdauer der letzten Nacht", "Ruhepuls und HRV gegen deinen Normalwert", "Wellness-Antworten (Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung)", "Wie anstrengend sich die letzten Einheiten angefühlt haben (RPE)"],
            dataSources: ["Apple Health: Schlaf, Ruhepuls und HRV der Apple Watch", "Deine Einheiten (Session-RPE, sonst HF-Belastung oder Minuten)", "Wellness-Fragebogen in PlayerPulse (freiwillig)"],
            fluctuation: "Typisch ist der Bereich, in dem du an normalen Trainingstagen liegst. Einzelne Tage schwanken mit Schlaf, Stress und Training; der Trend vergleicht heute mit den vorigen Tagen.",
            references: [
                .init(citation: "Foster C et al. J Strength Cond Res 2001;15(1):109–15", supports: "Session-RPE als Trainingsbelastung"),
                .init(citation: "Plews DJ et al. Sports Med 2013;43(9):773–81", supports: "HRV-Verläufe im Training eher im Trend als als Einzelwert lesen"),
                .init(citation: "Buchheit M. Front Physiol 2014;5:73", supports: "Ruhepuls und HRV im Athleten-Monitoring, viele Einflüsse"),
                .init(citation: "Fullagar HHK et al. Sports Med 2015;45(2):161–86", supports: "Schlaf und sportliche Leistung"),
                .init(citation: "McLean BD et al. Int J Sports Physiol Perform 2010;5(3):367–83", supports: "Wellness-Fragebogen im Mannschaftssport"),
            ],
            limitations: [
                "Die Gewichte sind ein PlayerPulse-Modell, kein validierter Score.",
                "Die Watch misst HRV punktuell (SDNN), nicht standardisiert am Morgen – deshalb nur gegen deinen eigenen Verlauf.",
                "Ohne Schlaf- oder Herzwerte (Uhr nachts nicht getragen) fehlen Faktoren – fehlend zählt nie gegen dich.",
                "Keine Diagnose: Krankheit, Verletzungen oder Übertraining erkennt die Bereitschaft nicht.",
            ],
            usage: "Heute-Seite (Hero) und Bereitschafts-Detail; auffällige Faktoren können Hinweise unter „Heute“ auslösen. Keine Trainingsvorgabe.",
            reliability: "So belastbar wie die Faktoren dahinter: Fehlen Schlaf- oder Herzwerte, beruht der Wert auf weniger Daten – welche fehlen, steht unter „Fehlt gerade“.",
            assessment: "Feste PlayerPulse-Einteilung: gut ab 75, mittel ab 50, darunter niedrig. Die Faktoren selbst werden gegen deinen eigenen Normalwert eingeordnet.",
            origin: .personalCalculation
        )
    }

    static func load(_ load: FootballLoad?) -> ScoreExplanation {
        let shown = load?.shown
        return ScoreExplanation(
            title: "Wochenbelastung",
            meaning: "Wie viel du in den letzten 7 Tagen trainiert hast – im Vergleich zu deinem eigenen Wochenschnitt der 3 Wochen davor. Gezeigt wird immer genau EINE Messgröße, nie ein Mischwert.",
            calculation: "Messgröße in dieser Reihenfolge: Session-RPE (RPE × Minuten inkl. Aufwärmen), wenn mindestens \(Int(FootballLoad.minimumRatedShare * 100)) % deiner Fußballeinheiten der letzten \(LoadAnalysis.days) Tage bewertet sind; sonst HF-Belastung (nur Einheiten mit Uhr); sonst Trainingsminuten. Status: unter \(LoadAnalysis.recoveryBelow) % des Wochenschnitts „Erholung“, über \(LoadAnalysis.highAbove) % „Hohe Belastung“, dazwischen „Normal“. Ab \(LoadAnalysis.minimumBaselineWeeks) Wochen Verlauf vorläufig, ab 4 Wochen endgültig.",
            used: [shown.map { "Aktuell: \($0.metric.title) – \(Format.load($0.acute)) in 7 Tagen" }, load?.basis].compactMap { $0 },
            missing: load.map { $0.sessions > $0.rated ? ["\($0.sessions - $0.rated) von \($0.sessions) Fußballeinheiten (28 T) ohne Bewertung"] : [] } ?? [],
            influences: ["Anzahl, Dauer und Intensität deiner Einheiten", "Fehlende Bewertungen (dann wechselt die Messgröße)", "Spiele ohne Uhr zählen nur mit Dauer und RPE"],
            dataSources: ["Deine RPE-Bewertungen (Watch nach dem Training, iPhone in der Historie)", "Workouts aus Apple Health (Dauer, HF)", "Spiele ohne Uhr aus PlayerPulse"],
            fluctuation: "Typisch ist ein Verhältnis um 100 % deines Wochenschnitts. Eine Spielwoche oder ein Trainingslager hebt ihn kurzfristig – das ist kein Fehler, sondern Information für die Planung.",
            references: [
                .init(citation: "Foster C et al. J Strength Cond Res 2001;15(1):109–15", supports: "Session-RPE = RPE × Dauer"),
                .init(citation: "Impellizzeri FM et al. Med Sci Sports Exerc 2004;36(6):1042–7", supports: "Session-RPE im Fußball"),
                .init(citation: "Impellizzeri FM et al. Int J Sports Physiol Perform 2020;15(6):907–13", supports: "Grenzen des Verhältnisses akut/chronisch – deshalb nur Einordnung, keine Verletzungsprognose"),
            ],
            limitations: [
                "Keine Verletzungsprognose: Das Verhältnis zum Wochenschnitt beschreibt nur die Veränderung deiner Belastung.",
                "Session-RPE ist subjektiv – gleiche Skala und zeitnahe Bewertung machen sie vergleichbar.",
                "Messgrößen werden nie umgerechnet oder gemischt; ein Wechsel der Messgröße ist kein Belastungssprung.",
            ],
            usage: "„Diese Woche“ auf Heute, Belastungs-Detail und Faktor Belastung der Bereitschaft; hohe Belastung kann einen Hinweis auslösen.",
            reliability: "Hängt an der gezeigten Messgröße: Session-RPE an deinen Bewertungen, HF-Belastung an der Uhr am Handgelenk, Minuten nur an der Dauer. Deshalb steht immer dabei, welche gerade gilt.",
            assessment: "Nur gegen deinen eigenen Wochenschnitt: unter \(LoadAnalysis.recoveryBelow) % „Erholung“, über \(LoadAnalysis.highAbove) % „Hohe Belastung“, dazwischen „Normal“. Session-RPE, HF-Belastung und Minuten werden nie miteinander verglichen. Im Faktor Belastung der Bereitschaft heißt das „im Rahmen“, „erhöht“ oder „hoch“.",
            origin: .personalCalculation,
            personalBaseline: true
        )
    }

    static let rpe = ScoreExplanation(
        title: "RPE und Session-RPE",
        meaning: "RPE ist deine eigene Einschätzung, wie anstrengend eine Einheit war (1 sehr leicht bis 10 maximal). Session-RPE macht daraus eine Trainingsbelastung: RPE × Minuten der ganzen Einheit inklusive Aufwärmen.",
        calculation: "Session-RPE = RPE × Dauer in Minuten (z. B. RPE 7 × 90 min = 630). Die Methode empfiehlt die Bewertung etwa 30 min nach dem Training; die Watch fragt direkt danach, am iPhone lässt sich die Bewertung jederzeit nachtragen oder ändern.",
        used: [], missing: [],
        influences: ["Intensität und Dauer der Einheit", "Tagesform, Schlaf, Wetter", "Wie zeitnah du bewertest"],
        dataSources: ["Deine Bewertung (Watch oder iPhone)", "Dauer aus Apple Health bzw. dem Spiel ohne Uhr"],
        fluctuation: "Grobe Orientierung, keine Norm: Lockere Einheiten liegen meist bei RPE 2–4, normales Mannschaftstraining bei 4–6, Spiele und harte Einheiten bei 7–9. Wichtig ist deine eigene, gleichbleibende Skala – nicht der Vergleich mit anderen.",
        references: [
            .init(citation: "Borg GA. Med Sci Sports Exerc 1982;14(5):377–81", supports: "Skala des Anstrengungsempfindens (CR10)"),
            .init(citation: "Foster C et al. J Strength Cond Res 2001;15(1):109–15", supports: "Session-RPE-Methode"),
            .init(citation: "Impellizzeri FM et al. Med Sci Sports Exerc 2004;36(6):1042–7", supports: "Session-RPE hängt im Fußball mit HF-basierter Belastung zusammen"),
        ],
        limitations: [
            "Subjektiv – ein fehlender Wert bleibt eine Lücke und wird nie geschätzt.",
            "Einsatzminuten im Spiel sind nicht die Belastungsdauer: gezählt wird die ganze Einheit inkl. Aufwärmen.",
            "Session-RPE, HF-Belastung und Minuten sind drei getrennte Messgrößen – PlayerPulse rechnet sie nie ineinander um.",
        ],
        usage: "Session-RPE ist die Hauptmessgröße der Wochenbelastung (wenn genug Einheiten bewertet sind); deine RPE der letzten Einheiten ist der Faktor Empfinden der Bereitschaft.",
        reliability: "Subjektiv, aber als Methode im Fußball untersucht. Am besten vergleichbar mit dir selbst – bei gleicher Skala und zeitnaher Bewertung.",
        assessment: "Im Faktor Empfinden der Bereitschaft gegen deinen eigenen Schnitt: „wie gewohnt“, „etwas härter“ oder „deutlich härter“. Die einzelne RPE selbst bewertet PlayerPulse nicht.",
        origin: .selfReported
    )

    static let sprint = ScoreExplanation(
        title: "Sprintanalyse",
        meaning: "Sprints, Sprintdistanz und Höchstgeschwindigkeit deiner Einheit aus der GPS-Route der Watch – gemessen an deiner eigenen Bestgeschwindigkeit, nicht an Profiwerten.",
        calculation: "Ein Sprint ist mindestens 1 s schneller als \(Int(SprintThresholds.sprintFraction * 100)) % deines höchsten gehaltenen Tempos (über zwei GPS-Messungen, mindestens \(Format.kmh(SprintThresholds.minimumSprint)) km/h) und endet mit gemessenem Abbremsen. Höchstwerte zählen nur, wenn GPS danach langsamer misst – ein Tempo, das bis in eine GPS-Lücke steigt, ist unbestätigt. Vorher werden GPS-Ausreißer entfernt: ungenaue Punkte, Sprünge, Fahrten. Bei Spielen mit Timeline zählt nur die Spielzeit, das Aufwärmen steht getrennt.",
        used: [], missing: [],
        influences: ["GPS-Empfang (Bebauung, Tribünen, Uhr unter dem Ärmel)", "Wie viele Sprintsituationen die Einheit bietet (Spiel vs. Kleinfeld)", "Deine persönliche Bestgeschwindigkeit als Schwelle"],
        dataSources: ["GPS-Route der Apple Watch (etwa 1 Punkt pro Sekunde) aus Apple Health"],
        fluctuation: "Die Höchstgeschwindigkeit schwankt von Einheit zu Einheit stark – aussagekräftig sind mehrere Einheiten mit guter GPS-Qualität. Die Bestgeschwindigkeit gilt als vorläufig, solange weniger als 3 Einheiten mit GPS vorliegen.",
        references: [
            .init(citation: "Jennings D et al. Int J Sports Physiol Perform 2010;5(3):328–41", supports: "1-Hz-GPS ist bei kurzen, schnellen Läufen ungenau"),
            .init(citation: "Scott MTU et al. J Strength Cond Res 2016;30(5):1470–90", supports: "Validität und Reliabilität von GPS im Teamsport"),
            .init(citation: "Haugen T, Buchheit M. Sports Med 2016;46(5):641–56", supports: "GPS taugt eher für längere Läufe und Höchstgeschwindigkeit; für Sprintzeiten Lichtschranke/Video"),
        ],
        limitations: [
            "1-Hz-GPS unterschätzt kurze Spitzen; Antritte über wenige Meter erfasst es kaum.",
            "Keine Sprintzeiten: Dafür gibt es den 30-m-Sprinttest unter Leistungstests.",
            "Live-Sprintwerte auf der Watch sind vorläufig – gültig ist die Auswertung am iPhone.",
            "Höchstgeschwindigkeit ist nicht die Sprintanzahl: Eine hohe Spitze heißt nicht viele Sprints – und umgekehrt.",
        ],
        usage: "Bestgeschwindigkeit setzt deine persönliche Sprintschwelle (auch live auf der Watch); Einheiten mit guter GPS-Qualität bilden den Faktor Schnelligkeit im Performance Index.",
        reliability: "Eingeschränkt: Einzelne GPS-Spitzen können trotz Filter falsch sein, kurze Antritte fehlen. Die Sprinterkennung ist noch nicht gegen eine Referenzmessung geprüft; eine eigene Prüfung steht aus – Sprintwerte deshalb als Orientierung lesen.",
        origin: .personalCalculation
    )

    static let gpsQuality = ScoreExplanation(
        title: "GPS-Qualität",
        meaning: "Wie verlässlich die GPS-Route einer Einheit ist – Grundlage für Geschwindigkeit, Sprints, Heatmap und Feldzonen.",
        calculation: "Gezeigt werden die Zahl der Routenpunkte, der Anteil mit gemessener Geschwindigkeit und die mittlere Positionsgenauigkeit (Median). Punkte ungenauer als \(Int(SpeedCleaning.maxHorizontalAccuracy)) m oder mit Geschwindigkeitsfehler über \(Int(SpeedCleaning.maxSpeedAccuracy)) m/s zählen für Geschwindigkeiten nicht. Für den Performance Index zählen nur Einheiten mit Median bis 15 m.",
        used: [], missing: [],
        influences: ["Freie Sicht zum Himmel", "Uhr fest und nicht unter Kleidung", "Stadion, Tribünen, Hochhäuser, Halle (dort kein GPS)"],
        dataSources: ["GPS-Route der Apple Watch in Apple Health"],
        fluctuation: "Auf offenen Plätzen liegt der Median meist bei wenigen Metern. Werte deutlich über 10 m sprechen für schwierigen Empfang – Sprints und Heatmap dann nur mit Vorsicht lesen.",
        references: [
            .init(citation: "Scott MTU et al. J Strength Cond Res 2016;30(5):1470–90", supports: "GPS im Teamsport: Messfehler und Einflussfaktoren"),
        ],
        limitations: [
            "Die Positionsgenauigkeit ist eine Schätzung der Watch, keine Messung gegen eine Referenz.",
            "In der Halle gibt es keine Route – dann fehlen Geschwindigkeit, Sprints und Heatmap, nichts wird geschätzt.",
        ],
        usage: "Entscheidet, ob eine Einheit in den Faktor Schnelligkeit des Performance Index eingeht (Median bis 15 m) und ob eine Heatmap gezeichnet wird.",
        reliability: "Die Genauigkeit meldet die Watch selbst – gut zum Vergleich zwischen Einheiten, aber nicht gegen eine Referenz geprüft.",
        assessment: "Median bis \(Int(RouteQuality.limitedAccuracy)) m gilt als „gut“ – nur solche Einheiten zählen für den Performance Index; darüber „eingeschränkt“.",
        origin: .appleEstimate
    )
}
