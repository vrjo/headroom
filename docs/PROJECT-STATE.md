# Project state — Headroom RAM Management

Handover document. Written for a second session working on the same folder in an
architect/review role, and for anyone picking the project up cold.

**Status as of the 1.2 work.** Everything described here is built, running and
pushed. Nothing is uncommitted.

---

## 1. What this is

A macOS menu bar app: a coloured dot showing memory pressure, and a popover with
RAM / CPU / GPU views, a per-program list, memory-leak detection and the ability to
scrub back through history.

- **Language of the app UI: English.** Every user-facing string.
- **Language of code comments and this doc: German.** Deliberate — the owner reads
  German; the comments carry the *why*, not the *what*.
- Swift 5.9 minimum (declared in `Package.swift`), macOS 14+, no dependencies,
  no Xcode required (`./build.sh` uses Command Line Tools).

## 2. Where things live

| | |
|---|---|
| Source | `Sources/Headroom/` — 19 files, ~5900 lines |
| Build | `./build.sh` → `Headroom.app` (env `VERSION`, default 1.0.0) |
| Package | `./package.sh` → `dist/Headroom-<version>.dmg` |
| Icon | `assets/icon.png` (owner's artwork) → `assets/Headroom.icns` via `assets/MakeIcon.swift` |
| DMG background | `assets/dmg-background.png` (1200×800 @144dpi) |
| Repo | `github.com/vrjo/headroom` — **private** |
| Tap | `github.com/vrjo/homebrew-tap` — **public** |
| Release | `v1.0.0` with DMG + SHA256, built by CI |
| CI | `.github/workflows/release.yml` — builds and attaches on `v*` tag |
| User data | `~/Library/Application Support/Headroom/` — three JSON files |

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
| `Timeline.swift` | Fine-grained in-memory+disk snapshots for time travel, jump attribution |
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
  `sizingOptions = [.preferredContentSize]` makes SwiftUI resize the window from inside
  the layout pass; with an animation running that pass re-enters itself until the stack
  is gone. Three crashes before the stack trace pointed there.

### Measurement discipline

- **Measure a call the way the app makes it.** A tight loop keeps the IORegistry warm
  and reported 1.3 ms for a call that costs 5.6 ms cold. That warm figure sat in this
  document as "1.55 ms" and was never what the app paid.
- **`proc_pid_rusage` times are mach units, not nanoseconds.** On Apple silicon the
  clock ticks at 24 MHz; dividing by 1e9 understates CPU time 41-fold. The app converts
  through `mach_timebase_info` — a throwaway measuring tool did not, and reported a
  busy-loop at 2.4 %.

### Colour discipline

**Three roles, one colour each.** State = traffic-light colour. Quantity = neutral
white at graded opacity. Warning = one amber. Colour that carries no meaning is noise.

Consequence, found late: **the CPU/GPU curve is white with thermal bands behind it**,
because its height is a quantity while its state is temperature — two dimensions. Only
the RAM curve is stroked in traffic-light colours, because there height *is* the state.

### Layout stability

- **All three metric views share one code path**, one section header, one hint row and
  one region height (computed from the RAM list). Any view that gets its own branch
  will drift and the window will resize on switch — this happened twice.
- **Rows are pinned to `rowHeight = 34`** in both live and historical form, so the bars
  never change height.
- **Bars never change width or height on hover**; only the *right end* of the gradient
  brightens. Brightening the left end makes the bar look longer.
- **`NSHostingController.sizingOptions = [.preferredContentSize]`** on both the popover
  and the floating panel — without it the popover keeps its first size and leaves an
  empty band above the content.
- **The resize grabber measures in `.global` coordinates** and tells `FloatingWindow`
  when it is dragging. Both prevent feedback loops (the grabber moves as a result of
  its own drag; window resizes look like user drags).

### Safety

- **Historical rows have no quit button.** Their PIDs are stale and PIDs get reused.
- **Graceful quit asks only the lead process**, which tears down its own helpers.
  Killing helpers in parallel can destroy a save dialog in progress.
- **Group totals are upper bounds** — shared memory is counted more than once. The app
  says so rather than pretending otherwise.
- **"Quit all" acts only on the rows that are visible.** It used to run over the full
  group set; once system processes entered the model that meant 307 background agents
  behind a confirmation that said 22. Nothing foreign was ever at risk — `killable` is
  true only for one's own processes — but a button must not touch what nobody sees.

### Honesty as a feature

- **No per-tab browser memory** and **no per-process GPU** — macOS exposes neither
  publicly. Both are stated in the UI instead of being guessed.
- The app contains **no networking code at all**. `grep -r URLSession Sources/` returns
  nothing, and that claim is in the README.

## 4. Performance envelope

Measured, not estimated. Regressions here matter.

| | |
|---|---|
| CPU, window closed | 0.427 % (one-second tick; temperature and clocks every third) |
| Memory | 27.9 MB physical footprint |
| Process scan | 4 ms, every 30 s closed / 3 s open |
| Graphics query | 0.28 ms (was 6.8 ms before the lean read) |
| SMC, three keys | 0.91 ms |
| Download | 3.2 MB |

How it stays there: no charting library (single `Canvas` pass), **no `TimelineView`
anywhere** (continuous animation was removed on purpose), icons redrawn once at 20 pt
(worth 20 MB), scans every 30 s closed / 3 s open, GPU query 1.55 ms every 4 s, menu
bar dot observes only the level.

## 5. Known open items

1. **No screenshots in the README** — the most visible gap. System Events steals focus
   and the transient window closes before the shot; a CGEvent-based clicker that does
   not activate works, and lives in this session's scratchpad rather than the repo.
2. **Repo is private**, so `brew install --cask vrjo/tap/headroom` 404s for everyone.
   One command fixes it: `gh repo edit vrjo/headroom --visibility public --accept-visibility-change-consequences`.
3. **Neither v1.1.0 nor v1.2.0 released.** Both are on `main`, no tag is cut.
   `build.sh` still defaults to `VERSION=1.0.0`.
4. **Not notarised.** `package.sh` and the workflow already support it end-to-end; it
   only needs `SIGN_IDENTITY` + `NOTARY_PROFILE` (Apple Developer Program, $99/yr).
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
