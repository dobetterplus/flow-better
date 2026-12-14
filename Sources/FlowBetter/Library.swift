import Foundation

/// Settings Chris picks in the window, remembered between launches.
enum Prefs {
    private static var d: UserDefaults { .standard }

    /// Period wait: a period Apple puts at a pause shorter than this (seconds) is dropped and the sentence
    /// continues. 0 = off. Default off: on Chris's 100 saved recordings his real sentence ends come at SHORTER
    /// pauses (median 0.8 s) than his thinking-pause periods (median 2.6 s), so any wait drops more real
    /// periods than stray ones. The slider is there to try it in the practice box.
    static let defaultPeriodWait = 0.0
    static let periodWaitRange: ClosedRange<Double> = 0...2
    static var periodWait: Double {
        get { let v = d.object(forKey: "periodWait") as? Double ?? defaultPeriodWait; return v < 0.05 ? 0 : v }
        set { d.set(newValue, forKey: "periodWait") }
    }

    /// Drop um / uh (on by default, as before).
    static var removeFillers: Bool {
        get { d.object(forKey: "removeFillers") as? Bool ?? true }
        set { d.set(newValue, forKey: "removeFillers") }
    }

    /// Keep the mic running between dictations (default on), so the first words aren't lost to the ~0.7 s an
    /// engine takes to wake up. Costs the orange mic dot staying on while Flow Better runs.
    static var keepMicWarm: Bool {
        get { d.object(forKey: "keepMicWarm") as? Bool ?? true }
        set { d.set(newValue, forKey: "keepMicWarm") }
    }

    /// The microphone's name, or nil for Automatic (Scarlett if plugged in, else the Mac's default).
    static var micChoice: String? {
        get { d.string(forKey: "micChoice") }
        set { d.set(newValue, forKey: "micChoice") }
    }

    /// Set the first time a Scarlett is the mic in use. Until then, Automatic never warns "Scarlett not found"
    /// (a Mac that has never had one shouldn't be told it's missing).
    static var seenScarlett: Bool {
        get { d.bool(forKey: "seenScarlett") }
        set { d.set(newValue, forKey: "seenScarlett") }
    }

    /// Set once Flow Better has turned Start at login on by itself (first launch of the Dock version only),
    /// so if Chris turns it off later it stays off.
    static var didAutoEnableLogin: Bool {
        get { d.bool(forKey: "didAutoEnableLogin") }
        set { d.set(newValue, forKey: "didAutoEnableLogin") }
    }
}

/// dictionary.json: "words" (spellings to get right) and "replacements" (say the left, get the right).
/// Every change rereads the file and edits only what it touches, so other keys ("_how" and anything else)
/// and words the Learner added a moment ago are kept. Written atomically.
enum DictionaryFile {
    struct Contents: Equatable {
        var words: [String] = []
        var replacements: [(spoken: String, written: String)] = []
        static func == (a: Contents, b: Contents) -> Bool {
            a.words == b.words && a.replacements.map { [$0.spoken, $0.written] } == b.replacements.map { [$0.spoken, $0.written] }
        }
    }

    static func load(_ url: URL = Cleaner.dictionaryURL) -> Contents {
        let json = Learner.loadJSON(url)
        let replacements = (json["replacements"] as? [String: String] ?? [:])
            .map { (spoken: $0.key, written: $0.value) }
            .sorted { $0.spoken.lowercased() < $1.spoken.lowercased() }
        return Contents(words: json["words"] as? [String] ?? [], replacements: replacements)
    }

    /// Reread, change, write. Returns false if the file couldn't be written.
    @discardableResult
    static func update(_ url: URL = Cleaner.dictionaryURL,
                       _ change: (inout [String], inout [String: String]) -> Void) -> Bool {
        guard var json = Learner.readJSON(url) else { Learner.onUnreadableFile?(url); return false }
        var words = json["words"] as? [String] ?? []
        var replacements = json["replacements"] as? [String: String] ?? [:]
        change(&words, &replacements)
        json["words"] = words
        json["replacements"] = replacements
        if json["_how"] == nil {
            json["_how"] = "words = spellings to get right (and fix the capitals on). replacements = say the left side, get the right side."
        }
        return Learner.saveJSON(json, to: url)
    }

    static func addWord(_ word: String, url: URL = Cleaner.dictionaryURL) {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        update(url) { words, _ in
            if let i = words.firstIndex(where: { $0.lowercased() == w.lowercased() }) { words[i] = w } else { words.append(w) }
        }
    }

    static func renameWord(_ old: String, to new: String, url: URL = Cleaner.dictionaryURL) {
        let w = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        update(url) { words, _ in
            if let i = words.firstIndex(of: old) { words[i] = w } else { words.append(w) }
            // no duplicates (case-insensitive), keep the first
            var seen = Set<String>()
            words = words.filter { seen.insert($0.lowercased()).inserted }
        }
    }

    static func removeWord(_ word: String, url: URL = Cleaner.dictionaryURL) {
        update(url) { words, _ in words.removeAll { $0 == word } }
    }

    static func setReplacement(spoken: String, written: String, replacing oldSpoken: String? = nil,
                               url: URL = Cleaner.dictionaryURL) {
        let s = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let w = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !w.isEmpty else { return }
        update(url) { _, replacements in
            if let oldSpoken, oldSpoken != s { replacements[oldSpoken] = nil }
            // one entry per spoken phrase, whatever its capitals
            for key in replacements.keys where key.lowercased() == s.lowercased() && key != s { replacements[key] = nil }
            replacements[s] = w
        }
    }

    static func removeReplacement(spoken: String, url: URL = Cleaner.dictionaryURL) {
        update(url) { _, replacements in replacements[spoken] = nil }
    }
}

/// learning.json: fixes Chris made to pasted text. "candidates" are seen once (waiting for a second time),
/// "learned" made it into the dictionary, "rejected" are ones Chris removed in the window (never relearned).
enum LearningFile {
    struct Item: Identifiable, Equatable {
        var id: String { key }
        let key: String
        let heard: String
        let fixed: String
        let learned: Bool   // false = seen once, still pending
        let kept: Bool      // Chris pressed Keep in the window
    }

    static func load(_ url: URL = Learner.learningURL) -> [Item] {
        let json = Learner.loadJSON(url)
        var items: [Item] = []
        for entry in json["learned"] as? [[String: Any]] ?? [] {
            guard let heard = entry["heard"] as? String, let fixed = entry["fixed"] as? String else { continue }
            let key = Learner.Fix(heard: heard, fixed: fixed).key
            if items.contains(where: { $0.key == key }) { continue }
            items.append(Item(key: key, heard: heard, fixed: fixed, learned: true, kept: entry["kept"] as? Bool ?? false))
        }
        for (key, entry) in (json["candidates"] as? [String: [String: Any]] ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let heard = entry["heard"] as? String, let fixed = entry["fixed"] as? String else { continue }
            items.append(Item(key: key, heard: heard, fixed: fixed, learned: false, kept: false))
        }
        return items
    }

    /// Keep: a learned fix is marked reviewed; a pending one goes into the dictionary now.
    static func keep(_ item: Item, url: URL = Learner.learningURL, dictionary: URL = Cleaner.dictionaryURL) {
        guard var json = Learner.readJSON(url) else { Learner.onUnreadableFile?(url); return }
        if item.learned {
            var learned = json["learned"] as? [[String: Any]] ?? []
            for i in learned.indices where Learner.Fix(heard: learned[i]["heard"] as? String ?? "",
                                                         fixed: learned[i]["fixed"] as? String ?? "").key == item.key {
                learned[i]["kept"] = true
            }
            json["learned"] = learned
        } else {
            var candidates = json["candidates"] as? [String: [String: Any]] ?? [:]
            candidates[item.key] = nil
            json["candidates"] = candidates
            var learned = json["learned"] as? [[String: Any]] ?? []
            learned.append(["heard": item.heard, "fixed": item.fixed, "kept": true,
                            "time": ISO8601DateFormatter().string(from: Date())])
            json["learned"] = learned
            guard Learner.addToDictionary(item.fixed, heardAs: item.heard, url: dictionary)
                    || Learner.readJSON(dictionary) != nil else { return }   // dictionary unreadable: change nothing
        }
        Learner.saveJSON(json, to: url)
    }

    /// Remove: forget the fix, take its "heard as" replacement out of the dictionary, and never learn it again.
    /// (For a replacement the written word stays in the word list; delete it there if it's wrong too. A fix
    /// that only changed capitals, hubspot -> HubSpot, IS the word, so the word goes.)
    static func remove(_ item: Item, url: URL = Learner.learningURL, dictionary: URL = Cleaner.dictionaryURL) {
        guard var json = Learner.readJSON(url) else { Learner.onUnreadableFile?(url); return }
        var candidates = json["candidates"] as? [String: [String: Any]] ?? [:]
        candidates[item.key] = nil
        json["candidates"] = candidates
        var learned = json["learned"] as? [[String: Any]] ?? []
        learned.removeAll {
            Learner.Fix(heard: $0["heard"] as? String ?? "", fixed: $0["fixed"] as? String ?? "").key == item.key
        }
        json["learned"] = learned
        var rejected = json["rejected"] as? [String] ?? []
        if !rejected.contains(item.key) { rejected.append(item.key) }
        json["rejected"] = rejected
        Learner.saveJSON(json, to: url)
        if item.learned {
            let capitalsOnly = item.heard.lowercased() == item.fixed.lowercased()
            DictionaryFile.update(dictionary) { words, replacements in
                for (k, v) in replacements where k.lowercased() == item.heard.lowercased() && v == item.fixed {
                    replacements[k] = nil
                }
                if capitalsOnly { words.removeAll { $0 == item.fixed } }
            }
        }
    }
}

/// history.jsonl, newest first.
enum HistoryFile {
    struct Entry: Identifiable, Equatable {
        let id: Int
        let time: Date?
        let text: String
    }

    static func load(_ url: URL = Store.historyURL, limit: Int = 1000) -> [Entry] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let iso = ISO8601DateFormatter()
        var out: [Entry] = []
        for (i, line) in content.split(separator: "\n").enumerated().reversed() {
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = json["text"] as? String, !text.isEmpty else { continue }
            out.append(Entry(id: i, time: (json["time"] as? String).flatMap { iso.date(from: $0) }, text: text))
            if out.count >= limit { break }
        }
        return out
    }
}
