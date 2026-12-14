import Foundation

/// Light cleanup, no AI: drop ums and uhs, apply Chris's dictionary, tidy spacing and capitals.
struct Cleaner {
    /// All of Chris's spoken phrases in one pattern, longest first, matched in a single pass so one rule's
    /// output is never rewritten by another ("flow" -> "Flow Better" can't turn "Flow Better" into "Flow Better Better").
    private var pattern: NSRegularExpression?
    /// Lowercased spoken phrase -> written text.
    private var written: [String: String] = [:]
    private(set) var words: [String] = []
    /// Drop um / uh (Settings; on by default).
    var removeFillers = true
    /// dictionary.json exists but isn't valid JSON (a typo): cleanup runs without it and the app says so.
    private(set) var unreadable = false

    static var dictionaryURL: URL { Store.folder.appendingPathComponent("dictionary.json") }

    static func load(_ url: URL = dictionaryURL) -> Cleaner {
        var cleaner = Cleaner()
        guard let json = Learner.readJSON(url) else { cleaner.unreadable = true; return cleaner }
        let words = (json["words"] as? [String]) ?? []
        let replacements = (json["replacements"] as? [String: String]) ?? [:]
        cleaner.words = words + replacements.values.filter { $0.count < 40 }

        // Spoken phrase -> written text. Plain words map to themselves so their capitals come out right.
        // A replacement wins over a word with the same spelling.
        for word in words where !word.isEmpty { cleaner.written[word.lowercased()] = word }
        for (spoken, text) in replacements where !spoken.isEmpty { cleaner.written[spoken.lowercased()] = text }
        let spoken = cleaner.written.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        guard !spoken.isEmpty else { return cleaner }
        let alternatives = spoken.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        cleaner.pattern = try? NSRegularExpression(pattern: "(?<![\\w.@])(?:\(alternatives))(?![\\w@])",
                                                   options: [.caseInsensitive])
        return cleaner
    }

    func clean(_ raw: String) -> String {
        var s = Cleaner.secondsFix(Cleaner.dollarDigits(raw))
        if removeFillers { s = Cleaner.dropFillers(s) }
        // A capital right after a comma is left over from a removed "um." ("button, um. And move" ->
        // "button, And move"). Lower it unless it's "I" or a name ("Thanks, Marisol" stays). Done before the
        // dictionary so Chris's own words keep their capitals ("Thanks, Pace is ready").
        s = s.replacing(#/(,\s+)([A-Z][a-z'’]+)\b/#) { m in
            let word = String(m.output.2)
            if word.hasPrefix("I'") || word.hasPrefix("I’") { return m.output.1 + word }
            let lower = word.lowercased().replacingOccurrences(of: "’", with: "'")
            return m.output.1 + (Listener.commonWord(lower) ? lower : word)
        }
        s = applyDictionary(s)
        s = s.replacing(#/\s+([,.!?;:])/#) { $0.output.1 }
        s = s.replacing(#/,\s*([.!?])/#) { $0.output.1 }
        s = s.replacing(#/\s{2,}/#, with: " ")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = s.first, ",;:".contains(first) { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return Cleaner.capitalizeSentences(s)
    }

    /// Every spoken phrase in one pass, longest match first.
    private func applyDictionary(_ text: String) -> String {
        guard let pattern else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let replacement = written[ns.substring(with: m.range).lowercased()] else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + replacement
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// Drop um / uh. Its comma or period goes with it ("button, um. And move" -> "button, And move"), except a
    /// period that ends the whole dictation stays: "Yeah, um." -> "Yeah."
    static func dropFillers(_ text: String) -> String {
        text.replacing(#/(?i)\b(?:um+|uh+|uhm+|erm+|hmm+)\b([,.]?)\s*/#) { m in
            guard m.output.1 == ".", m.range.upperBound == text.endIndex else { return "" }
            let before = text[..<m.range.lowerBound].trimmingCharacters(in: .whitespaces)
            guard let end = before.last, !".!?".contains(end) else { return "" }
            return "."
        }
    }

    /// Capital letter at the start and after each sentence end (fixes "Um, so..." -> "So..."), except:
    /// after an abbreviation with inner dots ("3 p.m. and", "e.g. this"), and on words that are meant to be
    /// lowercase ("iPhone", "dobetter.plus", "me@example.com").
    static func capitalizeSentences(_ text: String) -> String {
        let ns = text as NSString
        guard let re = try? NSRegularExpression(pattern: "(?:^|(?<=[.!?])\\s+)([a-z][^\\s]*)") else { return text }
        let abbreviation = try? NSRegularExpression(pattern: "^\\(?(?:[A-Za-z]{1,3}\\.){2,}$")
        var out = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = ns.substring(with: m.range(at: 1))
            if word.dropFirst().contains(where: \.isUppercase) { continue }                       // iPhone, eBay
            if word.trimmingCharacters(in: .punctuationCharacters).contains(where: { ".@".contains($0) }) { continue }
            if m.range.location > 0 {
                let before = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
                let previous = String(before.split(separator: " ").last ?? "")
                if let abbreviation, abbreviation.firstMatch(in: previous, range: NSRange(location: 0, length: (previous as NSString).length)) != nil { continue }
            }
            let first = NSRange(location: m.range(at: 1).location, length: 1)
            out = out.replacingCharacters(in: first, with: out.substring(with: first).uppercased()) as NSString
        }
        return out as String
    }

    // Apple writes small dollar amounts as words ("$one", "$twenty-five") but big ones as digits ("$47").
    // Turn "$" + number words into digits: "$one" -> "$1", "$twenty-five" -> "$25", "$one hundred" -> "$100",
    // "$two point five million" -> "$2.5 million" (million/billion stay words).
    private static let small: [String: Int] = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30,
        "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
    static func dollarDigits(_ text: String) -> String {
        let num = "zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand"
        guard let re = try? NSRegularExpression(pattern: "\\$((?:\\b(?:\(num))\\b(?:[\\s-]+(?:and[\\s-]+)?(?=(?:\(num))\\b))?)+)(?:\\s+point\\s+(zero|one|two|three|four|five|six|seven|eight|nine)\\b)?",
                                                options: [.caseInsensitive]) else { return text }
        var out = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: out.length)).reversed() {
            let words = out.substring(with: m.range(at: 1)).lowercased()
                .components(separatedBy: CharacterSet(charactersIn: " -")).filter { !$0.isEmpty && $0 != "and" }
            var total = 0, current = 0, ok = true
            for w in words {
                if let v = small[w] { current += v }
                else if w == "hundred" { current = max(current, 1) * 100 }
                else if w == "thousand" { total += max(current, 1) * 1000; current = 0 }
                else { ok = false }
            }
            guard ok else { continue }
            let n = total + current
            var digits = "$" + (n >= 10000 ? NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal) : "\(n)")
            if m.range(at: 2).location != NSNotFound, let d = small[out.substring(with: m.range(at: 2)).lowercased()] {
                digits += ".\(d)"
            }
            out = out.replacingCharacters(in: m.range, with: digits) as NSString
        }
        return out as String
    }

    // Apple hears "ninety second video" as the ordinal "92nd video". Only when a length word follows
    // (video, clip, spot...), so a real "92nd Street" is left alone.
    static func secondsFix(_ text: String) -> String {
        text.replacing(#/(?i)\b([2-9])2nd(?=\s+(?:video|videos|clip|clips|spot|spots|version|versions|cut|cuts|ad|ads|reel|reels|short|shorts|teaser|trailer|promo|intro|segment|piece|pitch|read|loop|take|takes|demo|commercial|preview|recap|explainer)\b)/#) {
            "\($0.output.1)0-second"
        }
    }
}
