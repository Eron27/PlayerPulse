# PlayerPulse – Architektur

Stand: Phase 3.8 (2026-09-28). Kurz gehalten: Was wo liegt, warum, und welche Regeln Erweiterungen einhalten müssen.

## Datenschichten

| Schicht | Inhalt | Ort | Änderbar |
|---|---|---|---|
| **Apple Health** | Jede Einheit als `HKWorkout` (HF, Energie, Distanz, später Route) + was beim Speichern feststeht: Trainingsart, HF-Belastung | HealthKit, synct Watch → iPhone | Metadaten **nein** (nach `finishWorkout` fix) |
| **Einheit-Datensatz** | Alles, was nach der Einheit erfasst wird: heute RPE; später Einsatzminuten, Gegner, Ergebnis, Position, Notizen, Platz-ID | `FeedbackStore` (iPhone, JSON), Schlüssel = Workout-UUID | ja |
| **Eigene Entitäten** (später) | Plätze, Beschwerden, Spielerprofil, tägliche Wellness (Schlüssel = Datum) | eigene Dateien, SwiftData erst bei Beziehungen | ja |
| **Abgeleitet** | `LoadAnalysis`, `FeedbackSummary`, später Recovery, Sprint, Match | reine Funktionen, nie gespeichert | – |

Watch → iPhone: Workouts über HealthKit, Nach-Einheit-Daten über WatchConnectivity (`FeedbackOutbox` → `transferUserInfo` → `FeedbackStore`).

## Identität

**Jede Einheit ist ein `HKWorkout`; dessen UUID ist der Schlüssel für alle PlayerPulse-Daten.**
Dadurch funktionieren Bewertungen und spätere Felder auch für Workouts, die PlayerPulse nicht selbst schreibt
(z. B. Läufe aus Apple Fitness).

## Entscheidungen

| # | Entscheidung | Grund |
|---|---|---|
| E1 | HealthKit ist die einzige Quelle für Einheiten. | Sync Watch → iPhone ohne eigenen Server/iCloud (Personal Team). |
| E2 | Am Workout nur Metadaten, die beim Speichern feststehen: `PlayerPulseSessionType`, `PlayerPulseLoad`. Alles Spätere in den Einheit-Datensatz. | HealthKit-Metadaten sind unveränderlich. Gegner/Position/Notizen wurden deshalb in 3.8 aus den Metadaten entfernt (nie geschrieben). |
| E3 | HF-Belastung ist optional: `nil` = nicht gemessen, nie 0. | Spiele ohne Uhr, externe Workouts, Sensorausfall. Ein falsches „0“ stünde dauerhaft in Health. |
| E4 | Messgrößen nie mischen. `LoadAnalysis` rechnet auf `LoadEntry` einer einzigen Messgröße (`.trimp` oder `.sessionRPE`). | TRIMP (~250 / 90 min) und Session-RPE (8 × 90 = 720) haben verschiedene Skalen. |
| E5 | **Session-RPE wird die Hauptbelastung** (Umstellung des Dashboards später), TRIMP bleibt objektive Zweitmetrik. Fehlende RPE ist eine Lücke („unbewertet“), nie 0 und nie durch TRIMP ersetzt. | Einzige Größe für alle Einheiten inkl. Spiele ohne Uhr; im Fußball validiert (Foster, Impellizzeri 2004). |
| E6 | Session-RPE-Minuten = aktive Dauer der ganzen Einheit **inkl. Aufwärmen**. Einsatzminuten sind ein eigenes Feld für die Matchanalyse, nicht für die Belastung. | Methode nach Foster; keine Doppelzählung. |
| E7 | Warm-up/Spielvorbereitung ist eine **Phase** der Einheit (ein Workout, eine RPE), kein eigener Trainingstyp. Halbzeit/Bank später per Pause. | Keine Doppelzählung, einfache Bedienung. |
| E8 | Einheiten ohne Uhr legt das iPhone später als `HKWorkout` an (`.soccer`, Start/Ende, `HKMetadataKeyWasUserEntered`, Trainingsart, ohne Belastung). | Hält E1 und die Identität ein; alle Verknüpfungen funktionieren unverändert. |
| E9 | Trainingsarten: Rohwerte (`training`, `match`, `friendly`, `individual`) nie ändern, neue nur anhängen; Unbekanntes wird als Training gelesen. | Rohwerte stehen dauerhaft in Health. |
| E10 | RPE im eigenen Speicher, Konfliktregel „neuere Bewertung (`ratedAt`) gewinnt“, Watch-Ausgang mit mindestens einmaliger Zustellung. | Siehe Phase 3.6/3.7. |
| E11 | Die gespeicherte HF-Belastung ist eine Momentaufnahme (HFmax = 220 − Alter). Mit Spielerprofil kann das iPhone sie aus den HF-Werten in Health neu berechnen – auch für fremde Workouts. | Keine Migration nötig. |
| E12 | Externe Workouts: später die iPhone-Abfrage erweitern (heute: `.soccer` mit PlayerPulse-Metadaten). Sie haben keine HF-Belastung (E3), können aber per Session-RPE bewertet werden. | – |

**Offen – Entscheidung des Nutzers:** GPS-Route (`HKWorkoutRoute`, ~1 Hz) auf der Watch mitschreiben. Einzige Datenquelle,
die sich später nicht nachholen lässt (Sprintanalyse, Heatmap, Platzerkennung). Kosten: Standort-Berechtigung, ein
weiterer Health-Dialog, Akku etwa wie ein Outdoor-Lauf.

## Erweiterungsregeln

1. Neue Felder nur optional oder mit Standardwert; Schlüssel und Rohwerte nie umbenennen.
2. Einheit-Datensatz Feld für Feld zusammenführen, sobald er mehr als die RPE enthält.
3. Verwaiste Einträge (Workout nicht gefunden) nie automatisch löschen.
4. Geschrieben wird nur über die Stores (`FeedbackStore.save`); dort gilt die Konfliktregel.
5. Auswertungen sind reine Funktionen über `[Training]` / `[LoadEntry]` / `[TrainingFeedback]` – testbar, nie gespeichert.
6. Wechsel zu SwiftData erst bei Beziehungen zwischen mehreren Datenarten; dann einmal JSON importieren.
   Bedingungen: nur über den Store schreiben, kein `@Attribute(.unique)`-Upsert, `context.save()` vor der Rückkehr,
   `TrainingFeedback` bleibt Werttyp und Transportformat.

## Später (bewusst nicht gebaut)

Dashboard auf Session-RPE umstellen (akute Woche dann aus dem chronischen Wert nehmen), Einsatzminuten/Gegner/Ergebnis-Eingabe,
Spielerprofil (HFmax, Position), Platzsystem, Sprint-/Matchanalyse aus der Route, Recovery (Ruhepuls, HRV, Schlaf aus
Health + tägliche Wellness), Pause/Anpfiff-Marker auf der Watch, externe Workouts.
