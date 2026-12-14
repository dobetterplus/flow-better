import Foundation
import CoreGraphics
import AVFoundation
import Speech
import ObjCGuard

/// `FlowBetter --selftest`: checks the no-AI learning and pause rules without the mic or the UI.
enum SelfTest {
    static func run() -> Int32 {
        var failures = 0
        func expect(_ ok: Bool, _ label: String) {
            print(ok ? "PASS" : "FAIL", label)
            if !ok { failures += 1 }
        }
        // Dollar amounts Apple spells out
        expect(Cleaner.dollarDigits("Is the $one test of job search") == "Is the $1 test of job search", "$one -> $1")
        expect(Cleaner.dollarDigits("about $twenty-five a week") == "about $25 a week", "$twenty-five -> $25")
        expect(Cleaner.dollarDigits("$one hundred and fifty") == "$150", "$one hundred and fifty -> $150")
        expect(Cleaner.dollarDigits("$two point five million") == "$2.5 million", "$two point five million -> $2.5 million")
        expect(Cleaner.dollarDigits("$five thousand dollars") == "$5000 dollars", "$five thousand -> $5000")
        expect(Cleaner.dollarDigits("$47 and one more thing") == "$47 and one more thing", "digits untouched")
        expect(Cleaner.dollarDigits("$one and done") == "$1 and done", "trailing 'and' not eaten")
        expect(Cleaner.dollarDigits("one thing, then $ten") == "one thing, then $10", "plain 'one' untouched")

        // "ninety second" heard as "92nd"
        expect(Cleaner.secondsFix("and a 92nd video can go on LinkedIn") == "and a 90-second video can go on LinkedIn", "92nd video -> 90-second video")
        expect(Cleaner.secondsFix("a 32nd clip") == "a 30-second clip", "32nd clip -> 30-second clip")
        expect(Cleaner.secondsFix("on 92nd Street") == "on 92nd Street", "92nd Street untouched")

        // Pause periods
        expect(Listener.endsMidThought("I want to talk to the."), "period after 'the' is a pause")
        expect(Listener.endsMidThought("So I'm."), "period after I'm is a pause")
        expect(!Listener.endsMidThought("I love it."), "real sentence end kept")
        expect(!Listener.endsMidThought("Is that true?"), "question mark kept")
        expect(!Listener.endsMidThought("Wait..."), "ellipsis kept")

        // Putting pieces back together at pauses (Listener.assemble)
        typealias P = Listener.Piece
        func joined(_ pieces: [P], wait: Double = 0) -> String { Listener.assemble(pieces, periodWait: wait).text }
        expect(joined([P(text: "I want to talk to the.", pause: nil), P(text: "Team about it.", pause: 2)])
               == "I want to talk to the team about it.", "dangler rule still drops the period")
        expect(joined([P(text: "Just save these.", pause: 2.7), P(text: "to the brain.", pause: nil)])
               == "Just save these to the brain.", "Apple's lowercase next piece drops the period")
        expect(joined([P(text: "Can you find out?", pause: 4.8), P(text: "how I can do it.", pause: nil)])
               == "Can you find out how I can do it.", "lowercase next piece drops a question mark too")
        expect(joined([P(text: "See you at 3 p.m.", pause: 0.2), P(text: "and then lunch.", pause: 0.2)], wait: 1)
               == "See you at 3 p.m. and then lunch.", "p.m. keeps its dots")
        expect(joined([P(text: "I love it.", pause: nil), P(text: "Then we left.", pause: 0.3)])
               == "I love it. Then we left.", "Period wait off: real sentence end kept")
        expect(joined([P(text: "I agree with two.", pause: nil), P(text: "And three.", pause: 0.4)], wait: 0.8)
               == "I agree with two and three.", "Period wait 0.8: 0.4 s pause drops the period, next word lowercased")
        expect(joined([P(text: "I agree with two.", pause: nil), P(text: "And three.", pause: 1.2)], wait: 0.8)
               == "I agree with two. And three.", "Period wait 0.8: 1.2 s pause keeps the period")
        expect(joined([P(text: "I agree with two.", pause: nil), P(text: "And three.", pause: nil)], wait: 0.8)
               == "I agree with two. And three.", "unmeasured pause never drops by time")
        expect(joined([P(text: "We met.", pause: nil), P(text: "Marisol said yes.", pause: 0.3)], wait: 0.8)
               == "We met Marisol said yes.", "name keeps its capital after a dropped period")
        expect(joined([P(text: "Is it ready?", pause: nil), P(text: "Then ship it.", pause: 0.2)], wait: 0.8)
               == "Is it ready? Then ship it.", "Period wait leaves question marks alone")
        expect(Listener.commonWord("team") && !Listener.commonWord("marisol") && !Listener.commonWord("claude"),
               "word list tells plain words from names")
        expect(Listener.assemble([P(text: "One.", pause: nil), P(text: "two.", pause: 1), P(text: "Three.", pause: 3)],
                                 periodWait: 0).dropped == [false, true, false], "dropped list lines up with pieces")

        // Measuring a pause from the mic level (20 ms samples: talk 0-1 s, silence 1-2.5 s, talk 2.5-4 s)
        var tl: [Listener.LevelSample] = []
        for i in 0..<200 {
            let t = Double(i) * 0.02
            tl.append(Listener.LevelSample(start: t, end: t + 0.02, db: (t >= 1 && t < 2.5) ? -70 : -22))
        }
        let s1 = Listener.longestSilence(tl, between: 1.3, and: 2.4) ?? -1
        expect(abs(s1 - 1.5) < 0.05, "silence measured in full even when Apple's times cut into it: \(s1)")
        let s2 = Listener.longestSilence(tl, between: 0.9, and: 2.7) ?? -1
        expect(abs(s2 - 1.5) < 0.05, "silence found when Apple's times overshoot it: \(s2)")
        let s3 = Listener.longestSilence(tl, between: 3.2, and: 3.4) ?? -1
        expect(s3 == 0, "no silence near a break in steady talk: \(s3)")
        expect(Listener.longestSilence(Array(tl.prefix(5)), between: 0, and: 0.1) == nil, "too little audio: not measured")

        // um / uh switch
        var keepUms = Cleaner()
        keepUms.removeFillers = false
        expect(keepUms.clean("so um I think") == "So um I think", "um kept when the switch is off")
        expect(Cleaner().clean("so um I think") == "So I think", "um removed by default")
        let umCap = Cleaner().clean("So if I press this button, um. And move the slider")
        expect(umCap == "So if I press this button, and move the slider", "no capital left after a removed 'um.': \(umCap)")
        let nameKept = Cleaner().clean("Thanks, Marisol. Talk soon, I'll call")
        expect(nameKept == "Thanks, Marisol. Talk soon, I'll call", "names and I after a comma keep capitals: \(nameKept)")

        // Dictionary file edits (on a temp copy, never Chris's real files)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("flowbetter-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let dict = temp.appendingPathComponent("dictionary.json")
        let learn = temp.appendingPathComponent("learning.json")
        Learner.saveJSON(["_how": "keep me", "extra": ["x": 1], "words": ["HubSpot"], "replacements": ["btw": "by the way"]], to: dict)
        DictionaryFile.addWord("Marisol", url: dict)
        DictionaryFile.addWord("hubspot", url: dict)   // same word, new capitals: replaced, not doubled
        DictionaryFile.setReplacement(spoken: "clawed", written: "Claude", url: dict)
        DictionaryFile.setReplacement(spoken: "bee tee dubs", written: "by the way", replacing: "btw", url: dict)
        DictionaryFile.renameWord("Marisol", to: "Marisol Smith", url: dict)
        let saved = Learner.loadJSON(dict)
        expect(saved["_how"] as? String == "keep me" && saved["extra"] != nil, "other keys in dictionary.json kept")
        expect(saved["words"] as? [String] == ["hubspot", "Marisol Smith"], "words added/renamed: \(saved["words"] ?? "")")
        expect(saved["replacements"] as? [String: String] == ["clawed": "Claude", "bee tee dubs": "by the way"],
               "replacements added/edited: \(saved["replacements"] ?? "")")
        expect(Cleaner.load(dict).clean("ask clawed about it") == "Ask Claude about it", "new replacement used by cleanup")
        DictionaryFile.removeWord("hubspot", url: dict)
        DictionaryFile.removeReplacement(spoken: "bee tee dubs", url: dict)
        let after = DictionaryFile.load(dict)
        expect(after.words == ["Marisol Smith"] && after.replacements.map(\.spoken) == ["clawed"], "deletes work")

        // Learned fixes: keep a pending one, remove a learned one
        Learner.saveJSON(["_how": "x",
                          "candidates": ["blue harbor → Blueharbor": ["heard": "blue harbor", "fixed": "Blueharbor", "count": 1]],
                          "learned": [["heard": "clawed", "fixed": "Claude", "time": "t"]]], to: learn)
        let items = LearningFile.load(learn)
        expect(items.count == 2 && items[0].learned && !items[1].learned, "learned and pending fixes listed: \(items.map(\.key))")
        LearningFile.keep(items[1], url: learn, dictionary: dict)
        LearningFile.remove(items[0], url: learn, dictionary: dict)
        let l2 = Learner.loadJSON(learn)
        expect((l2["candidates"] as? [String: Any])?.isEmpty == true, "kept fix leaves the pending list")
        expect((l2["rejected"] as? [String]) == ["clawed → Claude"], "removed fix never learned again")
        let d2 = DictionaryFile.load(dict)
        expect(d2.replacements.map { $0.spoken + "=" + $0.written } == ["blue harbor=Blueharbor"]
               && d2.words.contains("Blueharbor"), "dictionary follows keep/remove: \(d2.replacements.map(\.spoken))")

        // Learning from fixes
        func fixes(_ pasted: String, _ field: String, at start: Int = 0) -> [Learner.Fix] {
            Learner.findFixes(pasted: pasted, field: field as NSString, start: start)
        }
        let a = fixes("I asked clawed in the panel about it.", "I asked Claude in the panel about it.")
        expect(a == [Learner.Fix(heard: "clawed", fixed: "Claude")], "clawed -> Claude learned: \(a)")
        let b = fixes("put it in Final Cup Pro and export", "put it in Final Cut Pro and export")
        expect(b == [Learner.Fix(heard: "Final Cup Pro", fixed: "Final Cut Pro")], "Final Cup Pro -> Final Cut Pro learned as a phrase: \(b)")
        let c = fixes("this is a good idea for sure", "this is a great idea for sure")
        expect(c.isEmpty, "plain rewrite good -> great ignored: \(c)")
        let d = fixes("we use hubspot for the CRM", "we use HubSpot for the CRM")
        expect(d == [Learner.Fix(heard: "hubspot", fixed: "HubSpot")], "hubspot -> HubSpot learned: \(d)")
        let prefix = "Notes from earlier. "
        let e = fixes("talk to marisol about it today", prefix + "talk to Marisol about it today and more typing",
                      at: (prefix as NSString).length)
        expect(e == [Learner.Fix(heard: "marisol", fixed: "Marisol")], "name capitalized mid-sentence: \(e)")
        let f = fixes("the meeting went well today", "the meeting went well today. Then I typed more stuff after it")
        expect(f.isEmpty, "typing after the paste ignored: \(f)")
        let h = fixes("ask Lisa about the clawed setup today", "ask Lisa about the Claude setup today")
        expect(h == [Learner.Fix(heard: "clawed", fixed: "Claude")], "lowercase neighbor not pulled in: \(h)")
        let i = fixes("I said that. Clawed is great at this", "I said that. Claude is great at this")
        expect(i.isEmpty, "sentence-start fix skipped (can't tell a name from a normal word there): \(i)")
        let j = fixes("we should talk to marisol about clawed this week", "we should talk to Marisol about Claude this week")
        expect(j == [Learner.Fix(heard: "marisol", fixed: "Marisol"), Learner.Fix(heard: "clawed", fixed: "Claude")], "two fixes in one paste: \(j)")
        let k = fixes("it went well today then we left early", "it went well today. Then we left early")
        expect(k.isEmpty, "adding a period and capital isn't learned: \(k)")
        let g = fixes("I have three things to say", "Totally different text here now")
        expect(g.isEmpty, "unrelated field ignored: \(g)")

        // ---- 11/30 audit fixes ----

        // Cleanup with Chris-style dictionary entries (temp file)
        let cdict = temp.appendingPathComponent("cleaner.json")
        Learner.saveJSON(["words": ["Flow Better", "Pace", "Claude", "Marisol", "iPhone"],
                          "replacements": ["clawed": "Claude", "clawed code": "Claude Code", "flow": "Flow Better"]], to: cdict)
        let cl = Cleaner.load(cdict)
        func cleans(_ input: String, _ want: String, _ label: String) {
            let got = cl.clean(input)
            expect(got == want, "\(label): \(got)")
        }
        cleans("Yeah, Flow Better works", "Yeah, Flow Better works", "dictionary word after a comma keeps its capitals")
        cleans("Thanks, Pace is ready", "Thanks, Pace is ready", "Pace after a comma stays Pace")
        cleans("Yeah, flow Better works", "Yeah, Flow Better works", "lowercased 'flow Better' fixed by the dictionary")
        cleans("Flow Better works great", "Flow Better works great", "no 'Flow Better Better' from a flow -> Flow Better rule")
        cleans("I use flow every day", "I use Flow Better every day", "flow -> Flow Better still applies on its own")
        cleans("ask clawed code about it", "Ask Claude Code about it", "longest phrase wins (clawed code)")
        cleans("ask clawed about it", "Ask Claude about it", "clawed -> Claude")
        cleans("See you at 3 p.m. and then lunch", "See you at 3 p.m. and then lunch", "no capital after p.m.")
        cleans("We met at 9 a.m. so it was early", "We met at 9 a.m. so it was early", "no capital after a.m.")
        cleans("iPhone is great", "iPhone is great", "iPhone at the start stays iPhone")
        cleans("It works. iPhone too.", "It works. iPhone too.", "iPhone after a period stays iPhone")
        cleans("dobetter.plus is live", "dobetter.plus is live", "web address at the start stays lowercase")
        cleans("me@example.com is my email", "me@example.com is my email", "email at the start stays lowercase")
        cleans("hi there. this works", "Hi there. This works", "normal sentence starts still capitalized")
        cleans("Wait... so then", "Wait... So then", "after an ellipsis: capitalized as before")
        cleans("Yeah, um.", "Yeah.", "'Yeah, um.' keeps its period")
        cleans("I think so. Um.", "I think so.", "trailing 'Um.' after a full stop removed")
        cleans("Um.", "", "only 'Um.' leaves nothing")
        cleans("um, so we start", "So we start", "leading um removed and capital fixed")
        cleans("So if I press this button, um. And move the slider", "So if I press this button, and move the slider",
               "mid-sentence 'um.' still drops its period")
        cleans("Thanks, Marisol. Talk soon, I'll call", "Thanks, Marisol. Talk soon, I'll call", "names and I after a comma")
        cleans("that costs $five point twenty", "That costs $5 point twenty", "'point twenty' kept, not dropped")
        cleans("about $twenty-five a week", "About $25 a week", "dollars still turned into digits")
        expect(Cleaner.dollarDigits("$five point twenty") == "$5 point twenty", "dollarDigits keeps 'point twenty'")
        expect(Cleaner.dollarDigits("$two point five million") == "$2.5 million", "dollarDigits decimals still work")

        // A dictionary.json / learning.json with a typo is never overwritten
        let bad = temp.appendingPathComponent("bad-dictionary.json")
        let badLearn = temp.appendingPathComponent("bad-learning.json")
        let goodLearn = temp.appendingPathComponent("good-learning.json")
        let badText = "{ \"words\": [\"Claude\", \"HubSpot\",], oops }"
        try? badText.write(to: bad, atomically: true, encoding: .utf8)
        try? badText.write(to: badLearn, atomically: true, encoding: .utf8)
        Learner.saveJSON(["candidates": ["blue harbor → Blueharbor": ["heard": "blue harbor", "fixed": "Blueharbor", "count": 1]]],
                         to: goodLearn)
        let goodBefore = try? Data(contentsOf: goodLearn)
        var warned = 0
        Learner.onUnreadableFile = { _ in warned += 1 }
        DictionaryFile.addWord("Marisol", url: bad)
        let addOK = Learner.addToDictionary("Marisol", heardAs: "marisal", url: bad)
        DictionaryFile.setReplacement(spoken: "clawed", written: "Claude", url: bad)
        DictionaryFile.removeWord("Claude", url: bad)
        let badItem = LearningFile.Item(key: "clawed → Claude", heard: "clawed", fixed: "Claude", learned: true, kept: false)
        LearningFile.remove(badItem, url: badLearn, dictionary: bad)
        LearningFile.keep(LearningFile.load(goodLearn)[0], url: goodLearn, dictionary: bad)
        let saveOK = Learner.saveJSON(["words": []], to: bad)
        Learner.onUnreadableFile = nil
        expect((try? String(contentsOf: bad, encoding: .utf8)) == badText, "dictionary.json with a typo left untouched")
        expect((try? String(contentsOf: badLearn, encoding: .utf8)) == badText, "learning.json with a typo left untouched")
        expect((try? Data(contentsOf: goodLearn)) == goodBefore, "Keep changes nothing when the dictionary can't be read")
        expect(!addOK && !saveOK && warned >= 5, "refused writes report false and warn: \(warned)")
        expect(Cleaner.load(bad).unreadable && !Cleaner.load(cdict).unreadable, "cleanup knows the dictionary is unreadable")
        let fresh = temp.appendingPathComponent("new-dictionary.json")
        expect(Learner.addToDictionary("Marisol", heardAs: nil, url: fresh)
               && DictionaryFile.load(fresh).words == ["Marisol"], "a missing dictionary is still created")

        // Learner: brand capitals, shouting, first and last words
        let lf1 = fixes("we use Hubspot for the CRM", "we use HubSpot for the CRM")
        expect(lf1 == [Learner.Fix(heard: "Hubspot", fixed: "HubSpot")], "Hubspot -> HubSpot learned: \(lf1)")
        let lf2 = fixes("that is really good stuff", "that is REALLY good stuff")
        expect(lf2.isEmpty, "REALLY (emphasis) not learned: \(lf2)")
        let lf3 = fixes("time to build the thing", "time to BUILD the thing")
        expect(lf3.isEmpty, "BUILD (emphasis) not learned: \(lf3)")
        let lf4 = fixes("we can go if you want", "we can go If you want")
        expect(lf4.isEmpty, "a plain word capitalized mid-sentence (If) not learned: \(lf4)")
        let lf5 = fixes("the json file is here", "the JSON file is here")
        expect(lf5 == [Learner.Fix(heard: "json", fixed: "JSON")], "an acronym that isn't a word still learned: \(lf5)")
        func fixesB(_ pasted: String, baseline: String, field: String) -> [Learner.Fix] {
            let start = (baseline as NSString).range(of: pasted).location
            return Learner.findFixes(pasted: pasted, field: field as NSString, start: start, baseline: baseline as NSString)
        }
        let p1 = "blue harbor is live now"
        expect(Learner.findFixes(pasted: p1, field: "Blueharbor is live now", start: 0).isEmpty,
               "without the field read after the paste, first-word fixes are skipped as before")
        let lf6 = fixesB(p1, baseline: p1, field: "Blueharbor is live now")
        expect(lf6 == [Learner.Fix(heard: "blue harbor", fixed: "Blueharbor")], "first-word fix learned: \(lf6)")
        let lf7 = fixesB(" blue harbor is live now", baseline: "Notes. blue harbor is live now", field: "Notes. Blueharbor is live now")
        expect(lf7 == [Learner.Fix(heard: "blue harbor", fixed: "Blueharbor")], "first-word fix after earlier text: \(lf7)")
        let p2 = "we moved it to blue harbor"
        let lf8 = fixesB(p2, baseline: p2, field: "we moved it to Blueharbor")
        expect(lf8 == [Learner.Fix(heard: "blue harbor", fixed: "Blueharbor")], "last-word fix learned: \(lf8)")
        let lf9 = fixesB(p2, baseline: p2 + " and more", field: "we moved it to Blueharbor and more")
        expect(lf9 == [Learner.Fix(heard: "blue harbor", fixed: "Blueharbor")], "last-word fix with text after: \(lf9)")
        let lf10 = fixesB(p2, baseline: p2, field: "we moved it to Blueharbor and then more")
        expect(lf10.isEmpty, "last word changed while typing on isn't learned: \(lf10)")
        let lf11 = fixesB(" talk to marisol today", baseline: "Earlier text. talk to marisol today", field: "Earlier text. talk to Marisol today")
        expect(lf11 == [Learner.Fix(heard: "marisol", fixed: "Marisol")], "recapitalized name with the field read after: \(lf11)")
        let lf12 = fixesB(" the plan is set", baseline: "Some marisol text. the plan is set", field: "Some Marisol text. the plan is set")
        expect(lf12.isEmpty, "edits to text before the paste aren't learned: \(lf12)")

        // Remove on a capitals-only fix takes the word out too
        let rdict = temp.appendingPathComponent("remove-dictionary.json")
        let rlearn = temp.appendingPathComponent("remove-learning.json")
        Learner.saveJSON(["words": ["HubSpot", "Marisol"], "replacements": ["clawed": "Claude"]], to: rdict)
        Learner.saveJSON(["learned": [["heard": "hubspot", "fixed": "HubSpot", "time": "t"]]], to: rlearn)
        LearningFile.remove(LearningFile.load(rlearn)[0], url: rlearn, dictionary: rdict)
        let r = DictionaryFile.load(rdict)
        expect(r.words == ["Marisol"] && r.replacements.count == 1, "Remove hubspot -> HubSpot drops HubSpot from words: \(r.words)")

        // Hotkey: ⌃⌘ tap vs. other shortcuts
        enum Step { case mods(CGEventFlags), press(CGEventFlags) }   // modifiers now held / a key or click with these held
        func taps(_ steps: [Step], gap: Double = 0.05) -> Int {
            var chord = Hotkey.Chord()
            var fired = 0
            var t = Date()
            for step in steps {
                t = t.addingTimeInterval(gap)
                switch step {
                case .mods(let flags): if chord.flagsChanged(flags, now: t) { fired += 1 }
                case .press(let flags): chord.otherInput(flags)
                }
            }
            return fired
        }
        let ctrl = CGEventFlags.maskControl, cmd = CGEventFlags.maskCommand, shift = CGEventFlags.maskShift
        let none = Step.mods([]), cc = Step.mods([ctrl, cmd])
        expect(taps([.mods(ctrl), cc, .mods(cmd), none]) == 1, "⌃⌘ tap fires once")
        expect(taps([.mods(ctrl), cc, none]) == 1, "⌃⌘ released together fires once")
        expect(taps([.mods(ctrl), cc, .mods(cmd), none, .mods(cmd), cc, .mods(ctrl), none]) == 2, "two taps fire twice")
        expect(taps([.mods(ctrl), cc, .mods([ctrl, cmd, shift]), .press([ctrl, cmd, shift]), cc, .mods(ctrl), none]) == 0,
               "⌃⌘⇧4 screenshot, Shift let go first: no dictation")
        expect(taps([.mods(shift), .mods([shift, ctrl]), .mods([shift, ctrl, cmd]), .press([shift, ctrl, cmd]), cc, none]) == 0,
               "Shift pressed first: no dictation")
        expect(taps([.mods(ctrl), cc, .press([ctrl, cmd]), none]) == 0, "⌃⌘-click or ⌃⌘-key: no dictation")
        expect(taps([.mods(cmd), .press(cmd), none, .mods(ctrl), cc, none]) == 1, "⌘C earlier doesn't block the next tap")
        expect(taps([.mods(ctrl), cc, none], gap: 2.0) == 0, "held too long: no dictation")
        expect(taps([.mods(ctrl), cc, .mods(cmd), none, .press(cmd), .mods(ctrl), cc, .mods(cmd), none]) == 2,
               "our own pasted ⌘V doesn't eat the next tap")
        expect(taps([.press(cmd), .mods(cmd), cc, none]) == 1, "pasted ⌘V before any key: next tap still fires")

        // Leading space when the field can't be read
        expect(!Paster.guessSpace("/clear", app: "com.google.Chrome", sinceLastPaste: 10, lastApp: "com.google.Chrome"),
               "no guessed space before a slash command")
        expect(!Paster.guessSpace("hello", app: "com.apple.Terminal", sinceLastPaste: 10, lastApp: "com.apple.Terminal"),
               "no guessed space in a terminal")
        expect(Paster.guessSpace("hello", app: "com.google.Chrome", sinceLastPaste: 10, lastApp: "com.google.Chrome"),
               "same app soon after: still guesses a space")

        // Paste target: a pop-up that steals focus must not swallow the paste
        expect(Paster.route(original: 100, front: 100, originalRunning: true) == .paste, "same app still in front: paste as before")
        expect(Paster.route(original: 100, front: 200, originalRunning: true) == .bringBack, "pop-up took focus: bring the original app back")
        expect(Paster.route(original: 100, front: 200, originalRunning: false) == .clipboardOnly, "original app gone: clipboard only, no blind paste")
        expect(Paster.route(original: 100, front: nil, originalRunning: false) == .clipboardOnly, "nothing in front and app gone: clipboard only")
        expect(Paster.route(original: nil, front: 200, originalRunning: false) == .paste, "start app unknown: paste as before")
        expect(Paster.route(original: 100, front: nil, originalRunning: true) == .bringBack, "nothing in front, app alive: bring it back")

        // Clipboard restore: a dictation paste must never leave a stale set to be reused or pasted later
        expect(Paster.reusableSaved(waiting: (saved: "A", ours: 7), changeCount: 7) == "A",
               "second paste while our copy is up saves Chris's real clipboard, not our copy")
        expect(Paster.reusableSaved(waiting: (saved: "A", ours: 7), changeCount: 9) == nil,
               "clipboard changed since: a stale saved set is never reused")
        expect(Paster.reusableSaved(waiting: nil as (saved: String, ours: Int)?, changeCount: 9) == nil, "nothing waiting: take a fresh snapshot")
        expect(Paster.restoreDecision(waitingOurs: 7, ours: 7, changeCount: 7, holdsOurText: true) == (true, true),
               "board still ours: restore and release the saved set")
        expect(Paster.restoreDecision(waitingOurs: 7, ours: 7, changeCount: 8, holdsOurText: true) == (false, true),
               "skipped restore (something new copied) still releases the saved set")
        expect(Paster.restoreDecision(waitingOurs: 9, ours: 7, changeCount: 9, holdsOurText: true) == (false, false),
               "an older timer never restores over, or releases, a newer paste")
        expect(Paster.restoreDecision(waitingOurs: 7, ours: 7, changeCount: 7, holdsOurText: false) == (false, true),
               "board no longer holds exactly our text: leave it alone")
        expect(Paster.restoreDelay(app: "com.google.Chrome") > Paster.restoreDelay(app: "com.apple.Terminal"),
               "browsers get a longer wait before the old clipboard returns")

        // Warm mic: the last second of idle audio goes in front of a dictation
        do {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
            // What the speech engine takes (the real one comes from SpeechAnalyzer.bestAvailableAudioFormat).
            let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!
            func chunk() -> AVAudioPCMBuffer {   // 0.1 s
                let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
                b.frameLength = 4800
                for i in 0..<4800 { b.floatChannelData![0][i] = 0.1 }
                return b
            }
            let feeder = Feeder()
            for _ in 0..<30 { feeder.feed(chunk()) }   // 3 s of idle mic
            let (_, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            feeder.configure(target: target, continuation: continuation)
            expect(abs(feeder.preRollUsed - 1.0) < 0.11, "idle mic keeps about 1 s of pre-roll (\(feeder.preRollUsed) s)")
            expect(abs(CMTimeGetSeconds(feeder.currentTime) - feeder.preRollUsed) < 0.03, "pre-roll is handed to the recognizer first")
            feeder.feed(chunk())
            expect(abs(CMTimeGetSeconds(feeder.currentTime) - feeder.preRollUsed - 0.1) < 0.03, "live audio continues after the pre-roll")
            expect(feeder.buffersSeen == 1, "pre-roll doesn't count as live buffers (deaf-mic check stays honest)")
            feeder.stop()
            feeder.feed(chunk())
            let (_, next) = AsyncStream<AnalyzerInput>.makeStream()
            feeder.configure(target: target, continuation: next)
            expect(abs(feeder.preRollUsed - 0.1) < 0.001, "after a dictation ends only newer audio is kept (no repeated words)")
            expect(feeder.secondsSinceBuffer < 2, "fresh audio marks the mic as delivering")
            let cold = Feeder()
            let (_, c3) = AsyncStream<AnalyzerInput>.makeStream()
            cold.configure(target: target, continuation: c3)
            expect(cold.preRollUsed == 0, "a cold start has no pre-roll")
            expect(cold.secondsSinceBuffer > 3600, "a mic that never delivered counts as not warm")
        }

        // A raised Objective-C exception (what a mic format mismatch does) must come back as an error, not kill the app
        do {
            var threw = false
            do {
                try ObjCGuard.run {
                    NSException(name: .init("com.apple.coreaudio.avfaudio"), reason: "Failed to create tap due to format mismatch", userInfo: nil).raise()
                }
            } catch {
                threw = (error as NSError).localizedDescription.contains("format mismatch")
            }
            expect(threw, "an Objective-C exception comes back as a Swift error")
            var ran = false
            try? ObjCGuard.run { ran = true }
            expect(ran, "the guard runs a normal block, and the process is still alive after the exception")
        }

        // Small ones
        expect(Listener.continueSentence(after: "and so", "I’m going") == "I’m going", "curly I’m keeps its capital")
        expect(joined([P(text: "I love it.", pause: nil), P(text: "Then we left.", pause: 0)], wait: 0.0001)
               == "I love it. Then we left.", "a tiny Period wait counts as off")

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
