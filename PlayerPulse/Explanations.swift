import Foundation

/// ⓘ-Erklärungen (Phase 9.9) – dieselbe Struktur wie der Performance Index (`ScoreExplanation`). Zahlen kommen aus den
/// Konstanten der jeweiligen Berechnung, damit Text und Rechnung nie auseinanderlaufen.
nonisolated enum Explanations {
    private static func percent(_ kind: RecoveryFactor.Kind) -> Int { Readiness.weights[kind, default: 0] }

    static func readiness(_ readiness: Readiness?) -> ScoreExplanation {
        ScoreExplanation(
            title: String(localized: "Tagesform"),
            meaning: String(localized: "Wie bereit bist du heute für Training? Eine Tageseinschätzung von 0 bis 100 aus Belastung, Schlaf, Ruhepuls, HRV, Wellness und deinem Empfinden – jeweils gegen deine eigenen Normalwerte. Für die Trainingssteuerung, nicht für Gesundheitsfragen."),
            calculation: String(localized: "Jeder verfügbare Faktor bekommt 0–100 Punkte gegen deinen Normalwert. Gewichte: Belastung \(percent(.load)) %, Schlaf \(percent(.sleep)) %, Ruhepuls \(percent(.restingHR)) %, HRV \(percent(.hrv)) %, Wellness \(percent(.wellness)) %, Empfinden \(percent(.feel)) %. Fehlende Faktoren fallen weg, die übrigen werden anteilig gewichtet; unter \(Readiness.minimumCoverage) % verfügbarer Gewichte gibt es keinen Wert. Ist ein Faktor auffällig, bleibt der Wert höchstens bei \(Readiness.attentionCap) („mittel“) – ein Ausreißer verschwindet nicht im Mittel. Ein Spiel in den letzten 72 h zählt zusätzlich je nach seiner Belastung."),
            used: readiness?.factors.map { "\($0.title): \($0.summary) – \($0.detail)" } ?? [],
            missing: readiness?.missing.map(\.title) ?? [],
            influences: [String(localized: "Training der letzten 7 Tage gegenüber deinem Wochenschnitt"), String(localized: "Schlafdauer der letzten Nacht"), String(localized: "Ruhepuls und HRV gegen deinen Normalwert"), String(localized: "Wellness-Antworten (Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung)"), String(localized: "Wie anstrengend sich die letzten Einheiten angefühlt haben (RPE)")],
            dataSources: [String(localized: "Apple Health: Schlaf, Ruhepuls und HRV der Apple Watch"), String(localized: "Deine Einheiten (Session-RPE, sonst HF-Belastung oder Minuten)"), String(localized: "Wellness-Fragebogen in PlayerPulse (freiwillig)")],
            fluctuation: String(localized: "Typisch ist der Bereich, in dem du an normalen Trainingstagen liegst. Einzelne Tage schwanken mit Schlaf, Stress und Training; der Trend vergleicht heute mit den vorigen Tagen."),
            references: [
                .init(citation: String(localized: "Foster C et al. J Strength Cond Res 2001;15(1):109–15"), supports: String(localized: "Session-RPE als Trainingsbelastung")),
                .init(citation: String(localized: "Plews DJ et al. Sports Med 2013;43(9):773–81"), supports: String(localized: "HRV-Verläufe im Training eher im Trend als als Einzelwert lesen")),
                .init(citation: String(localized: "Buchheit M. Front Physiol 2014;5:73"), supports: String(localized: "Ruhepuls und HRV im Athleten-Monitoring, viele Einflüsse")),
                .init(citation: String(localized: "Fullagar HHK et al. Sports Med 2015;45(2):161–86"), supports: String(localized: "Schlaf und sportliche Leistung")),
                .init(citation: String(localized: "McLean BD et al. Int J Sports Physiol Perform 2010;5(3):367–83"), supports: String(localized: "Wellness-Fragebogen im Mannschaftssport")),
            ],
            limitations: [
                String(localized: "Die Gewichte sind ein PlayerPulse-Modell, kein validierter Score."),
                String(localized: "Die Watch misst HRV punktuell (SDNN), nicht standardisiert am Morgen – deshalb nur gegen deinen eigenen Verlauf."),
                String(localized: "Ohne Schlaf- oder Herzwerte (Uhr nachts nicht getragen) fehlen Faktoren – fehlend zählt nie gegen dich."),
                String(localized: "Keine Diagnose: Krankheit, Verletzungen oder Übertraining erkennt die Tagesform nicht."),
            ],
            usage: String(localized: "Heute-Seite (Hero) und Tagesform-Detail; auffällige Faktoren können Hinweise unter „Heute“ auslösen. Keine Trainingsvorgabe."),
            reliability: String(localized: "So belastbar wie die Faktoren dahinter: Fehlen Schlaf- oder Herzwerte, beruht der Wert auf weniger Daten – welche fehlen, steht unter „Fehlt gerade“."),
            assessment: String(localized: "Feste PlayerPulse-Einteilung: gut ab 75, mittel ab 50, darunter niedrig. Die Faktoren selbst werden gegen deinen eigenen Normalwert eingeordnet."),
            origin: .personalCalculation,
            action: String(localized: "Schau, welcher Faktor auffällt – etwa Schlaf oder Belastung. Bleibt die Tagesform über mehrere Tage niedrig, ist das ein Anlass, die nächsten Tage bewusst zu planen; die Entscheidung über dein Training triffst du bzw. dein Trainer. Trage die Watch nachts, damit Schlaf, Ruhepuls und HRV einfließen.")
        )
    }

    static func load(_ load: FootballLoad?) -> ScoreExplanation {
        let shown = load?.shown
        return ScoreExplanation(
            title: String(localized: "Wochenbelastung"),
            meaning: String(localized: "Wie viel du in den letzten 7 Tagen trainiert hast – im Vergleich zu deinem eigenen Wochenschnitt der 3 Wochen davor. Gezeigt wird immer genau EINE Messgröße, nie ein Mischwert."),
            calculation: String(localized: "Messgröße in dieser Reihenfolge: Session-RPE (RPE × Minuten inkl. Aufwärmen), wenn mindestens \(Int(FootballLoad.minimumRatedShare * 100)) % deiner Fußballeinheiten der letzten \(LoadAnalysis.days) Tage bewertet sind; sonst HF-Belastung (nur Einheiten mit Uhr); sonst Trainingsminuten. Status: unter \(LoadAnalysis.recoveryBelow) % des Wochenschnitts „Erholung“, über \(LoadAnalysis.highAbove) % „Hohe Belastung“, dazwischen „Normal“. Ab \(LoadAnalysis.minimumBaselineWeeks) Wochen Verlauf vorläufig, ab 4 Wochen endgültig."),
            used: [shown.map { String(localized: "Aktuell: \($0.metric.title) – \(Format.load($0.acute)) in 7 Tagen") }, load?.basis].compactMap { $0 },
            missing: load.map { $0.sessions > $0.rated ? [String(localized: "\($0.sessions - $0.rated) von \($0.sessions) Fußballeinheiten (28 T) ohne Bewertung")] : [] } ?? [],
            influences: [String(localized: "Anzahl, Dauer und Intensität deiner Einheiten"), String(localized: "Fehlende Bewertungen (dann wechselt die Messgröße)"), String(localized: "Spiele ohne Uhr zählen nur mit Dauer und RPE")],
            dataSources: [String(localized: "Deine RPE-Bewertungen (Watch nach dem Training, iPhone in der Historie)"), String(localized: "Workouts aus Apple Health (Dauer, HF)"), String(localized: "Spiele ohne Uhr aus PlayerPulse")],
            fluctuation: String(localized: "Typisch ist ein Verhältnis um 100 % deines Wochenschnitts. Eine Spielwoche oder ein Trainingslager hebt ihn kurzfristig – das ist kein Fehler, sondern Information für die Planung."),
            references: [
                .init(citation: String(localized: "Foster C et al. J Strength Cond Res 2001;15(1):109–15"), supports: String(localized: "Session-RPE = RPE × Dauer")),
                .init(citation: String(localized: "Impellizzeri FM et al. Med Sci Sports Exerc 2004;36(6):1042–7"), supports: String(localized: "Session-RPE im Fußball")),
                .init(citation: String(localized: "Impellizzeri FM et al. Int J Sports Physiol Perform 2020;15(6):907–13"), supports: String(localized: "Grenzen des Verhältnisses akut/chronisch – deshalb nur Einordnung, keine Verletzungsprognose")),
            ],
            limitations: [
                String(localized: "Keine Verletzungsprognose: Das Verhältnis zum Wochenschnitt beschreibt nur die Veränderung deiner Belastung."),
                String(localized: "Session-RPE ist subjektiv – gleiche Skala und zeitnahe Bewertung machen sie vergleichbar."),
                String(localized: "Messgrößen werden nie umgerechnet oder gemischt; ein Wechsel der Messgröße ist kein Belastungssprung."),
            ],
            usage: String(localized: "„Diese Woche“ auf Heute, Belastungs-Detail und Faktor Belastung der Tagesform; hohe Belastung kann einen Hinweis auslösen."),
            reliability: String(localized: "Hängt an der gezeigten Messgröße: Session-RPE an deinen Bewertungen, HF-Belastung an der Uhr am Handgelenk, Minuten nur an der Dauer. Deshalb steht immer dabei, welche gerade gilt."),
            assessment: String(localized: "Nur gegen deinen eigenen Wochenschnitt: unter \(LoadAnalysis.recoveryBelow) % „Erholung“, über \(LoadAnalysis.highAbove) % „Hohe Belastung“, dazwischen „Normal“. Session-RPE, HF-Belastung und Minuten werden nie miteinander verglichen. Im Faktor Belastung der Tagesform heißt das „im Rahmen“, „erhöht“ oder „hoch“."),
            origin: .personalCalculation,
            personalBaseline: true,
            action: String(localized: "Liegt die Belastung über deinem üblichen Bereich, ist das eine Information für die Planung der nächsten Tage – kein Verbot. Bewerte deine Einheiten (RPE), damit die Wochenbelastung auf Session-RPE beruht.")
        )
    }

    static let rpe = ScoreExplanation(
        title: String(localized: "RPE und Session-RPE"),
        meaning: String(localized: "RPE ist deine eigene Einschätzung, wie anstrengend eine Einheit war (1 sehr leicht bis 10 maximal). Session-RPE macht daraus eine Trainingsbelastung: RPE × Minuten der ganzen Einheit inklusive Aufwärmen."),
        calculation: String(localized: "Session-RPE = RPE × Dauer in Minuten (z. B. RPE 7 × 90 min = 630). Die Methode empfiehlt die Bewertung etwa 30 min nach dem Training; die Watch fragt direkt danach, am iPhone lässt sich die Bewertung jederzeit nachtragen oder ändern."),
        used: [], missing: [],
        influences: [String(localized: "Intensität und Dauer der Einheit"), String(localized: "Tagesform, Schlaf, Wetter"), String(localized: "Wie zeitnah du bewertest")],
        dataSources: [String(localized: "Deine Bewertung (Watch oder iPhone)"), String(localized: "Dauer aus Apple Health bzw. dem Spiel ohne Uhr")],
        fluctuation: String(localized: "Grobe Orientierung, keine Norm: Lockere Einheiten liegen meist bei RPE 2–4, normales Mannschaftstraining bei 4–6, Spiele und harte Einheiten bei 7–9. Wichtig ist deine eigene, gleichbleibende Skala – nicht der Vergleich mit anderen."),
        references: [
            .init(citation: String(localized: "Borg GA. Med Sci Sports Exerc 1982;14(5):377–81"), supports: String(localized: "Skala des Anstrengungsempfindens (CR10)")),
            .init(citation: String(localized: "Foster C et al. J Strength Cond Res 2001;15(1):109–15"), supports: "Session-RPE-Methode"),
            .init(citation: String(localized: "Impellizzeri FM et al. Med Sci Sports Exerc 2004;36(6):1042–7"), supports: String(localized: "Session-RPE hängt im Fußball mit HF-basierter Belastung zusammen")),
        ],
        limitations: [
            String(localized: "Subjektiv – ein fehlender Wert bleibt eine Lücke und wird nie geschätzt."),
            String(localized: "Einsatzminuten im Spiel sind nicht die Belastungsdauer: gezählt wird die ganze Einheit inkl. Aufwärmen."),
            String(localized: "Session-RPE, HF-Belastung und Minuten sind drei getrennte Messgrößen – PlayerPulse rechnet sie nie ineinander um."),
        ],
        usage: String(localized: "Session-RPE ist die Hauptmessgröße der Wochenbelastung (wenn genug Einheiten bewertet sind); deine RPE der letzten Einheiten ist der Faktor Empfinden der Tagesform."),
        reliability: String(localized: "Subjektiv, aber als Methode im Fußball untersucht. Am besten vergleichbar mit dir selbst – bei gleicher Skala und zeitnaher Bewertung."),
        assessment: String(localized: "Im Faktor Empfinden der Tagesform gegen deinen eigenen Schnitt: „wie gewohnt“, „etwas härter“ oder „deutlich härter“. Die einzelne RPE selbst bewertet PlayerPulse nicht."),
        origin: .selfReported,
        action: String(localized: "Bewerte jede Einheit etwa 30 Minuten nach dem Training und nutze immer dieselbe Skala. Fehlende Bewertungen kannst du in der Historie nachtragen.")
    )

    static let sprint = ScoreExplanation(
        title: String(localized: "Sprintanalyse"),
        meaning: String(localized: "Sprints, Sprintdistanz und Höchstgeschwindigkeit deiner Einheit aus der GPS-Route der Watch – gemessen an deiner eigenen Bestgeschwindigkeit, nicht an Profiwerten."),
        calculation: String(localized: "Ein Sprint ist mindestens 1 s schneller als \(Int(SprintThresholds.sprintFraction * 100)) % deines höchsten gehaltenen Tempos (über zwei GPS-Messungen, mindestens \(Format.kmh(SprintThresholds.minimumSprint)) km/h) und endet mit gemessenem Abbremsen. Höchstwerte zählen nur, wenn GPS danach langsamer misst – ein Tempo, das bis in eine GPS-Lücke steigt, ist unbestätigt. Vorher werden GPS-Ausreißer entfernt: ungenaue Punkte, Sprünge, Fahrten. Bei Spielen mit Timeline zählt nur die Spielzeit, das Aufwärmen steht getrennt."),
        used: [], missing: [],
        influences: [String(localized: "GPS-Empfang (Bebauung, Tribünen, Uhr unter dem Ärmel)"), String(localized: "Wie viele Sprintsituationen die Einheit bietet (Spiel vs. Kleinfeld)"), String(localized: "Deine persönliche Bestgeschwindigkeit als Schwelle")],
        dataSources: [String(localized: "GPS-Route der Apple Watch (etwa 1 Punkt pro Sekunde) aus Apple Health")],
        fluctuation: String(localized: "Die Höchstgeschwindigkeit schwankt von Einheit zu Einheit stark – aussagekräftig sind mehrere Einheiten mit guter GPS-Qualität. Die Bestgeschwindigkeit gilt als vorläufig, solange weniger als 3 Einheiten mit GPS vorliegen."),
        references: [
            .init(citation: String(localized: "Jennings D et al. Int J Sports Physiol Perform 2010;5(3):328–41"), supports: String(localized: "1-Hz-GPS ist bei kurzen, schnellen Läufen ungenau")),
            .init(citation: String(localized: "Scott MTU et al. J Strength Cond Res 2016;30(5):1470–90"), supports: String(localized: "Validität und Reliabilität von GPS im Teamsport")),
            .init(citation: String(localized: "Haugen T, Buchheit M. Sports Med 2016;46(5):641–56"), supports: String(localized: "GPS taugt eher für längere Läufe und Höchstgeschwindigkeit; für Sprintzeiten Lichtschranke/Video")),
        ],
        limitations: [
            String(localized: "1-Hz-GPS unterschätzt kurze Spitzen; Antritte über wenige Meter erfasst es kaum."),
            String(localized: "Keine Sprintzeiten: Dafür gibt es den 30-m-Sprinttest unter Leistungstests."),
            String(localized: "Live-Sprintwerte auf der Watch sind vorläufig – gültig ist die Auswertung am iPhone."),
            String(localized: "Höchstgeschwindigkeit ist nicht die Sprintanzahl: Eine hohe Spitze heißt nicht viele Sprints – und umgekehrt."),
        ],
        usage: String(localized: "Bestgeschwindigkeit setzt deine persönliche Sprintschwelle (auch live auf der Watch); Einheiten mit guter GPS-Qualität bilden den Faktor Schnelligkeit im Performance Index."),
        reliability: String(localized: "Eingeschränkt: Einzelne GPS-Spitzen können trotz Filter falsch sein, kurze Antritte fehlen. Die Sprinterkennung ist noch nicht gegen eine Referenzmessung geprüft; eine eigene Prüfung steht aus – Sprintwerte deshalb als Orientierung lesen."),
        assessment: String(localized: "Ein Sprint zählt, wenn dein Tempo mindestens 1 s über deiner persönlichen Sprintschwelle liegt – \(Int(SprintThresholds.sprintFraction * 100)) % deines höchsten gehaltenen Tempos, mindestens \(Format.kmh(SprintThresholds.minimumSprint)) km/h – und danach ein Abbremsen gemessen wird. Mit weniger als 3 GPS-Einheiten ist die Bestgeschwindigkeit vorläufig."),
        origin: .personalCalculation,
        action: String(localized: "Trage die Uhr fest und nicht unter dem Ärmel, damit GPS deine Läufe gut erfasst. Für echte Sprintzeiten nutze den 30-m-Sprinttest unter Leistungstests.")
    )

    static let gpsQuality = ScoreExplanation(
        title: String(localized: "GPS-Qualität"),
        meaning: String(localized: "Wie verlässlich die GPS-Route einer Einheit ist – Grundlage für Geschwindigkeit, Sprints, Heatmap und Feldzonen."),
        calculation: String(localized: "Gezeigt werden die Zahl der Routenpunkte, der Anteil mit gemessener Geschwindigkeit und die mittlere Positionsgenauigkeit (Median). Punkte ungenauer als \(Int(SpeedCleaning.maxHorizontalAccuracy)) m oder mit Geschwindigkeitsfehler über \(Int(SpeedCleaning.maxSpeedAccuracy)) m/s zählen für Geschwindigkeiten nicht. Für den Performance Index zählen nur Einheiten mit Median bis 15 m."),
        used: [], missing: [],
        influences: [String(localized: "Freie Sicht zum Himmel"), String(localized: "Uhr fest und nicht unter Kleidung"), String(localized: "Stadion, Tribünen, Hochhäuser, Halle (dort kein GPS)")],
        dataSources: [String(localized: "GPS-Route der Apple Watch in Apple Health")],
        fluctuation: String(localized: "Auf offenen Plätzen liegt der Median meist bei wenigen Metern. Werte deutlich über 10 m sprechen für schwierigen Empfang – Sprints und Heatmap dann nur mit Vorsicht lesen."),
        references: [
            .init(citation: String(localized: "Scott MTU et al. J Strength Cond Res 2016;30(5):1470–90"), supports: String(localized: "GPS im Teamsport: Messfehler und Einflussfaktoren")),
        ],
        limitations: [
            String(localized: "Die Positionsgenauigkeit ist eine Schätzung der Watch, keine Messung gegen eine Referenz."),
            String(localized: "In der Halle gibt es keine Route – dann fehlen Geschwindigkeit, Sprints und Heatmap, nichts wird geschätzt."),
        ],
        usage: String(localized: "Entscheidet, ob eine Einheit in den Faktor Schnelligkeit des Performance Index eingeht (Median bis 15 m) und ob eine Heatmap gezeichnet wird."),
        reliability: String(localized: "Die Genauigkeit meldet die Watch selbst – gut zum Vergleich zwischen Einheiten, aber nicht gegen eine Referenz geprüft."),
        assessment: String(localized: "Median bis \(Int(RouteQuality.limitedAccuracy)) m gilt als „gut“ – nur solche Einheiten zählen für den Performance Index; darüber „eingeschränkt“."),
        origin: .appleEstimate,
        action: String(localized: "Trage die Uhr fest und nicht unter Kleidung. Auf Plätzen mit freier Sicht zum Himmel ist der Empfang meist besser als zwischen Tribünen oder Gebäuden.")
    )
}
