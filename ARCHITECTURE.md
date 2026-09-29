# PlayerPulse – Architektur

Stand: Phase 5.7.1 (2026-09-29). Kurz gehalten: Was wo liegt, warum, und welche Regeln Erweiterungen einhalten müssen.

## Datenschichten

| Schicht | Inhalt | Ort | Änderbar |
|---|---|---|---|
| **Apple Health** | Jede Einheit als `HKWorkout` (HF, Energie, Distanz, GPS-Route) + was beim Speichern feststeht: Trainingsart, HF-Belastung. Rückwirkend lesbar: Schlaf, Ruhepuls, HRV, VO₂max, alle Workouts inkl. Läufe | HealthKit, synct Watch → iPhone | Metadaten **nein** (nach `finishWorkout` fix) |
| **RPE** | `TrainingFeedback` – schlankes Transportformat der Watch | `FeedbackStore` (iPhone, JSON), Schlüssel = Workout-UUID | ja (Konfliktregel E10) |
| **Match-Timeline** | `MatchTimeline` (`timelines.json`): Zeitpunkte eines Spiels (Aufwärmbeginn, Anpfiff, Halbzeit, 2. Halbzeit, Abpfiff, Pause), Rohdaten unverändert | `MatchTimelineStore` (iPhone, JSON), Schlüssel = ID der Einheit (Workout-UUID); Watch → iPhone über den Ausgang | ja (neuere Fassung gewinnt) |
| **Ausgeblendet** | `HiddenWorkouts` (`hidden.json`): Workout-UUIDs, die PlayerPulse überall ignoriert | eigener Speicher (iPhone, JSON) | ja |
| **Spiele** | `MatchRecord` (`matches.json`): Spiele ohne Watch als eigene Datensätze; optional `workoutID`, wenn doch aufgezeichnet | `MatchStore` (iPhone, JSON), Schlüssel = eigene UUID | ja |
| **Wellness** | `WellnessEntry` (`wellness.json`): 5 Fragen 1–5 pro Tag (McLean: Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung), jede optional | `WellnessStore` (iPhone, JSON), Schlüssel `"yyyy-MM-dd"` | ja |
| **Eigene Entitäten** (später) | Spielerprofil, Plätze, Beschwerden | eigene Dateien über `JSONFile`, UUID-Verweise; SwiftData erst bei echten Beziehungen | ja |
| **Health-Historie** | `HealthHistory`: komplette Apple-Health-Historie (Workouts aller relevanten Sportarten, Schlaf, Ruhepuls, HRV, VO₂max, Trainingsminuten) bereinigt und dedupliziert | `HealthHistoryStore` (iPhone), **nur im Speicher**, bei jedem Aktivieren neu gelesen | – (Health bleibt Quelle) |
| **Einheiten** | `ActivitySession`: jede sportliche Einheit aus allen Quellen genau einmal (`ActivitySession.merge`, E29) | bei jeder Anzeige abgeleitet, **nie gespeichert** | – |
| **Abgeleitet** | `LoadAnalysis`, `FootballLoad`, `FeedbackSummary`, `Readiness`, `AthleteBaseline`, später Sprint, Match | reine Funktionen über `[ActivitySession]`, nie gespeichert | – |

Watch → iPhone: Workouts über HealthKit, Nach-Einheit-Daten über WatchConnectivity (`Outbox<Item>` → `transferUserInfo` → `FeedbackStore` bzw. `MatchTimelineStore`).

## Identität

**Jede Einheit ist ein `HKWorkout`; dessen UUID ist der Schlüssel für alle PlayerPulse-Daten.**
Dadurch funktionieren Bewertungen und spätere Felder auch für Workouts, die PlayerPulse nicht selbst schreibt
(z. B. Läufe aus Apple Fitness). Einzige Ausnahme: Spiele ohne Uhr haben die eigene `MatchRecord`-ID.
`ActivitySession.id` = HKWorkout-UUID bzw. MatchRecord-ID.

## Einheitliches Modell: `ActivitySession` (E29)

```
Apple Health ── Training (PlayerPulse-Workouts, live) ──┐
             └─ HistoricalWorkout (alle Workouts) ───────┤
matches.json ── MatchRecord (Spiele ohne Uhr) ───────────┼─ ActivitySession.merge ─→ [ActivitySession] ─→ FootballLoad / LoadAnalysis
feedback.json ─ TrainingFeedback (RPE) ──────────────────┤   (jede Einheit genau einmal)                  Readiness, AthleteBaseline,
hidden.json ─── HiddenWorkouts ──────────────────────────┘                                                WeekSummary, Historie, Übersicht
```

Quelle (`playerPulse` / `appleWatch` / `otherApp` / `manual`), Art (`teamTraining`, `match`, `friendly`, `individual`,
`warmup`, `run`, `other`), Zeit (Start, Dauer, Ende), Messwerte (Distanz, Energie, HF Ø/max/TRIMP, Route ja/nein/unbekannt),
Bewertung (RPE + Herkunft) und Fußballdaten (Gegner, Position, Einsatzminuten, Tore, Vorlagen, Ergebnis, Notizen) – alles
optional, fehlend = nil. Belastung je Einheit nur über `load(_:)`: jede Messgröße einzeln, mit Quelle und Methode (`LoadEntry`).

| Späteres Modul | Trägt heute schon |
|---|---|
| Sprintanalyse | `workoutID` + `hasRoute` → Route per UUID laden (E13), auch für Fußball aus anderen Apps; `timeline` teilt sie in Halbzeiten |
| Matchanalyse | `kind.isMatch`, `football` (Einsatzminuten, Position, Ergebnis), `matchID`, Aufzeichnung falls vorhanden, `timeline` (Halbzeiten, E30) |
| Performance Age | Einheiten `.run` (Distanz, Dauer, drinnen/draußen, HF) + Tagesreihen in `HealthHistory` (VO₂max, Ruhepuls) |
| Spielerprofil | Position pro Einheit (`football.position`) gegen den Profil-Standard (E17/E18) |
| Verletzungsprävention | Belastung je Messgröße und Einheit (ACWR), Wellness (Muskelkater), Bereitschaft |

## Entscheidungen

| # | Entscheidung | Grund |
|---|---|---|
| E1 | HealthKit ist die einzige Quelle für Einheiten. | Sync Watch → iPhone ohne eigenen Server/iCloud (Personal Team). |
| E2 | Am Workout nur Metadaten, die beim Speichern feststehen: `PlayerPulseSessionType`, `PlayerPulseLoad`. Alles Spätere in den Einheit-Datensatz. | HealthKit-Metadaten sind unveränderlich. Gegner/Position/Notizen wurden deshalb in 3.8 aus den Metadaten entfernt (nie geschrieben). |
| E3 | HF-Belastung ist optional: `nil` = nicht gemessen, nie 0. | Spiele ohne Uhr, externe Workouts, Sensorausfall. Ein falsches „0“ stünde dauerhaft in Health. |
| E4 | Messgrößen nie mischen. `LoadAnalysis` rechnet auf `LoadEntry` einer einzigen Messgröße (`.trimp` oder `.sessionRPE`). | TRIMP (~250 / 90 min) und Session-RPE (8 × 90 = 720) haben verschiedene Skalen. |
| E5 | **Session-RPE ist die Hauptbelastung** (Dashboard seit Phase 5.5, E28), TRIMP bleibt objektive Zweitmetrik. Fehlende RPE ist eine Lücke („unbewertet“), nie 0 und nie durch TRIMP ersetzt. | Einzige Größe für alle Einheiten inkl. Spiele ohne Uhr; im Fußball validiert (Foster, Impellizzeri 2004). |
| E6 | Session-RPE-Minuten = aktive Dauer der ganzen Einheit **inkl. Aufwärmen**. Einsatzminuten sind ein eigenes Feld für die Matchanalyse, nicht für die Belastung. | Methode nach Foster; keine Doppelzählung. |
| E7 | Warm-up/Spielvorbereitung ist eine **Phase** der Einheit (ein Workout, eine RPE), kein eigener Trainingstyp. Halbzeit über die Match-Timeline (E30); Bank braucht Beginn und Ende (später, eigene Ereignisse). | Keine Doppelzählung, einfache Bedienung. |
| E8 | ~~Einheiten ohne Uhr als `HKWorkout`~~ – **ersetzt durch E20** (Nutzerentscheidung Phase 4.5). | – |
| E9 | Trainingsarten: Rohwerte (`training`, `match`, `friendly`, `individual`) nie ändern, neue nur anhängen; Unbekanntes wird als Training gelesen. | Rohwerte stehen dauerhaft in Health. |
| E10 | RPE im eigenen Speicher, Konfliktregel „neuere Bewertung (`ratedAt`) gewinnt“, Watch-Ausgang mit mindestens einmaliger Zustellung. | Siehe Phase 3.6/3.7. |
| E11 | Die gespeicherte HF-Belastung ist eine Momentaufnahme (HFmax = 220 − Alter). Mit Spielerprofil kann das iPhone sie aus den HF-Werten in Health neu berechnen – auch für fremde Workouts. | Keine Migration nötig. |
| E12 | Externe Workouts: später die iPhone-Abfrage erweitern (heute: `.soccer` mit PlayerPulse-Metadaten). Sie haben keine HF-Belastung (E3), können aber per Session-RPE bewertet werden. Seit Phase 5 in Historie/Basislinie gelesen (E23), seit 5.5 in der Liste mit Quelle, Fußball per RPE bewertbar (E27/E28). | – |

| E13 | Die Watch zeichnet die GPS-Route auf (`RouteRecorder`, `HKWorkoutRoute` am Workout), **roh** – verworfen werden nur ungültige Punkte und Punkte vor dem Start. Filter/Schwellen erst in der Auswertung (rückwirkend änderbar). Ohne Berechtigung oder ohne Punkte keine Route, das Workout bleibt unberührt. | Einzige nicht nachholbare Datenquelle (Speed, Sprint-Trend, Heatmap, Platzerkennung). 1-Hz-Handgelenk-GPS: Sprintanzahl bleibt grob – Hardwaregrenze. |
| E14 | Messgrößen sind im Typ verankert: `LoadEntry.metric`, `LoadAnalysis(entries:metric:)` verrechnet nur eine Messgröße. Session-RPE-Analyse vorbereitet (`init(sessionRPE:ratings:)`), Dashboard noch HF. | E4 technisch erzwungen statt Konvention. |
| E15 | Health-Rechte nach Bereichen (`HealthAccess.training` heute, `.recovery` vorbereitet: Schlaf, Ruhepuls, HRV, VO₂max, HF-Erholung, Geschlecht). Ein Bereich wird erst angefragt, wenn eine Funktion ihn nutzt – Recovery nur am iPhone. | Nur anfragen, was genutzt wird (Datenschutz, App Review). |
| E16 | Jede Analyse nutzt **einen** HFmax. Sobald das Profil einen HFmax hat, rechnet das iPhone die HF-Belastung im Analysefenster komplett aus den HF-Samples neu; gespeicherte Momentaufnahmen und Neuberechnung werden nie gemischt. | Ergänzt E11, keine Migration. |
| E17 | Spieldaten in einem eigenen Datensatz (umgesetzt als `MatchRecord`, E20; `SessionDetails` für Spiele entfällt) statt im RPE-Datensatz. Tore eigene/Gegner speichern statt „Ergebnis“. Belag gehört zum Platz, nicht zur Einheit; Profil-Position ist nur Standard, die tatsächliche steht pro Einheit. | Ein Schreiber → keine Konflikte, kein Feld-für-Feld-Merge; Sieg/Niederlage ableitbar, umgekehrt nicht. |
| E18 | Tägliche Wellness mit Schlüssel `"yyyy-MM-dd"` (lokales Datum), eine Nacht zählt zum Aufwachtag. Profil speichert nur `maxHR?`, `position?`, `preferredFoot?` – Geburtsdatum/Geschlecht kommen aus Health. | Zeitzonenwechsel verschieben sonst Tage; keine doppelte Wahrheit. |
| E19 | **Bereitschaft (Readiness)** 0–100 = gewichtetes Mittel der *verfügbaren* Faktoren: Belastung 35, Schlaf 25, Ruhepuls 15, HRV 15, Empfinden 10 (`Readiness.weights`). Fehlende Faktoren fallen weg (Gewichte neu verteilt), nie „schlecht“; Score erst ab 40 % Abdeckung (≥ 2 Faktoren). Ein auffälliger Faktor begrenzt auf 74 („Mittlere Bereitschaft“). Belastung: Auswahl der Messgröße heute nach E28; Spiel < 24 h → auffällig, −25 / −15 / −5 bis 72 h. Empfinden vergleicht nur Trainings untereinander. Health-Werte: Unplausibles verworfen, Schlaf aus mehreren Quellen vereinigt, Nacht zählt zum Aufwachtag (18-Uhr-Grenze). VO₂max nur Anzeige. Nur PlayerPulse-Einheiten (externe Läufe fehlen, E12) – ab Phase 5 Trainingsminuten aller Workouts als Rückfall (E26). | Sportwissenschaftlich geprüft (Agent 3, Phase 4); jede Regel ist eine benannte Konstante in `Recovery.swift`. Keine medizinische Aussage. |
| E20 | **Spiele ohne Watch = eigene Datensätze** (`MatchRecord`), kein künstliches Workout. Belastung nur per Session-RPE = RPE × Dauer inkl. Aufwärmen (ohne Dauer/RPE: Lücke, nie Einsatzminuten). Verknüpft (`workoutID`) oder eine Watch-Aufzeichnung überlappt mit Aufwärmen (45 min) … Abpfiff → zählt nicht doppelt, Belastung kommt vom Workout. Regel nach dem Spiel: Anstoß + 105 min (höchstens „jetzt“); nur Bank (0 min) → kein Abzug. Positionen als feste Kürzel. | Watches sind in vielen Ligen verboten; Session-RPE ist die einzige Belastungsgröße ohne Sensor. |
| E21 | **Wellness** als Tagesdatensatz (Fragebogen nach McLean 2010: Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung; ab Phase 4.5+ statt Energie/Befinden – Müdigkeit, Muskelkater, Stimmung gelten mit gleichem Schlüssel weiter, Energie/Befinden bleiben als `retired` erhalten, werden nie umgedeutet und nicht bewertet), Faktor in der Bereitschaft (Gewichte: Belastung 30, Schlaf 20, Ruhepuls 15, HRV 15, Wellness 15, Empfinden 5; Mindestabdeckung 35). Jede Frage gegen ihren eigenen Schnitt (≥ 5 Werte), sonst absolut; ein Wert 1 – oder 2, wenn für dich ungewöhnlich – macht auffällig. Fehlende Angaben zählen nie. | Optionale Fragen machen Tagesmittel unvergleichbar; dauerhafte 2 soll nicht täglich deckeln. |
| E22 | Eigene Speicher nutzen `JSONFile` (fehlt → leer, unlesbar → nie überschreiben, kaputt → beiseitelegen). | Eine robuste Dateilogik statt Kopien. |
| E23 | **Historie nur lesen, nie kopieren** (`HealthHistoryStore` → `HealthHistory`, ersetzt `RecoveryStore`). Neue Daten fließen automatisch beim nächsten Laden ein (Aktivieren, höchstens stündlich; sofort bei Tageswechsel/neuer Einheit). Relevante Sportarten: Fußball, Laufen (drinnen/draußen), Rad, HIIT, Kraft, Ausdauer, Schwimmen, Rudern, Crosstrainer, Wandern, Ballsport – Gehen/Yoga/Mind & Body zählen nicht. Unplausibles verworfen (Dauer 5 min … 6 h; Distanz/Energie außerhalb → nur Feld nil). | Keine doppelte Wahrheit; Health ist bereits der Speicher. Anker-Abfragen erst, wenn Laden messbar langsam wird. |
| E24 | **Quellen:** Duplikate = Überlappung ≥ 50 % der kürzeren Dauer; es bleibt PlayerPulse > Apple Watch > andere, bei Gleichstand die längere. Schlaf pro Nacht: Watch-Intervalle, falls vorhanden. Ruhepuls/HRV/VO₂max **pro Reihe**: gibt es gültige Watch-Werte in den letzten 30 Tagen, zählt für die ganze Reihe nur die Watch. Trainingsminuten per Health-Statistik (Health-Quellenpriorität). Spiele ohne Uhr (E20) mit Dauer gehen als Workout in Minuten und Basislinie ein – überschneidet ein Workout Aufwärmen … Abpfiff (Fensterregel E20), zählt nur das Workout. | Andere Geräte messen HRV anders (RMSSD vs. SDNN) – täglicher Quellenwechsel täuscht Veränderung vor. |
| E25 | **Athleten-Basislinie** (`AthleteBaseline`, Fenster 30 T / 90 T / 12 M / Alle): Raten (Einheiten/Minuten pro Woche) ab dem ersten Workout im Fenster und erst ab 14 Tagen; Normalbereich = Mittel + 10.–90. Perzentil über Tage **mit** Daten, ab 7 Messtagen; VO₂max-Veränderung = Mittel letzte 3 − erste 3 (nicht im 30-T-Fenster). Wochenvergleich: letzte 7 Tage gegen die 90 Tage davor (±15 % üblich), Wort „Trainingszeit“, nicht „Belastung“. Readiness-Texte relativ zum eigenen Schnitt (±5 % „üblich“). | Fehlende Tage sind nie 0; nichts geschätzt; transparent („Basis: X Tage“). |
| E26 | Dritte Belastungsgröße `LoadMetric.minutes` (Trainingsminuten aller Health-Workouts), nie mit TRIMP/RPE gemischt (E4). Auswahl der Hauptbelastung siehe E28. Readiness bekommt die Tagesreihen der letzten 50 Tage, Einheiten vollständig (E29, O(n) je Rechnung). | Wer (noch) nicht mit PlayerPulse aufzeichnet, bekommt trotzdem eine Belastungseinordnung. |
| E27 | **Unabhängig von eigenen Workouts:** Übersicht und Historie erscheinen, sobald Apple Health irgendetwas hat (`DataState`) – keine Test-Einheit nötig. Woche, letzte Einheit, Minuten-Belastung, Basislinie, Bereitschaft aus allen Health-Workouts. **Verwalten:** Quelle je Workout (PlayerPulse / Apple Watch / andere App). Löschen nur PlayerPulse-eigene Workouts (`PlayerPulseMetadata.isPlayerPulse`), nach Bestätigung, Workout + Route in einem Health-Aufruf, dazu die eigene Bewertung (ausdrückliche Nutzeraktion – Ausnahme zu Regel 3); HF-/Energiewerte bleiben. Alles andere nur **ausblenden** (`HiddenWorkouts`, nach der Deduplizierung → die ganze Einheit fällt weg), jederzeit einblendbar. | Health ist die Datenbasis des Nutzers, PlayerPulse löscht nie Fremdes. |
| E28 | **Fußball-Hauptbelastung** (`FootballLoad`): Session-RPE (RPE × Minuten inkl. Aufwärmen), wenn ≥ 80 % der Fußballeinheiten der letzten 28 Tage bewertet sind; sonst HF, wenn ≥ 80 % HF haben (ohne Fußballeinheiten in 28 T fehlt keine Messung → HF bleibt möglich); sonst Trainingsminuten aller Workouts – jeweils nur mit Status. Spiele ohne Uhr zählen nicht, wenn eine Aufzeichnung (PlayerPulse oder andere App) Aufwärmen … Abpfiff überlappt. Fußballeinheiten = PlayerPulse + Spiele ohne Uhr + Fußball aus anderen Apps (per RPE in der Historie bewertbar, E12). Andere Messgrößen erscheinen nur als eigene Zahl „ergänzend, nicht verrechnet“, jede Zahl trägt ihre Quelle; der Grund der Wahl steht in der Karte. | Foster 2001; ein unbewertetes Spiel oder ein Spiel ohne Uhr darf die Woche nicht leicht aussehen lassen. |
| E29 | **Ein Modell für alle Einheiten:** `ActivitySession` wird bei jeder Anzeige aus den Quell-Adaptern zusammengesetzt und nie gespeichert – gespeicherte Formate (Health-Metadaten, feedback/matches/hidden/wellness.json) bleiben unverändert, **keine Migration**. Alle Auswertungen arbeiten nur mit `[ActivitySession]`. `merge`: PlayerPulse-Einheiten aus `TrainingStore` (maßgeblich), andere aus der deduplizierten Historie; Ausgeblendete vor dem Verknüpfen raus; Spiel ohne Uhr → explizite `workoutID` oder Fensterregel (E20, nur Fußball-Aufzeichnungen) verknüpft es mit der Aufzeichnung: Sie wird zum Spiel (auch von PlayerPulse), bekommt den Fußballkontext inkl. Anstoß, Dauer/HF bleiben ihre, RPE ihre – unbewertet die des Spiels; sonst eigene Einheit; je Aufzeichnung höchstens ein Spiel. Dauer zählt nur 5 min … 6 h (vergessen beendete Einheiten bleiben sichtbar, verzerren nichts). Künftige Daten pro Einheit an `workoutID`/`matchID` hängen, nie an `session.id` (wechselt, wenn eine Aufzeichnung ein Spiel übernimmt). | Keine doppelte Wahrheit, kein Datenverlust-Risiko durch Migration; neue Quellen sind nur neue Adapter. |
| E30 | **Match-Timeline gehört zur `ActivitySession`** (`timeline`, `timelineAvailable`), eigener Datensatz per ID der Einheit – nie HealthKit-Metadaten. Watch erfasst nur bei Spiel/Testspiel: Workout-Start = Aufwärmbeginn, Anpfiff per Button (E31), dann Halbzeit / 2. Halbzeit / Pause / Ende; „Pause“ ist nur eine Markierung (das Workout wird nicht pausiert). **Die Timeline verändert nie die Belastung** (Dauer, Session-RPE, HF unverändert). Rohdaten bleiben unverändert (auch unbekannte Ereignisarten neuerer Versionen); Auswertungen nutzen `cleanedEvents` (sortiert, Doppeltes einmal, Anpfiff → Halbzeit → 2. Halbzeit → Abpfiff nur in dieser Reihenfolge, fehlender Abpfiff = abgebrochen, nichts ergänzt). Spielminute = Nettospielzeit ohne Halbzeitpause, aufgerundet. Übertragung wie RPE (mindestens einmal, neuere Fassung gewinnt). Grundlage für Sprintanalyse, Halbzeitvergleich, Intensität und Laufleistung pro Halbzeit, Wechselanalyse (braucht die künftigen Ereignisse Ein-/Auswechslung); neue Ereignisarten (Wechsel, Tor, Karte, Verletzung, Unterbrechung) nur anhängen. Watch: Tipps < 3 s nach dem letzten Zeitpunkt gelten als Doppeltipp; „Beenden ohne Abpfiff“ für Auswechslung/Abbruch. Timeline-Anker: Workout-UUID, sonst Spiel-Datensatz. Eigener Datensatz statt `HKWorkoutEvent`: korrigierbar und um neue Arten erweiterbar, dafür an WatchConnectivity und `timelines.json` gebunden. | Halbzeit-Zeitpunkte lassen sich nicht nachholen; ohne sie keine Analyse pro Halbzeit. |
| E31 | **Aufwärmen und Anpfiff getrennt** (Phase 5.7.1, ersetzt „Workout-Start = Anpfiff“ aus E30): Ein Spiel beginnt auf der Watch mit dem Aufwärmen (`warmupStart` = Workout-Start); erst der Button „Anpfiff“ setzt `matchStart` und startet Spieluhr und Spielzeit. Gespeichert: Aufwärmbeginn, Anpfiff, Halbzeit, 2. Halbzeit, Ende. **Session-RPE und Belastung unverändert** – das Aufwärmen gehört weiter zur Einheit (E6/E7, Dauer = ganzes Workout); nur Spielzeit, Minuten und spätere Match-/Sprintanalyse unterscheiden Aufwärmen und Spiel. Ohne Anpfiff wird kein Spiel erfunden („Anpfiff nicht erfasst“, Ende nur ohne Abpfiff). Timelines von 5.7 ohne `warmupStart` beginnen mit dem Anpfiff und funktionieren unverändert; ältere App-Versionen lesen `warmupStart` als unbekannte Art und ignorieren sie vor dem Anpfiff. | Aufwärmen in der 1. Halbzeit verfälschte Minuten, Laufleistung und Sprints pro Halbzeit – und wäre nicht nachholbar. |

**Auf dem Gerät prüfen:** Kommen bei gesenktem Handgelenk / Display aus weiter Routenpunkte (sonst
`allowsBackgroundLocationUpdates` + Hintergrundmodus `location`)? Behalten zurückgelesene Routenpunkte `speed`/`speedAccuracy`
(Doppler-Geschwindigkeit ist die Grundlage für Sprints)? Übersteht die Route einen App-Absturz? Schreibt Apple
`heartRateRecoveryOneMinute` auch für PlayerPulse-Workouts? Akku bei 90 min mit GPS. Darf die iPhone-App Workouts löschen, die die Watch-App geschrieben hat (andere Bundle-ID)? Falls nein: Löschen-Button entfernen, nur Ausblenden.

## Erweiterungsregeln

1. Neue Felder nur optional oder mit Standardwert; Schlüssel und Rohwerte (Trainingsart, Position, Belag, Fuß) nie umbenennen, neue nur anhängen.
2. `TrainingFeedback` bleibt schlank (nur RPE); weitere Einheit-Daten in `SessionDetails` (E17).
3. Verwaiste Einträge (Workout nicht gefunden) nie automatisch löschen – nur auf ausdrücklichen Nutzerwunsch (E27).
4. Geschrieben wird nur über die Stores (`FeedbackStore.save`); dort gilt die Konfliktregel.
5. Auswertungen sind reine Funktionen über `[ActivitySession]` (+ Tagesreihen aus `HealthHistory`) – nie direkt über `Training`,
   `HistoricalWorkout`, `MatchRecord` oder `TrainingFeedback`; testbar, nie gespeichert.
   Ausnahme später (Saison-Trends über hunderte Routen): verwerfbarer Cache mit Algorithmus-Version im Schlüssel.
6. Wechsel zu SwiftData erst bei Beziehungen zwischen mehreren Datenarten; dann einmal JSON importieren.
   Bedingungen: nur über den Store schreiben, kein `@Attribute(.unique)`-Upsert, `context.save()` vor der Rückkehr,
   `TrainingFeedback` bleibt Werttyp und Transportformat.

7. Neue Datenquellen (z. B. Import, `SessionDetails` für Trainings) sind Adapter, die in `ActivitySession.merge` einfließen;
   neue Felder in `ActivitySession` nur optional.

## Später (bewusst nicht gebaut)

`SessionDetails`-Eingabe, ein gemeinsames Workout-Modell (`HistoricalWorkout` + PlayerPulse-Metadaten statt `Training`/`HistoryEntry`/`FootballLoad` getrennt), Eingaben-Aufbereitung (Ausblenden, Spiele) an einer Stelle, Hinweis beim Wechsel der Belastungsgröße,
Anker-/zweistufiges Laden der Historie, Workout-Abfrage einmal statt in TrainingStore und Historie, Geräte-/Quellwechsel-Hinweis,
Spielerprofil, Platzsystem, Sprint-/Matchanalyse aus der Route, Wellness (ersetzt „Empfinden“, Gewichte dann 30/20/15/15/20),
HRV nur aus Schlafmessungen, Einsatzminuten skalieren den Spiel-Abzug, Beschwerden nur als Hinweis,
Performance Age (Kern: VO₂max vs. Normen – nur mit Outdoor-Läufen verfügbar; dazu Ruhepuls-Trend; Speed/HF-Erholung nur
als persönlicher Trend), Timeline: Ein-/Auswechslung, Pause mit Ende, Verlängerung/Elfmeterschießen, Soll-Halbzeitlänge (45+2'), vergessene 2. Halbzeit am iPhone korrigieren, Rest-Timeline nach Absturz ohne Wiederherstellung senden; Spiel↔Aufzeichnung als `workoutID` festschreiben (Fensterregel wird sonst bei jeder Anzeige neu entschieden), mehrere Spiele pro Aufzeichnung (Turnier), `LoadEntry` nach `Kind` statt `SessionType`, `merge` pro Datenänderung zwischenspeichern, Rückfall auf die Historie, wenn `TrainingStore` nicht lädt, Export/Import der eigenen Daten (ShareLink).
