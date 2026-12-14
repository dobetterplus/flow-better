import AppKit
import SwiftUI

/// `FlowBetter --selftest --snapshot <folder>`: draws each tab of the main window into PNGs, off screen.
/// For checking the look without launching a second copy of the app (no hotkey, no mic, no Dock icon).
@MainActor
enum Snapshot {
    static func render(to folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let fonts = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Fonts").standardizedFileURL
        for file in (try? FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil)) ?? [] {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
        Theme.registerFonts()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel()
        model.reloadAll()
        model.practicePieces = [Listener.Piece(text: "I agree with two.", pause: nil),
                                Listener.Piece(text: "And three.", pause: 0.4),
                                Listener.Piece(text: "Just save these.", pause: 2.7),
                                Listener.Piece(text: "to the brain.", pause: 1.1)]
        model.periodWait = 0.8
        model.cleanAction = { Cleaner.load().clean($0) }
        // Every tab in light and dark, then the Dictionary with the rail collapsed (also in both).
        var shots: [(String, AppModel.Tab, Bool, Bool)] = []
        for dark in [false, true] {
            for tab in AppModel.Tab.allCases { shots.append(("\(tab.rawValue)-\(dark ? "dark" : "light")", tab, dark, false)) }
            shots.append(("Dictionary-collapsed-\(dark ? "dark" : "light")", .dictionary, dark, true))
        }
        for (name, tab, dark, collapsed) in shots {
            let t0 = Date()
            model.tab = tab
            model.railCollapsed = collapsed
            let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 780, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let view = NSHostingView(rootView: MainView(model: model))
            view.frame = NSRect(x: 0, y: 0, width: 780, height: 600)
            window.contentView = view
            window.orderFrontRegardless()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = folder.appendingPathComponent("\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("wrote", url.path, String(format: "%.1f s", Date().timeIntervalSince(t0) - 0.8))
            window.orderOut(nil)
        }
        model.railCollapsed = false
    }
}
