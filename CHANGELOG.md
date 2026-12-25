# Changelog

## 1.4.3 (2026-12-25)

**Compare a spike across six charts.** Click a point on a chart or choose **Hold latest**, then switch between RAM, CPU, GPU, Power, Temp and Fans. The selected time stays visible to the second while recording continues. Battery uses its own timeline.

- **Step through readings.** Use the arrows to check the samples before and after a spike. The controls and **Return to Live** remain available when the list is collapsed.
- **See what was recorded.** A missing sensor reading affects only its own chart. Recording gaps stay visible across charts. Historical program lists are read-only and use the closest eligible recording.
- **Work from the keyboard.** Use **⌘L** to hold or release a reading, **←** and **→** to step, **⌘1** through **⌘7** to select tabs in their current order and **Esc** to return to live readings. Open **?** for the shortcut guide.
- **Select a point directly.** The chart uses the position of the click, even when there was no prior hover. The memory guide shows an unavailable reading as a dash.
- **Improve test coverage.** Rendering checks now run separately from model tests so existing history cannot hide untested states.

**Installation** · Download `Headroom-1.4.3.dmg` for macOS 14 or later on Apple silicon. The image is ad hoc signed and has no Apple notarisation. See the [installation instructions](https://github.com/vrjo/headroom/blob/v1.4.3/README.md#installation) for the first launch and the upgrade warning for older fan helpers. The optional Charge Limit feature requires macOS 27 or later. A SHA-256 checksum is included below.

## 1.4.2 (2026-12-23)

- **Charge Limit safety & macOS 27 gating:** Restricts Charge Limit activation and helper installation to macOS 27+ (showing `Requires macOS 27` on older versions while keeping disable/restore reachable for existing installations). Separates helper updates from limit changes so updating Headroom never overwrites an active target (e.g. 80%) with the default 60%, locks the slider while restoring, and revalidates confirmed limits on external changes while Battery is open.
- **Hardened Quit & history protection:** Revalidates app protection on the main actor before executing notification-triggered Quit, falls back to graceful termination if a 30-second Force Quit confirmation expires, binds Quit All strictly to the reviewed snapshot of apps, and protects `pressure.json` and `history.json` against corruption and unresolved I/O errors.
- **Function & telemetry fixes:** Makes CPU rows expandable/collapsible alongside RAM, preserves menu bar temperature across transient single-sample misses via `SensorHold`, decouples shared history recording from CPU counter failures, renders `—` instead of `0%` for unavailable RAM/GPU memory readings, computes Battery Y-axis floor from the full visible slice with persisted restart/wake breaks, and plots expanded RAM detail charts by true timestamp with gap breaks.
- **Window stability, accessibility & defaults:** Removes transient row-count caps from unified resizing, clamps the floating window to the visible screen frame on page changes, surfaces macOS Login Item approval/error hints with a direct System Settings button, converts switches/segments/headers/rows to accessible controls with tooltips (including Quit), raises muted text contrast to WCAG AA (≥ 4.5:1), honors Reduce Motion for the hover preview, adds a Hover Preview on/off toggle (`Off–0.50 s`), and updates fresh-install spacing defaults (`Item spacing: 10 pt`, `Dot spacing: 2 pt`).
- **Packaging & Release CI:** Bundles the exact `LICENSE` (`MITNC-1.0`) inside `Headroom.app/Contents/Resources/` with DMG verification, uses full git history (`fetch-depth: 0`) for monotonic build numbers, validates tag-to-`VERSION` parity, runs CI tests with an isolated `CFFIXED_USER_HOME`, and provisions `notarytool` credentials cleanly from secrets.

## 1.4.1 (2026-12-23)

- **Vertical dot hover preview:** Hovering over the menu bar dots detaches them seamlessly onto aligned vertical 0–100% load axes underneath, with a subtle bar-and-dot hover highlight, bottom metric label (`RAM`, `CPU`, `GPU`), smooth opacity ramp in both directions, reverse retract animation on exit, and a configurable speed slider (`0.05 s–0.50 s`, default `0.10 s`) in Settings — without triggering background process scans.
- **Optically balanced menu bar spacing:** Measures gaps between visible edges, sizes readouts by digit class with a 5-second shrink hold to prevent jitter, and rounds status item length to backing pixels.
- **Smooth Settings reorder & native scrollbars:** Replaces hover-oscillating drag-and-drop with a direct drag gesture and static insertion line, adds native macOS scroll indicators with trailing content padding, and updates fresh-install defaults (order: Power, RAM, CPU, GPU, Battery, Temp, Fans; item spacing `7 pt`; dot spacing `2 pt`; battery history `3d`).
- **Honest chart states across all 7 tabs:** Permanently reserves axis space and gridlines, shows `Live · collecting first reading` / `Building history` on fresh start, hides numeric Y scales until known, never bridges restart gaps, and distinguishes `Not available on this Mac` from `Sensor not responding`.
- **Hardened & verified:** 236 automated unit tests; updated README with measured lightweight metrics and clean repository layout.

## 1.4.0 (2026-12-21)

### Highlights

- **Transparent Power breakdown & instant warm display:** Decomposes live SMC System power into a fixed System / Display Base row plus variable app-attributed watts weighted by measured CPU energy (`ri_energy_nj`) and active GPU share, summing cleanly to the actual System total. Expand any app row for raw measured CPU energy and per-subprocess GPU time.
- **Rootless Apple Silicon GPU process list:** Reads per-process GPU queue time directly from IOKit `AGXDeviceUserClient` without admin rights or `ioreg` subprocesses, gated strictly to visible GPU and Power tabs.
- **Unified app grouping & click-to-expand across RAM, CPU, GPU and Power:** Single process attribution pipeline resolving outermost `.app` bundles, responsible PIDs, parent chains, optional vendor merges, and plain-language macOS system roles (`WindowServer`, `kernel_task`, etc.).
- **Multi-metric chart hover inspection & Battery timeframe selector:** Hover or pin any timestamp on RAM, CPU, GPU and Power charts to inspect historical per-app rankings (with explicit gap views and a **Return to Live** pill). Switch the Battery chart directly between **12h**, **24h**, **3d** and **7d**.
- **Synced menu bar & tab ordering with Settings drag reorder:** Reorder menu bar items directly in Settings with immediate tab sync and a compact fan **Off** indicator.
- **Fail-safe cooling & 1-step optional helper onboarding:** Read-only fan telemetry with a thermal/RPM orientation curve on unsupported hardware, strictly fail-safe boost policy, and single-step helper setup with live reachability verification.
- **Ultra-lightweight & hardened:** Fixed Mach port leaks, monotonic CPU/runaway timing, PID-identity validation on quit and cache lookups, hidden-surface polling suspension, and 182 automated tests.

### Earlier unreleased work (included in 1.4.0)

- **Upgrade note for 1.3.x users:** Manual fan control, its privileged helper, recovery item, and RPM warning settings have been removed in favour of read-only fan telemetry and a thermal/RPM orientation curve. If you installed the previous fan helper on a 1.3.x build, remove it with that previous version before upgrading to 1.4.0.
- Keep read-only fan speeds in system history, even with the panel closed. Inspect individual samples, observed peaks and last running times in FANS.
- Move the optional fan readout to Menu Bar settings. It distinguishes stopped fans, partial readings and unavailable sensors.

## 1.3.7 (local, 2026-12-15)

- Keep RAM and compute together in one menu bar item with independent buttons. Other apps and the power readout stay outside the pair.

## 1.3.6 (local, 2026-12-15)

- Give RAM and compute their own menu bar buttons and click actions. The compute button opens CPU and shows the higher CPU or GPU load.

## 1.3.5 (local, 2026-12-14)

- Add an optional one-minute boost for the two fans on Mac17,9. The helper manages the timeout so closing the panel does not interrupt recovery.
- Route power mode changes through the same optional helper to avoid individual authentication prompts. Move the RPM warning slider to Settings.

## 1.3.4 (local, 2026-12-14)

- Open RAM on the left dot and CPU on the right. The right colour still reflects the busier of the two processors. Resolve clicks in screen coordinates.

## 1.3.3 (local, 2026-12-14)

- Add separate Quiet, Auto and High controls for mains and battery power. These select the macOS energy profile while the system keeps control of fan speeds.
- Separate the RPM warning threshold from energy mode selection.

## 1.3.2 (local, 2026-12-14)

- Anchor the panel to the visible group of icons and give all metric views the same height. On the test Mac, 1.3.1 varied by 92 points horizontally and 72 points in height.
- Open RAM with one click on the left dot or GPU on the right. Follow the tab order with horizontal swipes.
- Add a dedicated fan view, live speeds, an adjustable RPM warning threshold, quiet controls and an optional menu bar readout. macOS keeps control of cooling.

## 1.3.1 (local, 2026-12-14)

- Match tabs and the panel pointer to the visible menu bar items. Two continuously coloured dots cover RAM and combined CPU/GPU load.
- Use total CPU capacity for per-app readings, so one busy core on an 18-core Mac contributes about 5.6%.
- Move optional memory details below the RAM list and guard quit clicks when another row moves under the pointer.
- Keep a bounded battery history independent of the short system chart window.
- Limit icon storage and skip preparing hidden per-app graphs.

## 1.3.0 (unreleased)

### Safer quitting

- **"Quit all" keeps what you protected.** It used to close protected programs too and
  force them after six seconds. It also no longer touches the helpers and services of
  other programs — the confirmation had said "50 programs" beside a Dock showing 8 —
  and the extra app on the relaunch list is only reopened if it was running.
- **"Quit" asks every app in a row**, not just one. A vendor group with Word and Excel
  asked only one of them, and the second click then force-quit the other without it
  ever being asked.
- **Quitting a single process asks the app to quit** instead of sending a signal that
  ends an AppKit app on the spot, without a save dialog.
- **The second click expires.** After a polite request the next click force-quits — for
  half a minute, and only while the window stays open. Before, it stayed armed for
  days. Rows with root-owned parts now show the armed state too.
- **The list holds still under the pointer.** It re-sorted every three seconds, and
  twice after every quit, so a second click could land on a different program.
- Protected programs keep their protection when "Group by vendor" regroups them, the
  context menu no longer offers Quit for them, and neither does the pressure
  notification.

### Lighter

- **74 MB → about 27 MB.** The menu bar kept up to a thousand rendered images per readout,
  and every one held its bitmap; they are drawn on change now.
- **The window really closes.** Closing it never reached the model on macOS 26, so after
  the first open the app stayed in "window open" mode for the rest of the session:
  scans every 3 s, `top` in the background, detailed sensor reads.
- `top` runs every five minutes with the window closed instead of every scan; the
  temperature is not read at all while its menu bar item is off; the history file
  holds the programs the list can show instead of ~300 background services, and is
  written off the main thread.
- The charge helper no longer wakes twice a minute on battery or with the limit off.

### Correct numbers

- The CPU list no longer shows 0 % for every program right after opening, and
  `kernel_task` is back in it.
- Clock speeds on M1–M3 were 1000× too high; the table unit is now read from the data.
- The battery colour and status follow the measured current: an adapter too small for
  the load shows "Battery assisting" and amber, not "Charging" and green.
- A growth step — a large document opened, a tab finished loading — is no longer
  reported as a memory leak; leaks need steady growth.
- A held moment in time travel stays where it was clicked instead of drifting forward,
  and the header no longer mixes values from then and now.
- Trend labels say how far they really look back; the first CPU sample after launch is
  no longer a fabricated zero; a clock set back no longer freezes the charts.

### Charge limit

- **The battery view says when the limit is not applied yet.** The new helper limits
  only after it has proven, at the charging current, that the gate stops charging.
  Until then the line reads *Not limiting yet*, instead of promising a limit.
- Cancelling the password prompt when removing the helper no longer leaves the limit
  switched off; cancelling setup is no longer shown as an error; the app no longer
  freezes while the password dialog is open.
- Only Headroom itself may talk to the helper — checked against the connecting
  process's audit token. At a limit of 100 % the gate stays open during sleep.
- An interrupted key search no longer replaces the last complete result, and pulling
  the cable during the search no longer counts as a finding.

### Interface

- Light menu bars: the watt and temperature figures follow the menu bar's text colour,
  and the traffic-light colours have darker variants there.
- Settings and the explanation page share one header, and their switches no longer
  carry the pressure colour — controls are not state.
- Program bars are fill levels in a common track; chart scales stay readable over the
  curve; the window never grows past the bottom of the screen.
- The explanation page uses this Mac's own memory figures; ⌘, opens Settings inside
  the window; VoiceOver can switch views and reads switches as switches.
- Notifications: the switch asks for permission when you turn it on, and says so when
  macOS refuses.

### Build

- The release workflow could not run since August (a `secrets` condition GitHub
  rejects); fixed, and it now runs the tests. Two closures that only newer Swift
  compilers accept were rewritten.
- The version comes from the `VERSION` file instead of a fixed 1.0.0.

- **The charge limit view is down to what it decides**: the slider with a single line
  saying what is happening right now — *Holding at 80 %*, *Charging to 80 % — about
  1:23 h*, *Above 80 % — the Mac does not charge; the level falls only through use* —
  and the one-off full charge. Before, four rows of controls sat on top of each other,
  each with two or three lines of standing explanation that read the same in every
  state. What is permanently true about the limit now has one place, *How does the
  charge limit work?* on the explanation page, where it is read once instead of at
  every glance.
- **The charge gate proves itself.** Whether charging really stops was measured once,
  when the helper started — which is almost never a moment when the Mac is charging, so
  the answer usually stayed "not proven" until someone pressed a button. The helper now
  waits for the next charge and measures then, by itself, once per time you plug in.
  An already installed helper keeps working exactly as before and keeps every control;
  Settings offers the newer one, and until you take it up, the gate line says plainly
  that the check is yours to press.
- **Removing the helper, the gate check and the adapter key search moved to Settings**,
  the two diagnostics folded away under *Advanced diagnostics*. They are answers to
  look up, not decisions to make; the last search result now survives a restart of the
  app instead of appearing only right after a search.
- **No scroll bars.** They said nothing the content did not already show, and on a Mac
  set to display them permanently, a grey bar stood beside every view.

## 1.2.0 — Power, and three dots

- **Three dots in the menu bar** instead of one: memory, processor, graphics, in the
  order the window's switch uses. Clicking a dot opens that view; clicking the same
  one again closes it. The window does not move when you switch — the bubble's arrow
  slides along the menu bar instead.
- The processor and graphics dots show **load**, not warnings: green below 60 %,
  amber to 85 %, red above, with a five-point hysteresis so a load hovering at a
  threshold does not flicker. The memory dot keeps its old meaning. Thermal state is
  no longer folded into the menu bar; it stays behind the curves in the window.
- **A power view.** System draw in watts over the same time axis, plus power,
  voltage, current, battery and adapter — read from the system management
  controller, the same source Stats and iStat Menus use, with no administrator
  rights and nothing estimated. Which key means what was verified against voltage
  times current before anything was wired up.
- **A watt readout in the menu bar**: what the adapter delivers on top, what the
  system draws below, both in plain white. The figure only changes once the reading is
  more than 0.75 W away from it, so it does not flicker.
- **A battery percentage** beside it, as plain text rather than a second battery
  symbol next to the system's own. It carries the colour, so the state is stated in one
  place: green while charge holds or rises, amber once the battery has been covering
  the load for ten seconds straight — which happens on mains too, whenever the draw
  exceeds what the adapter can supply — and red below 20 %.
- Menu bar type is the system's own interface font, the one the clock uses, sized
  against it: the percentage matches the system's battery figure exactly, and the watt
  lines sit slightly larger than the equivalent readout in Stats.
- Menu bar items are exactly as wide as what they draw. Nothing is padded out to a
  worst-case width, so there is no empty click area beside a figure, and both readouts
  sit on the same optical centre as the system's own items.
- Each dot and the watt readout can be switched off in Settings. The last remaining
  one is locked — a menu-bar-only program without a menu bar item cannot be reached.
- **Everything is measured once a second** now, not every four. It costs less than
  the old four-second tick did: the graphics query was rebuilt to read one key
  instead of the driver's entire property tree, which took 6.8 ms per call.
- **A link to Activity Monitor** in the corner of the window, opening it on the tab
  that matches the view: memory, processor or energy. There is none in the graphics
  view — Activity Monitor has no GPU tab, and a button that quietly went somewhere
  else would be worse than no button.
- **Battery is its own view now**, separate from power: the percentage in the menu bar
  opens charge, capacity, health, cycles and the adapter, the watt readout opens draw,
  voltage and current. Clicking from one to the other switches between them instead of
  closing the window.
- Fixed a crash when dragging the window taller. The window took its size from SwiftUI,
  which resizes it from inside its own layout pass and across several frames; a drag
  changes the height far faster than that settles, and the passes piled up until the
  stack gave out. The window now measures itself, once per change.
- No power figure per program, and none per processor or graphics unit on Apple
  silicon — macOS publishes neither. The window says so instead of guessing.
- Fixed: *Quit all* counted and terminated every process group rather than the ones
  on screen. The confirmation offered to quit 307 programs beside a list of 22.
  Nothing outside your own account was ever reachable, but the button now touches
  exactly what the list shows.
- History from 1.0.0 and 1.1.0 stays readable; the power curve simply starts where
  the measurements do.

## 1.1.0 — CPU and GPU

- A three-way switch at the top of the window: RAM, CPU, GPU. All three share the
  same time axis, history window, chart and design.
- **CPU**: total usage and 1-minute load, P/E core split on Apple Silicon, and a
  per-program list sorted by processor share — computed from the same
  `proc_pid_rusage` call the app already makes for memory, so it adds no syscalls.
  Programs holding a full core for three minutes without pause are flagged as
  runaways, the CPU counterpart to the memory leak radar.
- **GPU**: device, renderer and tiler utilisation plus driver memory, read from the
  graphics driver's own `PerformanceStatistics`. Deliberately no per-program list —
  macOS only exposes that through private interfaces, and a guessed list would be
  worse than none. The panel says so.
- CPU and GPU state colours come from the system's thermal state; the menu bar dot
  now shows the worse of memory pressure and thermal state.
- History files from 1.0.0 remain readable; the new curves simply start at zero.


## 1.0.0 — first release

The first public build. Everything below is new.

### Memory

- Menu bar dot driven by `kern.memorystatus_vm_pressure_level`, the value macOS
  itself uses — green, amber, red.
- Chart showing memory pressure and memory used on one scale, 15 minutes to 4 hours,
  surviving restarts.
- Full breakdown matching Activity Monitor to within sampling noise, including the two
  traps most reimplementations fall into: 1024-based units labelled "GB", and
  *Memory Used* being `total − free − file-backed`.
- Swap size and, more usefully, swap *activity* in MB/s.

### Programs

- Helper processes grouped under their app through a four-stage cascade — outermost
  `.app` bundle, macOS responsibility mapping, parent chain, executable name — with no
  hardcoded app names anywhere.
- Optional grouping by developer signature (Team ID).
- Apple background services filtered out by path plus activation policy, so the list
  shows programs rather than daemons.
- Quit a group or a single process; hold ⌥ to force quit; mark programs as protected.
- Quit-all with an in-window confirmation.

### History

- Leak radar: linear regression over each program's history flags steady growth.
- Time travel: hover the chart to see the program list as it stood at that moment,
  including programs that have since quit. Click to hold.
- Jump attribution: when one program caused a step change, it is named.

### Interface

- Single dark surface with a strict colour rule — state, quantity, warning, one colour
  each.
- Resizable program list, bounded by actual content.
- Floating "keep on top" window without system chrome.
- Settings and explanation pages in the app's own visual language.

### Footprint

- 1.7 MB download, ~21 MB resident, 0.05 % CPU with the window closed.
- No background daemon, no helper process, no third-party dependencies.
- No networking code of any kind.
