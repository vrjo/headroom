import SwiftUI

/// Deliberately its own page rather than part of the main surface: this is read once,
/// and after that it is only in the way.
struct ExplanationView: View {
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: back) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("Back").font(.system(size: 12))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Topic(
                        title: "Why 30 % pressure with 11 of 16 GB used?",
                        text: """
                        These are two different quantities, and they almost always sit \
                        far apart.

                        **Used** is everything currently in use — about 73 % at 11.7 of \
                        16 GB.

                        **Pressure** is only the part the system can no longer take \
                        back: wired memory that cannot be paged out, plus compressed \
                        memory. Everything else — cached files, anything still \
                        compressible — is occupied but available again the instant a \
                        program needs it.

                        That is why the indicator stays green with nearly three quarters \
                        of memory in use. It is not a fault but the normal state: macOS \
                        deliberately keeps memory full, because unused memory is wasted \
                        memory. Activity Monitor behaves exactly the same way.
                        """
                    )

                    Topic(
                        title: "What do the three dots mean?",
                        text: """
                        Left to right: memory, processor, graphics — the same order as \
                        the switch at the top of the window, so a dot and a view always \
                        line up.

                        The **memory** dot keeps its old meaning: pressure, the system's \
                        own verdict on whether it must reclaim memory.

                        The **processor** and **graphics** dots mean something different \
                        — plain load. Green below 60 %, amber to 85 %, red above. A red \
                        dot there is not a fault; it says the Mac is working hard, which \
                        may be exactly what you asked it to do. Colours change one \
                        threshold late on the way down, so load hovering at a boundary \
                        does not flicker.

                        How warm the Mac is getting is no longer mixed into the dots. It \
                        sits behind the processor and graphics curves as a coloured band \
                        instead — the dots say how busy, the window says how the machine \
                        is coping.
                        """
                    )

                    Topic(
                        title: "Where do the watt figures come from?",
                        text: """
                        From the system management controller, the small chip that \
                        oversees power and charging. The same source iStat Menus and \
                        Stats read, and it needs no administrator rights — nothing here \
                        is estimated or modelled.

                        **System total** is what the machine draws, **DC In** what the \
                        adapter delivers. On mains with a full battery the two nearly \
                        coincide; while charging, DC In is the larger of the two.

                        Which key means what was verified rather than copied: the \
                        controller's voltage times its current matched the DC In figure \
                        to two decimal places in every sample.
                        """
                    )

                    Topic(
                        title: "How does the charge limit work?",
                        text: """
                        A small helper with system rights closes the charging gate in \
                        the machine's power controller once the battery reaches your \
                        limit. Above the limit the Mac simply does not charge — the \
                        level falls only through use, it is never drained on purpose.

                        The level is held in a two-point window: it may sag two points \
                        below the limit before charging briefly tops it up. A tighter \
                        window would cause constant micro-charges — exactly what a \
                        limit is meant to spare the battery.

                        Before the Mac sleeps the gate is closed, so the limit cannot \
                        be overshot while the lid is shut. The honest price: while \
                        asleep it does not charge below the limit either. Two more \
                        limits of the platform: during a restart there are a few \
                        seconds before the helper is back, and a Mac that is shut off \
                        but plugged in charges to 100 % — no software runs then.

                        That charging really stops is not assumed but measured, once, \
                        against the actual charging current — the only thing that can \
                        tell a gate that works from a setting the controller merely \
                        accepted. Settings shows what that measurement found.
                        """
                    )

                    Topic(
                        title: "Why is there no power figure per program?",
                        text: """
                        Because macOS does not publish one. Power is measured at the \
                        machine, not per process, and nothing public divides it up.

                        Activity Monitor's *Energy Impact* is not watts either — it is a \
                        score from processor time, wakeups and similar, on a scale Apple \
                        has never documented. Reprinting a number like that beside real \
                        measurements would suggest a precision that does not exist.

                        The same reason there is no graphics usage per program.
                        """
                    )

                    Topic(
                        title: "What is 100 % measured against?",
                        text: """
                        Your physical memory, 16.00 GB. Both curves share that scale: \
                        100 % would be the entire installed memory.

                        The pressure curve practically never reaches it — that would \
                        require all memory to be wired or compressed at once. Values \
                        around 30 % are unremarkable; from roughly 70 % it gets tight.
                        """
                    )

                    Topic(
                        title: "What do the colours mean?",
                        text: """
                        The colour is not computed here. It comes straight from the \
                        kernel — the very value macOS itself uses to decide whether it \
                        must reclaim memory.

                        **Green** — normal, nothing to do.
                        **Amber** — the system is already reclaiming.
                        **Red** — memory is tight and programs are being held back.
                        """
                    )

                    Topic(
                        title: "Why do a program's two curves look different?",
                        text: """
                        They look back different distances. The small trend line in a row \
                        covers the last \(MonitorModel.sparklineMinutes) minutes; the \
                        large chart shown when a row is expanded covers the entire \
                        recorded history — up to 24 hours.

                        On top of that, each is stretched to its own low and high. A \
                        spike that looks tiny across three hours fills the whole height \
                        of a 40-minute line.
                        """
                    )

                    Topic(
                        title: "Why is less freed than the figure promises?",
                        text: """
                        Programs made of several processes share memory between them. \
                        Adding the processes up counts that shared part more than once, \
                        so a group total is an upper bound. The tooltip on a row \
                        therefore also names its largest single process. Activity \
                        Monitor makes the same simplification in its tree view.
                        """
                    )

                    Topic(
                        title: "What is swap activity?",
                        text: """
                        The amount of swap in use says little on its own — it may be left \
                        over from yesterday. What matters is movement: when pages are \
                        continuously written out and read back, the machine is waiting on \
                        the disk, and that is exactly what feels sluggish. Hence the rate \
                        in MB/s next to the swap figure.
                        """
                    )

                    Topic(
                        title: "What do CPU and GPU measure?",
                        text: """
                        **CPU** is the share of all cores' time spent working, 0–100 %. \
                        In the program list, percentages are per core — a process \
                        keeping two cores busy shows 200 %, the same convention `top` \
                        and Activity Monitor use. A program flagged with an arrow has \
                        been holding at least one full core for three minutes without \
                        pause: short bursts are normal, a stuck loop is not.

                        **GPU** is the device utilisation the graphics driver itself \
                        reports. There is no per-program list here, deliberately — \
                        macOS only exposes per-process GPU usage through private \
                        interfaces, and a guessed list would be worse than none.
                        """
                    )

                    Topic(
                        title: "What colours CPU and GPU?",
                        text: """
                        The thermal state of the machine — the system's own judgement, \
                        not a threshold invented here. Amber means the Mac is getting \
                        warm; red means macOS is already slowing things down to cool \
                        off. The menu bar dot always shows the worse of memory \
                        pressure and thermal state.
                        """
                    )

                    Topic(
                        title: "Going back in time",
                        text: """
                        Point at the chart and the list below shows the state at that \
                        moment, reordered by what each program used then — including \
                        programs that have since quit, marked accordingly. Click to hold \
                        the moment so you can move the pointer down to the list; click \
                        again to return to live.
                        """
                    )
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
        }
        .padding(16)
        .frame(width: 384, height: 520)
    }
}

private struct Topic: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(attributed)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        }
    }

    /// Allows **bold** inside the running text.
    private var attributed: AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}
