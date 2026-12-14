import AppKit
import Observation

/// Everything the main window shows and changes. AppDelegate owns it and fills in the actions.
@MainActor
@Observable
final class AppModel {
    enum Tab: String, CaseIterable { case dictionary = "Dictionary", pauses = "Pauses", history = "History", settings = "Settings" }
    enum PracticeState { case idle, starting, listening, finishing }

    var tab: Tab = .dictionary
    /// Rail shows icons only (84 px) instead of icon + label (196 px).
    var railCollapsed = false

    // Dictionary + learning + history (reloaded from disk whenever the window opens or the Learner changes them)
    var dictionary = DictionaryFile.Contents()
    var learning: [LearningFile.Item] = []
    var history: [HistoryFile.Entry] = []

    // Pauses
    var periodWait: Double = Prefs.periodWait {
        didSet {
            Prefs.periodWait = periodWait
            onPeriodWaitChanged?(periodWait)
        }
    }
    var practiceState = PracticeState.idle
    var practiceLive = ""
    var practiceLevel: Float = 0
    var practicePieces: [Listener.Piece] = []
    var practiceMessage = ""
    /// True while a regular ⌃⌘ dictation is running (practice waits).
    var dictating = false

    // Settings
    var removeFillers: Bool = Prefs.removeFillers {
        didSet {
            Prefs.removeFillers = removeFillers
            onSettingsChanged?()
        }
    }
    var keepMicWarm: Bool = Prefs.keepMicWarm {
        didSet {
            Prefs.keepMicWarm = keepMicWarm
            onSettingsChanged?()
        }
    }
    var micChoice: String? = Prefs.micChoice {
        didSet {
            Prefs.micChoice = micChoice
            onSettingsChanged?()
        }
    }
    var mics: [String] = []
    var automaticMic = ""
    var startAtLogin = false

    // Filled in by AppDelegate
    @ObservationIgnored var onDictionaryChanged: (() -> Void)?
    @ObservationIgnored var onPeriodWaitChanged: ((Double) -> Void)?
    @ObservationIgnored var onSettingsChanged: (() -> Void)?
    @ObservationIgnored var startPracticeAction: (() -> Void)?
    @ObservationIgnored var stopPracticeAction: (() -> Void)?
    @ObservationIgnored var setLoginAction: ((Bool) -> Void)?
    @ObservationIgnored var cleanAction: ((String) -> String)?

    // MARK: Loading

    func reloadAll() {
        reloadDictionary()
        reloadHistory()
        refreshMics()
    }

    func reloadDictionary() {
        let d = DictionaryFile.load()
        if d != dictionary { dictionary = d }
        let l = LearningFile.load()
        if l != learning { learning = l }
    }

    func reloadHistory() {
        let h = HistoryFile.load()
        if h != history { history = h }
    }

    func refreshMics() {
        mics = MicPicker.inputDevices().map(\.name)
        automaticMic = MicPicker.automaticName()
    }

    /// After any dictionary edit: reread, and push the new list to the live recognizer and cleanup.
    func dictionaryEdited() {
        reloadDictionary()
        onDictionaryChanged?()
    }

    // MARK: Practice

    /// What the practice dictation comes out as with the current Period wait (recomputed as the slider moves).
    var practiceResult: String {
        let joined = Listener.assemble(practicePieces, periodWait: periodWait).text
        return cleanAction?(joined) ?? joined
    }

    /// One line per break between pieces: the pause length and what happened to the period.
    var practiceBreaks: [(pause: Double?, outcome: String, dropped: Bool)] {
        guard practicePieces.count > 1 else { return [] }
        let dropped = Listener.assemble(practicePieces, periodWait: periodWait).dropped
        var out: [(Double?, String, Bool)] = []
        for i in 1..<practicePieces.count {
            let before = practicePieces[i - 1].text
            let had = before.hasSuffix(".") || before.hasSuffix("?")
            let outcome = dropped[i] ? "period dropped" : (had ? "period kept" : "no period")
            out.append((practicePieces[i].pause, outcome, dropped[i]))
        }
        return out
    }

    func togglePractice() {
        switch practiceState {
        case .idle: startPracticeAction?()
        case .listening, .starting: stopPracticeAction?()
        case .finishing: break
        }
    }
}
