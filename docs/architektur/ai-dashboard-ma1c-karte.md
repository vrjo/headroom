# M-A1c – Karte: Memory und Compute auf einen Blick, Werkzeug je Zeile

Nutzerwunsch nach Sicht der M-A1b-Snapshots (2026-11-16): beide Werte mit Balken gleichzeitig sehen,
sortieren nach dem einen oder anderen (absteigend), kein Umschalter oben; sichtbar, welches Werkzeug
(Claude, Codex, agy) den Chat betreibt. Die Übersicht über alle Rechner kommt mit M-N1 (Plan §4).

**Ausführer:** `umsetzer` sonnet hoch · **Risiko:** gering (nur Ansicht; Quit-Weg bleibt unberührt)
**Abnahme:** `swift test` ohne Fehler; Snapshots neu (Befehl wie K2b in `ai-dashboard-ma1b-karten.md`),
Chat sieht `agents-3`, `agents-12-memory`, `agents-12-compute`, `agents-left-running-armed` an.

## Dateien
- `Sources/Headroom/AgentsView.swift` – Kopf, `AgentChatRow`, „+ n more“-Zeile.
- `Sources/Headroom/AgentsLayout.swift` – `label(_:)`: Werkzeug immer liefern.
- Tests: `AgentsLayoutTests` (Erwartung zu `label` anpassen, s. u.), `AgentsViewTests`, `SnapshotTests` nur falls nötig.
- Nicht anfassen: `LeftRunningQuit.swift`, `MonitorModel.quitLeftRunning`, Quit-Knopf-Optik und -Logik,
  `ProcessScanner.swift`, Höhenlogik (`AgentsLayout` Reserve/Frozen), `AgentSort` und seine Speicherung.

## Festgelegt
1. **Kopf (34 pt):** links „AI agents“ wie bisher. Rechts **statt** „Sort“ + Kapsel-Umschalter zwei
   Spaltenköpfe, genau über den Zahlenspalten der Zeilen (gleiche Breiten, gleicher Abstand, gleicher
   rechter Rand): „Memory“ und „Compute“, 10 pt medium. Aktive Spalte `Nebula.ink` mit „ ▾“ dahinter,
   inaktive `Nebula.mute`. Klick → `onSort(.memory/.compute)`. Ganze Kopfbreite der Spalte ist Trefferfläche,
   `.help("Sort by memory")` / `.help("Sort by compute")`. Sortierung bleibt absteigend (wie heute).
2. **Spaltenbreiten neu:** Werkzeug 40 pt (links), Memory 72 pt, Compute 60 pt (rechtsbündig). Gilt
   für Chat-Zeilen, „+ n more“ und Spaltenköpfe gleichermaßen.
3. **Chat-Zeile (28 pt, Höhe unverändert):** der große Balken hinter der Zeile (`ShareBar` im `ZStack`)
   **entfällt**. Stattdessen trägt jede Zahlenspalte einen eigenen schmalen Balken unter der Zahl:
   Zahl (11 pt, `monospacedDigit`), darunter 3 pt Abstand, Balken 3 pt hoch, rechtsbündig in voller
   Spaltenbreite: Spur `Color.white.opacity(0.07)`, Füllung von links, Breite = Anteil × Spaltenbreite
   (Anteil 0…1 geklemmt; > 0 mindestens 2 pt). Füllung der **sortierten** Spalte `Color.white.opacity(0.6)`,
   der anderen `opacity(0.3)`. Anteile wie bisher: Memory = `footprint / totalBytes`, Compute =
   `compute(cores:) / 100`. Compute nicht gemessen (`cpuMeasured == false`) → „—“ und leere Spur.
   Zeilenhintergrund: dezent `Color.white.opacity(0.04)`, abgerundet 6 pt, wie die bisherige Zeilenfläche.
4. **Werkzeug-Spalte:** gedimmt (`Nebula.mute`, 11 pt), immer gezeigt: „Claude“, „Codex“, „agy“;
   bei „left running“ leer. Der Titel trägt das Kürzel („· agy“) **nicht** mehr. `AgentsLayout.label`
   liefert `tool` daher für jede Werkzeug-Art (auch Claude Code → „Claude“), `nil` nur bei left running.
4a. **Farben je Werkzeug (Nachtrag Nutzer):** zentrale Konstanten in `AgentsView.swift`
   (`enum AgentToolColor`): Claude `#D97757` (Anthropic-Orange), Codex `#10A37F` (OpenAI-Grün),
   agy `#4285F4` (Google-Blau). Werkzeug-Spalte als Pille: Text 10 pt medium in der Farbe, Hintergrund
   dieselbe Farbe `opacity(0.18)`, `RoundedRectangle(cornerRadius: 4)`, Innenabstand 5 pt waagerecht,
   linksbündig in der 40-pt-Spalte (bei Bedarf Spalte auf 46 pt, Titel gibt nach). Die Balken-Füllung der
   Zeile nimmt die Werkzeugfarbe: sortierte Spalte `opacity(0.9)`, andere `opacity(0.45)`; left running
   bleibt weiß wie in Punkt 3. „+ n more“ bleibt weiß. Kontrast auf dunklem Grund prüfen (Snapshot).
5. **„+ n more“:** Summen in denselben Spalten, mit Balken in derselben Art (Anteil der Summe).
6. Quit-Knopf bei left running bleibt, wo er ist (vor den Spalten); Spalten bleiben bündig.
7. Kein Hover-Wachsen, keine Icons, App-Texte Englisch, Kommentare Deutsch.

## Tests
- `AgentsLayoutTests`: Erwartung für `label` einer Claude-Code-Zeile: `tool == "Claude"`; left running: `nil`.
  Sonst bleiben alle Sollwerte; die Höhen- und Reihenfolgetests unverändert grün.
- `AgentsViewTests` (Höhe hängt nur an der Reserve) unverändert grün.

## Fertig wenn
`swift test` → 0 failures; Snapshots neu erzeugt; Bericht nennt PNG-Pfade und Abweichungen.
**Stoppsignal:** ein Höhen-/Reihenfolgetest oder ein LeftRunningQuit-Test wird rot → nicht anpassen, melden.
