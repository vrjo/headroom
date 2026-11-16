# M-C1 Z1 – zweitblick auf die roten Tests (2026-11-16)

Befunde: 14 (hoch: 1). Alle angenommen → Fix-Karte **K1d** (nur Tests, gleiche Rotlage: erst K3/K4 machen sie grün).
Entscheidungen Hauptchat [E]. Testzahlen: jede neue Test-Methode zählt; Summe am Ende melden.

1. **hoch** `AgentSamplerTests.testRemoteReportWithoutTranscripts`: ohne Session-Datei/cwd wird der Transkriptpfad nie erreicht
   (`AgentSampler.swift` ~Z. 299–309). → Vorlage aus `AgentSamplerActivityTests` (Session `7000.json`, Transkript,
   Subagent-Meta, cwd). Gegenprobe `keepReport: true` → `transcriptAccesses > 0` und `model != nil`; dann `remote: true`
   → Zähler 0, `runningAgents` gezählt (E23).
2. **mittel** `testStopRemovesOwnSocketOnly`: nach `unlink` `bindWithoutListen(path)` → `stop()` → Socket bleibt;
   `testOtherServerRunning`: zusätzlich `serverB.stop()`; A antwortet weiter, Datei da.
3. **mittel** `testRefusesSymlinkAtPath`: Symlink auf einen **verwaisten Socket** (`bindWithoutListen`) → `.pathOccupied`,
   Link und Ziel bleiben; Symlink auf **laufenden** Server → `.pathOccupied` (nicht `.otherServerRunning`).
4. **mittel** Fremder Besitzer: Server mit `ownUID: getuid()+1`: verwaister Socket am Pfad → nicht `.serving`, Datei bleibt;
   Ordner → `.unsafeDirectory`.
5. **mittel** Tests 21/22: ein Fake `fd >= 0 ? getuid() : nil` darf nicht bestehen → `peerUID(of:)` für Pipe-fd,
   unverbundenen Socket, reguläre Datei jeweils nil (Test 21 erweitern).
6. **mittel** `testForeignPeerRejected`/`testUnknownPeerRejected`: Dauer < 1 s prüfen; fremder Peer sendet `hello\n` →
   `Data()` (keine `not-json`-Antwort).
7. **mittel** `testErrorsAnsweredAndServerContinues`: zusätzlich Übergröße **ohne** `shutdown`: `connectOnly`, 1 MB ohne
   `\n` → `too-large` oder Abbruch < 1 s, Dienst antwortet danach; genau 4096 Bytes inkl. `\n` → Antwort.
8. **mittel** `stop()` mit offener Verbindung: `connectOnly` (stumm bzw. tropfend), dann `stop()` ≤ 3 s, Client sieht EOF.
9. **mittel** Ordnerrechte. [E] Regel: Elternordner gehört dem Nutzer und ist **nicht** gruppen-/welt-schreibbar
   (`mode & 0o022 == 0`); 0755/0700 → `.serving`; 0770/0775/0777 → `.unsafeDirectory`. Der vorhandene Ordner
   `~/Library/Application Support/Headroom/` (0755) muss funktionieren; Anlegen fehlender Ordner mit 0700. Tests anpassen
   (0777-Test bleibt). **Karte K3 und Vertrag entsprechend ändern** (Regel steht dort bisher als „0700“).
10. **niedrig** 5 stumme Clients, dann gültige Anfrage → Antwort in ≤ 3 s (Server bedient parallel/bounded) – oder Grenze
    festhalten: [E] Server bedient Verbindungen **nacheinander** mit je ≤ 2 s; Test: 3 stumme Clients, danach gültige
    Anfrage → Antwort ≤ 8 s; Karte K3 erwähnt die Grenze (16 gleichzeitig wartend).
11. **niedrig** `testNoDescriptorLeak`: auch nach den 50 Austauschen bei **laufendem** Server zählen (vorher + 1, Frist 2 s).
12. **niedrig** `testClientGoneBeforeAnswer`: `signal(SIGPIPE, SIG_DFL)` im Test, danach zurücksetzen.
13. **niedrig** `bad-since`: Test mit `since` 1800000004 über den Server (feste Uhr `now`); Konstante unabhängig von der echten Zeit.
14. **niedrig** Client: neuer Modus `.drip` in `TestSocketServer`; neuer Test: tropfender Server → Gesamtfrist des Clients
    (Exit 3 nach ≤ Frist + 1 s); neuer Test: Lesegrenze (Antwort > `maxResponseBytes` → Abbruch, nicht lesen bis EOF).
    `QueryProtocolTests` bisher 28 (grün); neue Tests dürfen **nicht** rot sein (K2 liefert sie) – sonst K2 nachbessern lassen.
