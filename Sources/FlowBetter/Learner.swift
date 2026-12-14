import AppKit
import ApplicationServices

/// Flow Better learning, no AI:
/// 1. Add a word: select it anywhere, press Control+Command+= (or use the menu), and it joins the dictionary.
/// 2. Learn from fixes: after a paste, Flow Better rereads the text box a few times. When Chris retypes a word
///    into a name or special term (clawed -> Claude, Final Cup Pro -> Final Cut Pro) the same way twice,
///    the fix goes into the dictionary. Plain-word rewrites (good -> great) are never learned.
/// Pending fixes and everything learned live in learning.json, next to dictionary.json.
@MainActor
final class Learner {
    var onMessage: ((String) -> Void)?
    var onDictionaryChanged: (() -> Void)?

    private struct Watch {
        let element: AXUIElement
        let start: Int
        let text: String
        var seen: Set<String> = []
        /// The field right after the paste landed: the words around the paste, so a fix to its first or
        /// last word still has unchanged neighbors to line up against.
        var baseline: String?
    }
    private var watch: Watch?
    private var generation = 0

    nonisolated static var learningURL: URL { Store.folder.appendingPathComponent("learning.json") }
    nonisolated static let timesBeforeLearning = 2

    // MARK: 1. Add the selected word

    func addSelection() async {
        try? await Task.sleep(for: .milliseconds(250))   // let the shortcut keys come up first
        var text = AXText.focused().flatMap { AXText.selectedText(of: $0) } ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = await Paster.copySelection() ?? ""
        }
        let word = Learner.tidy(text)
        guard !word.isEmpty else {
            onMessage?("Select a word or name first, then press ⌃⌘=.")
            return
        }
        guard word.count <= 60, word.split(separator: " ").count <= 5 else {
            onMessage?("That's a lot. Select just the word or name.")
            return
        }
        if Learner.readJSON(Cleaner.dictionaryURL) == nil {
            return   // unreadable file: onUnreadableFile already told Chris
        } else if Learner.addToDictionary(word, heardAs: nil) {
            onDictionaryChanged?()
            onMessage?("Added to your dictionary: \(word)")
        } else {
            onMessage?("Already in your dictionary: \(word)")
        }
    }

    // MARK: 2. Learn from fixes

    /// Start watching the text that was just pasted. `start` is where the paste began in the field.
    func watchPaste(element: AXUIElement?, start: Int?, text: String) {
        check()
        generation += 1
        guard let element, let start else { watch = nil; return }
        watch = Watch(element: element, start: start, text: text)
        let current = generation
        for delay in [0.4, 1.2] {   // read the field once the paste has landed
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current, var w = self.watch, w.baseline == nil,
                          let value = AXText.value(of: w.element), Learner.pasteIntact(w.text, in: value as NSString, at: w.start)
                    else { return }
                    w.baseline = value
                    self.watch = w
                }
            }
        }
        for (delay, last) in [(20.0, false), (60.0, false), (120.0, true)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.check()
                    if last { self.watch = nil }
                }
            }
        }
    }

    /// Reread the field and record any new fixes. Also called right before the next dictation starts.
    func check() {
        guard var w = watch, let value = AXText.value(of: w.element) else { return }
        for fix in Learner.findFixes(pasted: w.text, field: value as NSString, start: w.start,
                                     baseline: w.baseline.map { $0 as NSString })
        where !w.seen.contains(fix.key) {
            w.seen.insert(fix.key)
            record(fix)
        }
        watch = w
    }

    private func record(_ fix: Fix) {
        guard var learning = Learner.readJSON(Learner.learningURL) else {   // typo in learning.json: leave it alone
            Learner.onUnreadableFile?(Learner.learningURL)
            return
        }
        // Removed in the window: never learn it again.
        if (learning["rejected"] as? [String] ?? []).contains(fix.key) { return }
        var candidates = learning["candidates"] as? [String: [String: Any]] ?? [:]
        var entry = candidates[fix.key] ?? ["heard": fix.heard, "fixed": fix.fixed, "count": 0]
        let count = (entry["count"] as? Int ?? 0) + 1
        entry["count"] = count
        entry["last"] = ISO8601DateFormatter().string(from: Date())
        if count >= Learner.timesBeforeLearning {
            candidates[fix.key] = nil
            var learned = learning["learned"] as? [[String: Any]] ?? []
            learned.append(["heard": fix.heard, "fixed": fix.fixed, "time": entry["last"] ?? ""])
            learning["learned"] = learned
            if Learner.addToDictionary(fix.fixed, heardAs: fix.heard) {
                onDictionaryChanged?()
                onMessage?("Learned: \(fix.fixed)")
            }
        } else {
            candidates[fix.key] = entry
        }
        learning["candidates"] = candidates
        learning["_how"] = "Fixes you made to pasted text. A fix moves into the dictionary the second time you make it."
        Learner.saveJSON(learning, to: Learner.learningURL)
    }

    struct Fix: Equatable {
        let heard: String
        let fixed: String
        var key: String { heard.lowercased() + " → " + fixed }
    }

    /// Compare what was pasted with what's in the field now. Returns fixes worth learning:
    /// a few words swapped for a name or special term, or a word recapitalized like a brand (hubspot -> HubSpot).
    nonisolated static func pasteIntact(_ pasted: String, in field: NSString, at start: Int) -> Bool {
        let length = (pasted as NSString).length
        return start >= 0 && start + length <= field.length
            && field.substring(with: NSRange(location: start, length: length)) == pasted
    }

    /// `baseline` is the field right after the paste (nil if it couldn't be read). With it, the words around
    /// the paste are compared too, so a fix to the paste's first or last word is caught.
    nonisolated static func findFixes(pasted: String, field: NSString, start: Int, baseline: NSString? = nil) -> [Fix] {
        let pastedOnly = pasted.split(whereSeparator: \.isWhitespace).map(String.init)
        guard pastedOnly.count >= 3 else { return [] }
        var context: (before: [String], after: [String], fieldStart: Bool, fieldEnd: Bool)?
        if let baseline, pasteIntact(pasted, in: baseline, at: start) {
            let end = start + (pasted as NSString).length
            let bLo = max(0, start - 300), bHi = min(baseline.length, end + 300)
            let prefix = baseline.substring(with: NSRange(location: bLo, length: start - bLo))
            let suffix = baseline.substring(with: NSRange(location: end, length: bHi - end))
            var before = prefix.split(whereSeparator: \.isWhitespace).map(String.init)
            var after = suffix.split(whereSeparator: \.isWhitespace).map(String.init)
            if bLo > 0, !before.isEmpty { before.removeFirst() }   // may be a cut-off word
            if bHi < baseline.length, !after.isEmpty { after.removeLast() }
            // Text glued to the paste (no space between) would merge into one word in the field: leave it out.
            if let c = prefix.last, !c.isWhitespace, pasted.first?.isWhitespace == false, !before.isEmpty { before.removeLast() }
            if let c = suffix.first, !c.isWhitespace, pasted.last?.isWhitespace == false, !after.isEmpty { after.removeFirst() }
            context = (before, after,
                       bLo == 0 && prefix.allSatisfy(\.isWhitespace), bHi == baseline.length && suffix.allSatisfy(\.isWhitespace))
        }
        let pastedTokens = (context?.before ?? []) + pastedOnly + (context?.after ?? [])
        let pastedRange = (context?.before.count ?? 0)..<((context?.before.count ?? 0) + pastedOnly.count)
        let lo = max(0, start - 300)
        let hi = min(field.length, start + (pasted as NSString).length + 300)
        guard hi > lo else { return [] }
        var fieldTokens = field.substring(with: NSRange(location: lo, length: hi - lo))
            .split(whereSeparator: \.isWhitespace).map(String.init)
        if lo > 0, !fieldTokens.isEmpty { fieldTokens.removeFirst() }      // may be a cut-off word
        if hi < field.length, !fieldTokens.isEmpty { fieldTokens.removeLast() }

        let a = pastedTokens.map(key), b = fieldTokens.map(key)
        let n = a.count, m = b.count
        guard m > 0 else { return [] }
        // Longest common run of words, then walk it to find what changed.
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        guard dp[0][0] >= 2 else { return [] }   // not the same text anymore

        // Walk the common run into a list of steps: same word, word removed, word added.
        var steps: [(i: Int?, j: Int?)] = []
        var i = 0, j = 0
        while i < n && j < m {
            if a[i] == b[j] { steps.append((i, j)); i += 1; j += 1 }
            else if dp[i + 1][j] >= dp[i][j + 1] { steps.append((i, nil)); i += 1 }
            else { steps.append((nil, j)); j += 1 }
        }
        while i < n { steps.append((i, nil)); i += 1 }   // words left over at the end count too
        while j < m { steps.append((nil, j)); j += 1 }

        func sentenceStart(_ fieldIndex: Int) -> Bool {
            fieldIndex == 0 || fieldTokens[fieldIndex - 1].last.map { ".!?".contains($0) } == true
        }
        func capitalized(_ t: String) -> Bool { t.first?.isUppercase == true }

        var fixes: [Fix] = []
        var k = 0
        while k < steps.count {
            let step = steps[k]
            if let pi = step.i, let fj = step.j {
                // Same word, but recapitalized: hubspot -> HubSpot, marisol -> Marisol (not at a sentence start).
                let was = strip(pastedTokens[pi]), now = strip(fieldTokens[fj])
                // A plain word capitalized mid-sentence is emphasis or a heading ("if" -> "If", "build" ->
                // "BUILD"), not a name: only names (marisol -> Marisol) and brand capitals count.
                if pastedRange.contains(pi), was != now, !shouting(now),
                   (was == was.lowercased()
                    && (innerCapital(now) || (capitalized(now) && !sentenceStart(fj) && !Listener.commonWord(was))))
                   || (!innerCapital(was) && innerCapital(now)) {   // Hubspot -> HubSpot
                    fixes.append(Fix(heard: was, fixed: now))
                }
                k += 1
                continue
            }
            // A run of changes. It only counts with unchanged words on both sides.
            var e = k
            while e < steps.count, steps[e].i == nil || steps[e].j == nil { e += 1 }
            defer { k = e }
            let dels = steps[k..<e].compactMap { $0.i }, ins = steps[k..<e].compactMap { $0.j }
            guard dels.contains(where: pastedRange.contains) else { continue }   // a change to the paste itself
            // Unchanged words on both sides, or the very start/end of the field. At the edges, more words
            // added than removed means typing before or after the paste, not a fix.
            let leftEdge = k == 0, rightEdge = e == steps.count
            if leftEdge && context?.fieldStart != true { continue }
            if rightEdge && context?.fieldEnd != true { continue }
            if (leftEdge || rightEdge) && ins.count > dels.count { continue }
            guard (1...3).contains(dels.count), (1...4).contains(ins.count) else { continue }
            guard isSpecial(ins.map { strip(fieldTokens[$0]) }, firstIsSentenceStart: sentenceStart(ins[0])) else { continue }
            // Pull in neighboring capitalized words so a fix inside a name stays tied to it
            // ("Final Cup Pro" -> "Final Cut Pro", never "cup" -> "Cut" everywhere).
            var before: [Int] = [], after: [Int] = []
            var x = k - 1
            while x >= 0, steps[x].i != nil, let fj = steps[x].j, capitalized(fieldTokens[fj]), !sentenceStart(fj) {
                before.insert(x, at: 0); x -= 1
            }
            x = e
            while x < steps.count, steps[x].i != nil, let fj = steps[x].j, capitalized(fieldTokens[fj]) {
                after.append(x); x += 1
            }
            let heardWords = before.map { strip(pastedTokens[steps[$0].i!]) } + dels.map { strip(pastedTokens[$0]) }
                + after.map { strip(pastedTokens[steps[$0].i!]) }
            let fixedWords = before.map { strip(fieldTokens[steps[$0].j!]) } + ins.map { strip(fieldTokens[$0]) }
                + after.map { strip(fieldTokens[steps[$0].j!]) }
            let heard = heardWords.filter { !$0.isEmpty }.joined(separator: " ")
            let fixed = fixedWords.filter { !$0.isEmpty }.joined(separator: " ")
            guard !heard.isEmpty, !fixed.isEmpty, fixed.count <= 40, heard.lowercased() != fixed.lowercased() else { continue }
            fixes.append(Fix(heard: heard, fixed: fixed))
        }
        return fixes
    }

    /// A name or special term: has a digit, a capital inside the word, a capital that isn't starting a
    /// sentence, or isn't in the Mac's spelling dictionary.
    nonisolated static func isSpecial(_ tokens: [String], firstIsSentenceStart: Bool) -> Bool {
        for (index, token) in tokens.enumerated() {
            if shouting(token) { continue }   // REALLY: emphasis on a plain word
            if token.contains(where: \.isNumber) { return true }
            if token.dropFirst().contains(where: \.isUppercase) { return true }
            if let first = token.first, first.isUppercase, !(index == 0 && firstIsSentenceStart), token != "I" { return true }
            if !knownWord(token.lowercased()) { return true }
        }
        return false
    }

    nonisolated static func innerCapital(_ token: String) -> Bool { token.dropFirst().contains(where: \.isUppercase) }

    /// A plain word in all capitals (REALLY, BUILD). Acronyms that aren't words (JSON, HIPAA) don't count.
    nonisolated static func shouting(_ token: String) -> Bool {
        token.count >= 2 && token == token.uppercased() && token.contains(where: \.isLetter)
            && Listener.plainEnglish(token.lowercased())
    }

    nonisolated static func knownWord(_ word: String) -> Bool {
        let check = {
            NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0).location == NSNotFound
        }
        return Thread.isMainThread ? check() : DispatchQueue.main.sync(execute: check)
    }

    nonisolated private static func key(_ token: String) -> String { strip(token).lowercased() }

    nonisolated private static func strip(_ token: String) -> String {
        token.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces))
    }

    nonisolated static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'“”‘’()[]").union(.whitespaces))
    }

    // MARK: Dictionary file

    /// Adds a word (keeping Chris's capitals) and, when given, a "heard as" spelling that turns into it.
    /// Returns false when nothing changed.
    @discardableResult
    nonisolated static func addToDictionary(_ word: String, heardAs: String?, url: URL = Cleaner.dictionaryURL) -> Bool {
        guard var json = readJSON(url) else { onUnreadableFile?(url); return false }
        var words = json["words"] as? [String] ?? []
        var replacements = json["replacements"] as? [String: String] ?? [:]
        var changed = false
        if let index = words.firstIndex(where: { $0.lowercased() == word.lowercased() }) {
            if words[index] != word { words[index] = word; changed = true }
        } else {
            words.append(word); changed = true
        }
        if let heard = heardAs?.lowercased(), heard != word.lowercased(), replacements[heard] != word {
            replacements[heard] = word; changed = true
        }
        guard changed else { return false }
        json["words"] = words
        json["replacements"] = replacements
        if json["_how"] == nil {
            json["_how"] = "words = spellings to get right (and fix the capitals on). replacements = say the left side, get the right side."
        }
        return saveJSON(json, to: url)
    }

    /// The file's contents; [:] when it doesn't exist yet; nil when it exists but can't be read as JSON
    /// (a typo from editing it by hand). Never write over a file that came back nil: see saveJSON.
    nonisolated static func readJSON(_ url: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }   // empty file
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    nonisolated static func loadJSON(_ url: URL) -> [String: Any] { readJSON(url) ?? [:] }

    /// Told when a save was refused because the file on disk doesn't parse (AppDelegate shows it in the box).
    nonisolated(unsafe) static var onUnreadableFile: ((URL) -> Void)?

    /// Writes atomically. Refuses (returns false) when the file already on disk can't be read: whatever was
    /// loaded from it came back empty, so writing would wipe Chris's whole dictionary or learning list.
    @discardableResult
    nonisolated static func saveJSON(_ json: [String: Any], to url: URL) -> Bool {
        if readJSON(url) == nil {
            onUnreadableFile?(url)
            return false
        }
        guard let data = try? JSONSerialization.data(withJSONObject: json,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}
