import AppKit

if CommandLine.arguments.contains("--selftest") {
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
        MainActor.assumeIsolated { Snapshot.render(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
        exit(0)
    }
    // Regression check: clean each line (a JSON string) of a file with Chris's real dictionary, print JSON lines.
    if let i = CommandLine.arguments.firstIndex(of: "--clean"), i + 1 < CommandLine.arguments.count,
       let content = try? String(contentsOfFile: CommandLine.arguments[i + 1], encoding: .utf8) {
        let cleaner = Cleaner.load()
        for line in content.split(separator: "\n") {
            guard let raw = try? JSONDecoder().decode(String.self, from: Data(line.utf8)),
                  let out = try? JSONEncoder().encode(cleaner.clean(raw)) else { print("\"\""); continue }
            print(String(decoding: out, as: UTF8.self))
        }
        exit(0)
    }
    exit(MainActor.assumeIsolated { SelfTest.run() })
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)   // Dock app with a window (was menu-bar only until 11/5)
    app.run()
}
