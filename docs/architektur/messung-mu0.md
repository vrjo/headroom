# M-Ü0 – Dauerbetrieb-Budget, Messung (2026-11-16)

Gemessen an der echten App (Release, 4 Chats, 6 Subagenten laufend). Das Dashboard wurde ohne Handarbeit geöffnet:
`osascript -e 'tell application "System Events" to tell process "Headroom" to click menu bar item 4 of menu bar 2'` (Item 4 = AI; schließt ebenso).
CPU = Differenz `ps -o time` über 90 s; `sample <pid> 10`; Speicher `footprint`.

| Stand | CPU offen | Footprint offen (Spitze) | geschlossen danach |
|---|---|---|---|
| vorher (HEAD d1990be) | **3,1 %** | 38 MB (42,2) | 35–36 MB |
| nach Scan-Änderung | **2,5 %** | 37 MB (40,3) | 35 MB |
| Grundlast geschlossen (`messung-ml2.md`) | 0,7 % | 26–27 MB | – |

## Wo die CPU bei offenem Dashboard (Ansicht Agenten) liegt (Sample 10 s, vorher)
Alles läuft auf dem Hauptfaden (Tasks auf `@MainActor`); belegt waren 308 ms von 10 s.
| Anteil | ms je 10 s | Bemerkung |
|---|---|---|
| SwiftUI/Core-Animation (Neuzeichnen) | ≈ 160 | je Takt neu, auch ohne geänderte Zeilen |
| `tickAgents` (`AgentSampler.measure`: Klassifizieren, Last) | 67 | ≈ 22 ms je Takt (3 s) |
| `refreshProcesses` (Prozess-Scan, Radar, Verlauf) | 66 | **bei Ansicht Agenten ohne Nutzen** (Programmliste nicht sichtbar) |
| `tickPressure` | 13 | immer, auch geschlossen |

## Änderung (umgesetzt)
`MonitorModel.wantsFastProcessScan(popoverOpen:metric:)`: der 3-s-Scan nur für RAM- und CPU-Ansicht, sonst Hintergrundtakt 30 s (Leak-Radar bleibt).
Wirkung gemessen: 3,1 → 2,5 % (−0,6 Prozentpunkte, wie aus dem Sample erwartet). 3 neue Tests, `swift test` 421 Tests, 0 Fehler.

## Was für das Entscheidungstor folgt
- **Das Budget „≤ 1 % offen“ ist beim heutigen Blasen-Takt (3 s) nicht erreichbar:** übrig bleiben Neuzeichnen (≈ 160 ms) und Messung (≈ 67 ms) je 10 s.
  Takt 3 → 5 s brächte rechnerisch −0,3 Punkte (Messung/Neuzeichnen je Takt), also ≈ 2,2 %. Ein Dauerzustand darf das nicht sein.
- **Angeheftetes Board (E8: Takt 10 s) Schätzung aus den Einzelkosten:** Grundlast 0,7 + Agentenmessung 22 ms/10 s (0,2) + Neuzeichnen je Takt ≈ 50 ms/10 s (0,5) ≈ **1,2–1,4 %**.
  Nur eine Schätzung; belegt wird sie erst mit einem Prototyp. Mit „Neuzeichnen nur bei geänderten Daten“ (nur ändern, wenn sich der Bericht ändert) wären ≈ 1 % erreichbar.
- **Speicher:** offen 37–38 MB, nach dem Schließen 35 MB (nicht ≤ 30 MB). Heap-Rückgabe wirkt nicht (`messung-ml2.md`). Ursache ist Zerstückelung
  durch Allokationen beim Öffnen; belegbar nur mit Allocations-Trace. Für ein Dauerfenster ist ≤ 30 MB so nicht zu halten.
- **Entscheidung des Nutzers vor M-Ü1:** (a) Grenzen für „angeheftet“ anheben, z. B. ≤ 1,5 % CPU und ≤ 40 MB; (b) erst Ursache des Speichers und Neuzeichnen-nur-bei-Änderung
  prüfen (M-Ü0b, kleiner Meilenstein), dann entscheiden; (c) kein Dauerfenster, Zählung und Verlauf nur in der Blase.
