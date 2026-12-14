import AppKit
import Accelerate
import AVFoundation
import ObjCGuard
import CoreAudio
import CoreMedia
import Speech

/// Streams the microphone into Apple's on-device SpeechAnalyzer and reports the text heard so far.
/// Nothing leaves the Mac. (Engine adapted from Pace's Listener.)
@MainActor
final class Listener {
    var onText: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// Something went wrong mid-dictation (mic went quiet, engine stopped). Shown in the box.
    var onProblem: ((String) -> Void)?
    /// The mic in use changed mid-dictation (a device was unplugged or switched).
    var onMicChanged: ((String) -> Void)?
    var contextualStrings: [String] = []
    private(set) var micName = ""

    /// Each dictation is one session. Cancel, finish, or a new start moves the number on, so a start that
    /// was still spinning up (Esc pressed while starting) tears itself down instead of leaving the mic live,
    /// and late results from an old recognizer never land in the next dictation.
    private var session = 0
    private var mic: EngineBox?
    /// The mic left running between dictations (Prefs.keepMicWarm). A dictation takes it over instead of
    /// starting a cold engine, which takes about 0.7 s to deliver its first sound (measured on the Scarlett).
    private var warm: EngineBox?
    /// Off = the old behavior: a fresh engine per dictation, shut down after it.
    var keepWarm = true
    /// Did the last dictation start on an already-running mic (so nothing was lost to engine start-up)?
    private(set) var startedWarm = false
    /// Seconds of audio from before the tap that the last dictation began with.
    var preRollUsed: Double { feeder.preRollUsed }
    private var feeder = Feeder()
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var finalized = ""
    private var volatile = ""
    private var format: AVAudioFormat?
    private var locale = Locale(identifier: "en-US")
    private var spare: (transcriber: SpeechTranscriber, analyzer: SpeechAnalyzer)?
    private var lagSamples: [Double] = []
    /// One piece the engine finished, as it heard it, and how long the silence before it was (seconds,
    /// measured from the mic level; nil for the first piece or when it couldn't be measured).
    struct Piece: Equatable {
        var text: String
        var pause: Double?
    }
    /// Each piece the engine finished this dictation. A new piece starts after every pause.
    private(set) var pieces: [Piece] = []
    var chunks: [String] { pieces.map(\.text) }
    /// Periods dropped this dictation because a pause landed mid-sentence ("talk to the. Team").
    private(set) var pauseFixes = 0
    /// Period wait (seconds): see Prefs.periodWait. 0 = off.
    var periodWait: Double = 0
    private var lastFinalEnd: Double?
    private var volatileStart: Double?
    private var contextVersion = 0
    /// Average seconds the live words ran behind the voice in the last dictation.
    var averageLag: Double { lagSamples.isEmpty ? 0 : lagSamples.reduce(0, +) / Double(lagSamples.count) }

    var text: String { Listener.join(finalized, volatile) }

    private func makeFeeder() -> Feeder {
        let feeder = Feeder()
        feeder.onLevel = { [weak self] level in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onLevel?(level) } }
        }
        return feeder
    }

    private func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [],
                          reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    /// One-time check that Apple's English model is on the Mac; also learns the audio format it wants.
    func prepare(status: @escaping (String) -> Void) async throws {
        locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) ?? locale
        let transcriber = makeTranscriber()
        if await AssetInventory.status(forModules: [transcriber]) != .installed {
            status("Downloading Apple's English speech model (one time only)…")
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        }
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        await warmUp()
        await startWarmMic()
    }

    /// Build and prime the next recognizer ahead of time so a tap starts listening instantly.
    func warmUp() async {
        guard spare == nil, let format else { return }
        let version = contextVersion
        let transcriber = makeTranscriber()
        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let context = AnalysisContext()
        context.contextualStrings[.general] = contextualStrings
        try? await analyzer.setContext(context)
        do { try await analyzer.prepareToAnalyze(in: format) } catch { return }
        if spare == nil, version == contextVersion { spare = (transcriber, analyzer) }
    }

    func start() async throws {
        session += 1
        let mine = session
        func stillMine() throws { if mine != session { throw CancellationError() } }

        if format == nil { try await prepare(status: { _ in }) }
        try stillMine()
        guard let format else {
            throw NSError(domain: "FlowBetter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Speech recognition isn't available on this Mac."])
        }
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        if permission == .denied || permission == .restricted {
            throw NSError(domain: "FlowBetter", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "Flow Better isn't allowed to use the mic. Turn it on in System Settings › Privacy & Security › Microphone."])
        }
        finalized = ""
        volatile = ""
        lagSamples = []
        pieces = []
        pauseFixes = 0
        lastFinalEnd = nil
        volatileStart = nil
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let box: EngineBox
        if keepWarm, let ready = warm, micIsWarm {
            // The mic is already running: take it over. What it heard in the last second goes in first.
            warm = nil
            box = ready
            startedWarm = true
            self.feeder = ready.feeder
            ready.resetRestarts()
            ready.feeder.configure(target: format, continuation: continuation)
        } else {
            warm?.shutDown()
            warm = nil
            startedWarm = false
            let feeder = makeFeeder()
            self.feeder = feeder
            feeder.configure(target: format, continuation: continuation)
            // Mic first, so the first word isn't lost while the recognizer spins up (audio queues in the stream).
            // Done off the main thread with a time limit: on 10/31 the Mac's audio system hung while switching
            // to the Scarlett and froze the whole app (hotkey included). Now it just reports and stays usable.
            box = try await Listener.startMic(feeder: feeder)
        }
        guard mine == session else { box.shutDown(); throw CancellationError() }   // cancelled while starting
        micName = box.name
        mic = box
        adopt(box)
        watchForSilence(box)

        if spare == nil { await warmUp() }
        try stillMine()
        if spare == nil { await warmUp() }   // a dictionary change can void one warm-up
        try stillMine()
        guard let (transcriber, analyzer) = spare else {
            throw NSError(domain: "FlowBetter", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "The speech engine didn't get ready."])
        }
        spare = nil
        self.analyzer = analyzer
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results { self?.handle(result, session: mine) }
            } catch is CancellationError {
            } catch {
                guard let self, self.session == mine else { return }
                self.onProblem?("The speech engine stopped: \(error.localizedDescription)")
            }
        }
        try await analyzer.start(inputSequence: stream)
    }

    /// Wire a box's restart reports to this Listener. Only the box in use reports.
    private func adopt(_ box: EngineBox) {
        box.onRestarted = { [weak self, weak box] name, ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let box, self.mic === box else { return }
                    if ok {
                        if name != self.micName { self.micName = name; self.onMicChanged?(name) }
                    } else {
                        self.onProblem?("Lost the mic (\(name)). Tap ⌃⌘ to paste what's here, then try again.")
                    }
                }
            }
        }
    }

    /// True when a mic is already running and delivering sound, and it's the one Settings asks for.
    var micIsWarm: Bool {
        guard keepWarm, let box = warm else { return false }
        return box.isHealthy && box.name == MicPicker.expectedName()
    }

    /// Start the idle mic (at launch, after a wake, after Settings changes). Never while a dictation is running.
    func startWarmMic() async {
        guard keepWarm, warm == nil, mic == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let feeder = makeFeeder()
        guard let box = try? await Listener.startMic(feeder: feeder) else { return }
        if !keepWarm || warm != nil || mic != nil || analyzer != nil { box.shutDown(); return }
        adopt(box)
        warm = box
    }

    /// Rebuild the idle mic: after a wake, a mic change in Settings, or the keep-warm switch. Mid-dictation: nothing.
    func refreshWarmMic() {
        guard mic == nil, analyzer == nil else { return }
        if keepWarm, micIsWarm { return }   // already right
        warm?.shutDown()
        warm = nil
        if keepWarm { Task { await startWarmMic() } }
    }

    /// No audio at all shortly after the mic started (the 11/5 Cam Link case: the engine stopped itself):
    /// restart it once; still nothing, say so in the box instead of showing "Listening…" over dead air.
    private func watchForSilence(_ box: EngineBox) {
        let mine = session
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.session == mine, self.mic === box, box.feeder.buffersSeen == 0 else { return }
                box.restart(force: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.session == mine, self.mic === box, box.feeder.buffersSeen == 0 else { return }
                        self.onProblem?("No sound is coming from \(self.micName). Check the mic, or pick another in Settings.")
                    }
                }
            }
        }
    }

    /// One dictation's audio engine. Everything that touches it (start, restarts, stop) runs in order on its
    /// own queue, never on the main thread, so a stuck audio system can't freeze the hotkey.
    final class EngineBox: @unchecked Sendable {
        let engine = AVAudioEngine()
        let feeder: Feeder
        let queue = DispatchQueue(label: "Flow Better mic", qos: .userInitiated)
        private let lock = NSLock()
        private var live = true
        private var _restarts = 0
        private var observer: NSObjectProtocol?
        private var _name = ""
        var name: String { lock.withLock { _name } }
        /// Called on the box's queue after a restart: the mic now in use, and whether it worked.
        var onRestarted: ((String, Bool) -> Void)?

        init(feeder: Feeder) { self.feeder = feeder }

        /// Running and delivering sound right now (not stopped, not deaf).
        var isHealthy: Bool { isLive && engine.isRunning && feeder.secondsSinceBuffer < 0.6 }

        /// A new dictation gets the full set of restarts again.
        func resetRestarts() { lock.withLock { _restarts = 0 } }

        private var isLive: Bool { lock.withLock { live } }

        /// Runs on `queue`. Picks the mic, taps it, starts the engine.
        func setUp() throws {
            // Switching the engine from the Mac's default input to the chosen mic makes it stop itself a moment
            // after it starts (seen 11/5 with the Cam Link as the default). Watch for that and start it again.
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                              object: engine, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.restart(force: false) }
            }
            let picked = MicPicker.select(on: engine)
            lock.withLock { _name = picked }
            try tapAndStart()
        }

        private func tapAndStart() throws {
            let input = engine.inputNode
            // Hardware side: the format the device delivers right now. outputFormat can still be the previous mic's after a switch.
            let inputFormat = input.inputFormat(forBus: 0)
            // A device that's still waking up reports an empty format; tapping it would crash the app.
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                throw NSError(domain: "FlowBetter", code: 5, userInfo: [NSLocalizedDescriptionKey:
                    "\(name) isn't ready yet. Try again in a second."])
            }
            let feeder = self.feeder
            // AVAudioEngine raises Objective-C exceptions on a format mismatch; they become ordinary errors here.
            try ObjCGuard.run {
                input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
                    autoreleasepool { feeder.feed(buffer) }
                }
            }
            var startError: Error?
            try ObjCGuard.run {
                engine.prepare()
                do { try engine.start() } catch { startError = error }
            }
            if let startError { throw startError }
        }

        /// The engine stopped itself (device switched or unplugged), or no audio arrived. Start it again on
        /// the chosen mic. Safe to call from any thread.
        func restart(force: Bool) {
            queue.async { [self] in
                guard isLive, lock.withLock({ _restarts }) < 5 else { return }
                if engine.isRunning && !force { return }
                lock.withLock { _restarts += 1 }
                if engine.isRunning { engine.stop() }
                engine.inputNode.removeTap(onBus: 0)
                let picked = MicPicker.select(on: engine)
                lock.withLock { _name = picked }
                var ok = true
                do { try tapAndStart() } catch { ok = false }
                if !isLive { stopNow(); return }
                onRestarted?(picked, ok)
            }
        }

        /// Stop for good (finish, cancel, or a start that was given up on). Returns at once.
        func shutDown() {
            let wasLive: Bool = lock.withLock { defer { live = false }; return live }
            guard wasLive else { return }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            queue.async { [self] in
                stopNow()
                onRestarted = nil
            }
        }

        private func stopNow() {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
            engine.reset()
        }
    }

    nonisolated static func startMic(feeder: Feeder, limit: Double = 4) async throws -> EngineBox {
        let box = EngineBox(feeder: feeder)
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            box.queue.async {
                do {
                    try box.setUp()
                    if once.claim() {
                        continuation.resume(returning: box)
                    } else {   // gave up waiting already: shut it back down
                        box.shutDown()
                    }
                } catch {
                    box.shutDown()
                    if once.claim() { continuation.resume(throwing: error) }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                if once.claim() {
                    box.shutDown()
                    continuation.resume(throwing: NSError(domain: "FlowBetter", code: 3, userInfo: [
                        NSLocalizedDescriptionKey: "the Mac's audio isn't responding. Try again in a few seconds."]))
                }
            }
        }
    }

    /// Stop listening, let the recognizer finish the last words, and return everything heard.
    func finish() async -> String {
        stopMic()
        feeder.stop()
        let analyzer = self.analyzer
        let resultsTask = self.resultsTask
        let done = Flag()
        Task {
            if let analyzer { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
            await resultsTask?.value
            done.set()
        }
        let deadline = Date().addingTimeInterval(4)
        while !done.isSet && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        if !done.isSet {
            await analyzer?.cancelAndFinishNow()
            resultsTask?.cancel()
        }
        if !volatile.isEmpty { appendFinal(volatile, start: volatileStart, end: nil) }   // last words the engine never got to finish
        let heard = text
        session += 1   // anything the old recognizer still says from here on is ignored
        self.analyzer = nil
        self.resultsTask = nil
        Task { await warmUp() }
        return heard
    }

    func cancel() {
        session += 1
        stopMic()
        feeder.stop()
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        finalized = ""
        volatile = ""
        pieces = []
        pauseFixes = 0
        Task { await warmUp() }
    }

    /// After a dictation: leave a healthy mic running for the next one (the feeder goes back to remembering
    /// the last second); otherwise shut it down.
    private func stopMic() {
        guard let box = mic else { return }
        mic = nil
        if keepWarm, warm == nil, box.isHealthy {
            box.feeder.stop()
            warm = box
        } else {
            box.shutDown()
            if keepWarm { Task { await startWarmMic() } }   // a stopped or worn-out engine: start a fresh idle one
        }
    }

    private func handle(_ result: SpeechTranscriber.Result, session: Int) {
        guard session == self.session else { return }
        var piece = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        let heardUpTo = CMTimeGetSeconds(feeder.currentTime) - CMTimeGetSeconds(result.range.end)
        if heardUpTo.isFinite, heardUpTo >= 0, heardUpTo < 10 { lagSamples.append(heardUpTo) }
        let start = CMTimeGetSeconds(result.range.start)
        let end = CMTimeGetSeconds(result.range.end)
        if result.isFinal {
            appendFinal(piece, start: start.isFinite ? start : nil, end: end.isFinite ? end : nil)
        } else {
            volatile = piece
            volatileStart = start.isFinite ? start : nil
        }
        onText?(text)
    }

    private func appendFinal(_ raw: String, start: Double?, end: Double?) {
        guard !raw.isEmpty else { volatile = ""; return }
        var pause: Double?
        if let lastFinalEnd, let start { pause = feeder.silence(between: lastFinalEnd, and: start) }
        pieces.append(Piece(text: raw, pause: pause))
        if let end { lastFinalEnd = end }
        let built = Listener.assemble(pieces, periodWait: periodWait)
        finalized = built.text
        pauseFixes = built.fixes
        volatile = ""
    }

    /// Put the pieces back together, dropping the periods Apple put at mid-sentence pauses:
    /// 1. the piece before ends on a word a sentence can't end on ("talk to the. Team"),
    /// 2. Apple itself starts the next piece in lowercase ("Just save these. to the brain"): it heard a
    ///    continuation (on Chris's 100 saved recordings: 9 of 37 stray periods, 1 of 154 real ones),
    /// 3. Period wait is on and the pause was shorter than it.
    /// After a dropped period the next piece's capital is lowered unless it's "I" or a name.
    nonisolated static func assemble(_ pieces: [Piece], periodWait: Double) -> (text: String, fixes: Int, dropped: [Bool]) {
        var out = ""
        var fixes = 0
        var dropped: [Bool] = []
        for piece in pieces {
            var drop = false
            if !out.isEmpty, shouldDropPeriod(after: out, before: piece.text, pause: piece.pause, periodWait: periodWait) {
                out.removeLast()
                fixes += 1
                drop = true
            }
            dropped.append(drop)
            out = join(out, continueSentence(after: out, piece.text))
        }
        return (out, fixes, dropped)
    }

    nonisolated static func shouldDropPeriod(after previous: String, before next: String, pause: Double?,
                                             periodWait: Double) -> Bool {
        let period = previous.hasSuffix(".") && !previous.hasSuffix("..")
        let question = previous.hasSuffix("?")
        guard period || question else { return false }
        // "p.m." "U.S." keep their dots
        if let lastWord = previous.split(separator: " ").last, lastWord.dropLast().contains(".") { return false }
        if endsMidThought(previous) { return true }
        if let first = next.trimmingCharacters(in: .whitespaces).first, first.isLowercase { return true }
        if period, periodWait >= 0.05, let pause, pause < periodWait { return true }   // tiny slider values = off
        return false
    }

    struct LevelSample: Equatable {
        let start: Double
        let end: Double
        let db: Float
    }

    /// The pause at a break between pieces, measured from the mic level (Apple's own result times run into
    /// the silence and under-count it). Silence = quieter than the room's noise floor + 12 dB (at least -45 dB).
    /// Returns the longest silent stretch that touches the window from 0.6 s before the old piece's end to
    /// 0.6 s after the new piece's start, measured in full. nil if there's too little audio to judge.
    nonisolated static func longestSilence(_ samples: [LevelSample], between end: Double, and start: Double) -> Double? {
        guard samples.count >= 10 else { return nil }
        let sorted = samples.map(\.db).sorted()
        let floor = sorted[sorted.count / 10]
        let threshold = max(-45, floor + 12)
        let lo = min(end, start) - 0.6, hi = max(end, start) + 0.6
        var best = 0.0
        var runStart: Double?
        var runEnd = 0.0
        var touches = false
        func close() {
            if let s = runStart, touches { best = max(best, runEnd - s) }
            runStart = nil
            touches = false
        }
        for sample in samples {
            if sample.db < threshold {
                if runStart == nil { runStart = sample.start }
                runEnd = sample.end
                if sample.end > lo && sample.start < hi { touches = true }
            } else {
                close()
            }
        }
        close()
        return (best * 100).rounded() / 100
    }

    /// Words a sentence can't end on. A period after one of these is a thinking pause, not a full stop.
    nonisolated static let danglers: Set<String> = [
        "a", "an", "the", "and", "or", "but", "nor", "because", "than", "which", "whose", "if",
        "my", "your", "our", "their", "its", "gonna", "wanna", "gotta",
        "i'm", "you're", "we're", "they're", "it's", "that's", "there's", "what's", "let's", "he's", "she's",
        "i've", "you've", "we've", "they've", "i'd", "you'd", "we'd", "they'd", "i'll", "you'll", "we'll", "they'll",
    ]

    nonisolated static func endsMidThought(_ text: String) -> Bool {
        guard text.hasSuffix("."), !text.hasSuffix(".."), !text.hasSuffix("…") else { return false }
        guard let lastWord = text.dropLast().split(separator: " ").last else { return false }
        let bare = lastWord.replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .punctuationCharacters).lowercased()
        return danglers.contains(bare)
    }

    /// Dictionary changed: use the new words from the next dictation on (the spare recognizer was primed
    /// with the old list, so it's replaced).
    /// After the Mac wakes: build a fresh spare recognizer (unless one is in use).
    func rewarm() {
        refreshContext(contextualStrings)
        refreshWarmMic()
    }

    func refreshContext(_ strings: [String]) {
        contextualStrings = strings
        contextVersion += 1
        guard analyzer == nil else { return }   // mid-dictation: the next warm-up picks it up
        spare = nil
        Task { await warmUp() }
    }

    /// The engine capitalizes each chunk. Mid-sentence ("but, That thing"), lowercase it again,
    /// unless it's "I" or a name (a word that isn't in the regular dictionary in lowercase).
    nonisolated static func continueSentence(after previous: String, _ piece: String) -> String {
        guard let last = previous.last, !".!?".contains(last),
              let firstWord = piece.split(separator: " ").first.map(String.init),
              let initial = firstWord.first, initial.isUppercase else { return piece }
        let bare = firstWord.trimmingCharacters(in: .punctuationCharacters)
        if bare == "I" || bare.hasPrefix("I'") || bare.hasPrefix("I’") || bare.count < 2 { return piece }
        if bare.dropFirst().contains(where: { $0.isUppercase }) { return piece }   // HubSpot, DoBetter
        guard commonWord(bare.lowercased()) else { return piece }                    // a name: keep the capital
        return initial.lowercased() + piece.dropFirst()
    }

    /// The Mac's word list (/usr/share/dict/words) lists names capitalized and plain words in lowercase:
    /// "team" is a plain word, "Marisol" a name. (The spelling checker alone now accepts many names in
    /// lowercase, "marisol", "claude", so it's only the fallback for words the list doesn't have.)
    private nonisolated static let wordList: (plain: Set<String>, names: Set<String>) = {
        var plain = Set<String>(), names = Set<String>()
        guard let text = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return (plain, names) }
        for line in text.split(separator: "\n") {
            if line.first?.isUppercase == true { names.insert(line.lowercased()) } else { plain.insert(String(line)) }
        }
        return (plain, names)
    }()

    /// In the Mac's word list in lowercase (no spelling-checker fallback, which also accepts "json", "crm").
    nonisolated static func plainEnglish(_ lower: String) -> Bool { wordList.plain.contains(lower) }

    nonisolated static func commonWord(_ lower: String) -> Bool {
        if wordList.plain.contains(lower) { return true }
        if wordList.names.contains(lower) { return false }
        return Learner.knownWord(lower)
    }

    nonisolated static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}

/// Lets exactly one of two racing paths (mic ready vs. time limit) answer.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// Picks the mic chosen in Settings; on Automatic (or if that mic is unplugged), the Scarlett when it's
/// plugged in, otherwise the Mac's default input.
enum MicPicker {
    static func select(on engine: AVAudioEngine) -> String {
        let devices = inputDevices()
        var wanted: [(id: AudioDeviceID, name: String)] = []
        if let choice = Prefs.micChoice, let chosen = devices.first(where: { $0.name == choice }) { wanted.append(chosen) }
        if let scarlett = devices.first(where: { $0.name.localizedCaseInsensitiveContains("Scarlett") }) { wanted.append(scarlett) }
        for device in wanted {
            guard let unit = engine.inputNode.audioUnit else { break }
            var current = AudioDeviceID(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            if AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &current, &size) == noErr,
               current == device.id { return device.name }   // already on it: switching again would stop the engine
            var id = device.id
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                              0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status == noErr { return device.name }
        }
        return defaultInputName() ?? "Default mic"
    }

    /// The mic a fresh start would end up on (what select(on:) picks), without touching an engine.
    static func expectedName() -> String {
        let devices = inputDevices()
        if let choice = Prefs.micChoice, let chosen = devices.first(where: { $0.name == choice }) { return chosen.name }
        return automaticName()
    }

    /// What Automatic would pick right now (for the menu and the Settings tab).
    static func automaticName() -> String {
        inputDevices().first { $0.name.localizedCaseInsensitiveContains("Scarlett") }?.name ?? defaultInputName() ?? "Default mic"
    }

    static func inputDevices() -> [(id: AudioDeviceID, name: String)] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                     mScope: kAudioDevicePropertyScopeInput,
                                                     mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0,
                  let name = name(of: id) else { return nil }
            return (id, name)
        }
    }

    static func name(of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    static func defaultInputName() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr
        else { return nil }
        return name(of: id)
    }
}

/// Audio-thread side: converts incoming audio to the recognizer's format and hands it over.
final class Feeder: @unchecked Sendable {
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var target: AVAudioFormat?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var frames: Int64 = 0
    private var lastLevel = Date.distantPast
    /// Loudness of every buffer this dictation, on the recognizer's clock (seconds), for measuring pauses.
    private var timeline: [Listener.LevelSample] = []
    private var seen = 0
    /// Buffers that arrived from the mic this dictation (0 after a moment = the mic is deaf).
    var buffersSeen: Int { lock.withLock { seen } }
    var onLevel: ((Float) -> Void)?
    // Which of the Scarlett's two inputs carries the voice. Audio thread only.
    private var channel: Int?
    private var challenger = 0
    private var monoFormat: AVAudioFormat?

    var currentTime: CMTime {
        lock.withLock { CMTime(value: frames, timescale: CMTimeScale(target?.sampleRate ?? 16000)) }
    }

    /// The last second or so of mic audio, kept while the mic runs idle between dictations (in memory only,
    /// never written anywhere, overwritten continuously). A dictation starts with it, so words said just
    /// before the tap (or while it registered) aren't lost.
    private var ring: [AVAudioPCMBuffer] = []
    private var ringFrames = 0
    static let preRollSeconds = 1.0
    private var lastBuffer = Date.distantPast
    /// How long since the mic last delivered audio. Large = the engine is stopped or deaf.
    var secondsSinceBuffer: Double { lock.withLock { Date().timeIntervalSince(lastBuffer) } }
    /// Seconds of earlier audio that were handed to the recognizer at the start of this dictation.
    private(set) var preRollUsed = 0.0

    func configure(target: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        lock.lock(); defer { lock.unlock() }
        self.target = target
        self.continuation = continuation
        self.converter = nil
        self.frames = 0
        self.seen = 0
        self.timeline = []
        self.timeline.reserveCapacity(8000)
        // Start with what the idle mic just heard.
        let kept = ring
        ring = []
        ringFrames = 0
        preRollUsed = kept.reduce(0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
        for buffer in kept { emit(buffer, counted: false) }
    }

    func stop() {
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
    }

    func feed(_ incoming: AVAudioPCMBuffer) {
        let buffer = monoMicChannel(incoming)
        lock.lock(); defer { lock.unlock() }
        lastBuffer = Date()
        guard continuation != nil, target != nil else {   // idle: just remember the last second
            remember(buffer)
            return
        }
        seen += 1
        emit(buffer, counted: true)
    }

    /// Idle: keep a copy (the engine reuses its buffers) and drop the oldest past one second. Lock held.
    private func remember(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
              let from = buffer.floatChannelData, let to = copy.floatChannelData else { return }
        copy.frameLength = buffer.frameLength
        for c in 0..<Int(buffer.format.channelCount) { to[c].update(from: from[c], count: Int(buffer.frameLength)) }
        ring.append(copy)
        ringFrames += Int(copy.frameLength)
        let limit = Int(buffer.format.sampleRate * Feeder.preRollSeconds)
        while ringFrames > limit, ring.count > 1 {
            ringFrames -= Int(ring.removeFirst().frameLength)
        }
    }

    /// Convert to the recognizer's format and hand it over. Lock held.
    private func emit(_ buffer: AVAudioPCMBuffer, counted: Bool) {
        let db = Feeder.decibels(buffer)
        if counted, let db { reportLevel(db) }
        guard let target, let continuation, buffer.frameLength > 0 else { return }

        var output = buffer
        if buffer.format != target {
            if converter == nil || converter!.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: target)
            }
            guard let converter else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate) + 256
            guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, converted.frameLength > 0 else { return }
            output = converted
        }
        let start = CMTime(value: frames, timescale: CMTimeScale(target.sampleRate))
        continuation.yield(AnalyzerInput(buffer: output, bufferStartTime: start))
        let from = Double(frames) / target.sampleRate
        frames += Int64(output.frameLength)
        if let db { timeline.append(Listener.LevelSample(start: from, end: Double(frames) / target.sampleRate, db: db)) }
    }

    /// Length of the silence around the break between two pieces (recognizer clock, seconds).
    func silence(between end: Double, and start: Double) -> Double? {
        let samples = lock.withLock { timeline }
        return Listener.longestSilence(samples, between: end, and: start)
    }

    private static func decibels(_ buffer: AVAudioPCMBuffer) -> Float? {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        var meanSquare: Float = 0
        vDSP_measqv(data, 1, &meanSquare, vDSP_Length(buffer.frameLength))
        return 20 * log10(max(sqrt(meanSquare), 1e-7))
    }

    /// The Scarlett sends several channels, and extras can be a copy of the Mac's own playback.
    /// Use only the first two (the physical inputs) as mono: the louder one at the start, and switch only when
    /// the other stays clearly louder (6 dB, about 60 ms), so it doesn't flip back and forth between buffers.
    private func monoMicChannel(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let channels = Int(buffer.format.channelCount)
        guard channels > 1, !buffer.format.isInterleaved, let data = buffer.floatChannelData else { return buffer }
        let rate = buffer.format.sampleRate
        if monoFormat?.sampleRate != rate {   // made once per mic, not once per buffer
            monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
        }
        guard let mono = monoFormat,
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return buffer }
        let n = Int(buffer.frameLength)
        var energy: [Float] = [0, 0]
        vDSP_svesq(data[0], 1, &energy[0], vDSP_Length(n))
        vDSP_svesq(data[1], 1, &energy[1], vDSP_Length(n))
        let louder = energy[1] > energy[0] ? 1 : 0
        var best = channel ?? louder
        if channel != nil, louder != best, energy[louder] > energy[best] * 4 {
            challenger += 1
            if challenger >= 3 { best = louder; challenger = 0 }
        } else {
            challenger = 0
        }
        channel = best
        out.frameLength = buffer.frameLength
        out.floatChannelData![0].update(from: data[best], count: n)
        return out
    }

    private func reportLevel(_ db: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastLevel) > 0.05 else { return }
        lastLevel = now
        onLevel?(max(0, min(1, (db + 55) / 50)))
    }
}
