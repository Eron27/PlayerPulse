# Sensor-Prototyp Handgelenks-IMU – Phase 9.5 (E41)

Status: **experimentell, isoliert, standardmäßig aus.** Ziel ist eine Messfrage: Liefern Beschleunigungssensor und
Gyroskop der Apple Watch Series 9 beim Fußball einen belastbaren Zusatznutzen gegenüber GPS + HF? Keine Fußballerkennung,
nichts im Performance Index oder in anderen Scores. (A3) = sportwissenschaftliches Review durch Agent 3.

## 1. Was die Series 9 / watchOS liefert (API-Stand)

| API | Daten | Rate | Bedingungen |
|---|---|---|---|
| `CMMotionManager` – Accelerometer | Rohbeschleunigung inkl. Schwerkraft | bis 100 Hz, je Wert geliefert | keine Berechtigungsabfrage |
| `CMMotionManager` – Gyroskop | Rotationsrate | bis 100 Hz | keine Berechtigungsabfrage |
| `CMMotionManager` – Device Motion | Fusion: Beschleunigung ohne Schwerkraft, Rotation, Lage, Schwerkraftvektor | bis 100 Hz | keine Berechtigungsabfrage |
| `CMBatchedSensorManager` (ab watchOS 10) | Accelerometer 800 Hz, Device Motion 200 Hz, einmal je Sekunde gebündelt, laut Apple geringerer App-Overhead | 800 / 200 Hz | nur mit aktiver HealthKit-Workout-Session; laut WWDC23 ab Series 8/Ultra – auf der Series 9 per `isAccelerometerSupported`/`isDeviceMotionSupported` geprüft (steht in jeder Messdatei) |
| `CMPedometer`, `CMAltimeter` | Schritte, Höhe | – | bräuchten `NSMotionUsageDescription`; nicht genutzt |

Hintergrund: Während einer aktiven `HKWorkoutSession` läuft die App bei gesenktem Handgelenk weiter; Device-Motion-Updates
sollen dann fortlaufen (Apple-Forum: im Hintergrund nur mit laufender Workout- bzw. Location-Session) – **auf dem Gerät zu
prüfen** (Lückenstatistik der Messdatei). Akku: Apple dokumentiert nur „consumes additional power“ – belastbare Zahlen für
die Series 9 gibt es nicht (A3) und müssen gemessen werden.

## 2. Prototyp (umgesetzt)

- Watch-Startbildschirm „Sensor-Prototyp“: **Aus** (Standard) / **A: GPS + HF** / **B: + Bewegungssensoren**.
- A und B: Akku (Start/Ende, `WKInterfaceDevice.batteryLevel`) und CPU-Zeit des Prozesses (`getrusage`).
- B: `CMMotionManager` Device Motion, **50 Hz** (reicht laut A3 für Intensität, Ruhe-Anteil, Kadenz), auf eigener
  Queue, Start/Stop mit dem Workout, nie bei Leistungstests. Zeitbasis = Workout-Start (Sensorzeit → Workout-Sekunde).
- Keine Rohwerte gespeichert: je Sekunde Ø/Spitze |a|, Spitze |ω|, Σ |a|·dt (Lücken blähen nichts auf) und Integrität
  (effektive Rate, Lücken > 5 Intervalle, verworfene doppelte/rückwärts laufende/nicht endliche Werte).
- Synchron dazu GPS-Tempo (nur Geschwindigkeitsgenauigkeit ≤ 2 m/s) und HF je Sekunde.
- Ende: JSON-Datei per `WCSession.transferFile` ans iPhone → Caches, **Profil › Gerätetest › Sensor-Prototyp**: A/B-Akku
  in %/h, CPU, Datenqualität, Zusammenhang Ø |a| ↔ GPS-Tempo **je Minute** (Hauptanalyse) und je Sekunde, Teilen, Löschen.
- Nicht in Health, keinem Store, keinem Index/Score. Nach einem App-Absturz wird die Messung nicht fortgesetzt.

## 3. Messprotokoll auf der Watch (offen – noch keine Messwerte)

**Akku/CPU A vs. B:** je mindestens 2 ähnliche Einheiten (60–90 min, Startakku ≥ 80 %, gleiche Display-/Always-On-
Einstellung, gleiche Temperaturlage). Vergleich: Akku %/h und CPU-s/h (Gerätetest zeigt die Mittelwerte je Modus).
Akkustufen der Watch sind grob – Unterschiede unter ~2 %/h nicht deuten.

**Datenqualität (B):** effektive Rate ≈ 50 Hz? Lücken bei gesenktem Handgelenk/Display aus? Verworfene Werte ≈ 0?

**Bezug zu GPS (B), nur Validierung:** Minuten-Korrelation Ø |a| ↔ Tempo. Für Antritt/Abbremsen/Richtungswechsel ist 1-Hz-GPS
als Referenz schwach (CV ~77 % über 10 m bei 1 Hz, Jennings 2010; selbst 10 Hz ~9 % Bias beim Bremsen, Varley 2012) – nur
über Fenster ≥ 5–10 s auf geraden Strecken sinnvoll (A3). Besser: Video-Annotation (3× Klatschen als Synchronmarke),
Test-Retest an mind. 3 Terminen mit festen Übungen: 30 m geradeaus, Pendellauf, 505-COD, Stehen mit Gestik („Störprotokoll“),
Dribbling vs. ohne Ball; ICC/CV je Übung.

## 4. Einordnung (A3)

| Metrik | belastbar? | Bedingung | Empfehlung |
|---|---|---|---|
| Ø \|a\| je Minute (Bewegungsintensität Handgelenk) | mittel | nur mit sich selbst, gleiche Tragehand | später validieren |
| Anteil Ruhe/Bewegung | mittel–hoch | Schwelle selbst kalibrieren | später validieren |
| Kadenz in geraden Laufabschnitten | mittel (am Handgelenk beim Laufen nicht geprüft) | nur GPS-gerade, gleichmäßige Abschnitte | später validieren |
| Σ \|a\|·dt | niedrig–mittel | nie „PlayerLoad“ nennen (der misst am Rumpf die Änderungsrate) | nur Prototyp |
| Spitze \|a\| / \|ω\| | niedrig | ratenabhängig, Gestik | nur Diagnose |
| Antritt / Abbremsen | niedrig | Arm ≠ Körperschwerpunkt | verwerfen (Handgelenk) |
| Richtungswechsel | niedrig | höchstens Gyro + GPS-Kurs, unvalidiert | verwerfen bis Videovalidierung |
| Sprünge, Bodenkontakt | nein | Fuß-/Unterschenkel-/LWS-Sensor nötig | verwerfen |
| Schüsse, Pässe, Zweikämpfe | nein | Beinbewegung bzw. nicht trennbar | verwerfen |

Hauptfehlerquelle ist der Arm selbst: Gestik, Abstützen, Fallen, Zupfen erzeugen Spitzen ohne Fortbewegung (Ellis 2016).
Labor: Handgelenks-Intensität/min korreliert mit %HFR r = 0,76 beim Laufen, 0,54–0,60 bei intermittierender Belastung
(Chen 2022) – also ein grobes Intensitätsmaß, keine externe Last. Fußballspezifische Handgelenk-vs-Rumpf-Studien: keine
gefunden (A3).

**UX, falls später:** relatives, persönliches „Bewegungsintensität (Uhr)“ als Minutenkurve neben Tempo und HF, als
„experimentell – misst Armbewegung“ gekennzeichnet; keine g-Werte, keine Ereigniszählungen, keine Profivergleiche, keine
Gesundheits-/Verletzungsaussagen.

## 5. Empfehlung

- **Jetzt:** nichts integrieren. Prototyp auf der Series 9 messen (A/B-Akku, Datenqualität, Minuten-Korrelation).
- **Später validieren:** Bewegungsintensität je Minute, Ruhe-Anteil, Kadenz (gerade Abschnitte) – erst nach Messdaten und
  Test-Retest; dann höchstens als eigene Kurve, nie im Index.
- **Verwerfen (Handgelenk):** Antritte, Abbremsen, Richtungswechsel, Sprünge, Bodenkontakt, Schüsse, Pässe, Zweikämpfe.
- `CMBatchedSensorManager` (800/200 Hz) erst, wenn ein konkretes Hochfrequenz-Merkmal begründet ist.

## Quellen (Auswahl, Details im Agent-3-Review)

Apple: CMMotionManager; Getting processed device-motion data; WWDC23 „What's new in Core Motion“ (10179) ·
Chen et al. 2022, Sensors (PMC9003469) · Ellis et al. 2016, MSSE (PMC4833514) · Stiles et al. 2018, MSSE (PMC6195805) ·
Gómez-Carmona et al. 2020, PLoS One · Nicolella et al. 2018, PLoS One (PMC5805236) · Jennings et al. 2010 · Varley et al. 2012
(Snippets/Abstracts teils nicht im Volltext geprüft, siehe Review).
