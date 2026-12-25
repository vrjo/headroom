# Architecture

About 12,400 lines of Swift, no dependencies. This document covers the parts where the
obvious implementation is wrong.

## Reading memory

| Reading | Source |
|---|---|
| Pressure level | `kern.memorystatus_vm_pressure_level` (1 normal, 2 warn, 4 critical) |
| Memory breakdown | `host_statistics64` / `HOST_VM_INFO64` |
| Per-process memory | `proc_pid_rusage` → `ri_phys_footprint` |
| Process list | `KERN_PROC_ALL` via `sysctl` |
| Swap | `vm.swapusage`, activity from `swapins`/`swapouts` deltas |

### Two traps when matching Activity Monitor

**Units.** Activity Monitor counts in 1024-based steps and still writes "GB":
17,179,869,184 bytes appear as "16.00 GB". Counting in 1000-based steps puts every
value 7 % off.

**Memory Used.** The obvious sum — app + wired + compressed — comes out roughly
0.8 GiB short. Activity Monitor computes `total − free − file-backed`. Measured
against a running Activity Monitor, every value then lands within sampling noise.

### Enumerating processes

`proc_pidinfo` with `PROC_PIDTBSDINFO` refuses to answer for foreign processes —
WindowServer runs as uid 88 — which silently dropped every system process from the
list. `KERN_PROC_ALL` returns pid, ppid and uid for all of them.

`proc_pid_rusage` still refuses foreign processes, so their memory is unknown without
root. For the few large system processes, `/usr/bin/top` is consulted instead (it is
setuid root) — every 10 seconds while the window is open, every five minutes while it
is closed, and only when a view shows system processes: one run costs about 0.9 s of
CPU with ~900 processes. Values older than the refresh interval plus a minute count as
absent. Those rows are marked and cannot be quit.

## Grouping processes into apps

Four stages, no hardcoded app names:

1. **Outermost `.app` bundle in the executable path.** Not the innermost:
   `Claude Helper (Renderer).app` is itself a bundle but belongs to `Claude.app`. The
   same rule puts `Codex (Renderer).app` under `ChatGPT.app`, because it physically
   lives inside it.
2. **`responsibility_get_pid_responsible_for_pid`** — macOS's own mapping of which
   process is accountable for another. Catches XPC services and WebKit processes that
   live outside any app bundle.
3. **Parent chain**, walked up to the first app bundle.
4. **Executable name**, merging same-named command-line processes.

Optionally, groups are merged by **Team ID** from the code signature. When merging,
the group takes its name and icon from the member that ships a real icon, not the
largest one — otherwise a CLI bundle without `CFBundleIconFile` wins and the group
appears logo-less.

### Filtering background services

Apple's own agents run under the user's account, so permissions cannot sort them out.
Two conditions together do, without a maintained name list:

1. the executable sits under a system path (`/System/`, `/usr/libexec/`, `/bin/` …),
   **and**
2. the process does not behave like a normal program (`activationPolicy != .regular` —
   no Dock entry, no menu bar).

The path condition carries the weight: without it, menu bar apps like Stats or
Rectangle would be filtered too. Finder, Preview, Terminal and System Settings survive
because they are `.regular`. Result: 293 groups become 24.

## History, in two tiers

**Coarse tier** (`history.json`) — one sample per group every `max(15 s, span/60)`,
on disk, only the group's own processes. Feeds the leak radar and the per-program
detail chart. A leak needs steady growth in *both* halves of its latest unbroken run;
a single step, or two flat stretches around a sleep, is not one.

**Fine tier** (`timeline.json`) — a snapshot of every group the RAM list can show
(10 MB and up) at the chart's own resolution, encoded and written off the main thread. Needed because the chart samples far more often than once a minute, so
hovering an arbitrary point would otherwise have no matching data.

Both are capped by one setting (15 min – 4 h) and pruned, not just hidden. The system
memory chart is persisted too (`pressure.json`) — without it the chart returned full
after a restart while the fine tier was empty, and time travel silently did nothing.

`pressure.json` and `timeline.json` are saved every 60 seconds and `history.json`
every five minutes, not only on quit: a crash or a logout would otherwise leave a gap.
A clock set back drops everything that would now lie in the future, in all three.

New fields are added as optionals, and older files load unchanged. Verified by
stripping `watts`, `dcInWatts` and `batteryPercent` from a 392-point `pressure.json`
and starting on it: the app came up, and the power and battery curves began where the
measurements begin instead of drawing a floor of zeros nobody recorded.

### Leak radar

A least-squares regression over each group's history. A group is flagged when the
slope exceeds 40 MB/h with r² above 0.5, over at least 15 minutes, at a size above
150 MB. That separates steady growth from ordinary fluctuation.

### Time travel

A hover previews a timestamp. A click resolves its own position on the chart,
even if the pointer has never moved. A held selection keeps the timestamp when
the history array rolls or the user changes system tabs. Entering Battery
clears the selection because charge history has a separate time axis.

The system charts share the last recorded time as their right edge. A missing
sensor value affects only that chart. A recording gap or an expired selection
stays unobserved, with no fallback to current readings. Stepping finds the
strictly previous or next recorded timestamp and stops at the endpoints.

RAM resolves the nearest eligible program snapshot within 120 seconds. CPU,
GPU and Power use their own activity snapshots within 35 seconds. The recorders
respect recording breaks. A historical list cannot act on a current process,
even when the two have the same PID.

Both window types route shortcuts through the key panel. ⌘L holds the preview
or the latest sample and can release it again. The arrow keys step while held,
and ⌘1 through ⌘7 follow the current tab order. Escape dismisses one layer
at a time. Text editing and attached sheets keep their normal shortcuts.

Step changes are attributed to a single program only when it moved at least 120 MB
**and** accounts for at least 35 % of all movement in that step. Otherwise it was many
programs at once and naming one would be a guess.

## Interface

One surface, one colour rule: **state** is the traffic-light colour (dial, pressure
curve), **quantity** is neutral white (bars, trend lines, figures), **warning** is a
single amber (growth). Colour that carries no meaning is noise.

Performance decisions worth keeping:

- Charts are drawn into a single `Canvas` pass, not a view per data point.
- No `TimelineView` anywhere — continuous animation kept the GPU busy for a program
  whose purpose is saving resources.
- Icons are redrawn once at 20 pt; `NSWorkspace` hands them out at up to 1024² and
  setting `size` only changes how they draw. Worth 20 MB.
- The menu bar observes only `MenuBarState` — the three dot colours and the two watt
  figures — never the model itself.
- The status item is an `NSStatusItem` rather than `MenuBarExtra`, which does not
  expose click handling — needed so a click closes the pinned window instead of
  opening a second copy.

### The bubble is a window, not a popover

`TransientPanel` is a borderless `NSPanel` that draws its own bubble and arrow
(`BubbleShape` — one path for both, so the 1 pt border runs continuously). It replaced
`NSPopover` because a popover ties its arrow to its frame: when the status item moves,
the whole panel has to jump after it. Here the arrow slides and the window stays put.

Everything `NSPopover.behavior = .transient` did for free is now explicit: a global
mouse-down monitor, Esc, a space change, and losing key status. The monitors are
installed on open and removed on close — a forgotten global monitor keeps firing for
every click on the machine.

**Both windows size themselves; SwiftUI does not size them.** `sizingOptions` is
`[.intrinsicContentSize]` — SwiftUI *measures* the content and reports it, but never
touches the window. Emptying `sizingOptions` altogether stops the measuring too:
`fittingSize` then returns nonsense, and the bubble appeared too tall and half a window
width beside its own item. `watchContentSize` measures the content after the few states that affect height — list
height, section, page, metric, details panel, the group list — and sets the window
size once, outside any layout pass. The bubble keeps the anchor it was opened at; the
pinned window keeps whatever top-left corner it currently has, because it may have been
moved and after that the position belongs to the user.

This was not the first attempt. With `sizingOptions = [.preferredContentSize]` SwiftUI
resizes the window itself, from inside `NSHostingView.windowDidLayout`, spread over
several frames (`updateAnimatedWindowSize`). If the height changes again while that
runs — and dragging the resize grabber changes it forty times a second — the passes
overlap until the stack is gone. Seven crashes, all the same signature in Auto Layout.
Deferring the reposition, measuring the drag in screen coordinates, disabling the
animation, clamping to the screen: each helped and none cured it, because each treated
a link in the loop rather than the loop.

Two rules survive from those attempts and still hold:

- **Never animate a change that alters the content height.** Collapsing the program
  list and opening the *Quit all* confirmation are therefore not animated. Animations
  inside a fixed-size control are fine.
- **Never change the window size from inside an event or layout pass.** The grabber
  commits its new height on mouse-up, one run loop hop later, in a transaction with
  animations disabled.

The content measurement retries a few times: `@Published` fires *before* the value is
assigned, and SwiftUI rebuilds on its next pass, so the first measurement still returns
the old size. It stops as soon as the size settles, and only runs when something
actually changed — not on the one-second tick.

## Power

Three keys from `AppleSMC`, read once a second: `PSTR` system total, `PDTR` what the
adapter delivers, `PPBR` the battery. Voltage and current (`VD0R`, `ID0R`, `VP0R`) are
read only while the power view is open — they appear nowhere else, and six keys a
second cost twice what three do.

**The mapping was proven, not copied.** `VD0R` × `ID0R` matched `PDTR` to two decimals
in every one of twelve samples, which fixes `PDTR` as the adapter branch beyond
argument. `PSTR` tracked it within a watt in both directions, exactly as system draw
behaves when the adapter is connected and the battery is idle.

The request structure is a raw 80-byte buffer with fixed offsets. Rebuilt as a Swift
struct it came to 76 bytes — Swift promises nothing about layout — and the driver
rejected every call with `kIOReturnBadArgument`.

Fan monitoring needs no privileged helper. There is no fan-control protocol. `SMCReader`
only reads values, key names and metadata. It checks the complete 80-byte reply
and the driver and SMC results before decoding any value.

`FanTachometers` looks up only `FNum` (one unsigned byte), `F0Ac` and `F1Ac`
(four-byte float or big-endian `fpe2`). Successful discovery is cached. Missing
keys retry with exponential delays up to 60 seconds. Physical slots stay fixed.
Finite readings from 0 through 20,000 RPM are rounded to the nearest integer,
with a floor of 1 for positive speeds. Only a measured zero means Off. A known
count of zero hides the item. Unknown counts and counts above two can yield
partial positive speeds but cannot establish that all fans are off.

The pressure timer takes one fresh reading per retained system sample, after
the CPU sampler has a baseline. Each `MemorySample` stores its original time
and independent optional `fan1RPM` and `fan2RPM` fields in `pressure.json`.
The 450-point limit gives nominal intervals of 2, 4, 8, 16 and 32 seconds.
The graph breaks at missing values, long gaps and the first point after a
restart, wake or clock rollback. Short activity between samples can be missed.

The FANS tab and optional menu item share a live reading refreshed about every
two seconds while visible. A due history point supplies that same live reading.
Restoring history never populates live state. Closing the panel and hiding the
item preserve the recorded window. No fan timer, temperature sweep or separate
persistence path is needed.

Battery figures come from two places because neither is enough: `IOPSCopyPowerSources`
for charge, source and remaining time (push-based, no polling), `AppleSmartBattery` in
the IORegistry for capacity, cycles, temperature and the adapter. Three traps sit
there: `MaxCapacity` is a percentage on Apple silicon, not mAh; the adapter's `Watts`
is its rating rather than its draw; and a remaining time of zero means "no estimate",
not "empty now".

There is no separate CPU/GPU wattage in the SMC — this Mac's controller carries 2158 keys
and none of them reports it. Per-process power attribution in the Power view instead
combines `proc_pid_rusage(..., RUSAGE_INFO_V6)` (`ri_energy_nj` deltas only, deliberately
excluding `ri_billed_energy` and `ri_serviced_energy` to avoid XPC double-counting) with
rootless Apple Silicon `AGXDeviceUserClient` GPU queue-time share, read only while the
Power or GPU view is visible, for user-owned processes without root, with clean fallback
to `RUSAGE_INFO_V4` for RAM/CPU if unavailable. When `PSTR` System total is available,
Headroom splits it transparently into a fixed **System / Display Base** row plus
variable app-attributed watts weighted by measured CPU energy and active GPU share so
the visible rows sum cleanly to `PSTR` (never negative), while keeping exact raw
measured CPU watts and per-subprocess GPU time visible on expand.

### Battery → Charge Limit

On macOS 27 the Battery tab has one 50–80% slider (default 60%), an
Enable/Disable toggle and a single status line. Launching the app and opening
the tab require no admin prompt. Enable requests admin approval on demand
to install `HeadroomLimitHelper` from `Contents/Library/LaunchServices` at
`/Library/PrivilegedHelperTools/com.headroom.limithelper`. Both build scripts
sign the helper before the app. The app talks to the installed helper over XPC.

Before the first change the helper journals the original `MCLFeatureState`
and `mclLimitValue` in `com.apple.smartcharging.topoffprotection`. It keeps
that baseline across slider changes. After writing the native MCL settings
it posts `com.apple.smartcharging.defaultschanged` and checks
`pmset -g battlimit`. A confirmed target alone cannot prove current flow.
macOS controls discharge, charging and holding at the target. Disable
automatically restores the prior Apple setting (80% or 100%) and clears
the ownership journal after verification.

Quit Headroom first. For standalone recovery, run just the first command.
For a full uninstall, run the whole block. The commands stop on failure so
you can retry with the helper and its ownership journal intact.

```bash
sudo /Library/PrivilegedHelperTools/com.headroom.limithelper --restore-and-exit &&
{ ! sudo launchctl print system/com.headroom.limithelper >/dev/null 2>&1 || sudo launchctl bootout system/com.headroom.limithelper; } &&
sudo rm -f /Library/LaunchDaemons/com.headroom.limithelper.plist \
  /Library/PrivilegedHelperTools/com.headroom.limithelper \
  "/Library/Application Support/Headroom/charge-limit-journal.json" \
  "/Library/Application Support/Headroom/limithelper-auth.json"
```

## The one-second tick

Everything is sampled once a second with `tolerance = 0.2` so macOS may coalesce the
wakeup. This reversed an earlier decision to sample every four seconds, and it costs
*less* than the old tick did:

| | idle CPU, window closed |
|---|---|
| 4 s tick, old graphics query | 0.341 % |
| 1 s tick, unchanged | 1.214 % |
| 1 s tick, lean graphics query | 0.175 % |
| plus SMC readings | 0.287 % |

The graphics query was the whole story. `IORegistryEntryCreateCFProperties` builds the
driver's complete property tree to read five values, at 6.8 ms per call; the service
lookup ran again every second for a result that never changes. Reading only
`PerformanceStatistics` from a cached service entry takes 0.28 ms.

Measure per-call costs the way the app actually calls them. A tight loop keeps the
registry warm and reported 1.3 ms for a call that costs 5.6 ms cold — the 1.55 ms
figure in earlier documents was never what the app paid.

**Nothing is drawn just because something was measured.** Dot colours change on band
thresholds (60/85, five-point hysteresis), the watt figure past a 0.75 W deadband.
Both live in `Bands.swift`, which has no dependencies and compiles on its own, so the
logic can be exercised without launching anything: a load oscillating around 60 %
changes colour exactly once across 200 ticks.

### Menu bar images

**A status item is as wide as its image, and empty image is empty click area.** The
first watt readout was nailed to the width of "000W" so it would never twitch; at
two-digit values that left six points of dead space to the left of the figure, and the
number read as pushed to the right. Every image is now exactly as wide as its content.

**Stack digits by cap height, not line height.** Two 9 pt lines need about 22 points
with the font's own metrics and overflowed a 16 pt image. Digits have neither
ascenders nor descenders, so stacking cap heights fits both lines comfortably — and
left enough room to raise the type to 11 pt, slightly larger than Stats renders the
same reading. Ask `NSStatusBar.system.thickness` for the height instead of assuming 16.

`NSString.draw(at:)` takes the bottom-left of the text box *including* the descender,
so a baseline has to be offset by `font.descender` to land where it is meant to.

**One place carries the state.** Watt figures are quantities and stay white; the
battery percentage beside them takes the traffic-light colour. Amber needs a deficit
that is both large enough (1 W) and long enough (ten consecutive seconds) — on mains
the two figures cross each other constantly, and half a second of deficit is noise,
not a state. Without an adapter it is amber from the first second, since there is
nothing to wait for.

**Item creation order is layout.** macOS inserts each new status item to the *left* of
the existing ones, so the items are created right-to-left: battery, watts, dots.

### Opening Activity Monitor on a tab

Activity Monitor ships no scripting interface at all, but it stores its tab in its own
`SelectedTab` preference and reads it **at launch**. Writing the value and launching
therefore works; writing it while the app runs does nothing, and a second `open` does
not switch the tab either — tested both ways. A running instance is asked to quit
first and relaunched, which is safe here because Activity Monitor holds no unsaved
state.

Measured mapping (macOS 26): 0 CPU, 1 Memory, 2 Energy, 3 Disk, 4 Network. Foreign
preference domains are written through `CFPreferencesSetAppValue`, not
`UserDefaults(suiteName:)`, which the preferences daemon does not reliably honour.

There is no GPU tab — graphics data lives as extra columns in the CPU tab and in a
window reachable only from Activity Monitor's own menu — so the graphics view offers
no link.

### Clock speeds, and the one private interface

The management controller carries no frequencies — nothing in the gigahertz range among
its 2158 keys — and no package power either. Clocks therefore come from `IOReport`,
which is undocumented: no headers, no guarantees, and a macOS update may change it. That
is a deliberate exception to this project's rule, made by the owner after the SMC was
shown not to have the data.

It is contained: everything is resolved through `dlsym`, and if the library, a symbol,
a channel or the state table is missing, `available` stays false and the rows disappear
rather than showing zeros.

Average clock comes from residency counters. IOReport counts how long a cluster spent in
each DVFS state; the delta between two samples, weighted by each state's frequency and
divided by total time, is the average — the same method `powermetrics` uses. The state
table lives in the device tree under `pmgr`: `voltage-states1-sram` for the E-cluster,
`voltage-states5-sram` for the P-cluster, eight bytes per entry. **The first field is
kilohertz, not hertz** — read as hertz every entry comes out zero. Entry counts match
the reported state counts exactly: 8 and 20.

## Known limits

- **Group totals are upper bounds.** Helper processes share memory; summing counts it
  more than once. Expanding a row lists every process with its own size.
- **No per-tab browser memory.** WebKit does not expose which content process serves
  which tab, and the mapping is not one-to-one: same-site tabs share a process,
  suspended tabs have none.
- **Foreign processes** need `/usr/bin/top`, so their values arrive at lower
  resolution and they can never be quit.
