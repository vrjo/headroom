# Project state — Headroom RAM Management

Handover document. Written for a second session working on the same folder in an
architect/review role, and for anyone picking the project up cold.

**Status as of the 1.3 work (2026-10-11).** The audit of 2026-10-10
(`docs/AUDIT-2026-10-10.md`) and its plan (`docs/PLAN-FIXES.md`) are implemented in the
working tree. 1.3.0 is not tagged; the release workflow was broken since 2026-08-15 and
is repaired but has not run yet.

---

## 1. What this is

A macOS menu bar app: a coloured dot showing memory pressure, and a popover with
RAM / CPU / GPU views, a per-program list and memory-leak detection.

- **Language of the app UI: English.** Every user-facing string.
- **Language of code comments and this doc: German.** Deliberate — the owner reads
  German; the comments carry the *why*, not the *what*.
- Swift 5.9 minimum (declared in `Package.swift`), macOS 14+, no dependencies,
  no Xcode required (`./build.sh` uses Command Line Tools).

## 2. Where things live

| | |
|---|---|
| Source | `Sources/Headroom/` (26 files), `Sources/HeadroomChargeDaemon/` (4), `Sources/ChargeLimitShared/` (1) — about 12,000 lines |
| Tests | `Tests/HeadroomTests/` — `swift test`; snapshot renderer opt-in, see `SnapshotTests.swift` |
| Version | `VERSION` — read by `build.sh` and `package.sh` |
| Build | `./build.sh` → `Headroom.app` (env `VERSION`, default 1.0.0) |
| Package | `./package.sh` → `dist/Headroom-<version>.dmg` |
| Icon | `assets/icon.png` (owner's artwork) → `assets/Headroom.icns` via `assets/MakeIcon.swift` |
| DMG background | `assets/dmg-background.png` (1200×800 @144dpi) |
| Repo | `github.com/vrjo/headroom` — **private** |
| Tap | `github.com/vrjo/homebrew-tap` — **public** |
| Release | `v1.0.0` with DMG + SHA256, built by CI |
| CI | `.github/workflows/release.yml` — builds and attaches on `v*` tag |
| User data | `~/Library/Application Support/Headroom/` — two JSON files (`pressure.json`, `history.json`) plus a log |

### Source map

| File | Responsibility |
|---|---|
| `HeadroomApp.swift` | `NSStatusItem`, menu bar dot, click routing |
| `TransientPanel.swift` | The bubble window that replaced `NSPopover`: own shape, own close conditions |
| `MonitorModel.swift` | The single `@MainActor` model. Timers, settings, persistence, metric switching |
| `MemorySampler.swift` | `host_statistics64`, `MemorySample` (also carries CPU/GPU/thermal), `ByteFormat` |
| `SystemSamplers.swift` | `CPUSampler` (host_processor_info, P/E split), `GPUSampler` (IORegistry) |
| `SMCReading.swift` | Read-only SMC access, shared by the power and thermal samplers |
| `PowerSampler.swift` | SMC: system, adapter and battery watts, voltage, current |
| `ThermalSampler.swift` | SMC: hottest core (`TCMz`) and hottest of 18 graphics sensors |
| `FrequencySampler.swift` | IOReport: average clock per cluster — the one private interface |
| `BatterySampler.swift` | IOPS notifications plus `AppleSmartBattery` |
| `MenuBarController.swift` | Both status items, click zones, fallback menu, arrow anchors |
| `Bands.swift` | `Tuning` constants, load bands, watt deadband — no dependencies, testable alone |
| `ProcessScanner.swift` | Process enumeration, grouping cascade, per-process CPU/RAM, terminate |
| `LeakRadar.swift` | Per-group history on disk (1/min), linear regression, leak verdicts |
| `NebulaView.swift` | The whole main surface: header, chart, list, GPU panel, footer |
| `SettingsView.swift`, `ExplanationView.swift`, `SharedViews.swift`, `PopoverView.swift`, `FloatingWindow.swift`, `Notifier.swift` | as named |

## 3. Decisions that must not be silently reverted

These were each found the hard way. Re-breaking any of them reintroduces a bug the
owner already noticed once.

### Measurement correctness

- **Activity Monitor counts in 1024-based units and still writes "GB".** Counting in
  1000s puts every value 7 % off.
- **"Memory Used" is `total − free − file-backed`** — *not* app + wired + compressed,
  which is ~0.8 GiB short.
- **Process enumeration uses `KERN_PROC_ALL`, not `proc_pidinfo`.** The latter refuses
  foreign processes (WindowServer runs as uid 88), which silently dropped every system
  process.
- **`top` needs two rounds for CPU.** The first round averages since boot. It is called
  with `-l 2` on a background queue; a synchronous call would freeze the UI for ~1.5 s.

### Layout and animation

- **In a self-sizing window, never animate a change that alters the content height.**
  This includes the metric switch: it is assigned without `withAnimation`.
- **SwiftUI never resizes the window itself.** Both panels use
  `sizingOptions = [.intrinsicContentSize]` and set their own size, once per trigger,
  outside any layout pass (`watchContentSize`). `.preferredContentSize` let SwiftUI
  resize from inside the layout pass and caused seven Auto Layout crashes. Every state
  that changes the height must be in the model and in both watch lists — the Quit-all
  confirmation was local `@State` once and sat clipped until the next scan.
- **The window never grows past the screen.** `MonitorModel.screenListCeiling` caps the
  list; the list gives way, not the footer.

### Measurement discipline

- **Measure a call the way the app makes it.** A tight loop keeps the IORegistry warm
  and reported 1.3 ms for a call that costs 5.6 ms cold. That warm figure sat in this
  document as "1.55 ms" and was never what the app paid.
- **`proc_pid_rusage` times are mach units, not nanoseconds.** On Apple silicon the
  clock ticks at 24 MHz; dividing by 1e9 understates CPU time 41-fold. The app converts
  through `mach_timebase_info` — a throwaway measuring tool did not, and reported a
  busy-loop at 2.4 %.
- Lightweight mode (off by default) never lengthens the one-second menu-bar beat and
  never stops the GPU reading (compute dot = max(CPU, GPU)); it only stops recording
  GPU/power history and slows what the measurement in `messung-mlw1.md` justified.

### Colour discipline

**Three roles, one colour each.** State = traffic-light colour. Quantity = neutral
white at graded opacity. Warning = one amber. Colour that carries no meaning is noise.

Consequence, found late: **the CPU/GPU curve is white with thermal bands behind it**,
because its height is a quantity while its state is temperature — two dimensions. Only
the RAM curve is stroked in traffic-light colours, because there height *is* the state.

- **Menu bar dots flow, they do not step** (M-F1). Colour comes from `LoadColor` (OKLab between
  the three traffic-light anchors at 0 / 0.6 / 1.0) in 32 steps with hysteresis
  (`LoadStepTracker`: small changes need 3 equal ticks, a jump of more than 1.5 steps needs 2 ticks in the same direction). Mixing in RGB turns green-to-red muddy brown. Bright green means idle,
  bright red means full — nothing else. `Band.level` stays for notifications only.
- **Two dots by default: memory on the left, compute = max(CPU, GPU) on the right** (owner
  decision 2026-11-15). Memory turns red only through
  pressure, never through occupancy alone (100 % used = 0.8). "Three dots" keeps CPU, GPU and
  memory separate.
- **Chip temperature in the menu bar is off by default**, and existing installs were switched off
  once (`MenuBarDefaults.migrate`, key `migratedTemperatureOff`). Turning it back on sticks.

### Layout stability

- **All three metric views share one code path**, one section header, one hint row and
  one region height (computed from the RAM list). Any view that gets its own branch
  will drift and the window will resize on switch — this happened twice.
- **Rows are pinned to `rowHeight = 34`**, so the bars never change height.
- **Bars never change width or height on hover**; only the *right end* of the gradient
  brightens. Brightening the left end makes the bar look longer.
- **The resize grabber measures in `.global` coordinates** and tells `FloatingWindow`
  when it is dragging. Both prevent feedback loops (the grabber moves as a result of
  its own drag; window resizes look like user drags).

### Safety

- **Historical rows have no quit button.** Their PIDs are stale and PIDs get reused.
- **Graceful quit asks apps, never helpers.** Every independent app in a row (its parent
  is not in the same row) gets `NSRunningApplication.terminate()`; helpers are left to
  their app. Killing helpers in parallel can destroy a save dialog in progress. A
  single process is asked the same way — `SIGTERM` kills an AppKit app without a save
  dialog, so it is only for processes without a user interface.
- **Force-quit arming expires** after 30 s and when the window closes. A click hours
  later must not be a SIGKILL.
- **The list does not re-sort under the pointer.** While the pointer is inside it, the
  order is frozen; a second click must hit the program the first one hit.
- **Group totals are upper bounds** — shared memory is counted more than once. The app
  says so rather than pretending otherwise.
- **"Quit all" closes every program** (owner decision, 5d742a3) — Apple's included —
  but never the system's own interface (Dock, Finder, Control Center …), never
  helpers or XPC services, never Apple agents from system paths and never what the
  user protected. What is still open after six seconds is forced. Headroom reopens
  itself, and the owner's extra relaunch list only reopens what was running.

### Honesty as a feature

- **No per-tab browser memory** and **no per-process GPU** — macOS exposes neither
  publicly. Both are stated in the UI instead of being guessed.
- The app contains **no networking code at all**. `grep -r URLSession Sources/` returns
  nothing, and that claim is in the README. Headroom sends nothing to any server. Remote
  (off unless you switch a Mac on) starts `/usr/bin/ssh` to read figures from that Mac,
  and your other Macs can read this Mac's figures the same way with `headroom-query`.

## 4. Performance envelope

Measured, not estimated. Regressions here matter.

| | |
|---|---|
| CPU, window closed | 0.67 % over 90 s, measured 2026-10-11 with the Mac under full load (load average 9.5); 0.43 % in 1.2 on an idle Mac |
| Memory | 25–29 MB physical footprint over 10 min (74 MB before the menu bar image caches went) |
| Idle wakeups | 272 in the first 10 min after launch |
| Process scan | 4 ms, every 30 s closed / 3 s open |
| `top` for system processes | 0.51 s CPU per run (measured); every 10 s open, every 5 min closed, only when shown; Lightweight: every 60 s open / 15 min closed |
| Lightweight mode | Mode off → on, mean CPU per 30 s: Z1 (window closed) 0.129 → 0.109 s (within noise: d 0.020, s 0.023), Z4 (CPU view open) 1.294 → 1.019 s (d 0.275, s 0.099). Maximum sampled footprint: Z1 47 → 42 MB, Z4 122 → 115 MB; mean footprint Z1 35.0 → 38.5 MB, Z4 111.8 → 96.8 MB, 6 samples per part, so no proven memory effect; measured with other conditions (board not pinned, other load) than the 25–29 MB row, not comparable (20 windows of 30 s per mode, see [docs/architektur/messung-mlw1.md](architektur/messung-mlw1.md#ausgeliefert)). |
| Graphics query | 0.28 ms (was 6.8 ms before the lean read) |
| SMC, three keys | 0.91 ms |
| Download | about 3.7 MB |

How it stays there: no charting library (single `Canvas` pass), **no `TimelineView`
anywhere** (continuous animation was removed on purpose), icons redrawn once at 20 pt
(worth 20 MB), scans every 30 s closed / 3 s open, GPU query 1.55 ms every 4 s, menu
bar dot observes only the level.

## 5. Known open items

1. **No screenshots in the README** — the most visible gap. `SnapshotTests` now renders
   every view headlessly (see its header for the command); the images still have to be
   chosen and added.
2. **Repo is private**, so `brew install --cask vrjo/tap/headroom` 404s for everyone.
   One command fixes it: `gh repo edit vrjo/headroom --visibility public --accept-visibility-change-consequences`.
3. **Neither 1.1, 1.2 nor 1.3 released.** No tag is cut. Before the first tag, run the
   workflow once by hand (`gh workflow run release.yml --ref main`): it is the first
   build of all of this on the CI toolchain.
4. **Not notarised.** `package.sh` supports it, the workflow does not yet: a notarytool
   keychain profile only exists on the machine that created it. The runner would need
   `xcrun notarytool store-credentials` from secrets (Apple ID or API key) first, plus an
   Apple Developer Program membership ($99/yr).
6. **The charge helper on this Mac is version 6.** Version 7 (this tree) is offered in
   Settings → Charge limit → Update and needs the administrator password. It limits only
   after the gate has been proven at the charging current; this Mac's configuration says
   `gateVerified: false`, so after the update the limit starts working at the first
   charge whose check passes, and the battery view says so until then.
5. **CI runs on private repo minutes** — macOS runners bill at 10×. Two runs so far.

## 6. Working agreements from this session

- **Measure, don't assume.** Nearly every bug in this project was found by running
  something headless and comparing against the real system — the Activity Monitor
  parity, the icon alpha, the CPU parity, the `top` two-round behaviour. Claims in the
  README are backed by numbers taken on this machine.
- **CI caught a bug local builds could not.** Swift 6.3 accepts trailing commas in
  argument lists; Swift 5.9 does not. A green local build is not proof.
- **The owner reviews visually and reports precisely** ("RAM↔CPU is fine, only GPU
  jumps"). Those reports have repeatedly pinpointed the exact cause — take them
  literally.
- **Prefer removing over adding.** Tooltips, the second row per program, three of five
  surfaces, the search field and the animated background were all deleted after being
  built, and the app is better for each removal.
