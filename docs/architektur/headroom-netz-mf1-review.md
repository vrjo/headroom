# M-F1 – Review-Befunde und Entscheidungen (Stand 2026-11-15)

Stand: K1–K5 aus `headroom-netz-mf1-karten.md` umgesetzt und abgenommen, `swift test` grün
(44 Tests, 2 Snapshots übersprungen), Snapshots `/tmp/headroom-mf1/shots/` angesehen.
Nichts committet (M1-Dateien und M-F1 liegen gemeinsam im Arbeitsbaum).
Review `zweitblick`: Befunde 6 (hoch: 0). **F1–F6 umgesetzt (2026-11-15), `swift test` grün (46 Tests); F5 mit Floor 0,85.** Sichtprüfung der Punkte (Snapshots) 2026-11-15 erledigt: Verlauf dunkel sauber, hell mit oliver Mitte wie angenommen. Committet.

## Befunde → Entscheidung des Hauptchats

| # | Ort | Befund | Entscheidung |
|---|---|---|---|
| F1 | `Bands.swift` `LoadStepTracker.update` | Rauschen > 1,5 Stufen (≈ 4,8 Prozentpunkte, z. B. CPU 6 % ↔ 12 % im Leerlauf) wird jeden Tick sofort übernommen → Punkt flackert | **beheben.** Neue Regel: großer Abstand (> 1,5 Stufen) wird erst übernommen, wenn **zwei Ticks in Folge** groß und in **dieselbe Richtung** abweichen (dann Ziel des zweiten Ticks); kleiner Abstand wie bisher 3 gleiche Ticks. Weicht bewusst vom Wortlaut §3b ab („sofort“), erfüllt dessen Ziel „flackert nicht“. Tests: Wechsel 0,06/0,12 über 60 Ticks bleibt stabil; Sprung 0 → 0,5 wird im 2. Tick übernommen; steigende Rampe 0,1 → 0,6 in 0,05-Schritten folgt mit höchstens 1 Tick Verzug; `testBigJumpSwitchesAtOnce` entsprechend anpassen. Kommentar am Tracker und Satz in `docs/PROJECT-STATE.md` §3 („one step of hysteresis“) nachziehen. |
| F2 | `MenuBarController.redraw(steps:)` | Im Stil two zeichnet jeder Stufenwechsel von `cpu`/`gpu` neu, obwohl `compute` gleich bleibt | **beheben:** Bild nur zuweisen, wenn `image !== button.image` (Cache liefert dasselbe Objekt). |
| F3 | `MonitorModel` Tooltip / `applyDotsTooltip` | Tooltip ändert sich fast jede Sekunde; Accessibility-Label wird ungeprüft jedes Mal gesetzt | **beheben (klein):** Label nur bei Änderung setzen. Tooltip-Text bleibt sekundengenau (zeigt Werte); kein Umbau. |
| F4 | `MonitorModel` erster Tick | vor der ersten CPU-Messung `displayCPU = 0` → Punkt grün, Tooltip „CPU 0 %“ | **beheben:** bis `cpuReading.measured` einmal wahr war, `nil` an `Load.cpu` und Tooltip („CPU —“) geben; Punkt grau. |
| F5 | `Bands.swift` `Load.ram` | warning-Floor 0,75 < 0,8 (100 % belegt, Druck normal) → warning kann blasser sein als „voll, normal“ | **Nutzerfrage** (Konzeptwert). Vorschlag: warning-Floor **0,85**. Ohne Antwort gilt der Vorschlag; Test `testMemoryTurnsRedOnlyUnderPressure` anpassen. |
| F6 | `MenuBarDots.swift` `DotLayout.metric` | Rechenzelle öffnet bei geschlossener Blase die zuletzt gewählte Ansicht statt der stärker belasteten | **beheben:** „current bleibt“ nur, wenn die Blase/Ansicht gerade offen ist (zweiter Klick schließt); sonst die belastetere aus CPU/GPU. Signatur um `panelOpen: Bool` erweitern, Tests ergänzen. |

## Annahmen (von den Karten, ohne Nutzerantwort angenommen)

- Druckkurve im Diagramm in Verlaufsfarbe: nicht Teil von M-F1, später eigene Karte.
- Farbton-Test statt Helligkeit (Anker in L nicht monoton).
- Bestandsnutzer bekommen ebenfalls zwei Punkte (neuer Default).
- Hellmodus-Mitte wirkt oliv (OKLab zwischen den hellen Ankern); Anker bleiben, wie im Konzept.
