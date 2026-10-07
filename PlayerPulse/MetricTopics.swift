import Foundation

/// Lernebene (Phase 12.5, E54): alle Kennzahlen, die PlayerPulse zeigt, an EINER Stelle – jede mit derselben Gliederung
/// (`ScoreExplanation`): Was ist das? · Was bedeutet mein Wert? · Vergleich mit meinem Verlauf · Wie gemessen/berechnet? ·
/// Wofür nutzt PlayerPulse es? · Wie zuverlässig? · Was lässt sich NICHT ableiten?
/// Texte beschreiben nur die bestehende Rechnung und belegte Grenzen – keine neuen Schwellen, keine Diagnosen.
/// Phase 12.6 (E55): alle Themen haben einen Text, eine Herkunft (`DataOrigin`) und – nur wo eine Regel existiert – eine
/// Einordnung (`assessment`).
nonisolated enum MetricTopic: String, CaseIterable, Identifiable, Sendable {
    case readiness, sleep, restingHR, hrv, wellness
    case load, rpe
    case heartRate, heartRateZones
    case performance, vo2max, topSpeed, sprints, speed, gpsQuality
    case distance, energy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .readiness: String(localized: "Tagesform")
        case .sleep: String(localized: "Schlaf")
        case .restingHR: String(localized: "Ruhepuls")
        case .hrv: "HRV"
        case .wellness: String(localized: "Wellness")
        case .load: String(localized: "Belastung")
        case .rpe: "RPE"
        case .heartRate: String(localized: "Herzfrequenz")
        case .heartRateZones: "Herzfrequenz-Zonen"
        case .performance: String(localized: "Performance Index")
        case .vo2max: String(localized: "Cardio-Fitness (VO₂max)")
        case .topSpeed: String(localized: "Höchstgeschwindigkeit")
        case .sprints: String(localized: "Sprints")
        case .speed: String(localized: "Geschwindigkeit")
        case .gpsQuality: String(localized: "GPS-Qualität")
        case .distance: String(localized: "Distanz")
        case .energy: String(localized: "Kalorien")
        }
    }

    /// Gruppen für die Übersicht der Erklärungen.
    enum Group: CaseIterable, Sendable {
        case recovery, load, heart, performance, session

        var title: String {
            switch self {
            case .recovery: String(localized: "Tagesform & Erholung")
            case .load: String(localized: "Belastung")
            case .heart: String(localized: "Herz")
            case .performance: String(localized: "Leistung & Geschwindigkeit")
            case .session: String(localized: "Einheit")
            }
        }
    }

    var group: Group {
        switch self {
        case .readiness, .sleep, .restingHR, .hrv, .wellness: .recovery
        case .load, .rpe: .load
        case .heartRate, .heartRateZones: .heart
        case .performance, .vo2max, .topSpeed, .sprints, .speed, .gpsQuality: .performance
        case .distance, .energy: .session
        }
    }

    /// Woher der Wert stammt – steht auch in der Erklärung.
    var origin: DataOrigin {
        explanation?.origin ?? .personalCalculation
    }

    /// nil = Erklärung in Vorbereitung (bewusst nicht erfunden). Seit Phase 12.6 für jedes Thema vorhanden.
    var explanation: ScoreExplanation? {
        switch self {
        case .readiness: Explanations.readiness(nil)
        case .load: Explanations.load(nil)
        case .rpe: Explanations.rpe
        case .topSpeed, .sprints: Explanations.sprint
        case .gpsQuality: Explanations.gpsQuality
        case .performance:
            PerformanceIntelligence.explanation(PerformanceSnapshot(date: .now, factors: [], missing: [:], coverage: 0, score: nil,
                                                                    confidence: .provisional))
        case .sleep: Self.sleepText
        case .restingHR: Self.restingHRText
        case .hrv: Self.hrvText
        case .wellness: Self.wellnessText
        case .heartRateZones: Self.heartRateZonesText
        case .vo2max: Self.vo2maxText
        case .heartRate: Self.heartRateText
        case .speed: Self.speedText
        case .distance: Self.distanceText
        case .energy: Self.energyText
        }
    }

    // MARK: Texte aus der bestehenden Rechnung (Recovery, HeartRateZone, PerformanceIntelligence)

    private static func weight(_ kind: RecoveryFactor.Kind) -> Int { Readiness.weights[kind, default: 0] }

    static let sleepText = ScoreExplanation(
        title: String(localized: "Schlaf"),
        meaning: String(localized: "Wie lange du letzte Nacht geschlafen hast – laut Apple Watch in Apple Health."),
        calculation: String(localized: "Gezählt wird die Schlafdauer der letzten Nacht (sonst der Nacht davor). Verglichen wird mit deinem eigenen Schnitt der Nächte davor (bis 28 Nächte, ab 5 Nächten); ohne eigenen Schnitt gilt ein fester Richtwert. Schlaf, der ab 18 Uhr endet, zählt zur folgenden Nacht."),
        used: [], missing: [],
        influences: [String(localized: "Uhr nachts getragen und geladen"), String(localized: "Schlafenszeit, Training am Abend, Stress")],
        dataSources: [String(localized: "Apple Health: Schlafanalyse der Apple Watch")],
        fluctuation: String(localized: "Gezeigt wird, wie weit die letzte Nacht unter oder über deinem eigenen Schnitt liegt. Einzelne kurze Nächte sind normal – aussagekräftiger ist der Verlauf über mehrere Tage."),
        references: [.init(citation: String(localized: "Fullagar HHK et al. Sports Med 2015;45(2):161–86"), supports: String(localized: "Schlaf und sportliche Leistung"))],
        limitations: [
            String(localized: "Die Watch schätzt den Schlaf aus Sensordaten (u. a. Bewegung) – Schlafphasen und Schlafqualität fließen nicht ein."),
            String(localized: "Eine unvollständig aufgezeichnete Nacht (Akku leer, Uhr abgelegt) sieht kurz aus; deshalb zählt sie nur begrenzt."),
            String(localized: "Keine Aussage über Schlafstörungen oder Gesundheit."),
        ],
        usage: String(localized: "Faktor der Tagesform (Gewicht \(weight(.sleep)) %). Auffällig kurze Nächte gegenüber deinem Schnitt können einen Hinweis unter „Heute“ auslösen."),
        reliability: String(localized: "Die Dauer ist recht verlässlich, wenn die Uhr die ganze Nacht getragen wurde; fehlende Nächte bleiben leer."),
        assessment: String(localized: "Gegen deinen eigenen Schnitt: „gut“, „etwas kurz“ oder „kurz“. Ohne eigenen Schnitt gilt vorübergehend ein fester Richtwert."),
        origin: .appleEstimate,
        personalBaseline: true,
        action: String(localized: "Liegt eine Nacht unter deinem Schnitt, beobachte, ob sich das über mehrere Tage wiederholt. Trage die Uhr nachts und lade sie vorher, damit jede Nacht vollständig zählt.")
    )

    static let restingHRText = ScoreExplanation(
        title: String(localized: "Ruhepuls"),
        meaning: String(localized: "Deine Herzfrequenz in Ruhe, wie die Apple Watch sie über den Tag ermittelt."),
        calculation: String(localized: "Wert von heute (sonst gestern) gegen deinen eigenen Schnitt der Tage davor (bis 28 Tage, ab 7 Tagen). Ohne eigenen Schnitt dient der Ruhepuls aus deinem Profil als Vergleich – dann gilt eine größere Toleranz, weil anders gemessen."),
        used: [], missing: [],
        influences: [String(localized: "Training am Vortag"), String(localized: "Schlaf"), String(localized: "Stress, Hitze, Koffein, Alkohol"), String(localized: "Infekte")],
        dataSources: [String(localized: "Apple Health: Ruhepuls der Apple Watch"), String(localized: "Profil (nur als Rückfall)")],
        fluctuation: String(localized: "Er schwankt von Tag zu Tag; gezeigt wird die Abweichung von deinem eigenen Schnitt in Schlägen – aussagekräftig ist der Verlauf über mehrere Tage."),
        references: [.init(citation: String(localized: "Buchheit M. Front Physiol 2014;5:73"), supports: String(localized: "Ruhepuls und HRV im Athleten-Monitoring, viele Einflüsse"))],
        limitations: [
            String(localized: "Viele Einflüsse außerhalb des Trainings – ein erhöhter Wert hat keine eindeutige Ursache."),
            String(localized: "Keine Diagnose: Krankheit oder Übertraining erkennt PlayerPulse nicht."),
        ],
        usage: String(localized: "Faktor der Tagesform (Gewicht \(weight(.restingHR)) %); Hinweis unter „Heute“, wenn er deutlich über deinem Schnitt liegt."),
        reliability: String(localized: "Von der Watch über den Tag ermittelt, nicht unter festen Bedingungen gemessen – deshalb nur gegen deinen eigenen Verlauf gelesen."),
        assessment: String(localized: "Gegen deinen eigenen Schnitt: „stabil“, „leicht erhöht“ oder „erhöht“. Ohne eigenen Schnitt dient der Profilwert mit größerer Toleranz."),
        origin: .healthImported,
        personalBaseline: true,
        action: String(localized: "Ist er über mehrere Tage erhöht, sieh dir Schlaf, Belastung und Stress der letzten Tage an. Bei Beschwerden zählt dein Körpergefühl bzw. ärztlicher Rat, nicht dieser Wert.")
    )

    static let hrvText = ScoreExplanation(
        title: "HRV",
        meaning: String(localized: "Herzfrequenzvariabilität: wie stark die Abstände zwischen Herzschlägen schwanken. Die Apple Watch misst sie als SDNN."),
        calculation: String(localized: "Mittel der letzten 3 Tage (mindestens 2 Werte) gegen deinen eigenen Schnitt der Tage 3–30 (mindestens 7 Werte). Gezeigt wird, um wie viel Prozent der aktuelle Wert darunter oder darüber liegt."),
        used: [], missing: [],
        influences: [String(localized: "Schlaf und Erholung"), String(localized: "Training"), String(localized: "Stress"), String(localized: "Tageszeit und Bewegung während der Messung")],
        dataSources: [String(localized: "Apple Health: HRV (SDNN) der Apple Watch")],
        fluctuation: String(localized: "Einzelwerte schwanken stark – deshalb zählt das Mittel mehrerer Tage gegen deinen Schnitt, nicht der einzelne Wert."),
        references: [.init(citation: String(localized: "Plews DJ et al. Sports Med 2013;43(9):773–81"), supports: String(localized: "HRV-Verläufe im Training eher im Trend als als Einzelwert lesen"))],
        limitations: [
            String(localized: "Punktuelle SDNN-Messungen der Watch, nicht standardisiert am Morgen – nicht mit Messungen anderer Geräte vergleichbar."),
            String(localized: "Gilt in den Hinweisen immer als „eingeschränkte“ Datenbasis."),
            String(localized: "Keine Diagnose."),
        ],
        usage: String(localized: "Faktor der Tagesform (Gewicht \(weight(.hrv)) %); Hinweis unter „Heute“, wenn sie deutlich unter deinem Schnitt liegt."),
        reliability: String(localized: "Eingeschränkt: wenige, unterschiedlich gemessene Einzelwerte pro Tag – nur der eigene Trend ist aussagekräftig."),
        assessment: String(localized: "Gegen deinen eigenen Schnitt: „stabil“, „leicht niedriger“ oder „niedriger“. Ohne mindestens 7 eigene Werte keine Einordnung."),
        origin: .measured,
        personalBaseline: true,
        action: String(localized: "Lies den Verlauf über mehrere Tage, nicht den einzelnen Wert – höher ist nicht automatisch besser. Liegt sie länger unter deinem Schnitt, lohnt ein Blick auf Schlaf und Belastung.")
    )

    static let wellnessText = ScoreExplanation(
        title: String(localized: "Wellness"),
        meaning: String(localized: "Deine eigene Tageseinschätzung: Müdigkeit, Schlafqualität, Muskelkater, Stress und Stimmung, je auf einer Skala von 1 bis 5."),
        calculation: String(localized: "Jede Frage wird gegen ihren eigenen Schnitt verglichen (ab 5 Antworten), ohne Schnitt absolut auf der Skala. Ein einzelner sehr niedriger Wert kann den Faktor auffällig machen. Tage ohne Eintrag fehlen – nichts wird ergänzt."),
        used: [], missing: [],
        influences: [String(localized: "Wie ehrlich und regelmäßig du einträgst"), String(localized: "Tagesform")],
        dataSources: [String(localized: "Wellness-Fragebogen in PlayerPulse (freiwillig)")],
        fluctuation: String(localized: "Der Verlauf zeigt das Tagesmittel der beantworteten Fragen; aussagekräftiger als ein einzelner Tag ist die Veränderung gegenüber deinem Üblichen."),
        references: [.init(citation: String(localized: "McLean BD et al. Int J Sports Physiol Perform 2010;5(3):367–83"), supports: String(localized: "Wellness-Fragebogen im Mannschaftssport"))],
        limitations: [String(localized: "Subjektiv – nur mit dir selbst vergleichbar."), String(localized: "Keine medizinische Einschätzung.")],
        usage: String(localized: "Faktor der Tagesform (Gewicht \(weight(.wellness)) %), nur an Tagen mit Eintrag."),
        reliability: String(localized: "So verlässlich wie deine Einträge; über die Zeit vergleichbar, wenn du die Skala gleich nutzt."),
        assessment: String(localized: "Gegen deinen eigenen Schnitt je Frage: „gut“, „etwas niedriger“ oder „niedrig“; ohne Schnitt nach der Skala selbst."),
        origin: .selfReported,
        personalBaseline: true,
        action: String(localized: "Trage regelmäßig und ehrlich ein, am besten zur gleichen Tageszeit – dann wird der Vergleich mit deinem Üblichen aussagekräftig.")
    )

    static let heartRateZonesText = ScoreExplanation(
        title: "Herzfrequenz-Zonen",
        meaning: String(localized: "Wie lange deine Herzfrequenz in einer Einheit in welchem Bereich deiner maximalen Herzfrequenz (HFmax) lag."),
        calculation: String(localized: "Zonen nach Anteil an deiner HFmax: Z1 ab \(Int(HeartRateZone.lowerBounds[0] * 100)) %, Z2 ab \(Int(HeartRateZone.lowerBounds[1] * 100)) %, Z3 ab \(Int(HeartRateZone.lowerBounds[2] * 100)) %, Z4 ab \(Int(HeartRateZone.lowerBounds[3] * 100)) %, Z5 ab \(Int(HeartRateZone.lowerBounds[4] * 100)) %. Jeder Messwert gilt bis zum nächsten, Lücken über \(Int(HeartRateZone.maxSampleGap)) s zählen nicht. HFmax: ein Testwert aus dem Profil, sonst dein gemessener Höchstwert aus Fußball und Laufen, sonst 220 − Alter."),
        used: [], missing: [],
        influences: [String(localized: "Welche HFmax gilt (Profil › Referenzwerte)"), String(localized: "Sitz der Uhr am Handgelenk")],
        dataSources: [String(localized: "Apple Health: Herzfrequenz der Einheit"), String(localized: "HFmax aus Profil, Messung oder Alter")],
        fluctuation: String(localized: "Spiele und intensive Einheiten haben mehr Zeit in Z4–Z5, lockere Einheiten in Z1–Z3. Die Anteile ergeben zusammen 100 %."),
        references: [],
        limitations: [
            String(localized: "Mit „220 − Alter“ ist die HFmax nur grob geschätzt – die Zonen verschieben sich dann für dich."),
            String(localized: "Optische Messung am Handgelenk kann bei Armbewegungen kurz abweichen."),
        ],
        usage: String(localized: "Session-Detail (Zeit je Zone) und live auf der Watch (Zonenanzeige). Dieselbe HFmax gilt für die HF-Belastung."),
        reliability: String(localized: "So gut wie die HFmax: am genauesten mit einem eigenen Testwert, am gröbsten mit 220 − Alter."),
        assessment: String(localized: "Die Zonen ordnen jeden Messwert nach Anteil an deiner HFmax ein (Z1–Z5). Mehr Zeit in hohen Zonen heißt intensiver – das ist keine Bewertung."),
        origin: .personalCalculation,
        action: String(localized: "Trage im Profil einen HFmax-Testwert ein, wenn du einen hast – dann passen die Zonen am besten zu dir. Vergleiche die Zeit je Zone zwischen ähnlichen Einheiten, etwa Spiel mit Spiel.")
    )

    static let vo2maxText = ScoreExplanation(
        title: String(localized: "Cardio-Fitness (VO₂max)"),
        meaning: String(localized: "Eine Schätzung deiner maximalen Sauerstoffaufnahme durch die Apple Watch – ein Maß für deine Ausdauer."),
        calculation: String(localized: "Apple schätzt den Wert aus Outdoor-Geh-, Lauf- und Wander-Workouts. PlayerPulse nutzt für den Faktor Ausdauer den Median der letzten 30 Tage (mindestens 3 Werte) und vergleicht ihn nur mit deinen eigenen Wochen."),
        used: [], missing: [],
        influences: [String(localized: "Wie oft du draußen gehst oder läufst"), String(localized: "Tempo und Gelände dieser Workouts")],
        dataSources: [String(localized: "Apple Health: VO₂max-Schätzung der Apple Watch")],
        fluctuation: String(localized: "Unterschiede bis ±3 ml/kg/min gelten in PlayerPulse als gleich – kleinere Veränderungen sind von der Schätzung nicht zu trennen."),
        references: [.init(citation: String(localized: "Apple Inc. Using Apple Watch to Estimate Cardio Fitness with VO₂ max. 2021"), supports: String(localized: "Streuung der Schätzung je Nutzer"))],
        limitations: [
            String(localized: "Eine Schätzung, keine Labormessung; Fußballeinheiten selbst fließen nicht ein."),
            String(localized: "Ohne Outdoor-Geh-, Lauf- oder Wander-Workouts gibt es keine neuen Werte."),
        ],
        usage: String(localized: "Faktor Ausdauer im Performance Index – außer ein standardisierter Ausdauertest ersetzt ihn."),
        reliability: String(localized: "Eingeschränkt: Apple nennt eine typische Streuung je Nutzer von rund 1–3 ml/kg/min."),
        assessment: String(localized: "Nur gegen deine eigenen Wochen im Faktor Ausdauer – kein Vergleich mit anderen Menschen."),
        origin: .appleEstimate,
        personalBaseline: true,
        action: String(localized: "Neue Werte entstehen nur bei Outdoor-Geh-, Lauf- oder Wander-Workouts. Wenn du Ausdauer verfolgen willst, zeichne solche Workouts regelmäßig auf.")
    )

    // MARK: Phase 12.6 – Herzfrequenz, Geschwindigkeit, Distanz, Kalorien (nur bestehende Rechnung)

    static let heartRateText = ScoreExplanation(
        title: String(localized: "Herzfrequenz"),
        meaning: String(localized: "Wie oft dein Herz pro Minute schlägt, in bpm (Schläge pro Minute). Die Apple Watch misst sie optisch am Handgelenk – während einer Einheit laufend."),
        calculation: String(localized: "Im Session-Detail: Ø ist der Durchschnitt aller Messwerte der Einheit, Max der höchste Messwert – beides berechnet Apple Health für das Workout. Auf der Watch siehst du live die aktuelle Herzfrequenz. HFmax ist etwas anderes: deine maximale Herzfrequenz als Bezugsgröße – ein Testwert aus dem Profil, sonst dein gemessener Höchstwert aus Fußball und Laufen, sonst 220 − Alter. Die HF-Belastung zählt jede Sekunde mit dem Gewicht ihrer Zone (Z1 = 1 bis Z5 = 5); Lücken über \(Int(HeartRateZone.maxSampleGap)) s zählen nicht."),
        used: [], missing: [],
        influences: [String(localized: "Intensität und Art der Einheit"), String(localized: "Hitze, Flüssigkeit, Müdigkeit, Koffein"), String(localized: "Sitz der Uhr am Handgelenk")],
        dataSources: [String(localized: "Apple Health: Herzfrequenz der Apple Watch während des Workouts"), String(localized: "HFmax aus Profil, Messung oder Alter")],
        fluctuation: String(localized: "Ø und Max hängen stark von der Art der Einheit ab. Vergleiche deshalb ähnliche Einheiten miteinander, etwa Spiel mit Spiel."),
        references: [],
        limitations: [
            String(localized: "Die optische Messung kann bei starken Armbewegungen, Kontakt oder lockerem Sitz kurz abweichen."),
            String(localized: "HF-Belastung, Session-RPE und Minuten sind getrennte Messgrößen – PlayerPulse rechnet sie nie ineinander um."),
            String(localized: "Keine Aussage über Herzgesundheit oder Herzrhythmus."),
        ],
        usage: String(localized: "Session-Detail (Ø, Max, Zeit je Zone), HF-Belastung als Messgröße der Wochenbelastung, wenn zu wenige Einheiten mit RPE bewertet, aber genug mit der Uhr gemessen sind, und live auf der Watch."),
        reliability: String(localized: "Bei gleichmäßiger Belastung verlässlicher als bei schnellen Wechseln und starken Armbewegungen, wie sie im Fußball häufig sind. Fehlende Messwerte bleiben Lücken."),
        origin: .measured,
        action: String(localized: "Trage die Uhr fest, etwa eine Fingerbreite über dem Handgelenkknochen. Vergleiche Ø und Max nur zwischen ähnlichen Einheiten.")
    )

    static let speedText = ScoreExplanation(
        title: String(localized: "Geschwindigkeit"),
        meaning: String(localized: "Wie schnell du dich bewegst, in km/h – aus der GPS-Route der Apple Watch."),
        calculation: String(localized: "PlayerPulse nutzt nur die Geschwindigkeit, die das GPS der Watch selbst liefert (etwa 1 Wert pro Sekunde), nie Abstände zwischen Positionen. Vorher fallen Punkte weg: Positionsgenauigkeit über \(Int(SpeedCleaning.maxHorizontalAccuracy)) m, Geschwindigkeitsfehler über \(Int(SpeedCleaning.maxSpeedAccuracy)) m/s, Werte über \(Format.kmh(SpeedCleaning.maxSpeed)) km/h, Einzelspitzen und Fahrt-Abschnitte (über \(Format.kmh(SpeedCleaning.vehicleSpeed)) km/h länger als \(Int(SpeedCleaning.maxHighSpeedDuration)) s). Über Lücken von mehr als \(SpeedCleaning.maxGap.formatted()) s wird nicht gerechnet, Pausen des Workouts zählen nicht. Ø Tempo auf der Watch = Distanz ÷ Dauer."),
        used: [], missing: [],
        influences: [String(localized: "GPS-Empfang (Bebauung, Tribünen, Uhr unter dem Ärmel)"), String(localized: "Art der Einheit und Spielverlauf")],
        dataSources: [String(localized: "GPS-Route der Apple Watch in Apple Health")],
        fluctuation: String(localized: "Die Höchstgeschwindigkeit schwankt von Einheit zu Einheit stark – mit dem Spielverlauf und dem GPS-Empfang. Aussagekräftig sind mehrere Einheiten mit guter GPS-Qualität."),
        references: [
            .init(citation: String(localized: "Jennings D et al. Int J Sports Physiol Perform 2010;5(3):328–41"), supports: String(localized: "1-Hz-GPS ist bei kurzen, schnellen Läufen ungenau")),
            .init(citation: String(localized: "Scott MTU et al. J Strength Cond Res 2016;30(5):1470–90"), supports: String(localized: "Validität und Reliabilität von GPS im Teamsport")),
        ],
        limitations: [
            String(localized: "Einzelne GPS-Spitzen können trotz Filter falsch sein – ein ungewöhnlich hoher Einzelwert kann ein Messfehler sein."),
            String(localized: "1-Hz-GPS unterschätzt kurze Spitzen; Antritte über wenige Meter erfasst es kaum."),
            String(localized: "Höchstgeschwindigkeit ist weder Sprintanzahl noch Sprintzeit."),
            String(localized: "In der Halle gibt es kein GPS – dann fehlt die Geschwindigkeit, nichts wird geschätzt."),
        ],
        usage: String(localized: "Grundlage für Höchstgeschwindigkeit und Sprints; deine Bestgeschwindigkeit setzt die persönliche Sprintschwelle."),
        reliability: String(localized: "Abhängig vom GPS-Empfang – deshalb steht die GPS-Genauigkeit neben jeder Höchstgeschwindigkeit."),
        origin: .measured,
        action: String(localized: "Ein ungewöhnlich hoher Einzelwert kann ein GPS-Fehler sein – achte auf die GPS-Qualität daneben.")
    )

    static let distanceText = ScoreExplanation(
        title: String(localized: "Distanz"),
        meaning: String(localized: "Wie weit du dich in einer Einheit bewegt hast."),
        calculation: String(localized: "PlayerPulse übernimmt die Distanz, die die Apple Watch für das Workout in Apple Health speichert, unverändert. Sie wird nicht aus der GPS-Route neu berechnet."),
        used: [], missing: [],
        influences: [String(localized: "Spielzeit, Position und Art der Einheit"), String(localized: "Ob die Uhr die ganze Einheit aufgezeichnet hat")],
        dataSources: [String(localized: "Apple Health: Distanz des Workouts (Apple Watch)")],
        fluctuation: String(localized: "Hängt stark von Spielzeit, Position und Art der Einheit ab – vergleiche ähnliche Einheiten miteinander."),
        references: [],
        limitations: [
            String(localized: "Wie Apple die Distanz ermittelt, kann PlayerPulse nicht nachprüfen – der Wert wird ungeprüft übernommen."),
            String(localized: "Distanz sagt nichts über Intensität: Viele lockere Meter sind etwas anderes als wenige Sprints."),
            String(localized: "Spiele ohne Uhr haben keine Distanz – sie bleibt leer, nichts wird geschätzt."),
        ],
        usage: String(localized: "Nur Anzeige (Session-Detail, Historie, auf Wunsch live auf der Watch) – fließt in keinen Score ein."),
        reliability: String(localized: "Als Größenordnung brauchbar; PlayerPulse hat keine Referenzmessung, um sie zu prüfen."),
        origin: .healthImported,
        action: String(localized: "Vergleiche Distanzen nur zwischen ähnlichen Einheiten. Starte die Aufzeichnung vor und beende sie nach der Einheit, damit nichts fehlt.")
    )

    static let energyText = ScoreExplanation(
        title: String(localized: "Kalorien"),
        meaning: String(localized: "Aktivkalorien (kcal): Apples Schätzung, wie viel Energie du während der Einheit über den Ruheumsatz hinaus verbraucht hast."),
        calculation: String(localized: "Die Apple Watch schätzt die Aktivkalorien nach Apples Angaben aus Herzfrequenz, Bewegung und deinen Angaben in Apple Health (z. B. Gewicht, Alter). PlayerPulse übernimmt den Wert des Workouts unverändert."),
        used: [], missing: [],
        influences: [String(localized: "Dauer und Intensität der Einheit"), String(localized: "Deine Angaben in Apple Health (Gewicht, Größe, Alter)")],
        dataSources: [String(localized: "Apple Health: Aktivkalorien des Workouts (Apple Watch)")],
        fluctuation: String(localized: "Steigt mit Dauer und Intensität der Einheit. Sinnvoll vergleichbar sind nur Einheiten derselben Art."),
        references: [
            .init(citation: String(localized: "Shcherbina A et al. J Pers Med 2017;7(2):3"), supports: String(localized: "Handgelenk-Geräte: Herzfrequenz recht genau, Energieverbrauch deutlich ungenauer")),
        ],
        limitations: [
            String(localized: "Eine Schätzung, keine Messung – Abweichungen zum tatsächlichen Verbrauch sind möglich."),
            String(localized: "Keine Ernährungs- oder Gewichtsempfehlung."),
            String(localized: "Fließt in keine Belastung und keinen Score ein."),
        ],
        usage: String(localized: "Nur Anzeige (Session-Detail, auf Wunsch live auf der Watch) – PlayerPulse nutzt Kalorien für keine Berechnung."),
        reliability: String(localized: "Grob: Für den Energieverbrauch weichen Schätzungen von Fitnessuhren deutlich stärker ab als für die Herzfrequenz."),
        origin: .appleEstimate,
        action: String(localized: "Nutze den Wert höchstens als grobe Orientierung – für Ernährungsentscheidungen ist er nicht gedacht.")
    )
}
