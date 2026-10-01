# Performance Intelligence – Evidence Review (Phase 8, E39; Phase 9, E40)

Fokus: Welche Daten, die PlayerPulse heute hat, tragen eine längerfristige, leistungsbezogene Aussage für einen jungen
Amateurfußballer (Apple Watch Series 9, iPhone) – und welche nicht. Keine medizinische Bewertung, kein „biologisches Alter“.
Zitate nach bestem Wissen; ✓ = in Phase 8 online gegengeprüft, (A3) = von Agent 3 im methodischen Review ergänzt/korrigiert.

## Entscheidung Performance Age

**Nicht implementiert.** Die einzige etablierte Methode ist das „Fitness-Alter“ der HUNT-Studie: das Alter, in dem der
Durchschnitt der norwegischen Allgemeinbevölkerung dieselbe VO₂peak hat (Nes et al. 2014 ✓; NTNU-CERG-Rechner ✓).
Für PlayerPulse ist das nicht vertretbar:

1. **Messfehler ≫ Alterseffekt.** Apple-Watch-VO₂max gegenüber Spiroergometrie: mittlerer Fehler −6,1 ml/kg/min
   (Unterschätzung, Stichprobe überwiegend sehr fit), mittlerer absoluter Fehler 6,9 ml/kg/min, breite
   Übereinstimmungsgrenzen (etwa ±12 um den mittleren Fehler; Lambe et al. 2025 ✓ (A3); ähnlich Caserman et al. 2024 ✓).
   Für die Series 10: mittlerer absoluter Fehler 6,8, 51 % um ≥ 2 FRIEND-Perzentilbänder falsch eingestuft (Mayo Clin
   Proc Digit Health 2026, (A3), nicht selbst geprüft). Die Abnahme mit dem Alter liegt bei 20–39-Jährigen bei wenigen
   Prozent je Jahrzehnt (Fleg et al. 2005, Längsschnitt über Jahre). Der Fehler entspricht damit mehreren Jahrzehnten –
   jede Alterszahl oder schmale Spanne wäre Scheingenauigkeit.
2. **Bodeneffekt.** Die Normen beginnen bei 20 Jahren; ein fitter 20–30-Jähriger landet unter dem Tabellenrand
   (Extrapolation).
3. **Geschlecht nötig.** Die Normen sind geschlechtsgetrennt; PlayerPulse erfragt das Geschlecht bewusst nicht (E35) und
   würde es nur dafür brauchen.
4. **Population.** Allgemeinbevölkerung bzw. klinische Belastungstests (HUNT, FRIEND-Register) – keine Amateurfußballer,
   Laborwerte statt Uhr-Schätzung.
5. **Andere Komponenten haben keine Altersnormen** für diese Messmethode (1-Hz-GPS-Spitzengeschwindigkeit, Trainingsbasis).
6. **Gesundheitskonstrukt.** Das Fitness-Alter wurde für Mortalität/Gesundheit entwickelt – das widerspricht „nicht-medizinisch“ (A3).
   Der Bodeneffekt bleibt bei fitten unter 30-Jährigen auch mit Labor-VO₂max bestehen (A3).

Stattdessen: **Athletic Performance Index (0–100), ipsativ** – bezogen auf die eigene Historie. Eine Normeinordnung wäre
später höchstens als **Perzentil** (nie als Alter) aus einem standardisierten Feldtest mit passender Referenz denkbar,
z. B. Yo-Yo IR1 nach Spielniveau (Bangsbo et al. 2008, (A3), nicht geprüft).

## Komponenten

| Faktor | Literatur stützt | Population / Alter / Geschlecht / Einheit | Limitationen | Übertragbar auf jungen Amateur? | Entscheidung |
|---|---|---|---|---|---|
| VO₂max (Apple „Cardio-Fitness“) | Zentrale Ausdauerkenngröße; bei jungen Fußballern in Wochen trainierbar (Helgerud et al. 2001: Elite-Junioren ~18 J., 8 Wochen Intervalle, 58 → 64 ml/kg/min, Labor) (A3); Altersabnahme über Jahrzehnte (Fleg 2005, Längsschnitt); Normwerte Allgemeinbevölkerung (Aspenes 2011, Querschnitt HUNT3) | Apple-Schätzung aus Outdoor-Geh-/Lauf-Workouts; ml/kg/min; Validierung an Erwachsenen (Lambe 2025 ✓) | Absolutwert ungenau (MAE ~7); dass der eigene Verlauf robuster ist, ist plausibel (konstanter Fehler fällt weg), aber nicht belegt – ein mit der Fitness wachsender Fehler würde Verbesserungen stauchen (A3); braucht regelmäßige Outdoor-Läufe/-Gehen; ml/kg ändert sich mit dem Gewicht | Ja, als eigener Verlauf | **geeignet** (Ausdauer, Gewicht 1) – nur gegen die eigene Historie, 30-Tage-Median aus mind. 3 Werten |
| Ruhepuls | Sinkt mit Trainingszustand, reagiert aber stark auf Stress, Schlaf, Krankheit, Hitze (Buchheit 2014) | Apple-Tageswert; bpm | Korreliert mit VO₂max → Doppelzählung; kurzfristig verrauscht | Eingeschränkt | **unterstützend** – bleibt in der Bereitschaft (Readiness), nicht im Index |
| HRV | Wochenmittel der morgendlichen lnRMSSD begleiten Trainingsanpassung (Plews et al. 2013) | Apple liefert SDNN aus Spot-Messungen, keine standardisierte Morgenmessung | Methode passt nicht zur Literatur (RMSSD, Morgen, Liegen); sehr volatil | Nein | **zu volatil / nicht validiert** – nur Readiness |
| Schlaf | Ausreichend Schlaf (7–9 h) wichtig für Leistung und Erholung (Fullagar et al. 2015; Walsh et al. 2021) | Watch-Schlafdauer; h | Erholungsverhalten, keine Leistungsgröße; mehr ist nicht linear besser | Ja, aber als Kontext | **unterstützend** – Readiness, nicht im Index |
| Trainingszeit (alle Sportarten, 28 Tage) | Indirekt: verfügbare Trainingswochen hängen mit Leistungsentwicklung zusammen (Raysmith & Drew 2016, Elite-Leichtathletik – stützt eher Kontinuität als Minutenvolumen) (A3). Gabbett 2016 betrifft Verletzungen, beruht auf der umstrittenen ACWR – hier nicht als Beleg genutzt (A3) | Health-Workouts + Spiele ohne Uhr; min (nicht der Trainingsring `appleExerciseTime`) | Eingangs-, keine Leistungsgröße; korreliert mit VO₂max (Laufen treibt beides) und mit der Chance auf hohe Sprintspitzen; nur aufgezeichnetes Training | Ja, als eigene Trainingsbasis | **geeignet, halbes Gewicht** – EIN Signal; 0 min nur bei nachweislich getragener Uhr, sonst fehlend |
| Session-RPE / HF-Belastung / Belastungsverlauf | Belastungssteuerung; ACWR methodisch umstritten (Impellizzeri et al. 2020) | AU bzw. TRIMP | Stellt dieselbe Trainingsmenge dar wie die Minuten → Doppelzählung | – | **nicht im Index** – Belastungskarte/Readiness |
| Trainingshäufigkeit / Kontinuität (Wochen mit Training) | wie oben | Wochen | Stark korreliert mit Minuten | – | **nur Erklärung**, nicht gewichtet |
| Readiness-Trend | – | – | Kurzfristig; würde Readiness doppelt zählen | – | **nicht verwendet** |
| Sprint-Spitzengeschwindigkeit (GPS) | Schnelligkeit ist leistungsrelevant im Fußball (Haugen et al. 2014: Profis, Sprintzeiten mit Lichtschranke im Test – nicht GPS-Spitzen im Spiel) (A3) | 1-Hz-GPS der Watch; m/s | 1 Hz ist bei kurzen, schnellen Läufen ungenau (Jennings et al. 2010 – Distanz, indirekt; Scott et al. 2016); Spielspitzen hängen von der Situation ab; das Maximum steigt mit der Zahl der Einheiten; Profi-Normen nicht übertragbar | Ja, als eigener Verlauf mit guter GPS-Qualität | **geeignet, halbes Gewicht** – zweithöchste Spitze aus mind. 3 Einheiten ≤ 15 m in 60 Tagen |
| Ø Sprinttempo / Sprintanzahl | – | – | Gleiche Speed-Komponente bzw. von Spiel/Training abhängig | – | **nicht separat** |
| HF-Erholung | Standardisierter Test nötig | – | Seit Phase 9 als Submax-Lauf gemessen (Watch-HF, keine eigene Health-Berechtigung) – typischer Fehler ~25 % | – | **eigener Verlauf unter Leistungstests, ohne Bewertung, nicht im Index** (E40) |
| Alter, Geschlecht | Nur für externe Normen nötig | – | Keine externen Normen im Index; unter 20 J. gelten ohnehin weder Normen noch Validierungsstudien (A3) | – | **nicht verwendet** (Alter nur als Kontext angezeigt) |

## Methode (kurz, nach Review durch Agent 3)

- **Ipsativ statt Normtabelle:** Jeder Faktor wird mit der eigenen Historie verglichen – Perzentil des aktuellen Werts unter
  den eigenen Wochenwerten, deren Fenster **vor** dem aktuellen endet (keine Überlappung, sonst Zug Richtung 50), bis
  52 Wochen zurück. Nichtparametrische Variante, angelehnt an individuelle z-Werte im Athleten-Monitoring (Thornton et al. 2019).
- **Bedeutung von „68“:** Im Mittel liegen deine aktuellen Werte höher als in rund zwei Dritteln deiner Vergleichswochen der
  letzten 12 Monate; 50 = dein Übliches. Wandernde Referenz: Wer ein erreichtes Niveau hält, nähert sich wieder 50; nicht
  zwischen Personen und nicht über Jahre vergleichbar – dafür zeigt die App die Entwicklung in echten Einheiten je Faktor.
- **Mindesthistorie:** Rollfenster sind autokorreliert (52 Wochenwerte ≈ 6–13 unabhängige Fenster). Faktor erst ab 8
  Vergleichswerten, „vorläufig“ unter 26.
- **Toleranz** (Phase 9 korrigiert, siehe unten): VO₂max ±3,0 ml/kg/min, Spitzengeschwindigkeit ±5 %, Trainingszeit ±10 %
  (mind. 30 min).
- **Gewichte:** Ausdauer 1, Trainingszeit 0,5, Schnelligkeit 0,5 (75 % Leistungsfähigkeit) – ein **PlayerPulse-Modell**, keine
  wissenschaftlich validierten Universalgewichte. Gleichgewichtung ist verbreitet,
  aber bei korrelierten Indikatoren zählt dann dasselbe doppelt (OECD/JRC 2008) – daher die Trainingszeit (Eingangsgröße)
  nur halb; Schnelligkeit halb wegen 1-Hz-Messunsicherheit. Ersetzt ein standardisierter Test den Proxy (E40), bleibt das
  Gewicht gleich – das Modell ändert sich nicht durch bessere Daten. Nach 6–12 Monaten Daten die Korrelation der Faktoren prüfen.
- **Mindestbasis:** Index nur mit ≥ 2 Faktoren, davon Ausdauer oder Schnelligkeit – Trainingszeit allein ist kein
  Leistungsindex. Fehlende Faktoren fallen weg, die übrigen werden neu gewichtet – fehlend zählt nie als schlecht.
- **Trend:** Index nur über 30/90 Tage bei gleichem Faktor-Set, stabil unter ±10; die 12-Monats-Entwicklung, Baseline
  und Bestwerte in echten Einheiten je Faktor.
- **Kein Look-ahead:** Jeder Wochenwert der Historie nutzt nur Daten bis zu diesem Tag.

## Phase 9: VO₂max-Rauschgrenze (Methoden-Check)

Zwei Größen sind zu trennen:
1. **Absoluter Gerätefehler gegenüber dem Labor** (Validität): mittlerer absoluter Fehler ~7 ml/kg/min, breite
   Übereinstimmungsgrenzen (Lambe 2025 ✓; Series 10 ✓). Er betrifft den Vergleich mit anderen/Normen – im ipsativen Index
   fällt ein konstanter Anteil weg.
2. **Streuung innerhalb derselben Person** (Reliabilität): Apple nennt im Whitepaper (2021, Tab. 2) die Streuung der
   Schätzungen je Nutzer – Median 1,2 ml/kg/min (3,4–3,7 %), 90. Perzentil 2,6 ml/kg/min (7,2–7,6 %), ICC 0,86/0,89 (A3).
   Eine unabhängige Prüfung der Wiederholbarkeit fehlt (Series-10-Studie ✓: nur ein Wert je Person).

Die Phase-8-Grenze **±1,5** entsprach der kleinsten *lohnenden* Änderung (≈ 0,2 × Streuung zwischen Personen, Hopkins 2004)
– einer **Relevanz**-, keiner **Rausch**grenze. Eine Veränderung muss beides überschreiten. Nach der Regel unten
(Nachweisgrenze ≈ 1,8 × Streuung) ergäbe Apples Angabe 2,2 (typischer Nutzer) bis 4,7 ml/kg/min (unruhigste 10 %); Labor-VO₂max
schwankt bei Trainierten um bis zu ±5,6 % (Katch et al. 1982: 5 Personen, 80 Tests, ≈ ±2,8 bei 50) (A3). **Korrektur: ±3,0 ml/kg/min**
– konservative PlayerPulse-Setzung zwischen diesen Werten, kein validierter Wert. Preis: Typische Saisonänderungen von 3–7 %
fallen oft ins Toleranzband, der Ausdauerfaktor steht dann nahe 50 (A3). Eigenes Rauschen aus aufeinanderfolgenden
Apple-Werten zu schätzen wurde verworfen: vermutlich geglättet, also abhängig – das Rauschen würde unterschätzt.
Später prüfen: relative Toleranz (±6 %) und nach ≥ 4 Yo-Yo-Tests den eigenen Verlauf gegen die Apple-VO₂max.

## Phase 9: Standardisierte Leistungstests (E40)

**Schwellenregel (einheitlich, A3):** Aussagekräftige Veränderung = 80-%-Nachweisgrenze ≈ 1,8 × typischer Fehler (Vorgehen wie
Shushan et al. 2023). Dieselben Werte sind im Index die Toleranz. Jede spätere Änderung ist eine neue Methodenversion.

| Test | Protokoll v1 | Messgröße | Wiederholbarkeit (Literatur) | Aussagekräftige Änderung | Grenzen |
|---|---|---|---|---|---|
| 30-m-Sprint | 5 min einlaufen, 3 Steigerungsläufe; stehender Start aus Schrittstellung, vorderer Fuß 0,5 m hinter der Startlinie; 30 m durchsprinten; 3 Versuche (mind. 2 gültige, 3,5–8 s), je ≥ 3 min Pause; ausgeruht | Bestzeit (s), typische Zeit (Median), mittlere 30-m-Geschwindigkeit (keine Spitze) | Lichtschranke (doppelt) und Hochgeschwindigkeitsvideo am genauesten, Handzeit über kurze Strecken meiden (Haugen & Buchheit 2016 ✓); Sprinttests bei erwachsenen Fußballern gut wiederholbar (Altmann et al. 2019 ✓); unter guten Bedingungen typischer Fehler ≈ 0,04 s (CV ≈ 1 %, A3). Handzeiten: im Mittel −0,04/−0,05 s, absoluter Fehler 0,15 ± 0,20 s, nicht korrigierbar (Hetzler et al. 2008, A3) | Lichtschranke **0,08 s** (1,8 × ~0,04 s); Hand/andere **0,35 s** (1,8 × ~0,2 s Fehler je Handzeit) – „eingeschränkt vergleichbar“ bzw. „manuell erfasst“ | Wind, Untergrund, Schuhe, Müdigkeit, Startdefinition je Messmethode – Methoden nie in eine Linie mischen; 1-Hz-GPS der Watch ist **keine** Zeitmessung |
| Submax-Lauf | Angelehnt an Buchheit et al. 2012 (hochtrainierte 15-Jährige: 5 min bei 9 km/h, danach 5 min sitzende Erholung): 10 s Countdown, **5 min Pendellauf 20 m bei 9 km/h** (Wende alle 8 s per Watch-Haptik), danach sofort hinsetzen und **75 s sitzen**, Auto-Ende. 20 m mit Maßband, gleicher Ort/Untergrund/Schuhe, vor intensiver Belastung, ≥ 48 h nach dem Spiel, ähnliche Tageszeit | Belastungs-HF = Ø der letzten 60 s des Laufs (≥ 6 Werte); HF-Erholung = Belastungs-HF − Ø HF 55–65 s nach Laufende (≥ 2 Werte) | Belastungs-HF: typischer Fehler ~3 % (Buchheit 2014 ✓) bzw. 1,6 Prozentpunkte HFmax, ICC 0,88 (Shushan et al. 2023 ✓); HF-Erholung: typischer Fehler ~25 % (Buchheit 2014, Tab. 1, A3) | Belastungs-HF **3 %** (Buchheit et al. 2012 ✓, ≈ Nachweisgrenze nach Shushan); HF-Erholung **ohne Bewertung** (Grenze läge bei ~45 %) | Eigene Feldvariante (Pendellauf) – Wiederholbarkeit nicht eigens untersucht; Protokollformat und Intensität ohne relevanten Einfluss (Shushan 2023). Geschätzt ~75–85 % HFmax bei VO₂max 48–58 (A3, Überschlag). 1 m Streckenfehler = 5 % Tempo ≈ 3 Schläge. Auslegung asymmetrisch: gesunken → spricht für bessere Ausdauer; gestiegen → unklar (Müdigkeit, Hitze, Flüssigkeit, Tagesform), kein Beleg für Leistungsverlust. Optischer Sensor hinkt beim HF-Abfall nach. Keine Gesundheitsaussage, nicht mit Apples „Cardio Recovery“ mischen |
| Yo-Yo IR1 / IR2 | Offizielles Protokoll (Bangsbo et al. 2008): 2 × 20 m Pendellauf mit steigender Geschwindigkeit, 10 s aktive Pause; Ende beim zweiten verpassten Signal (das erste ist eine Warnung) **oder bei Aufgabe**; Helfer als Linienrichter empfohlen. Distanz bis einschließlich der letzten rechtzeitig geschafften Strecke (immer gleich zählen). Audio aus offizieller Quelle – PlayerPulse liefert **kein** Audio | Distanz (m), optional Stufe | IR1: CV 4,9 % (Krustrup et al. 2003 ✓), typischer Fehler 7,3 % bei jungen Fußballern (Fanchini et al. 2014 ✓); IR2: CV 9,6 % (Krustrup et al. 2006), 7,1 % (Fanchini 2014); IR1 und IR2 nicht austauschbar (Fanchini 2014 ✓) | IR1 **10 %**, IR2 **15 %** | Motivation, Untergrund, Audioquelle; **keine VO₂max-Umrechnung** – die Gleichungen stammen aus spezifischen, meist trainierten Stichproben mit großem Schätzfehler. IR1 hängt mit den Hochintensitätsläufen im Spiel zusammen, die VO₂max nicht (Krustrup 2003) – fußballspezifischer, aber ein anderes Konstrukt |

**Qualitätslabel:** standardisiert (Lichtschranke; Watch-geführter Submax-Lauf mit vollständigen Daten; Yo-Yo mit offiziellem
Audio), eingeschränkt vergleichbar (Handzeit, Gegen-/Rückenwind, nicht ausgeruht, ältere Protokollversion, Submax ohne
Erholungswert), manuell erfasst (andere/unbekannte Messung) – immer mit Gründen, keine Prozentwerte. Unvollständige Tests
(abgebrochen, < 2 gültige Sprints, zu wenige HF-Werte) bleiben sichtbar, zählen aber nicht im Vergleich.

**Reihen und Verlauf:** Reihe = Test + Protokollversion + Messmethode; je Reihe letzter Wert, Bestwert (Submax: „niedrigste
Belastungs-HF“), Veränderung seit ~30 und ~90 Tagen (Vergleichstest mind. N und höchstens 2·N Tage älter, sonst „kein
Vergleichstest“), seit dem ersten Test und Anzahl gültiger Tests.

**Index-Integration (Methode v2):** Standardisierte Tests **ersetzen** den Proxy desselben Leistungsbereichs, statt zusätzlich
zu zählen – Gewichte bleiben gleich (keine Aufwertung „wegen mehr Daten“; die Gewichte sind ein Modell). Schnelligkeit:
30-m-Sprint mit Lichtschranke statt 1-Hz-GPS; Ausdauer: Yo-Yo IR1 mit offiziellem Audio statt VO₂max-Schätzung – angezeigt
als „Ausdauer – Yo-Yo IR1“ (fußballspezifisch, anderes Konstrukt; A3). Nur wenn der letzte standardisierte Test ≤ 90 Tage
alt ist und mind. 3 frühere Tests derselben Reihe aus 18 Monaten vorliegen – Perzentil gegen diese Tests (Sprint: schneller =
höher) mit der Testschwelle als Toleranz, „vorläufig“ unter 5. Submax-Lauf, Yo-Yo IR2 und Handzeiten fließen **nicht** ein
(Monitoring bzw. zu ungenau; Submax würde neben der Ausdauer doppelt zählen). GPS und VO₂max bleiben als Verlauf sichtbar –
nie mit Testwerten in einer Reihe.

**Methodenversionierung:** Jeder Wochenwert trägt die Methodenversion und seine Faktor-Quellen. Trends (30/90 Tage) nur bei
gleicher Methode und gleichen Quellen; Brüche sind im Diagramm grau markiert. Der Verlauf wird mit der aktuellen Methode
einheitlich neu gerechnet (die Daten sind datiert, wie E33 „versioniert, rückwirkend änderbar“; A3) – je Woche nur mit damals
bekannten Daten: Tests zählen erst ab ihrer Erfassung (`recordedAt`), nachgetragene Tests schreiben frühere Wochen nicht um.
Bewusst kein Archiv eingefrorener Wochenwerte: Es würde auch Werte festschreiben, die mit unvollständig geladenen Daten
(gesperrtes Gerät, Erstsynchronisation, Sprint-Cache) berechnet wurden. Später allenfalls als „damals angezeigt“.

**GPS-Vergleich beim Sprint:** nur nebeneinander als „höchste GPS-Geschwindigkeit dieser Aufzeichnung“ – keine Differenz,
kein Prozentwert, keine Genauigkeitsaussage, nie zur Korrektur. Der Schnitt über 30 m aus dem Stand liegt naturgemäß etwa
20–25 % unter der Spitze, die Spitze stammt nicht sicher aus einem Testlauf, 1 Hz unterschätzt sie (A3). Test-Workouts
zeichnen keine Route auf (kein GPS-Rauschen aus dem Pendellauf in Sprint/Heatmap).

**Spätere Erweiterung – Sprint per Video:** allein am realistischsten (A3). Stativ in Verlängerung der Ziellinie, ≥ 120 fps
(besser 240), Start = erste sichtbare Bewegung, Ziel = Rumpf über der Linie, Zeit aus Einzelbildern; iPhone-Zeitlupe gegen
Lichtschranke valide (Romero-Franco et al. 2017: 12 hochtrainierte Sprinter, App MySprint). Dann eigene Methode/Reihe.

**Später (A3):** Mindestzahl früherer Tests mit echten Daten prüfen (bei 3 Tests Perzentil in Sechstelschritten; Ausdauer
= 50 % → ein Test kann den Index um bis zu 25 Punkte bewegen) – 4–5 verlangen oder vorläufige Werte Richtung 50 ziehen;
Testalter anzeigen (Yo-Yo ändert sich in der Vorbereitung um ~25 %, 90 Tage eher Obergrenze); weitere Bedingungen (Abstand zum
letzten Spiel, HF-Quelle Uhr/Brustgurt als eigene Reihe, RPE nach dem Submax-Lauf); Belastungs-HF in % HFmax mit Hinweis
> 90 %; einmal gegen Brustgurt prüfen; 10-m-Zwischenzeit; Yo-Yo-Stufe/Distanz gegen die offizielle Tabelle; kurzer
Sicherheitshinweis bei Maximaltests; Korrelation Trainingszeit ↔ Yo-Yo prüfen. Gewicht der Schnelligkeit (0,5) mit dem Modell
begründen, nicht mit 1 Hz – beim Sprinttest gilt die 1-Hz-Unsicherheit nicht.

## Referenzen

- Aspenes ST et al. Peak oxygen uptake and cardiovascular risk factors in 4631 healthy women and men. Med Sci Sports Exerc 2011;43(8):1465–73.
- Buchheit M. Monitoring training status with HR measures: do all roads lead to Rome? Front Physiol 2014;5:73.
- Caserman P et al. Assessing the accuracy of smartwatch-based estimation of maximum oxygen uptake using the Apple Watch Series 7: validation study. JMIR Biomed Eng 2024;9:e59459. ✓
- Fleg JL et al. Accelerated longitudinal decline of aerobic capacity in healthy older adults. Circulation 2005;112(5):674–82.
- Fullagar HHK et al. Sleep and athletic performance: the effects of sleep loss on exercise performance, and physiological and cognitive responses to exercise. Sports Med 2015;45(2):161–86.
- Gabbett TJ. The training–injury prevention paradox: should athletes be training smarter and harder? Br J Sports Med 2016;50(5):273–80. (Verletzungen, ACWR-basiert – nicht als Beleg für den Index genutzt)
- Bangsbo J, Iaia FM, Krustrup P. The Yo-Yo intermittent recovery test: a useful tool for evaluation of physical performance in intermittent sports. Sports Med 2008;38(1):37–51. ✓
- Buchheit M, Simpson MB, Al Haddad H, Bourdon PC, Mendez-Villanueva A. Monitoring changes in physical performance with heart rate measures in young soccer players. Eur J Appl Physiol 2012;112(2):711–23. ✓
- Hetzler RK, Stickley CD, Lundquist KM, Kimura IF. Reliability and accuracy of handheld stopwatches compared with electronic timing in measuring sprint performance. J Strength Cond Res 2008;22(6):1969–76. ✓ (Zahlen nach A3 korrigiert)
- Haugen T, Buchheit M. Sprint running performance monitoring: methodological and practical considerations. Sports Med 2016;46(5):641–56. ✓
- Altmann S, Ringhof S, Neumann R, Woll A, Rumpf MC. Validity and reliability of speed tests used in soccer: a systematic review. PLoS One 2019;14(8):e0220982. ✓
- Shushan T, Lovell R, Buchheit M, Scott TJ, Barrett S, Norris D, McLaren SJ. Submaximal fitness test in team sports: a systematic review and meta-analysis of exercise heart rate measurement properties. Sports Med Open 2023. doi:10.1186/s40798-023-00564-w ✓
- Fanchini M, Castagna C, Coutts AJ, Schena F, McCall A, Impellizzeri FM. Are the Yo-Yo intermittent recovery test levels 1 and 2 both useful? Reliability, responsiveness and interchangeability in young soccer players. J Sports Sci 2014;32(20):1950–7. ✓
- Krustrup P et al. The Yo-Yo IR2 test: physiological response, reliability, and application to elite soccer. Med Sci Sports Exerc 2006;38(9):1666–73. (A3)
- Apple Inc. Using Apple Watch to Estimate Cardio Fitness with VO₂ max. Whitepaper, 2021. (A3)
- Hopkins WG. Measures of reliability in sports medicine and science. Sports Med 2000;30(1):1–15.
- Katch VL, Sady SS, Freedson P. Biological variability in maximum aerobic power. Med Sci Sports Exerc 1982;14(1):21–5.
- Krustrup P et al. The Yo-Yo intermittent recovery test: physiological response, reliability, and validity. Med Sci Sports Exerc 2003;35(4):697–705. ✓
- Romero-Franco N et al. Sprint performance and mechanical outputs computed with an iPhone app: comparison with existing reference methods. Eur J Sport Sci 2017;17(4):386–92.
- Helgerud J, Engen LC, Wisløff U, Hoff J. Aerobic endurance training improves soccer performance. Med Sci Sports Exerc 2001;33(11):1925–31. (A3)
- Haugen TA, Tønnessen E, Hisdal J, Seiler S. The role and development of sprinting speed in soccer. Int J Sports Physiol Perform 2014;9(3):432–41.
- Hopkins WG. How to interpret changes in an athletic performance test. Sportscience 2004;8:1–7.
- Impellizzeri FM et al. Acute:chronic workload ratio: conceptual issues and fundamental pitfalls. Int J Sports Physiol Perform 2020;15(6):907–13.
- Jennings D et al. The validity and reliability of GPS units for measuring distance in team sport specific running patterns. Int J Sports Physiol Perform 2010;5(3):328–41.
- Lambe R et al. Investigating the accuracy of Apple Watch VO₂ max measurements: a validation study. PLoS One 2025;20(5):e0323741. ✓
- Nes BM et al. A simple nonexercise model of cardiorespiratory fitness predicts long-term mortality. Med Sci Sports Exerc 2014;46(6):1159–65. ✓ (Fitness-Alter; NTNU-CERG-Rechner ✓)
- OECD/JRC. Handbook on Constructing Composite Indicators: Methodology and User Guide. OECD 2008.
- Plews DJ et al. Training adaptation and heart rate variability in elite endurance athletes. Sports Med 2013;43(9):773–81.
- Raysmith BP, Drew MK. Performance success or failure is influenced by weeks lost to injury and illness in elite Australian track and field athletes. J Sci Med Sport 2016;19(10):778–83.
- Scott MTU, Scott TJ, Kelly VG. The validity and reliability of global positioning systems in team sport: a brief review. J Strength Cond Res 2016;30(5):1470–90.
- Thornton HR et al. Developing athlete monitoring systems in team sports: data analysis and visualization. Int J Sports Physiol Perform 2019;14(6):698–705.
- Walsh NP et al. Sleep and the athlete: narrative review and 2021 expert consensus recommendations. Br J Sports Med 2021;55(7):356–68.
