# M-A1e Karten – zweitblick vor dem Bau (2026-11-16)

Befunde: 15 (hoch: 3). Alle angenommen; in `ai-dashboard-ma1e-karten.md` einarbeiten. Entscheidungen Hauptchat in [E].

1. **hoch** Entscheidung 5 („System“-CPU) fehlt in Vertrag, K1b-Tests, K3, K4c, Testzahlen. → Vertrag: `AgentLoad.system: Double?`
   eigenes Feld; `load(…, hostCPU: Double?)`; `struct HostCPUMemory { mutating func share(ticks: [UInt32]) -> Double? }`
   (erster Lauf nil, Δ-Ticks, ≥ 0 begrenzt). Sampler: eigenes `host_processor_info` beim Prozess-Scan mit eigenen
   `previousTicks`, gleicher 3-s-Takt; `CPUSampler.usagePercent` nicht nehmen. [E] System = Gesamt − Summe eigener
   gemessener Prozesse (je PID einmal; Claude-/Chats-Gruppe überlappen nicht doppelt zählen); bei frischen `top`-Werten
   WindowServer/heat zusätzlich einzeln nennen und von „System“ abziehen. K1b +2–3 Tests, Zahlen anpassen.
2. **hoch** K2 scheitert an `runningWindow = 300`: `AgentTranscriptTests` Z. 461 (`ddd`, age 300) und Z. 586 (1 099 alte ids,
   age 300) liegen auf der Grenze (mtime-Rundung). → K1a erlaubt ausdrücklich, diese zwei Tests auf age 400 zu stellen.
3. **hoch** K4a ∥ K2 geht nicht (K1c-Tests 4/9 brauchen `ModelName.text` aus K2). [E] K4a-Strang startet **nach K2**;
   Reihenfolge: K1a → K1b → K1c → K2 → Z → K3, K4a1 → K4a2 → K4b → K4c (K3 und K4a1 dürfen parallel, wenn getrennte
   Dateien; sonst nacheinander).
4. **mittel** `enum AgentGroup: Int, Comparable` kompiliert nicht → `static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }` wörtlich in den Vertrag.
5. **mittel** K1c `testLoadBlockKeepsHeight` nutzt `AgentLoad` aus K1b und ist ohne Block grün. [E] K1c nach K1b; Test prüft
   Höhe(lokal) − Höhe(nicht lokal) == `loadBlockHeight` (60 pt). Zahl „212 vor K1b“ streichen.
6. **mittel** K1a Test 11: `run(keepReport: false)` liefert `report == nil` → nur `summary.subagentCount`,
   `transcriptReads`, `agentTailReads`, `transcriptAccesses == 0` prüfen.
7. **mittel** K2 Nr. 3: geschlossene Zählung darf `transcriptAccesses` nicht erhöhen (`testNoTranscriptAccessWhileClosed`
   Z. 119) → nur `subagentAccesses`; `subagentCache` und `runningAgents(for:)` löschen.
8. **mittel** Karten zu groß. [E] K2 → K2a (`AgentWork` + `TranscriptDirectory`) / K2b (Sampler); K4a → K4a1 (Layout, Modell,
   Menüleiste) / K4a2 (Pulsieren, Spalten, Snapshots). Je ≤ 50 Aufrufe.
9. **mittel** R12 ohne Test → reine Funktion `AgentsLayout.pruneExpanded(_:chats:)` + Tests in K1c (verwerfen, Zuklappen schrumpft nicht).
10. **niedrig** K4a Nr. 1: `groups[id] ?? .idle` festschreiben (left running → letzte Gruppe).
11. **niedrig** K4a Nr. 1: `detail`-Formel um left running („Left running · no chat attached“) ergänzen.
12. **niedrig** K4c Abnahme: `grep -rn "chat\.agents\|\.agents = " Sources Tests` statt `grep -n "\.agents\b"` (trifft `Metric.agents`); oder auf den Compiler verlassen.
13. **niedrig** K4c Nr. 2: `AppGroup` hat keine `pid` → `groups.flatMap(\.processes).filter { !$0.killable }`.
14. **niedrig** R3/K2: ids mit `meta.json` aber ohne jsonl bei unveränderter Ordner-mtime als abgelaufen werten (nie neu scannen).
15. **niedrig** Kopf/K0 veraltet: K0 wurde **nicht übernommen** (Speicher-Rückgabe messbar wirkungslos, a294eeb behält nur `scripts/peak-watch.sh`).
    „+1“ streichen; Testzahlen bleiben 174 → 200 → … (plus die neuen Tests aus Befund 1/9); Stand-Commit a294eeb.
