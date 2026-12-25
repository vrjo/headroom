<div align="center">

<img src="assets/preview.png" width="112" alt="Headroom icon">

# Headroom

**A native menu bar monitor for Apple silicon. Track memory pressure, CPU, GPU, power, battery, temperatures and fans.**

[![Download](https://img.shields.io/github/v/release/vrjo/headroom?label=Download&style=for-the-badge&color=2ec27e)](../../releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14%2B-black?style=for-the-badge&logo=apple)](#requirements)
[![App Size](https://img.shields.io/badge/App-8.5%20MB-blue?style=for-the-badge)](../../releases/latest)
[![License](https://img.shields.io/badge/License-MITNC--1.0-blue?style=for-the-badge)](LICENSE)

Native Swift · No third-party dependencies · Local history · No network access

[Overview](#overview) · [Lightweight by Design](#lightweight-by-design) · [Features](#features) · [Compare a spike](#time-scrubbing-across-history) · [Installation](#installation) · [Data Sources](#where-the-numbers-come-from) · [FAQ](#faq)

<br>

<img src="assets/screenshots/hero.png" width="900" alt="Headroom showing RAM, Power and Battery views side by side">

</div>

---

## Overview

Headroom shows what your Mac is doing now and what happened when it slowed down. It reads macOS and hardware counters directly, groups related processes by app and keeps the history on your Mac.

**New in [1.4.3](https://github.com/vrjo/headroom/releases/tag/v1.4.3)** · Click a CPU spike, then switch to RAM, GPU, Power, Temp or Fans. The selected time stays put while recording continues. Use **←** and **→** to see what happened just before and after the spike, then press **Esc** to return to live readings.

---

## Lightweight by Design

Written in native Swift with zero third-party dependencies and no background monitoring daemon. When the window is closed, polling is limited to lightweight hardware counters and 30 s process scans.

| Metric | Measurement |
|---|---|
| App bundle size (1.4.3) | **8.5 MB** (5.8 MB executable) |
| Memory footprint, idle (`phys_footprint`) | **~37 MB** |
| CPU usage, window closed | **0.2%** |
| Wakeups, window closed | **< 1 every 2 seconds** |
| Background monitoring helpers | **0** |
| Third-party dependencies | **0** |
| Continuous background animation | **None** |
| Network requests | **0** (no networking code) |

*Idle memory, CPU and wakeups were measured with the window closed on version 1.4.2. These figures vary with hardware, running processes and previously opened views. The bundle size is for the 1.4.3 release, in decimal MB.*

How Headroom stays light:

- **No charting library:** Every chart renders directly in a single `Canvas` pass instead of instantiating a view hierarchy per data point.
- **No idle animation loops:** The interface has zero continuous background timers or 60 fps shaders. Hover animations run only during the brief drop/retract transition (default 0.10 s) and release their window completely when dismissed.
- **Downsampled app icons:** App icons are redrawn once at 20 pt and the large originals are discarded immediately.
- **Targeted IORegistry reads:** Reading only the single required driver key takes ~0.28 ms instead of constructing full property dictionaries.
- **Separated scan cadences:** Full process scans run every 30 s with the window closed (every 3 s while open). The 1-second tick reads lightweight hardware counters only.
- **Deadbanded menu bar redraws:** Dot colors update only across band thresholds with hysteresis, watt readouts apply a 0.75 W deadband, and digit-class width stabilization grows immediately while shrinking only after a 5-second hold so neighboring items never jitter.

---

## Features

### Memory Pressure, App Grouping & Leak Detection

<p align="center">
  <img src="assets/screenshots/ram.png" width="340" alt="Headroom RAM view showing Pressure and Used curves with grouped apps">
</p>

- **Two curves, one scale:** Memory *pressure* (wired and compressed memory) and memory *used* are plotted together over 15 minutes to 4 hours. Seeing the gap between occupied memory and actual pressure makes it obvious when your Mac is healthy versus genuinely strained.
- **System pressure alerts:** Reads macOS's normal, warning and critical pressure states directly from `kern.memorystatus_vm_pressure_level` while tracking wired and compressed memory separately.
- **Apps, not processes:** Multi-process apps spawn dozens of helpers. Headroom groups them automatically without hardcoded app lists by walking to the outermost `.app` bundle, falling back to macOS's responsibility mapping and the parent chain. Expand any app row in RAM, CPU, GPU or Power to inspect its individual subprocesses.
- **Memory leak detection:** Every program's history is evaluated via linear regression. Programs that grow *steadily* rather than fluctuate are flagged (for example, *743 MB -> 1.03 GB in 3 h*).
- **Two-stage quit & Quit all:** Quit an entire app group or an individual helper. The first click asks every app in the row politely so save dialogs can appear; clicking again within 30 seconds force-quits (or hold `Option` to force on the first click). The list stays stationary while the pointer is inside it, and protected apps are guarded against accidental clicks. **Quit all** closes every unprotected program and forces anything still open after six seconds while leaving Finder, the Dock and system UI untouched.
- **Direct jump to macOS Activity Monitor:** One click opens the matching tab (Memory, CPU or Energy) when you want the full system process tree; intentionally omitted in the GPU view where no matching tab exists.

---

### Time Scrubbing Across History

<p align="center">
  <img src="assets/time-scrubbing.gif" width="340" alt="RAM history with program rankings changing as the selected time moves">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshots/ram-history.png" width="340" alt="A held RAM reading with its historical program list and Return to Live button">
</p>

*The images above show the earlier RAM view. In 1.4.3 the history controls sit beside the section heading and remain visible when the list is collapsed.*

- **Find a spike.** Hover over a chart to preview a reading. Click a point to hold its time, or choose **Hold latest**. Recording continues while you look back.
- **Compare the same moment.** Switch between RAM, CPU, GPU, Power, Temp and Fans. Use the arrows to step through individual samples. A missing sensor reading leaves a gap for that metric. Opening Battery ends the comparison because charge history has its own timeline.
- **Check the programs.** RAM, CPU, GPU and Power show the closest available app recording. When no recording is close enough, Headroom shows a gap. The historical list is read-only. **Return to Live** stays visible even when the list is collapsed.
- **Use the keyboard.** With the panel focused, **⌘L** holds the preview or latest sample and releases it on a second press. **←** and **→** move between samples. **⌘1** through **⌘7** select tabs in their current order. **Esc** returns to live readings.
- **Honest chart states on fresh start:** All seven tabs share a fixed-height chart container with permanently reserved axes and gridlines. Fresh installs clearly show `Live · collecting first reading` and `Building history` with a live right-edge dot, never bridge restart or sleep gaps, hide numeric Y scales until a scale is known, and distinguish `Not available on this Mac` from `Sensor not responding`.

---

### CPU & Rootless GPU Monitoring

<p align="center">
  <img src="assets/screenshots/cpu.png" width="340" alt="Headroom CPU view with one-hour load chart and per-program share">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshots/gpu.png" width="340" alt="Headroom GPU view with driver statistics and rootless active GPU apps">
</p>

- **Consistent CPU percentages:** Per-program CPU usage is measured against all logical cores. On an 18-core Mac, one fully saturated core contributes roughly 5.6%.
- **Runaway detection:** Any program holding a full core continuously for three minutes is flagged as a runaway.
- **Rootless Apple Silicon GPU processes:** Reads driver metrics (Device, Renderer, Tiler, Memory in use and allocated) alongside per-process GPU queue time directly from `AGXDeviceUserClient` without administrator rights or `ioreg` subprocesses.

---

### Transparent Power Breakdown

<p align="center">
  <img src="assets/screenshots/power.png" width="340" alt="Headroom Power view showing System and DC In wattage and per-app power breakdown">
</p>

- **Direct SMC telemetry without admin rights:** Reads adapter delivery (`DC IN`) and total system draw (`SYSTEM`) straight from the System Management Controller.
- **Honest per-app attribution:** Splits total system draw into a **System / Display / Base** estimate, capped per-app estimates and **Other** for everything remaining, summing cleanly to the system total.
- **CPU priority with GPU share:** CPU energy gets priority; GPU activity can account for up to 1 W across all apps. Expand any app row to inspect raw CPU watts and per-process GPU queue time.

---

### Battery History & Charge Limit

<p align="center">
  <img src="assets/screenshots/battery.png" width="340" alt="Headroom Battery view with charge graph, Charge Limit slider and adapter telemetry">
</p>

- **At-a-glance menu bar status:** Displays charge percentage as plain text beside the wattage — green while holding or rising, amber when the battery is assisting the adapter under load, and red below 20%.
- **Dedicated long-range battery history:** Tracks charging, discharging and steady phases separately from the shorter system charts, with **12h**, **24h**, **3d** (default) and **7d** pills directly above the graph. Stored locally up to 14 days and 4,096 observations.
- **Battery health & adapter details:** Shows cycle count, voltage, temperature and the connected adapter's live figures.
- **Charge Limit (macOS 27+):** Strictly gated to macOS 27 or later (earlier macOS versions display `Requires macOS 27` with no install prompt). A single slider sets a target between 50% and 80% (default 60%). Choose **Enable** to apply it. On mains power, lowering the target asks macOS to let the battery drain to the target and hold there; raising it requests charging again. App updates separate helper repair from limit changes so an active target is never overwritten, and **Disable** automatically restores your previous Apple setting.

---

### Chip Temperature & Read-Only Fan Telemetry

<p align="center">
  <img src="assets/screenshots/thermal.png" width="340" alt="Headroom Temperature view showing CPU and GPU maximum temperature curves">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshots/fans.png" width="340" alt="Headroom Fans view showing dual fan RPM history and observed peaks">
</p>

- **CPU & GPU maximums:** The menu bar displays the hottest CPU core above the hottest GPU sensor; the chart tracks both maxima over your chosen 15-minute to 4-hour window with type-validated SMC sensor discovery.
- **Adaptive sampling:** While the Temperature view is open, Headroom reads detailed SMC temperatures and IOReport cluster clocks twice per second. With the view closed, the visible menu bar item updates once per second; if hidden, Headroom takes only one sample per chart point in the background.
- **Read-only fan history:** Shows measured tachometer speeds for up to two physical fans (**Off** means zero RPM; a dash means unavailable), plus an Apple Auto orientation bar, each fan's observed peak and when it was last seen running.
- **Continuous background recording:** Fan history continues with the panel closed, scaling the sampling interval (about 2 to 32 seconds) to the selected window. Enable **Settings -> Menu Bar -> Fan speed** for the highest available RPM; Macs without fans hide the item automatically.

---

### Menu Bar Indicators, Hover Preview & Customization

<p align="center">
  <img src="assets/hover-preview.gif" width="340" alt="Headroom menu bar dots smoothly dropping onto vertical 0 to 100 percent load axes on hover">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshots/settings.png" width="340" alt="Headroom Settings view with history time span, reorderable Menu Bar items, spacing sliders and hover preview toggle">
</p>

- **Three independent load dots (RAM, CPU, GPU):** Grouped inside a single compact menu bar item alongside Power, Battery, Temperature and Fans. Each dot shifts smoothly from cyan to red with load; a hollow RAM dot indicates active swapping, and a muted grey GPU dot indicates unavailable driver readings.
- **Vertical hover preview:** Hover over the menu bar dots and they detach smoothly from the menu bar onto aligned vertical 0–100% axes right underneath, carrying each dot's live color and highlighting the hovered metric with its label (`RAM`, `CPU`, `GPU`). Moving away retracts the dots back up into the menu bar; clicking any dot or axis opens the full view immediately. Toggle **Hover load preview** on or off in Settings and adjust the drop/retract speed from `Off` (instant) to `0.50 s` (default `0.10 s`), automatically honoring macOS **Reduce Motion** — with zero background process scans triggered by hovering.
- **Optically balanced menu bar spacing:** Gaps are measured between visible edges rather than padded cells, and readouts size dynamically by digit class (`8W` / `88W` / `888W`, `8%` / `88%` / `100%`) with a 5-second shrink hold. Fine-tune Item spacing (default `10 pt`) and Dot spacing (default `2 pt`) in Settings.
- **Synced menu bar and tab order:** Drag rows smoothly in **Settings -> Menu Bar** (with a static insertion line and arrow buttons) to reorder all 7 metrics. Default order is **Power, RAM, CPU, GPU, Battery, Temp, Fans**, shared by the menu bar, tabs, horizontal trackpad swipes, **⌘1** through **⌘7** and VoiceOver.
- **Zero data collection:** Headroom contains no networking code — not disabled, completely absent. Verify it yourself: `grep -r URLSession Sources/` returns nothing.

---

## Attention to Detail

- **Exact macOS memory math:** Uses 1024-based units and computes *Memory Used* as `total - free - file-backed` so figures match macOS's own kernel accounting.
- **Stable bars & fixed row heights:** Switching between live and historical views never shifts row alignment or window height.
- **Three colors, three roles:** Status uses the traffic-light scale, quantities use neutral white, and warnings use a single amber.
- **Guarded `/usr/bin/top` usage:** Runs only for system processes that refuse to report their own memory, only when displayed, and at most every 10 seconds with the window open (every 5 minutes when closed).
- **Honest about macOS limits:** Per-tab browser memory is not exposed by macOS; Headroom states this plainly instead of fabricating numbers.

---

## Installation

> [!IMPORTANT]
> **Upgrading from a version with a fan helper installed?** Before replacing the old app, use that version to confirm automatic cooling for both fans and choose **Settings -> FANS -> Remove fan helper...**. If recovery is pending or removal fails, keep the old app and its recovery records until resolved. This release has no fan controls and cannot remove a previously installed service.

### Download

1. Download **[Headroom-1.4.3.dmg](https://github.com/vrjo/headroom/releases/download/v1.4.3/Headroom-1.4.3.dmg)** for Apple silicon. The [release page](https://github.com/vrjo/headroom/releases/tag/v1.4.3) includes the SHA-256 checksum.
2. Open the disk image and drag **Headroom** to **Applications**.
3. Launch Headroom — the menu bar readouts and load dots appear immediately.

> [!NOTE]
> **"Apple could not verify Headroom is free of malware"**
>
> Headroom is not notarised by Apple because notarisation requires a paid Apple Developer Program membership ($99/year). The entire source code is in this repository and contains no networking code.
>
> - **macOS 15 Sequoia and later:**
>   1. Try to open the app once and dismiss the warning.
>   2. Open **System Settings -> Privacy & Security** and scroll to **Security** (*"Headroom was blocked to protect your Mac"*).
>   3. Click **Open Anyway** and confirm with Touch ID or your password.
> - **macOS 14 Sonoma:** Right-click **Headroom.app** -> **Open** -> **Open**.
> - **If the `.dmg` itself will not open:** Remove the quarantine attribute first (only do this for files from a source you trust, such as this repository's Releases page):
>   ```bash
>   xattr -d com.apple.quarantine ~/Downloads/Headroom-1.4.3.dmg
>   ```
>
> You only need to do this once.

### Optional Charge Limit Helper

Launching Headroom and viewing Battery never request administrator access. Choosing **Enable** in Charge Limit requests approval once to install `HeadroomLimitHelper` at `/Library/PrivilegedHelperTools/com.headroom.limithelper`. Before modifying the native macOS 27 MCL preferences in `com.apple.smartcharging.topoffprotection`, the helper saves your original settings in an ownership journal and posts `com.apple.smartcharging.defaultschanged` so macOS applies the change.

To restore settings or uninstall the helper manually, quit Headroom first. Run only the first command for standalone recovery, or the entire block for a full removal (the chain stops on failure so the helper and ownership journal remain intact if you need to retry):

```bash
sudo /Library/PrivilegedHelperTools/com.headroom.limithelper --restore-and-exit &&
{ ! sudo launchctl print system/com.headroom.limithelper >/dev/null 2>&1 || sudo launchctl bootout system/com.headroom.limithelper; } &&
sudo rm -f /Library/LaunchDaemons/com.headroom.limithelper.plist \
  /Library/PrivilegedHelperTools/com.headroom.limithelper \
  "/Library/Application Support/Headroom/charge-limit-journal.json" \
  "/Library/Application Support/Headroom/limithelper-auth.json"
```

### Build from Source

No Xcode required — Apple Command Line Tools are sufficient.

```bash
git clone https://github.com/vrjo/headroom.git
cd headroom
./build.sh      # builds Headroom.app
./package.sh    # builds dist/Headroom-<version>.dmg (reads VERSION)
./test.sh       # runs unit and rendering tests in separate temporary homes
```

### Requirements

macOS 14 (Sonoma) or later · Apple Silicon (`arm64` only).

---

## Where the Numbers Come From

| Reading | Source |
|---|---|
| Pressure state | `kern.memorystatus_vm_pressure_level` |
| Fan count & speeds | `AppleSMC` — `FNum`, `F0Ac`, `F1Ac` (read-only) |
| Power, voltage & current | `AppleSMC` — `PSTR`, `PDTR`, `PPBR`, `VD0R`, `ID0R`, `VP0R` |
| Battery & adapter | `IOPSCopyPowerSourcesInfo` + `AppleSmartBattery` |
| Graphics load & queue time | `IOAccelerator` -> `PerformanceStatistics` + `AGXDeviceUserClient` |
| Memory breakdown | `host_statistics64` / `HOST_VM_INFO64` |
| Per-process memory & energy | `proc_pid_rusage` -> `phys_footprint`, `ri_energy_nj` |
| Process list | `KERN_PROC_ALL` via `sysctl` |
| Swap | `vm.swapusage` + swap-in/out deltas |

---

## FAQ

<details>
<summary><b>Why does one chart show “No data” while another has a reading?</b></summary><br>

A sensor can miss one reading while the others keep reporting. Headroom keeps the selected time so you can switch charts and see the values that were recorded. A pause in recording, such as a period of sleep, leaves a gap across the system charts. Use the arrows to move to a recorded sample.

The program list uses a nearby recording when one is available. RAM looks within two minutes. CPU, GPU and Power look within 35 seconds. If no suitable recording exists, the list stays empty. Headroom never substitutes the current program list for a missing historical one.
</details>

<details>
<summary><b>Can I inspect a reading without using the mouse?</b></summary><br>

With the Headroom panel focused, press **⌘L** to hold the current preview or the latest sample. Use **←** and **→** to step, **⌘1** through **⌘7** to change tabs in your chosen order, and **Esc** to resume live readings. Battery has a separate timeline and ends the comparison. The **?** button opens the shortcut guide.
</details>

<details>
<summary><b>Why is memory pressure so much lower than memory used?</b></summary><br>

They measure different things. *Used* is everything currently occupied. *Pressure* counts only the portion macOS cannot easily reclaim — wired and compressed memory. Cached files and still-compressible pages are occupied but can be freed immediately when needed.

macOS intentionally keeps memory full: unused RAM is wasted RAM. Green at 70% used is normal and healthy.
</details>

<details>
<summary><b>Does Headroom purge memory caches automatically?</b></summary><br>

No, by design. Purging system caches makes your Mac slower by discarding data macOS kept for a reason. Headroom shows what is actually consuming memory and lets you decide what to quit.
</details>

<details>
<summary><b>Why does quitting an app free less memory than its total?</b></summary><br>

Multi-process apps share memory across processes. Summing individual processes counts shared pages more than once, making the group total an upper bound. Expanding a row shows each process's own footprint.
</details>

<details>
<summary><b>Can it show memory per browser tab?</b></summary><br>

No. WebKit does not expose which content process backs which tab, and the mapping is not one-to-one (same-site tabs share a process, suspended tabs use none). Headroom labels processes by role instead, which surfaces issues a tab view hides — such as an extension using more memory than every open tab combined.
</details>

<details>
<summary><b>How are per-program power figures calculated?</b></summary><br>

Headroom reserves up to 3 W of measured system draw (SMC `PSTR`) as a **System / Display / Base** estimate. It allocates CPU watts first using energy deltas from `ri_energy_nj` in `proc_pid_rusage`. If they exceed the remaining budget, Headroom scales them down proportionally and never scales them up.

GPU activity can account for up to 1 W of the remaining power, reaching that cap at one second of combined queue time per second. Apps share that estimate in proportion to their queue time read from Apple Silicon `AGXDeviceUserClient`. Because queue time measures activity, GPU watts are estimates.

Helpers are grouped before applying the 0.01 W display threshold. **Other** holds all unassigned power and hidden apps. Before rounding, Base, visible apps and Other sum to the system total. Without a valid system reading, only raw CPU watts are shown.
</details>

<details>
<summary><b>What is stored locally, and where?</b></summary><br>

Everything lives on your Mac inside `~/Library/Application Support/Headroom/`:

- `pressure.json` — system curves including memory, CPU, GPU, power, battery, temperatures and fan speeds when available;
- `history.json`, `timeline.json` and `activity.json` — per-program history keyed by bundle identifier or process name and display name, bounded to your chosen history window (15 minutes to 4 hours);
- `battery.json` — bounded long-range battery charge log (up to 14 days / 4,096 observations);
- `menubar.log` — short diagnostic log of menu bar items.

No document names, no window titles, no network access. Delete the folder at any time and Headroom starts fresh.
</details>

---

## Contributing

Issues and pull requests are welcome. Headroom uses dependency-free Swift. Run `./test.sh` before submitting changes. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how process grouping, the leak radar and time scrubbing work.

## License

MIT + NO CLAUDE License (MITNC-1.0) — see [LICENSE](LICENSE).

---

<div align="center">
<sub>

macOS memory monitor · RAM monitor for Mac · menu bar memory usage · memory pressure indicator · macOS memory leak detection · free up RAM on Mac · Apple Silicon memory usage · lightweight macOS system monitor · SwiftUI menu bar app

</sub>
</div>
