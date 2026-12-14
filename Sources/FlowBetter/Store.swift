import Foundation

/// Flow Better's own folder: dictionary.json and history.jsonl (every dictation, one line each).
enum Store {
    static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Flow Better", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var historyURL: URL { folder.appendingPathComponent("history.jsonl") }

    static func log(raw: String, text: String, app: String?, seconds: Double, mic: String, lag: Double,
                    chunks: [String] = [], pauses: [Double?] = [], pauseFixes: Int = 0,
                    warmMic: Bool = false, preRoll: Double = 0) {
        let entry: [String: Any] = [
            "time": ISO8601DateFormatter().string(from: Date()),
            "app": app ?? "",
            "seconds": (seconds * 10).rounded() / 10,
            "mic": mic,
            "lag": (lag * 100).rounded() / 100,
            "heard": raw,
            "text": text,
            "chunks": chunks,          // one per pause: shows where the engine put its periods
            "pauses": pauses.map { $0.map { $0 as Any } ?? NSNull() },  // seconds of silence before each chunk
            "warmMic": warmMic,        // false = the mic started cold at the tap (first words at risk)
            "preRoll": (preRoll * 100).rounded() / 100,   // seconds of earlier audio the dictation began with
            "pauseFixes": pauseFixes,  // periods dropped because the pause was mid-sentence
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let handle = try? FileHandle(forWritingTo: historyURL) {
            // Throwing versions: a full disk is an error here, not a crash.
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? line.write(to: historyURL, atomically: true, encoding: .utf8)
        }
    }
}
