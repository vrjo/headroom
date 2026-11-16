# M-C1 Karten – zweitblick vor dem Bau (2026-11-16)

Befunde: 12 (hoch: 1). Alle angenommen, in `ai-dashboard-mc1-karten.md` einarbeiten.

## Entscheidungen Hauptchat (Fragen des kartenplaners)
- Fehlerantwort `{"error":"<code>","v":1}`, Exit 0/1/2/3 – so lassen.
- „left running“ nicht in `agents`; ggf. Feld `kind` in M-N1.
- Socket immer offen ohne Schalter; Settings-Text/Schalter in M-N1.
- O1: `history` bleibt in M-C1 `null` (Plan vor Konzept).

## Befunde
1. **hoch** K1b Tests 1–20: alle ersetzen `peerUID`; das echte `QueryServer.peerUID(of:)` (`getpeereid`) bleibt ungeprüft.
   → K1b `testRealPeerUID`: `socketpair(AF_UNIX)` → `peerUID(of: fd) == getuid()`, `peerUID(of: -1) == nil`; plus ein
   Servertest mit echtem `peerUID`, der eine gültige Anfrage beantwortet. Testzahlen (20/64/238) anheben.
2. **mittel** K4 b): `{ [weak self] in Task { @MainActor in self?.… } }` ist das Muster, das `MonitorModel.swift:587-588`
   als Swift-5.9-Fehler beschreibt → `{ [weak self] in guard let self else { return }; Task { @MainActor in self.remoteAgentsDemanded() } }`.
3. **mittel** K3 `stop()` und K1b Test 12/20: Cancel-Handler schließt fd verzögert; unbegrenztes Warten kann Beenden
   blockieren (16 × 2 s). → `stopping`-Flag hinter Lock, von der accept-Schleife zwischen Verbindungen geprüft; `stop()`
   wartet auf Semaphor aus dem Cancel-Handler, höchstens `serverDeadline` + 0,5 s. Test 12 zählt fds mit Frist ≤ 2 s nach.
4. **mittel** K1b „Fertig wenn“: bei parallelem K1c sind `QueryStateTests` und 3 `AgentSamplerTests` gewollt rot →
   zusätzlich `--skip QueryStateTests --skip AgentSamplerTests` bzw. erlaubte rote Tests nennen.
5. **mittel** K3 „je Verbindung blockierend“: `accept()` erbt unter macOS `O_NONBLOCK` → ausdrücklich
   `fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)`; EAGAIN beim blockierenden Lesen = Zeitlimit.
6. **mittel** Geräteprüfung `sudo -u nobody`: scheitert schon im Client (lstat/EACCES) → stattdessen
   `sudo -u nobody nc -U "<sock>"` → „Permission denied“, dazu `ls -l` zeigt `srw-------`; festhalten, dass Peer-UID
   durch Befund 1 abgedeckt ist.
7. **mittel** `sinceFutureSlack = 5` vs. NETZ §5 „Fernuhr ± 1 h“ → Eintrag in „Offen“: M-N1 nimmt `since` nur aus dem
   letzten fernen `at` oder lässt es weg, solange `history` null ist. Konstante bleibt.
8. **niedrig** K3 Schritt 3: `connect` liefert unter macOS bei voller Warteschlange ECONNREFUSED → vor `unlink` nach 100 ms
   zweiter Probe-`connect`; andere errno → `.failed(errno)` ohne Löschen.
9. **niedrig** K2 `run`: `lstat`-Fehler außer ENOENT (EACCES, ENOTDIR, ELOOP) → Exit 1.
10. **niedrig** K3 `stop()`: außer `(st_dev, st_ino)` auch `S_ISSOCK` und `st_uid == ownUID` verlangen.
11. **niedrig** K1c Test 5: `QueryAgent` hat keine id → Titel `c0`…`c249`, `chat` vergleichen.
12. **niedrig** K1a Test 4: 4000 × `[` → `.notJSON` ohne Absturz (kleiner Stack im Server-Faden); festlegen: Bytes nach
    dem ersten `\n` werden verworfen.
