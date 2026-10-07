# PlayerPulse – Hinweise für Claude Code

Native Fußball-App: Apple Watch (Aufzeichnung) + iPhone (Auswertung), Swift/SwiftUI, HealthKit, WatchConnectivity.
Kommunikation, UI-Texte und Kommentare auf Deutsch.

## Quelle der Wahrheit
`ARCHITECTURE.md` – Datenschichten, Einheitliches Modell (`ActivitySession`), Entscheidungen E1–E64, Erweiterungsregeln,
Gerätetest-Checkliste. Vor Änderungen lesen; neue Architekturentscheidungen als nächste E-Nummer eintragen.

## Aufbau
- `PlayerPulse/` iPhone-App (Auswertung, Stores, Views) · `PlayerPulse Watch App/` Watch (Workout, Route, Timeline, Ausgang)
- `Shared/` beide Ziele (Metadaten-Vertrag, RPE, Timeline, Formatierung) · `PlayerPulseTests/`, `PlayerPulse Watch AppTests/` Swift Testing
- Standard-Isolation MainActor: reine Typen `nonisolated`; neue Dateien werden automatisch aufgenommen (synchronisierte Ordner)

## Regeln (Kurzfassung, Details in ARCHITECTURE.md)
- Nichts schätzen: fehlend = nil/leer, nie 0. Belastungsgrößen (Session-RPE, HF, Minuten) nie mischen.
- Gespeicherte Formate nie brechen: Rohwerte/Schlüssel nie umbenennen, nur anhängen; tolerant lesen; eigene Speicher über `JSONFile`.
- Keine medizinischen Aussagen; keine Profivergleiche.
- Demo-Daten für Sichttests nur als temporärer `// TEMP`-Patch, nie committen (`git grep "// TEMP"` muss leer sein).
- Im Simulator keine Health-Berechtigungen selbst erteilen.
- Sprachen Deutsch (Quelle) + Englisch (E64): neue Texte als SwiftUI-Literal oder `String(localized:)`, dann `Shared/Localizable.xcstrings` ergänzen; gespeicherte Werte/Schlüssel nie übersetzen. Tests laufen auf Deutsch (Scheme de/DE).
- Farben, Abstände, Schrift nur über die Token (`Shared/DesignTokens.swift`, E50) – Marke ≠ Status ≠ Messgröße; gilt auch für die Watch (E56).
- Watch: ein Tipp → genau eine Aktion; Zustandsregeln als reine Typen in `Shared/WorkoutStart.swift` mit Tests (E46, E56).
- App-Icons nur über `swift Branding/make_app_icons.swift` erzeugen, nie von Hand ersetzen (E57, E60).
- Teure Rechnungen (Bereitschaft über viele Tage, Normalwerte, Performance-Report) nie bei jedem Zeichnen: einmal je Datenstand (`AppData`, `.task(id:)` + `@State`, entprellt) – Ergebnis unverändert (E58).

## Bauen und testen (macOS, Xcode 27)
```
xcodebuild -scheme PlayerPulse -destination 'generic/platform=iOS Simulator' build
xcodebuild -scheme "PlayerPulse Watch App" -destination 'generic/platform=watchOS Simulator' build
xcodebuild test -scheme PlayerPulse -only-testing PlayerPulseTests -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
xcodebuild test -scheme "PlayerPulse Watch App" -only-testing "PlayerPulse Watch AppTests" -destination 'platform=watchOS Simulator,name=Apple Watch Series 9 (45mm)'
```

## Cloud Sessions
Die Cloud-Umgebung hat kein Xcode: dort weder bauen noch testen. Geeignet für Planung, Reviews, Dokumentation und
kleine Code-Änderungen – Ungeprüftes klar kennzeichnen; Builds und Tests laufen lokal vor dem Übernehmen.

## Arbeitsweise
Phasen: umsetzen → iOS- und watchOS-Build → alle Tests → Zusammenfassung (Was umgesetzt? Welche Dateien? Nächster Schritt?)
→ Commit mit der vorgegebenen Nachricht → Tag `phase-X`. Minimal bauen, Bestehendes verbessern statt neu erfinden.
