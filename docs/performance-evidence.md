# Performance Intelligence – Evidence Review (Phase 8, E39)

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
| HF-Erholung | Standardisierter Test nötig | – | Keine Messroutine; Berechtigung entfernt (E35) | – | **nicht verfügbar** |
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
- **Toleranz** (angelehnt an die kleinste relevante Änderung, Hopkins 2004 – eigene Setzung): VO₂max ±1,5 ml/kg/min,
  Spitzengeschwindigkeit ±5 %, Trainingszeit ±10 % (mind. 30 min).
- **Gewichte:** Ausdauer 1, Trainingszeit 0,5, Schnelligkeit 0,5 (75 % Leistungsfähigkeit). Gleichgewichtung ist verbreitet,
  aber bei korrelierten Indikatoren zählt dann dasselbe doppelt (OECD/JRC 2008) – daher die Trainingszeit (Eingangsgröße)
  nur halb; Schnelligkeit halb wegen 1-Hz-Messunsicherheit. Nach 6–12 Monaten Daten die Korrelation der Faktoren prüfen.
- **Mindestbasis:** Index nur mit ≥ 2 Faktoren, davon Ausdauer oder Schnelligkeit – Trainingszeit allein ist kein
  Leistungsindex. Fehlende Faktoren fallen weg, die übrigen werden neu gewichtet – fehlend zählt nie als schlecht.
- **Trend:** Index nur über 30/90 Tage bei gleichem Faktor-Set, stabil unter ±10; die 12-Monats-Entwicklung, Baseline
  und Bestwerte in echten Einheiten je Faktor.
- **Kein Look-ahead:** Jeder Wochenwert der Historie nutzt nur Daten bis zu diesem Tag.

## Referenzen

- Aspenes ST et al. Peak oxygen uptake and cardiovascular risk factors in 4631 healthy women and men. Med Sci Sports Exerc 2011;43(8):1465–73.
- Buchheit M. Monitoring training status with HR measures: do all roads lead to Rome? Front Physiol 2014;5:73.
- Caserman P et al. Assessing the accuracy of smartwatch-based estimation of maximum oxygen uptake using the Apple Watch Series 7: validation study. JMIR Biomed Eng 2024;9:e59459. ✓
- Fleg JL et al. Accelerated longitudinal decline of aerobic capacity in healthy older adults. Circulation 2005;112(5):674–82.
- Fullagar HHK et al. Sleep and athletic performance: the effects of sleep loss on exercise performance, and physiological and cognitive responses to exercise. Sports Med 2015;45(2):161–86.
- Gabbett TJ. The training–injury prevention paradox: should athletes be training smarter and harder? Br J Sports Med 2016;50(5):273–80. (Verletzungen, ACWR-basiert – nicht als Beleg für den Index genutzt)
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
