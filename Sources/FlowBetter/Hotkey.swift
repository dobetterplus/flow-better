import AppKit
import CoreGraphics

/// Watches the keyboard system-wide. A tap of Control+Command (both pressed, released, nothing else
/// typed or clicked in between) fires onToggle. Escape is swallowed only when onEscape says so (while dictating),
/// so it never reaches the app underneath. Control+Command+= (the plus key) adds the selected word to the dictionary.
final class Hotkey {
    var onToggle: (() -> Void)?
    var onEscape: (() -> Bool)?
    /// Control+Command+= : add the selected word to the dictionary.
    var onAddWord: (() -> Void)?

    private var tap: CFMachPort?
    private var chord = Chord()

    /// The tap logic on its own, so it can be checked without a keyboard (SelfTest).
    struct Chord {
        private var armed = false
        /// Something else happened while Control or Command was down (a key, a click, Shift or Option).
        /// Stays set until every modifier is up, so lifting Shift after ⌃⌘⇧4 can't re-arm the tap.
        private(set) var spoiled = false
        private var armedAt = Date.distantPast
        /// Modifiers really held, from the last modifier change. Our own pasted ⌘V/⌘C carry a ⌘ flag
        /// with no modifier change, so the event's flags alone can't be trusted (11/30: that spoiled every next tap).
        private var held: CGEventFlags = []

        /// A modifier went up or down. Returns true when that completes a clean tap.
        mutating func flagsChanged(_ flags: CGEventFlags, now: Date = Date()) -> Bool {
            let held = flags.intersection([.maskControl, .maskShift, .maskCommand, .maskAlternate])
            self.held = held
            let extra = held.contains(.maskShift) || held.contains(.maskAlternate)
            let ctrlOrCmd = held.contains(.maskControl) || held.contains(.maskCommand)
            if held.isEmpty {
                defer { armed = false; spoiled = false }
                return armed && !spoiled && now.timeIntervalSince(armedAt) < 1.5
            }
            if held == [.maskControl, .maskCommand] {
                if !armed && !spoiled { armed = true; armedAt = now }
                return false
            }
            if extra && ctrlOrCmd { spoiled = true; armed = false; return false }
            if armed {   // one of the two came up first: fire right away, as before
                armed = false
                let fire = !spoiled && now.timeIntervalSince(armedAt) < 1.5
                spoiled = true   // the other key coming up next isn't a second tap
                return fire
            }
            return false
        }

        /// A key or a mouse button went down.
        mutating func otherInput(_ flags: CGEventFlags) {
            let really = flags.intersection(held)   // ignore modifiers no one is actually holding
            if armed || !really.intersection([.maskControl, .maskCommand]).isEmpty { spoiled = true; armed = false }
        }
    }

    /// Returns false until macOS Accessibility permission is granted.
    func start() -> Bool {
        if tap != nil { return true }
        var mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        mask |= (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)   // ⌃⌘-click is someone else's
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                let hotkey = Unmanaged<Hotkey>.fromOpaque(refcon!).takeUnretainedValue()
                return hotkey.handle(type, event)
            },
            userInfo: me) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        return true
    }

    /// After the Mac wakes: macOS can leave the tap switched off.
    func ensureEnabled() {
        if let tap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            chord.otherInput(event.flags)
        case .keyDown:
            chord.otherInput(event.flags)   // Control+Command+<key> is someone else's shortcut
            let held = event.flags.intersection([.maskControl, .maskShift, .maskCommand, .maskAlternate])
            if held == [.maskControl, .maskCommand], event.getIntegerValueField(.keyboardEventKeycode) == 24 {
                DispatchQueue.main.async { [weak self] in self?.onAddWord?() }
                return nil   // ours: don't pass it on
            }
            if event.getIntegerValueField(.keyboardEventKeycode) == 53,
               MainActor.assumeIsolated({ onEscape?() ?? false }) {
                return nil
            }
        case .flagsChanged:
            if chord.flagsChanged(event.flags) {
                DispatchQueue.main.async { [weak self] in self?.onToggle?() }
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}
