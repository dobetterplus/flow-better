import AppKit
import ApplicationServices
import CoreGraphics

/// Puts text where the cursor is: borrow the clipboard, press Command-V, then put the clipboard back.
enum Paster {
    private static var lastApp: String?
    private static var lastPaste = Date.distantPast

    /// Terminals: a guessed space in front of a fresh prompt breaks commands.
    private static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "co.zeit.hyper", "com.github.wez.wezterm"]

    /// Add a space in front when the cursor sits right after a word, so dictations don't run together.
    static func spaced(_ text: String, app: String?) -> String {
        let needs = charBeforeCursor().map { c in !(c.isWhitespace || "([{\"'“‘/".contains(c)) }
            ?? guessSpace(text, app: app, sinceLastPaste: Date().timeIntervalSince(lastPaste), lastApp: lastApp)
        lastApp = app
        lastPaste = Date()
        return needs ? " " + text : text
    }

    /// The field can't be read: same app within 5 minutes probably means right after the last dictation.
    /// Never for a slash command ("/clear" with a space in front stops being a command) or in a terminal.
    static func guessSpace(_ text: String, app: String?, sinceLastPaste: TimeInterval, lastApp: String?) -> Bool {
        if text.hasPrefix("/") { return false }
        if let app, terminals.contains(app) { return false }
        return app == lastApp && sinceLastPaste < 300
    }

    /// The character just left of the cursor in the focused text field, via Accessibility.
    /// nil when the app doesn't say. A cursor at the very start returns a newline (no space needed).
    private static func charBeforeCursor() -> Character? {
        guard let element = AXText.focused(), let range = AXText.selectedRange(of: element) else { return nil }
        if range.location <= 0 { return "\n" }
        return AXText.string(of: element, in: CFRange(location: range.location - 1, length: 1))?.last
    }

    /// Chris's own clipboard while one of our pastes is still waiting to put it back. A second paste in that
    /// window must save this, not our temporary copy.
    private static var waitingToRestore: (saved: [[(NSPasteboard.PasteboardType, Data)]], ours: Int)?
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Browsers (and web apps inside them) can read the clipboard well after ⌘V, when the page gets to it.
    private static let browsers: Set<String> = ["com.google.Chrome", "com.google.Chrome.canary", "com.apple.Safari",
        "org.mozilla.firefox", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.openai.atlas"]

    /// How long our temporary clipboard stays up before Chris's own is put back.
    static func restoreDelay(app: String?) -> TimeInterval {
        if let app, browsers.contains(app) { return 3.0 }
        return 0.7
    }

    /// A paste that lands while our temporary copy is still up must save Chris's real clipboard, not our copy.
    /// Pure so SelfTest can check it: the waiting set is reused only while the board is still exactly ours.
    static func reusableSaved<T>(waiting: (saved: T, ours: Int)?, changeCount: Int) -> T? {
        guard let waiting, waiting.ours == changeCount else { return nil }
        return waiting.saved
    }

    /// When a restore timer fires. restore: put Chris's clipboard back (only if the board still holds exactly
    /// our paste). clearWaiting: this paste's claim on the saved set ends on EVERY path, restored or skipped,
    /// but never a newer paste's claim.
    static func restoreDecision(waitingOurs: Int?, ours: Int, changeCount: Int, holdsOurText: Bool)
        -> (restore: Bool, clearWaiting: Bool) {
        (changeCount == ours && holdsOurText, waitingOurs == ours)
    }

    static func paste(_ text: String, app: String? = nil) {
        let pasteboard = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = reusableSaved(
            waiting: waitingToRestore, changeCount: pasteboard.changeCount)
            ?? (pasteboard.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            }

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Tells clipboard-history apps to ignore this temporary copy.
        pasteboard.setString("", forType: transient)
        let ours = pasteboard.changeCount
        waitingToRestore = (saved, ours)

        let source = CGEventSource(stateID: .hidSystemState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay(app: app)) {
            let decision = restoreDecision(waitingOurs: waitingToRestore?.ours, ours: ours,
                                           changeCount: pasteboard.changeCount,
                                           holdsOurText: pasteboard.string(forType: .string) == text)
            if decision.clearWaiting { waitingToRestore = nil }
            guard decision.restore else { return }  // something new was copied (or a newer paste is up); leave it
            pasteboard.clearContents()
            let items: [NSPasteboardItem] = saved.map { types in
                let item = NSPasteboardItem()
                for (type, data) in types { item.setData(data, forType: type) }
                return item
            }
            // Putting Chris's clipboard back isn't a new copy: clipboard-history apps should skip it too.
            items.first?.setData(Data(), forType: transient)
            if !items.isEmpty { pasteboard.writeObjects(items) }
        }
    }

    /// Whatever is selected in the front app, via a borrowed Command-C (clipboard put back after).
    @MainActor
    static func copySelection() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        let before = pasteboard.changeCount
        let source = CGEventSource(stateID: .hidSystemState)
        let cKey: CGKeyCode = 8
        let down = CGEvent(keyboardEventSource: source, virtualKey: cKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: cKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        for _ in 0..<25 where pasteboard.changeCount == before {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard pasteboard.changeCount != before else { return nil }   // nothing was selected
        let text = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        if !saved.isEmpty { pasteboard.writeObjects(saved) }
        return text
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Where the words were meant to go: the app in front when dictation started (and its focused field, if
/// Accessibility says), remembered so a pop-up that steals focus mid-dictation can't swallow the paste.
struct DictationTarget {
    let pid: pid_t
    let name: String
    let bundleID: String?
    let element: AXUIElement?

    /// The frontmost app right now, or nil when the Mac won't say.
    @MainActor
    static func current() -> DictationTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        return DictationTarget(pid: pid, name: app.localizedName ?? "that app", bundleID: app.bundleIdentifier,
                               element: AXIsProcessTrusted() ? AXText.focused(inApp: pid) : nil)
    }
}

extension Paster {
    enum Route: Equatable {
        case paste          // the original app is still in front (or we never knew it): as before
        case bringBack      // someone else took focus and the original app is still running
        case clipboardOnly  // the original app is gone: don't paste into whatever is there
    }

    /// Decides what to do at paste time. Pure, so SelfTest can check it.
    static func route(original: pid_t?, front: pid_t?, originalRunning: Bool) -> Route {
        guard let original else { return .paste }
        if front == original { return .paste }
        return originalRunning ? .bringBack : .clipboardOnly
    }

    /// True when it's safe to press ⌘V now. If another app has taken focus since dictation started, brings the
    /// original app back and waits (up to about half a second) until it is really in front.
    /// False means: don't paste, leave the words on the clipboard.
    @MainActor
    static func readyToPaste(_ target: DictationTarget?) async -> Bool {
        let original = target?.pid
        let running = original.flatMap { NSRunningApplication(processIdentifier: $0) }
        let live = running.map { !$0.isTerminated } ?? false
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        switch route(original: original, front: front, originalRunning: live) {
        case .paste: return true
        case .clipboardOnly: return false
        case .bringBack:
            guard let target, let running else { return false }
            running.activate(options: [])
            var asked = false
            for tick in 0..<25 {   // 25 x 20 ms = 0.5 s
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid { break }
                if tick == 6, !asked {   // the plain request didn't take: ask through Accessibility too
                    asked = true
                    AXUIElementSetAttributeValue(AXUIElementCreateApplication(target.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return false }
            // Put the cursor back in the field it was in, if it moved.
            if let element = target.element, let now = AXText.focused(inApp: target.pid), !CFEqual(now, element) {
                AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            }
            try? await Task.sleep(for: .milliseconds(60))   // let the field take its focus before ⌘V
            return NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
        }
    }
}
