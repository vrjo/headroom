import AppKit

/// Shortcuts belong to the panel receiving the key, never to the whole app.
/// Keep command numbers in the same order as the tabs and trackpad gestures.
enum PanelNavigation: Equatable {
    case select(Metric), step(Int)
    case back, cancelQuit, hold, live, dismissPopover

    static func resolve(key: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags,
                        page: Page, pinned: Bool, confirming: Bool, order: [Metric]) -> Self? {
        // AppKit sets .function and .numericPad on ordinary cursor keys.
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        if key == 53, flags.isEmpty {
            if page != .main { return .back }
            if confirming { return .cancelQuit }
            return pinned ? .live : .dismissPopover
        }
        guard page == .main, !confirming else { return nil }
        if flags == .command, characters?.lowercased() == "l" {
            return pinned ? .live : .hold
        }
        if flags == .command, let characters, characters.count == 1,
           let slot = Int(characters), order.indices.contains(slot - 1) {
            return .select(order[slot - 1])
        }
        guard pinned, flags.isEmpty else { return nil }
        switch key {
        case 123: return .step(-1)
        case 124: return .step(1)
        default: return nil
        }
    }
}
