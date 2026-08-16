# Architecture

About 3000 lines of Swift, no dependencies. This document covers the parts where the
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
setuid root) — at most every 10 seconds, because one call costs ~350 ms. Those rows
are marked and cannot be quit.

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

**Coarse tier** (`history.json`) — one sample per group per minute, on disk. Feeds the
leak radar and the per-program detail chart.

**Fine tier** (`timeline.json`) — a snapshot of every group's total at the chart's own
resolution. Needed because the chart samples far more often than once a minute, so
hovering an arbitrary point would otherwise have no matching data.

Both are capped by one setting (15 min – 4 h) and pruned, not just hidden. The system
memory chart is persisted too (`pressure.json`) — without it the chart returned full
after a restart while the fine tier was empty, and time travel silently did nothing.

All three are saved every 60 seconds, not only on quit: a crash or a logout would
otherwise leave a gap.

### Leak radar

A least-squares regression over each group's history. A group is flagged when the
slope exceeds 40 MB/h with r² above 0.5, over at least 15 minutes, at a size above
150 MB. That separates steady growth from ordinary fluctuation.

### Time travel

Hovering the chart maps the sample's timestamp to the nearest fine-tier snapshot and
rebuilds the program list as it stood then, including programs that have since quit.
If the nearest snapshot is more than 120 s away, nothing is shown — better empty than
plausibly wrong.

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
- The menu bar dot observes only the pressure level, not the whole model.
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

**In a self-sizing window, never animate a change that alters the content height.**
The panel uses `sizingOptions = [.preferredContentSize]`, so SwiftUI resizes the
*window* to fit. With an animation running it does that per frame from inside
`NSHostingView.windowDidLayout`, and `_setFrameCommon(display:)` re-enters the same
layout pass — an unbounded recursion that ends as a stack overflow in Auto Layout.
Collapsing the program list and opening the *Quit all* confirmation both change the
height and are therefore not animated. Animations that stay inside a fixed-size
control (the settings toggles, the metric switch) are fine, and the three metric views
share one height by design, so switching never resizes the window.

Repositioning after a resize is deferred by one run loop hop for the same reason:
setting the window frame synchronously from `windowDidResize` runs inside the layout
pass that caused it.

## Known limits

- **Group totals are upper bounds.** Helper processes share memory; summing counts it
  more than once. The tooltip also names the largest single process.
- **No per-tab browser memory.** WebKit does not expose which content process serves
  which tab, and the mapping is not one-to-one: same-site tabs share a process,
  suspended tabs have none.
- **Foreign processes** need `/usr/bin/top`, so their values arrive at lower
  resolution and they can never be quit.
