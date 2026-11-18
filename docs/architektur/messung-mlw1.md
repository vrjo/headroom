# M-LW1 – Messung Lightweight-Modus

Rohdaten: `docs/architektur/messung-mlw1/` (`reihe.csv`, `teile.csv`, `footprint-*.txt`, `sample-*.txt`, `draw-*.log`, `k0b-ablauf.log`).
Auswertung: `scripts/auswerten-mlw1.sh docs/architektur/messung-mlw1`.

## Vorher (K0b, 2026-11-17 23:31 – 2026-11-18 01:12)

Release-Bau aus `bfaaa86` (HEAD + K0a), App 23:20 frisch gestartet. Je Zustand 20 Fenster zu 30 s, danach `sample <pid> 10`.
Blase und Reiter ohne Handarbeit per System Events (`click menu bar item 3 of menu bar 2`, Reiter: `click button <n> of group 1 of window 1`;
Knopf 2 RAM, 3 CPU, 4 GPU, 5 TEMP, 6 BATTERY, 7 POWER – die Leiste folgt nicht `metricOrder`).

**Einstellungen des Nutzers (Abweichungen vom Konzept-Standard fett):** Watt-, Akku-, AI-Item an, Temperatur-Item aus, `showEverything` aus,
**Board angeheftet** (`agentsBoardPinned = 1`, „Keep chats expanded“ an). Das Board ist damit in jedem Zustand sichtbar und misst im Takt
„angeheftet“; Z8 (Klick auf das AI-Item) holt nur das Board nach vorn und unterscheidet sich darum kaum von Z1. Während der Messung liefen
auf dem Rechner weitere Chats (Fremdlast nicht kontrolliert).

| Z | Zustand | CPU s je 30 s: Mittel | Median | Max | Std.-Abw. | ≈ % eines Kerns | `top`-Läufe |
|---|---|---|---|---|---|---|---|
| Z1 | Blase zu, Standard | 0,296 | 0,290 | 0,34 | 0,024 | 0,99 | 0 |
| Z2 | Blase zu, Temperatur-Item an (**teils bei gesperrtem Bildschirm**, s. u.) | 0,278 | 0,290 | 0,34 | 0,039 | 0,93 | 0 |
| Z3 | Blase offen, RAM | 1,141 | 1,150 | 1,26 | 0,066 | 3,81 | 0 |
| Z4 | Blase offen, CPU | 0,927 | 0,915 | 1,07 | 0,060 | 3,09 | 50 |
| Z5 | Blase offen, GPU | 0,608 | 0,605 | 0,69 | 0,040 | 2,03 | 0 |
| Z7 | Blase offen, TEMP (Rohdaten-Label `Z6`) | 1,318 | 1,335 | 1,52 | 0,095 | 4,39 | 0 |
| – | Blase offen, BATTERY (Rohdaten-Label `Z7`, zusätzlich) | 0,664 | 0,660 | 0,76 | 0,047 | 2,21 | 0 |
| Z8 | AI-Item geklickt, Board angeheftet | 0,269 | 0,270 | 0,38 | 0,037 | 0,90 | 0 |
| Z6 | Blase offen, POWER | **Messlücke** | | | | | |

`cpu_kinder_s` (`ps -S`) ist in allen Fenstern gleich `cpu_s`: die CPU der `top`-Kinder taucht dort nicht auf (`/usr/bin/top` ist setuid root).

**Inhaltswechsel der Menüleiste je 10 min:**

| Z | Punkte | Watt | Temperatur | Akku | AI | Summe |
|---|---|---|---|---|---|---|
| Z1 | 78 | 563 | – | 0 | 3 | 644 |
| Z2 | 122 | 310 | 476 | 0 | 5 | 913 |
| Z3 | 83 | 401 | – | 0 | 10 | 494 |
| Z4 | 64 | 550 | – | 0 | 13 | 627 |
| Z5 | 105 | 561 | – | 0 | 9 | 675 |
| Z7 (TEMP) | 72 | 410 | – | 0 | 16 | 498 |
| BATTERY | 86 | 338 | – | 0 | 2 | 426 |
| Z8 | 92 | 318 | – | 0 | 4 | 414 |

**Footprint (`phys_footprint`, 11 Stichproben je Zustand):** Blase zu 71 MB im Mittel (Max 112), Blase offen 126–136 MB (Max 134–143),
Z8 78 MB (Max 124). Prozess-Höchstwert `phys_footprint_peak` 167–174 MB – seit App-Start, keinem Zustand zuordenbar. Die Werte liegen deutlich
über den Vergleichswerten des Konzepts (25–37 MB); das angeheftete Board mit aufgeklappten Chats ist der naheliegende, hier nicht belegte Grund.

### Messlücken und Abweichungen von der Karte

- **Z6 (POWER) fehlt.** Im ersten Durchlauf lag unter Knopf 5/6 TEMP/BATTERY statt POWER/TEMP. Die Nachmessung (Label `Z6-POWER`, 01:01–01:12)
  ist **ungültig**: der Bildschirm war inzwischen gesperrt (`CGSSessionScreenIsLocked`), die Blase ließ sich nicht öffnen, `metric` blieb `ram`.
- **Z2** lief 00:48–00:59; in dieser Zeit wurde der Bildschirm gesperrt (Fensterzahl danach 0). Die CPU-Werte passen zu Z1, die
  Inhaltswechsel sind nur eingeschränkt belastbar.
- **CPU je `top`-Lauf** ist mit `ps -S` nicht messbar (s. o.). Ersatz: direkte Messung desselben Aufrufs,
  `LC_ALL=C /usr/bin/time -p /usr/bin/top -l 2 -s 1 -stats pid,mem,cpu`, fünf Läufe: user 0,05 s + sys 0,45–0,47 s = **0,50–0,52 s CPU je Lauf**
  (Laufzeit 1,5 s). In Z4 waren es 50 Läufe in 10 min, also ≈ 26 s CPU außerhalb des Headroom-Prozesses – mehr als Headroom selbst in
  derselben Zeit verbraucht (18,6 s).
- Folge für K5/K5b: Messungen mit offener Blase brauchen einen entsperrten, wachen Bildschirm (`caffeinate -d` für die Dauer der Messung).

## Tor

- `top je Lauf: 0,51 s CPU` (direkt gemessen, nicht über `ps -S`)
- `L3: bauen`
- `L10: ja` (Z1: Watt-Item 563 von 644 Inhaltswechseln = 87 %)

## Nachher (instrumentiert)

Messung K5, 2026-11-18, `scripts/k5-mlw1.sh k5`, Ablauf in `k5-ablauf.log`. Release-Bau aus `a26c794` (KZ) auf `abef2a4` (KA), also nach K3d.
Je Zustand A-B-B-A in **derselben App-Instanz** (A = Modus aus, B = an), je Teil 10 Fenster zu 30 s, dazu `sample <pid> 10` und Footprint je Teil.
Umschalten und Blase öffnen/schließen mit echten Mausklicks (Statusitem, Reiter nach x-Position; Bedienhilfe-Klicks öffneten die Blase bei zwei
Bildschirmen außerhalb jedes Bildschirms). Bildschirm entsperrt, `caffeinate -d`. Zahlen unten nur aus `scripts/auswerten-mlw1.sh … --urteil`.

**Einstellungen (Abweichung von K0b und Korrektur 6):** Watt-, Akku-, AI-Item an, Temperatur-Item aus (Z2: an, App dafür neu gestartet und danach
zurückgestellt), `showEverything` aus, „Keep chats expanded“ an, **Board nicht angeheftet** (`agentsBoardPinned = 0`; das Pin-Symbol ließ sich per
Bedienhilfe nicht erreichen). Damit ist Z8 hier ein echter Zustand „Board offen“ und die Absolutwerte sind mit K0b nur eingeschränkt vergleichbar;
der A/B-Vergleich innerhalb der Instanz bleibt fair. Während der Messung liefen weitere Chats (Fremdlast nicht kontrolliert; siehe Streuung in A).

**cpu_s je 30 s (Headroom-Prozess), 20 Fenster je Modus:**

| Z | Zustand | A Mittel | A Median | A Max | A Std | B Mittel | B Median | B Max | B Std | d | s | Urteil |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Z1 | Blase zu, Standard | 0,312 | 0,315 | 0,510 | 0,113 | 0,211 | 0,205 | 0,380 | 0,059 | 0,101 | 0,090 | unwirksam |
| Z2 | Blase zu, Temperatur-Item an | 0,389 | 0,375 | 0,480 | 0,067 | 0,173 | 0,160 | 0,290 | 0,056 | 0,216 | 0,062 | wirksam |
| Z3 | Blase offen, RAM | 1,693 | 1,460 | 2,640 | 0,422 | 1,305 | 1,285 | 1,750 | 0,195 | 0,388 | 0,329 | unwirksam |
| Z4 | Blase offen, CPU | 1,536 | 1,515 | 2,080 | 0,270 | 1,066 | 1,015 | 1,460 | 0,132 | 0,470 | 0,213 | wirksam |
| Z5 | Blase offen, GPU | 0,844 | 0,785 | 1,570 | 0,258 | 0,390 | 0,340 | 0,720 | 0,148 | 0,454 | 0,210 | wirksam |
| Z6 | Blase offen, POWER | 1,278 | 1,325 | 1,770 | 0,410 | 0,448 | 0,415 | 0,710 | 0,086 | 0,830 | 0,296 | wirksam |
| Z7 | Blase offen, TEMP | 1,544 | 1,540 | 1,630 | 0,048 | 0,841 | 0,840 | 0,890 | 0,031 | 0,703 | 0,041 | wirksam |
| Z8 | Board offen (AI-Item geklickt) | 0,954 | 0,935 | 1,190 | 0,112 | 0,634 | 0,595 | 1,100 | 0,153 | 0,320 | 0,134 | wirksam |

(Z6 = Reiter POWER, in der Leiste `energy`; in K0b hieß der Zustand Z6 ebenfalls POWER, Z7 TEMP.) In jedem Zustand liegt B unter A.

**`top`-Läufe je 30 s (Z4):** A 2,500 (Median 2,500, Max 3,0, Std 0,513), B 0,500 (Median 0,500, Max 1,0, Std 0,513); d 2,000, s 0,513. In allen anderen
Zuständen 0 Läufe in beiden Modi.

**`draw_watts` je 30 s (sichtbare Watt-Inhaltswechsel der Menüleiste):**

| Z | A Mittel | A Std | B Mittel | B Std | d | s | Urteil |
|---|---|---|---|---|---|---|---|
| Z1 | 16,500 | 7,884 | 3,950 | 4,298 | 12,550 | 6,349 | unwirksam (2·s = 12,699, knapp) |
| Z2 | 12,450 | 8,660 | 3,250 | 4,141 | 9,200 | 6,788 | unwirksam |
| Z3 | 21,700 | 7,270 | 12,950 | 7,287 | 8,750 | 7,279 | unwirksam |
| Z4 | 25,350 | 3,438 | 4,100 | 4,767 | 21,250 | 4,156 | wirksam |
| Z5 | 18,800 | 7,186 | 8,500 | 4,007 | 10,300 | 5,818 | unwirksam |
| Z6 | 23,650 | 6,268 | 2,850 | 4,095 | 20,800 | 5,294 | wirksam |
| Z7 | 12,350 | 6,209 | 2,900 | 2,292 | 9,450 | 4,680 | wirksam |
| Z8 | 9,550 | 5,689 | 4,050 | 4,536 | 5,500 | 5,145 | unwirksam |

In allen acht Zuständen liegt B unter A. Die Streuung in A ist groß (die Watt-Wechsel hängen an der Last des Rechners).

**Footprint (`phys_footprint`, MB, je Modus aus den Teilen A1/A2 bzw. B1/B2, je Teil 6 Stichproben; Mittel der Teilmittel, Max über alle Stichproben):**

| Z | A Mittel | A Max | B Mittel | B Max |
|---|---|---|---|---|
| Z1 | 39,2 | 49,0 | 45,0 | 47,0 |
| Z2 | 35,4 | 46,0 | 40,6 | 45,0 |
| Z3 | 128,9 | 157,0 | 103,3 | 114,0 |
| Z4 | 109,2 | 117,0 | 111,7 | 114,0 |
| Z5 | 107,3 | 110,0 | 65,5 | 107,0 |
| Z6 | 107,5 | 110,0 | 63,9 | 81,0 |
| Z7 | 115,1 | 117,0 | 115,7 | 116,0 |
| Z8 | 58,6 | 60,0 | 60,5 | 61,0 |

Der Prozess-Höchstwert `phys_footprint_peak` (seit App-Start, keinem Teil zuordenbar) liegt je nach Lauf zwischen 34 und 160 MB und sagt über die Teile nichts.
**Nicht gemessen:** Footprint nach einem Öffnen/Schließen-Zyklus und nach 1 h zu (nur Modus an) – Messlücke, K5b misst Z1 und Z4 im ausgelieferten Stand.
Die Footprint-Werte hängen an Blasenzustand und Zeit seit dem Öffnen und sind kein A/B-Beleg für eine einzelne Maßnahme.

### Abweichungen, ungültige Teile und Messlücken

- **Z1 zweimal gemessen.** Beim ersten Lauf (`Z1v-*`, 11:43–12:07) stand die Blase in B1 und B2 offen (Fenster = 1, `cpu_s` 1,496 und 1,024 gegen
  0,224 und 0,228 in A): das Schließen nach dem Umschalten war gescheitert. Der Lauf ist **ungültig**, die Rohdaten bleiben unter `Z1v-*`. Ursache:
  `blase_zu` prüfte nicht, ob das Fenster zuging. Behoben (bis zu 3 Klicks, Wartezeit, Zustand wird geprüft). Z1 neu gemessen 14:56–15:20 (Fenster = 0 in allen Teilen),
  nur diese Messung steht in der Tabelle. Beachte: Z1-A1 ist mit 0,410 deutlich höher als Z1-A2 (0,213) und liegt ein bis anderthalb Minuten nach dem
  App-Neustart (Start 14:56:32, Neustart nach Z2 14:55:37): ein Anlauf-Ausreißer. Er hebt d **und** s in Z1. Ohne Z1-A1 (nur A2 gegen B) wäre
  `cpu_s` d 0,002 und `draw_watts` d 6,45 gegen 2·s 9,62, das Urteil also noch klarer `unwirksam`; das Urteil hängt nicht an diesem Ausreißer.
  Z1 wurde bewusst **nicht** ein weiteres Mal gemessen: K5 erlaubt Wiederholen nur bei Exit 1/3/4/5, und ein Nachmessen, bis das Urteil passt, würde die
  Schwelle verschieben.
- **Umbenennung.** Die ungültigen Teile sind nachträglich in `reihe.csv`, `teile.csv` und den Dateinamen umbenannt (`Z1v-*`, `Z7v-*`, `Z7x-*`, `Z7w-*`), damit
  die Regel „je Label gilt der erste Versuch“ sie nicht anzieht. `k5-ablauf.log` nennt sie weiter unter den ursprünglichen Labels (`Z1-A1` usw.); die Zuordnung
  steht hier. Die Dateien `sample-Z1-*.txt` und `sample-Z7-*.txt` der ersten Läufe wurden beim Wiederholen überschrieben (sie liegen nur für die letzten Läufe vor).
- **Z7 dreimal gemessen.** Lauf 1 (`Z7v-*`, 13:42–14:06): in Z7-A1 fiel `cpu_s` ab Fenster 7 von 1,5 auf 0,22 (Blase offenbar zwischenzeitlich zu).
  Lauf 2 (15:21–15:45): A1 (`Z7x-A1`) lief im Mittel mit 0,27 (0,16–0,37) auf dem Niveau der geschlossenen Blase, obwohl die Fensterzahl 1 war; B2 (`Z7x-B2`)
  begann mit Fensterzahl 0. `Z7x-*` sind diese beiden ungültigen Teile; `Z7w-B1` und `Z7w-A2` aus demselben Lauf sind für sich gültig (A2 1,41, B1 0,76),
  wurden aber umbenannt, weil Lauf 3 den ganzen Zustand neu maß (ein Zustand = ein A-B-B-A-Lauf).
  Lauf 1 und die beiden Teile `Z7x-*` sind ungültig, alle bleiben als Rohdaten liegen. Das Skript prüft seitdem am Ende jedes Teils, ob die Blase zum Zustand passt, und verwirft sonst
  den Teil. Lauf 3 (15:46–16:10) blieb ohne Verwerfen sauber und ist die Messung in der Tabelle. Die ungestörten Teile der Läufe 1 und 2 zeigen in dieselbe
  Richtung (A ≈ 1,4–1,5, B ≈ 0,75–0,85).
- **Nicht prüfbar:** Ein Teil, in dem die Blase mitten im Lauf zuging, wird nur erkannt, wenn sie am Ende noch zu ist. Für Z3–Z6 und Z8 stützen gleichmäßige Fenster
  (z. B. Z4, Z5) die Gültigkeit; auffällig unregelmäßig sind Z3-A2 (Fenster 6–10 um 2,4) und Z6-A1/A2. Das geht in die große Streuung von A ein und macht die Urteile
  in Z3 vorsichtiger, nicht großzügiger.
- **Z2** startet die App mit Temperatur-Item neu; die Zahlen dort sind „60 s nach Start“.
- Abweichung von der Karte: **Board nicht angeheftet** (siehe oben).

## Urteil

Regel (K5-Karte): `wirksam`, wenn d > 2·s mit s = √((s_A² + s_B²)/2); sonst `unwirksam`; `unklar` bei fehlendem Teil (n < 20) oder weniger als
10 Watt-Inhaltswechseln in allen A-Fenstern. Alle Teile sind vollständig (n = 20 je Modus), kein Urteil ist `unklar`.

**Einzelurteile**

- **L1, L2:** `bleibt (Nutzerwunsch)`. Gemessen wurde nur als Paket: GPU-Reiter (Z5, L6/L7/L10 mit) d 0,454 bei s 0,210, POWER-Reiter (Z6) d 0,830 bei s 0,296.
  Bei geschlossener Blase (Z1) ist die Ersparnis nicht nachweisbar (d 0,101, s 0,090, unwirksam), wie im Konzept erwartet.
- **L2b:** `wirksam` – gerechnet, nicht gemessen: `testPowerSamplerCallsUnderRest` (Test grün, `swift test` 967 Tests, 19 übersprungen, 0 Fehler) belegt 0 statt 1 Aufruf
  je Tick unter der Ruhebedingung. Einsparung = Ticks je 30 s × 0,91 ms (Konzept §1/§2.2), bei 1-s-Tick also etwa 27 ms je 30 s (nur bei ruhender Leistung:
  Watt- und Akku-Item aus, kein Energiereiter offen; in den Standardzuständen mit Watt-Item an wechselt L2b in keinem Zustand).
- **L3:** `wirksam` – einzeln: Z4, `top_laeufe` je 30 s, A 2,500, B 0,500, d 2,000, s 0,513. Einsparung **gerechnet aus Laufzahl × Direktmessung**:
  2,000 × 0,51 s = **1,02 s CPU je 30 s außerhalb des Headroom-Prozesses** (≈ 3,4 % eines Kerns). Nicht gemessen: der geschlossene Fall (900 s, nur mit
  `showEverything`), er ist funktional belegt (`testSystemStatsMaxAgeTable`).
- **L10:** `unwirksam` nach Regel – einzeln: Z1, `draw_watts` je 30 s, A 16,500, B 3,950, d 12,550, s 6,349 (2·s = 12,699). **Knapp:** d liegt 0,149 unter der Schwelle;
  in allen acht Zuständen sinkt `draw_watts` im Modus (d 5,500 bis 21,250), in Z4, Z6, Z7 über der Schwelle. Die Wirkung ist also vorhanden, aber in Z1 durch die
  Streuung von A (Std 7,884) nicht nach Regel belegt. In `cpu_s` ist von L10 in Z1 nichts zu sehen (Paket Z1: d 0,101, s 0,090).

**Paketurteile (`cpu_s`)**

| Paket | Maßnahmen | Urteil | d | s |
|---|---|---|---|---|
| Z1 | L7, L10 | unwirksam | 0,101 | 0,090 |
| Z2 | L5, L7, L10 | wirksam | 0,216 | 0,062 |
| Z3 | L6, L7, L10 | unwirksam | 0,388 | 0,329 |
| Z4 | L3, L6, L7, L10 | wirksam | 0,470 | 0,213 |
| Z5 | L6, L7, L10 | wirksam | 0,454 | 0,210 |
| Z6 | L6, L7, L10 | wirksam | 0,830 | 0,296 |
| Z7 | L4, L6 (nur `tickPressure`), L7, L10 | wirksam | 0,703 | 0,041 |
| Z8 | L6, L7, L10 | wirksam | 0,320 | 0,134 |

**Paket-Maßnahmen** (nie allein aus der Messung zurückgebaut):

- **L4:** Paket – Z7 (wirksam).
- **L5:** Paket – Z2 (wirksam).
- **L6:** Paket – Z3 (unwirksam), Z4, Z5, Z6, Z8 (wirksam). Kein Paket ist in allen seinen Zuständen `unwirksam`, also keine Rückfrage nötig.
- **L7:** Paket – Z1 (unwirksam), Z2, Z8 (wirksam). Der Takt des unberührten Boards (15 s) ist funktional belegt (`testAgentCadenceLightweight`, `BoardCadenceTests`,
  `testAgentTimerFollowsLightweight`), CPU nur als Paket.

**Ehrliche Aussagen:** (1) Bei geschlossener Blase bringt der Modus in Z1 keine nachweisbare CPU-Ersparnis, in Z2 mit Temperatur-Item schon. Der
Nutzen liegt bei offener Blase und beim Board. (2) L1/L2 sind nur im Paket sichtbar; sie bleiben als Nutzerwunsch. (3) Die Takte L5/L7 sind funktional belegt,
die Wirkung nur als Paket. (4) **Fern-Watt:** `QueryState.system` meldet `sample.watts` an einen beobachtenden Mac. Ruht die Leistung (L2b), sieht der andere Mac für diesen Mac keine Watt
(bekannte Einschränkung, bewusst ohne Änderung am Abfrageweg, steht im Hinweistext). Fern-Macs (`RemoteMonitor`) sind sonst nicht Teil des Modus und wurden nicht gemessen
(keine Fern-Macs aktiv).
(5) Die Messung stammt von einem Rechner mit Fremdlast und nicht angeheftetem Board; die Absolutwerte sind mit K0b nicht vergleichbar, die A/B-Richtung in
allen acht Zuständen ist einheitlich.

**Folge (L10):** Rückbau nach Regel (K5-Karte, „kein Code ohne Beleg“): Watt-Totzone 2 W im Modus entfernt (`Lightweight.wattsDeadband`, `Tuning.Light.wattsDeadband`, Hinweis-Satz, drei Tests); die Menüleiste nutzt in beiden Modi die Totzone 0,75 W wie zuvor. `swift test`: 964 Tests, 19 übersprungen, 0 Fehler. Rückbau ist ein Commit und lässt sich zurücknehmen, falls der Nutzer „Wattzahl springt seltener“ ausdrücklich als Wunsch behalten will (dann Abweichung von Konzept §4 vermerken).

## Ausgeliefert

Messung K5b, 2026-11-18 16:27–17:09, `scripts/k5-mlw1.sh k5b` (Labels `Z<n>-<A|B><1|2>-aus`), Release-Bau aus `c75b946` (nach K6a: ohne Zeichenzähler, ohne L10),
App frisch gestartet, 60 s gewartet. Gleiches Verfahren wie K5 (A-B-B-A in derselben Instanz, 10 Fenster zu 30 s je Teil), Einstellungen wie in K5 (Board nicht
angeheftet, Temperatur-Item aus). Das Skript prüfte am Ende jedes Teils die Blase; kein Teil wurde verworfen, alle Fensterzahlen passten (Z1: 0, Z4: 1).
Zahlen aus `scripts/auswerten-mlw1.sh docs/architektur/messung-mlw1 --urteil --endung -aus`. Kein neues Urteil, kein Rückbau aus K5b.

| Z | Zustand | A Mittel | A Median | A Max | A Std | B Mittel | B Median | B Max | B Std | d | s | ≈ % eines Kerns A → B |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Z1 | Blase zu, Standard | 0,129 | 0,130 | 0,180 | 0,022 | 0,109 | 0,100 | 0,180 | 0,024 | 0,020 | 0,023 | 0,43 → 0,36 |
| Z4 | Blase offen, CPU | 1,294 | 1,290 | 1,480 | 0,093 | 1,019 | 1,010 | 1,240 | 0,105 | 0,275 | 0,099 | 4,3 → 3,4 |

(`cpu_s` je 30 s, 20 Fenster je Modus. Nach der K5-Regel wäre Z1 `unwirksam` und Z4 `wirksam`; das ist nur Einordnung, kein Urteil.)

**`top`-Läufe je 30 s (Z4):** A 2,500 (Median 2,500, Max 3,0), B 0,500 (Median 0,500, Max 1,0), d 2,000, s 0,513; bei 0,51 s CPU je Lauf (Direktmessung, `## Tor`)
gerechnet 1,02 s je 30 s außerhalb des Prozesses, gleich wie in K5.

**Footprint (`phys_footprint`, MB; Mittel der Teilmittel, Max über alle Stichproben, je Teil 6 Stichproben):**

| Z | A Mittel | A Max | B Mittel | B Max |
|---|---|---|---|---|
| Z1 | 35,0 | 47,0 | 38,5 | 42,0 |
| Z4 | 111,8 | 122,0 | 96,8 | 115,0 |

Prozess-Höchstwert `phys_footprint_peak` (seit App-Start, keinem Teil zuordenbar): Z1 34–112 MB, Z4 113–126 MB.

**Vergleich mit K5 (instrumentiert, anderer Bau):** Z1 und Z4 liegen in beiden Modi **niedriger** (Z1 A 0,312 → 0,129, B 0,211 → 0,109; Z4 A 1,536 → 1,294, B 1,066 → 1,019).
Das Vorzeichen von d ist gleich (Z1 0,101 → 0,020, Z4 0,470 → 0,275), die Größe schrumpft: die K5-Zahlen enthielten Zähler und das Debug-Logging aus K0a sowie in Z1-A1 einen
Anlauf-Ausreißer (0,410); beides fällt hier weg. Ob die Abnahme der Ersparnis in Z4 (0,470 → 0,275) vom entfernten Zähler, von der Fremdlast oder von der Streuung kommt,
ist aus diesen Daten nicht trennbar. Die ehrliche Zahl für die Doku ist die aus K5b: Modus an spart bei offener Blase (CPU-Reiter) etwa 0,28 s von 1,29 s je 30 s
(≈ 21 %) und bei geschlossener Blase im Schnitt nichts, das sich von der Schwankung abhebt (0,02 s von 0,13 s). Absolutwerte sind mit K0b nicht vergleichbar
(Board nicht angeheftet, Fremdlast nicht kontrolliert).
