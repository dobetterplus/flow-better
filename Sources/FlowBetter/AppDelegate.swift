import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State { case idle, starting, recording, finishing }

    private let listener = Listener()
    private let overlay = Overlay()
    private let hotkey = Hotkey()
    private let learner = Learner()
    private var cleaner = Cleaner.load()
    private var state = State.idle { didSet { model.dictating = state != .idle && !practicing } }
    /// This dictation goes to the practice box in the window, not to the app under the cursor.
    private var practicing = false
    private let model = AppModel()
    /// Built the first time it's opened (not on the first dictation).
    private var windowIfOpened: MainWindow?
    private var mainWindow: MainWindow {
        if let windowIfOpened { return windowIfOpened }
        let window = MainWindow(model: model)
        windowIfOpened = window
        return window
    }
    /// Moves on with every dictation, so a start that finishes late (after Esc, or after a retry) is ignored.
    private var dictationID = 0
    /// "Learned: X" toasts that came in mid-dictation; shown once it's over instead of covering the live box.
    private var heldMessages: [String] = []
    /// Opened by Chris (Finder, Dock, Spotlight), not by Start at login.
    private var openedByHand = false
    private var stopWhenStarted = false
    private var startedAt = Date()
    private var targetApp: String?
    /// The app in front (and its field) when dictation started; the words are pasted back there.
    private var startTarget: DictationTarget?
    private var lastText = ""

    private var statusItem: NSStatusItem!
    private let micItem = NSMenuItem(title: "Mic: checking…", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Start at login", action: #selector(toggleLogin), keyEquivalent: "")

    func applicationWillFinishLaunching(_ notification: Notification) {
        Theme.registerFonts()
        buildMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy only: two would both answer ⌃⌘ and both write the dictionary. (A bare build run from
        // Terminal has no bundle ID and skips this; --selftest never gets here.)
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        // Start at login launches quietly; a launch by hand opens the window.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        openedByHand = event?.eventID == kAEOpenApplication && !loginLaunch && ProcessInfo.processInfo.systemUptime > 180

        cleaner.removeFillers = Prefs.removeFillers
        DispatchQueue.global(qos: .utility).async { _ = Listener.commonWord("a") }   // load the word list early
        enableLoginOnce()
        buildMenu()
        wireModel()
        listener.contextualStrings = cleaner.words
        listener.onText = { [weak self] text in
            guard let self else { return }
            if self.practicing { self.model.practiceLive = text } else { self.overlay.model.text = text }
        }
        listener.onLevel = { [weak self] level in
            guard let self else { return }
            if self.practicing { self.model.practiceLevel = level } else { self.overlay.model.level = level }
        }

        learner.onMessage = { [weak self] message in self?.toast(message) }
        Learner.onUnreadableFile = { [weak self] url in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.toast("\(url.lastPathComponent) has a typo, so Flow Better left it alone. Fix it, then Reload dictionary.", seconds: 6)
                }
            }
        }
        listener.onProblem = { [weak self] problem in
            guard let self else { return }
            if self.practicing { self.model.practiceMessage = problem } else { self.overlay.model.problem = problem }
        }
        listener.onMicChanged = { [weak self] name in
            guard let self else { return }
            self.micItem.title = "Mic: \(name)"
            self.overlay.model.note = self.micNote(using: name)
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hotkey.ensureEnabled()
                if self.state == .idle { self.listener.rewarm() }
            }
        }
        learner.onDictionaryChanged = { [weak self] in
            self?.applyDictionary()
            self?.model.reloadDictionary()
        }
        hotkey.onAddWord = { [weak self] in MainActor.assumeIsolated { self?.addSelectedWord() } }
        hotkey.onToggle = { [weak self] in MainActor.assumeIsolated { self?.toggle() } }
        hotkey.onEscape = { [weak self] in
            guard let self, self.state == .starting || self.state == .recording else { return false }
            // Answer the keyboard at once; stopping the mic happens after, so the Mac's audio can never
            // hold up typing system-wide.
            DispatchQueue.main.async { MainActor.assumeIsolated { self.cancel() } }
            return true
        }

        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        Task {
            try? await listener.prepare { [weak self] status in
                Task { @MainActor in self?.overlay.show(message: status, for: 6) }
            }
        }
        startHotkey(prompt: true)
        if cleaner.unreadable { toast("dictionary.json has a typo, so your words aren't being used. Fix it, then Reload dictionary.", seconds: 8) }
        if openedByHand { mainWindow.show() }
    }

    /// A message in the box, held until a dictation in progress is over.
    private func toast(_ message: String, seconds: Double = 2.5) {
        if state == .idle && !practicing {
            overlay.show(message: message, for: seconds)
        } else {
            heldMessages.append(message)
        }
    }

    private func showHeldMessages() {
        guard !heldMessages.isEmpty else { return }
        overlay.show(message: heldMessages.joined(separator: "  ·  "), for: 3)
        heldMessages = []
    }

    /// Clicking the Dock icon opens (or brings forward) the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show()
        return true
    }

    /// Closing the window keeps Flow Better running so ⌃⌘ still works.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Chris wants Start at login on. Turned on once, on the first launch of the Dock version; if he turns
    /// it off later it stays off.
    private func enableLoginOnce() {
        guard !Prefs.didAutoEnableLogin else { return }
        if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        Prefs.didAutoEnableLogin = true
    }

    private func wireModel() {
        model.periodWait = Prefs.periodWait
        model.startAtLogin = SMAppService.mainApp.status == .enabled
        model.cleanAction = { [weak self] text in self?.cleaner.clean(text) ?? text }
        model.onDictionaryChanged = { [weak self] in self?.applyDictionary() }
        model.onPeriodWaitChanged = { [weak self] wait in self?.listener.periodWait = wait }
        model.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.cleaner.removeFillers = Prefs.removeFillers
            self.micItem.title = "Mic: \(Prefs.micChoice ?? MicPicker.automaticName())"
            self.listener.keepWarm = Prefs.keepMicWarm
            self.listener.refreshWarmMic()   // a different mic or the switch turned on or off
        }
        model.setLoginAction = { [weak self] on in self?.setLogin(on) }
        model.startPracticeAction = { [weak self] in
            guard let self, self.state == .idle else { return }
            self.practicing = true
            self.model.practiceMessage = ""
            self.model.practiceLive = ""
            self.model.practicePieces = []
            self.model.practiceState = .starting
            self.begin()
        }
        model.stopPracticeAction = { [weak self] in
            guard let self, self.practicing else { return }
            self.toggle()
        }
        listener.periodWait = Prefs.periodWait
        listener.keepWarm = Prefs.keepMicWarm
    }

    // MARK: Dictation

    private func toggle() {
        switch state {
        case .idle: begin()
        case .recording: end()
        case .starting: stopWhenStarted = true
        case .finishing: break
        }
    }

    private func begin() {
        state = .starting
        learner.check()   // catch fixes to the last paste before moving on ("Learned" waits until after)
        dictationID += 1
        let id = dictationID
        stopWhenStarted = false
        startedAt = Date()
        listener.periodWait = Prefs.periodWait
        startTarget = practicing ? nil : DictationTarget.current()
        let coldMic = !listener.micIsWarm
        if !practicing { overlay.showListening() }
        if coldMic && !practicing { overlay.model.note = "mic starting, wait a second" }
        setIcon(recording: true)
        Task {
            do {
                try await listener.start()
                guard id == dictationID, state == .starting else { return }   // cancelled while starting
                state = .recording
                if practicing { model.practiceState = .listening }
                micItem.title = "Mic: \(listener.micName)"
                let note = micNote(using: listener.micName)
                overlay.model.note = note
                if practicing { model.practiceMessage = note }
                if stopWhenStarted { end() }
            } catch {
                // Cancelled while starting, or a newer dictation took over: nothing to undo here.
                guard id == dictationID, state == .starting, !(error is CancellationError) else { return }
                listener.cancel()
                state = .idle
                setIcon(recording: false)
                if practicing {
                    practicing = false
                    model.practiceState = .idle
                    model.practiceMessage = "Couldn't start listening: \(error.localizedDescription)"
                } else {
                    overlay.show(message: "Couldn't start listening: \(error.localizedDescription)", for: 4)
                }
                heldMessages = []
            }
        }
    }

    /// Shown in the box when the mic in use isn't the one Chris expects.
    private func micNote(using name: String) -> String {
        if let choice = Prefs.micChoice {
            return name == choice ? "" : "\(choice) not found, using \(name)"
        }
        if name.localizedCaseInsensitiveContains("Scarlett") { Prefs.seenScarlett = true; return "" }
        return Prefs.seenScarlett ? "Scarlett not found, using \(name)" : ""
    }

    private func end() {
        state = .finishing
        if practicing { endPractice(); return }
        overlay.showFinishing()
        let seconds = Date().timeIntervalSince(startedAt)
        Task {
            let raw = await listener.finish()
            let text = cleaner.clean(raw)
            setIcon(recording: false)
            state = .idle
            guard !text.isEmpty else {
                overlay.show(message: "Didn't catch anything.", for: 1.5)
                heldMessages = []
                return
            }
            let target = startTarget
            startTarget = nil
            guard AXIsProcessTrusted() else {
                targetApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                // Without Accessibility the paste keystroke does nothing; keep the words on the clipboard.
                Paster.copy(text)
                overlay.show(message: "Flow Better lost Accessibility permission, so your words are on the clipboard: press ⌘V. (Turn it back on in System Settings › Privacy & Security › Accessibility.)", for: 8)
                lastText = text
                Store.log(raw: raw, text: text, app: targetApp, seconds: seconds, mic: listener.micName,
                          lag: listener.averageLag, chunks: listener.chunks, pauses: listener.pieces.map(\.pause),
                          pauseFixes: listener.pauseFixes, warmMic: listener.startedWarm, preRoll: listener.preRollUsed)
                return
            }
            // If a pop-up took focus while Chris was talking, go back to where he started. Never paste blind.
            guard await Paster.readyToPaste(target) else {
                targetApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                Paster.copy(text)
                let name = target?.name ?? "the app you started in"
                overlay.show(message: "Couldn't get back to \(name), so your words are on the clipboard: press ⌘V.", for: 6)
                lastText = text
                Store.log(raw: raw, text: text, app: targetApp, seconds: seconds, mic: listener.micName,
                          lag: listener.averageLag, chunks: listener.chunks, pauses: listener.pieces.map(\.pause),
                          pauseFixes: listener.pauseFixes, warmMic: listener.startedWarm, preRoll: listener.preRollUsed)
                return
            }
            targetApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            overlay.hide()
            let field = AXText.focused()
            let start = field.flatMap { AXText.selectedRange(of: $0)?.location }
            let pasted = Paster.spaced(text, app: targetApp)
            Paster.paste(pasted, app: targetApp)
            learner.watchPaste(element: field, start: start, text: pasted)
            if !heldMessages.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    MainActor.assumeIsolated { if self?.state == .idle { self?.showHeldMessages() } }
                }
            }
            lastText = text
            Store.log(raw: raw, text: text, app: targetApp, seconds: seconds, mic: listener.micName,
                      lag: listener.averageLag, chunks: listener.chunks, pauses: listener.pieces.map(\.pause),
                      pauseFixes: listener.pauseFixes, warmMic: listener.startedWarm, preRoll: listener.preRollUsed)
            if windowIfOpened?.isVisible == true { model.reloadHistory() }
        }
    }

    /// Practice: the words go to the window's practice box. Nothing is pasted or logged.
    private func endPractice() {
        model.practiceState = .finishing
        Task {
            _ = await listener.finish()
            model.practicePieces = listener.pieces
            model.practiceLive = ""
            practicing = false
            setIcon(recording: false)
            state = .idle
            model.practiceState = .idle
            if listener.pieces.isEmpty { model.practiceMessage = "Didn't catch anything." }
            showHeldMessages()
        }
    }

    private func cancel() {
        listener.cancel()
        state = .idle
        setIcon(recording: false)
        if practicing {
            practicing = false
            model.practiceState = .idle
            model.practiceLive = ""
            model.practiceMessage = "Cancelled."
            state = .idle
            return
        }
        overlay.show(message: "Cancelled.", for: 0.8)
        if !heldMessages.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                MainActor.assumeIsolated { if self?.state == .idle { self?.showHeldMessages() } }
            }
        }
    }

    // MARK: Permissions

    private func startHotkey(prompt: Bool) {
        if hotkey.start() { return }
        if prompt {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            overlay.show(message: "Flow Better needs Accessibility (System Settings › Privacy & Security) to hear ⌃⌘ and paste.", for: 8)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.startHotkey(prompt: false) }
    }

    // MARK: Menu bar

    private func setIcon(recording: Bool) {
        statusItem.button?.image = AppDelegate.bubbleGlyph
        statusItem.button?.contentTintColor = recording ? .systemRed : nil
    }

    /// Menu bar version of the app icon: a speech bubble with a line of text and a cursor.
    private static let bubbleGlyph: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let box = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 4.5, width: 15, height: 10), xRadius: 3.2, yRadius: 3.2)
            box.lineWidth = 1.5
            box.stroke()
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: 4.2, y: 4.5)); tail.line(to: NSPoint(x: 3.4, y: 0.8)); tail.line(to: NSPoint(x: 7.6, y: 4.5))
            tail.lineWidth = 1.5; tail.lineJoinStyle = .round
            tail.stroke()
            NSBezierPath(roundedRect: NSRect(x: 4.6, y: 8.6, width: 6.2, height: 2), xRadius: 1, yRadius: 1).fill()
            NSBezierPath(rect: NSRect(x: 12, y: 7, width: 1.5, height: 5)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setIcon(recording: false)
        let menu = NSMenu()
        let title = NSMenuItem(title: "Tap ⌃⌘ to dictate · tap again to paste · Esc cancels", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        micItem.isEnabled = false
        micItem.title = "Mic: \(Prefs.micChoice ?? MicPicker.automaticName())"
        menu.addItem(micItem)
        menu.addItem(.separator())
        menu.addItem(item("Open Flow Better…", #selector(openWindow)))
        menu.addItem(item("Copy last dictation", #selector(copyLast)))
        menu.addItem(item("Open history", #selector(openHistory)))
        menu.addItem(item("Add selected word to dictionary  ⌃⌘=", #selector(addSelectedWordFromMenu)))
        menu.addItem(item("Edit dictionary…", #selector(editDictionary)))
        menu.addItem(item("Reload dictionary", #selector(reloadDictionary)))
        menu.addItem(.separator())
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(item("Quit Flow Better", #selector(quit)))
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Opening the menu bar menu: show the mic that would be used right now, and the real login state.
    func menuWillOpen(_ menu: NSMenu) {
        if state == .idle {
            let devices = MicPicker.inputDevices().map(\.name)
            let name = Prefs.micChoice.flatMap { devices.contains($0) ? $0 : nil } ?? MicPicker.automaticName()
            micItem.title = "Mic: \(name)"
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func copyLast() { if !lastText.isEmpty { Paster.copy(lastText) } }
    @objc private func openHistory() {
        if !FileManager.default.fileExists(atPath: Store.historyURL.path) {
            try? "".write(to: Store.historyURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(Store.historyURL)
    }
    @objc private func editDictionary() { NSWorkspace.shared.open(Cleaner.dictionaryURL) }
    @objc private func reloadDictionary() {
        applyDictionary()
        overlay.show(message: "Dictionary reloaded (\(cleaner.words.count) words).", for: 1.5)
    }
    private func applyDictionary() {
        cleaner = Cleaner.load()
        if cleaner.unreadable { toast("dictionary.json has a typo, so your words aren't being used. Fix it, then Reload dictionary.", seconds: 6) }
        cleaner.removeFillers = Prefs.removeFillers
        listener.refreshContext(cleaner.words)
    }
    private func addSelectedWord() {
        guard state == .idle else { return }
        Task { await learner.addSelection() }
    }
    /// From the menu, the menu just took focus: give it a moment to close so the selection is back.
    @objc private func addSelectedWordFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.addSelectedWord() }
        }
    }
    @objc private func openWindow() { mainWindow.show() }
    @objc private func toggleLogin() { setLogin(SMAppService.mainApp.status != .enabled) }
    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            overlay.show(message: "Couldn't change Start at login: \(error.localizedDescription)", for: 3)
        }
        let enabled = SMAppService.mainApp.status == .enabled
        loginItem.state = enabled ? .on : .off
        model.startAtLogin = enabled
    }

    /// A Dock app needs a real menu bar: app menu, Edit (so copy/paste work in the window's text boxes), Window.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Flow Better", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let open = NSMenuItem(title: "Open Flow Better Window", action: #selector(openWindow), keyEquivalent: "0")
        open.target = self
        appMenu.addItem(open)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Flow Better", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Flow Better", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
