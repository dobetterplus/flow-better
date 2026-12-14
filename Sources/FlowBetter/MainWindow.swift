import AppKit
import SwiftUI

/// The Dock window: Dictionary, Pauses, History, Settings. Closing it only hides it; dictation keeps working.
@MainActor
final class MainWindow {
    private let model: AppModel
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Flow Better"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.paperNS   // follows the system light/dark appearance
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 460)
        window.contentView = NSHostingView(rootView: MainView(model: model))
        window.center()
        window.setFrameAutosaveName("FlowBetterMain")
        return window
    }()

    init(model: AppModel) { self.model = model }

    var isVisible: Bool { window.isVisible }

    func show() {
        model.reloadAll()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Shell

struct MainView: View {
    @Bindable var model: AppModel

    private var railWidth: CGFloat { model.railCollapsed ? 84 : 196 }

    var body: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                Rail(model: model).frame(width: railWidth)
                VStack(spacing: 0) {
                    TitleBar(model: model)
                    Group {
                        switch model.tab {
                        case .dictionary: DictionaryTab(model: model)
                        case .pauses: PausesTab(model: model)
                        case .history: HistoryTab(model: model)
                        case .settings: SettingsTab(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: model.railCollapsed)

            // Centered window title across the whole window: gold "+", then the name in two blues.
            HStack(spacing: 8) {
                Text("+").font(Theme.font(22, .semibold)).foregroundStyle(Theme.gold).offset(y: -1)
                (Text("Flow").foregroundColor(Theme.titleDo) + Text(" ") + Text("Better").foregroundColor(Theme.titleBetter))
                    .font(Theme.font(16, .semibold)).tracking(-0.32)
            }
            .frame(height: 52)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
        }
        .background(Theme.canvas)
        .ignoresSafeArea()
        .tint(Theme.focus)
    }
}

/// The left rail: strong blue gradient, nav items, white pill on the selected one.
struct Rail: View {
    @Bindable var model: AppModel

    private static let icons: [AppModel.Tab: String] = [
        .dictionary: "book", .pauses: "pause.circle", .history: "clock.arrow.circlepath", .settings: "gearshape"]

    var body: some View {
        VStack(spacing: 7) {
            ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                NavItem(title: tab.rawValue, icon: Rail.icons[tab] ?? "circle", selected: model.tab == tab,
                        collapsed: model.railCollapsed) { model.tab = tab }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 126)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.railGradient)
        .clipped()
    }
}

struct NavItem: View {
    let title: String
    let icon: String
    let selected: Bool
    let collapsed: Bool
    let action: () -> Void
    @StateObject private var hover = ViewState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon).font(.system(size: 16, weight: .regular))
                    .foregroundStyle(selected ? Theme.blue : Color(hex: 0xB9DCFF))
                    .frame(width: 22)
                if !collapsed {
                    Text(title).font(Theme.font(14, selected ? .semibold : .medium)).lineLimit(1).fixedSize()
                        .foregroundStyle(selected ? Theme.navy : Color(hex: 0xF1F7FF))
                        .transition(.opacity)
                }
                if !collapsed { Spacer(minLength: 0) }
            }
            .padding(.horizontal, collapsed ? 0 : 12)
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .frame(height: 45)
            .background(selected ? Color.white : (hover.on ? Color.white.opacity(0.09) : Color.clear))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: selected ? Color(hex: 0x001D44).opacity(0.15) : .clear, radius: 4, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(title)
    }
}

/// The top bar over the content: the sidebar toggle at the left.
struct TitleBar: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .leading) {
            Theme.bar
            Button { model.railCollapsed.toggle() } label: {
                Image(systemName: "sidebar.left").font(.system(size: 15, weight: .regular))
            }
            .buttonStyle(RailToggleStyle())
            .help("Show or hide sidebar")
            .padding(.leading, 14)
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct RailToggleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToggleBody(configuration: configuration)
    }

    struct ToggleBody: View {
        let configuration: ButtonStyle.Configuration
        @StateObject private var hover = ViewState()
        var body: some View {
            let lit = hover.on || configuration.isPressed
            configuration.label
                .foregroundStyle(lit ? Theme.accent : Theme.icon)
                .frame(width: 32, height: 28)
                .background(lit ? Theme.tint : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hover.on = $0 }
        }
    }
}

/// Local view state. (This Mac's command-line Swift can't expand SwiftUI's @State macro, so views keep
/// their scratch values in one of these through @StateObject instead.)
final class ViewState: ObservableObject {
    @Published var a = ""
    @Published var b = ""
    @Published var c = ""
    @Published var on = false
    @Published var picked: Int?
}

let pagePad: CGFloat = 30

/// Row under the title bar: search on the left (where a tab has one), the real logo on the right.
struct PageHeader<Leading: View>: View {
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 14) {
            leading
            Spacer(minLength: 0)
            DoBetterLogo()
        }
        .padding(.horizontal, pagePad)
        .frame(height: 68)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct SearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Theme.muted)
            TextField(placeholder, text: $text).textFieldStyle(.plain)
                .font(Theme.font(13)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .frame(maxWidth: 356)
        .background(Theme.searchBg)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.searchEdge, lineWidth: 1))
    }
}

/// Section label: caps with spacing, and a count badge.
struct SectionTitle: View {
    let text: String
    var count: Int?
    var body: some View {
        HStack(spacing: 11) {
            Text(text).font(Theme.font(17, .bold)).tracking(1.2).textCase(.uppercase).foregroundStyle(Theme.ink)
            if let count {
                Text("\(count)").font(Theme.font(12, .semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 9).frame(height: 23)
                    .background(Theme.tint).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.top, 8)
    }
}

struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.font(12.5)).foregroundStyle(Theme.secondary).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A white (light) or dark card with a hairline edge.
struct CardBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardEdge, lineWidth: 1))
            .shadow(color: Color(hex: 0x081830).opacity(0.04), radius: 3, y: 1)
    }
}

/// A card of rows with hairline dividers between them.
struct CardRows<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    @ViewBuilder var row: (Item) -> Row

    var body: some View {
        CardBox {
            LazyVStack(spacing: 0) {      // 12/12: only rows on screen are built (History has 1,000; a plain VStack hung the window 15-38 s)
                ForEach(items, id: id) { item in
                    row(item).overlay(alignment: .top) {
                        if items.first.map({ $0[keyPath: id] }) != item[keyPath: id] {
                            Rectangle().fill(Theme.rowLine).frame(height: 1)
                        }
                    }
                }
            }
        }
    }
}

/// One row in a card: hover wash, actions at the right.
struct RowBox<Content: View>: View {
    @ViewBuilder var content: Content
    @StateObject private var hover = ViewState()
    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(hover.on ? Theme.wash : Color.clear)
            .onHover { hover.on = $0 }
    }
}

// MARK: - Dictionary

struct DictionaryTab: View {
    @Bindable var model: AppModel
    @StateObject private var ui = ViewState()
    @StateObject private var ui2 = ViewState()
    private var search: String { ui.a }

    private func matches(_ s: String...) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || s.contains { $0.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader { SearchField(placeholder: "Search your dictionary", text: $ui.a) }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Words", count: model.dictionary.words.count)
                    Caption("Names and terms to spell right, with your capitals.")
                    HStack(spacing: 10) {
                        TextField("Add a word or name", text: $ui.b).textFieldStyle(BrandTextFieldStyle(height: 44))
                            .onSubmit(addWord)
                        Button("Add", action: addWord).buttonStyle(PrimaryButtonStyle(plus: true))
                            .disabled(ui.b.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.top, 8)
                    let words = model.dictionary.words.filter { matches($0) }
                    if !words.isEmpty {
                        CardRows(items: words, id: \.self) { word in WordRow(model: model, word: word) }
                            .padding(.top, 6)
                    }

                    SectionTitle(text: "Replacements", count: model.dictionary.replacements.count).padding(.top, 22)
                    Caption("Say the left side, get the right side.")
                    HStack(spacing: 10) {
                        TextField("You say", text: $ui.c).textFieldStyle(BrandTextFieldStyle(height: 44))
                        Image(systemName: "arrow.right").foregroundStyle(Theme.icon)
                        TextField("You get", text: $ui2.a).textFieldStyle(BrandTextFieldStyle(height: 44))
                            .onSubmit(addReplacement)
                        Button("Add", action: addReplacement).buttonStyle(PrimaryButtonStyle(plus: true))
                            .disabled(ui.c.trimmingCharacters(in: .whitespaces).isEmpty
                                      || ui2.a.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.top, 8)
                    let reps = model.dictionary.replacements.filter { matches($0.spoken, $0.written) }
                    if !reps.isEmpty {
                        CardRows(items: reps, id: \.spoken) { r in
                            ReplacementRow(model: model, spoken: r.spoken, written: r.written)
                        }
                        .padding(.top, 6)
                    }

                    SectionTitle(text: "Learned from your fixes", count: model.learning.count).padding(.top, 22)
                    Caption("When you fix a name in pasted text the same way twice, Flow Better learns it. Keep the good ones, remove the wrong ones (a removed fix is never learned again). \"Seen once\" fixes aren't in use yet; Keep adds one now.")
                    let items = model.learning.filter { matches($0.heard, $0.fixed) }
                    if items.isEmpty {
                        Text("Nothing yet.").font(Theme.font(12)).foregroundStyle(Theme.muted).padding(.top, 4)
                    } else {
                        CardRows(items: items, id: \.id) { item in LearnedRow(model: model, item: item) }
                            .padding(.top, 6)
                    }
                }
                .padding(.horizontal, pagePad)
                .padding(.top, 22)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.automatic)
        }
    }

    private func addWord() {
        let w = ui.b.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        DictionaryFile.addWord(w)
        ui.b = ""
        model.dictionaryEdited()
    }

    private func addReplacement() {
        guard !ui.c.trimmingCharacters(in: .whitespaces).isEmpty,
              !ui2.a.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        DictionaryFile.setReplacement(spoken: ui.c, written: ui2.a)
        ui.c = ""
        ui2.a = ""
        model.dictionaryEdited()
    }
}

struct WordRow: View {
    let model: AppModel
    let word: String
    @StateObject private var ui = ViewState()

    var body: some View {
        RowBox {
            if ui.on {
                TextField("Word", text: $ui.a).textFieldStyle(BrandTextFieldStyle()).onSubmit(save)
                Button("Save", action: save).buttonStyle(QuietButtonStyle())
                Button("Cancel") { ui.on = false }.buttonStyle(QuietButtonStyle())
            } else {
                Text(word).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink).textSelection(.enabled)
                Spacer()
                Button { ui.a = word; ui.on = true } label: { Image(systemName: "pencil") }
                    .buttonStyle(IconButtonStyle()).help("Edit")
                Button {
                    DictionaryFile.removeWord(word)
                    model.dictionaryEdited()
                } label: { Image(systemName: "trash") }
                    .buttonStyle(IconButtonStyle()).help("Delete")
            }
        }
    }

    private func save() {
        if ui.a.trimmingCharacters(in: .whitespaces) != word { DictionaryFile.renameWord(word, to: ui.a) }
        ui.on = false
        model.dictionaryEdited()
    }
}

struct ReplacementRow: View {
    let model: AppModel
    let spoken: String
    let written: String
    @StateObject private var ui = ViewState()

    var body: some View {
        RowBox {
            if ui.on {
                TextField("You say", text: $ui.a).textFieldStyle(BrandTextFieldStyle())
                Image(systemName: "arrow.right").foregroundStyle(Theme.icon)
                TextField("You get", text: $ui.b).textFieldStyle(BrandTextFieldStyle()).onSubmit(save)
                Button("Save", action: save).buttonStyle(QuietButtonStyle())
                Button("Cancel") { ui.on = false }.buttonStyle(QuietButtonStyle())
            } else {
                Text(spoken).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink)
                    .frame(minWidth: 130, maxWidth: 200, alignment: .leading)
                Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.gold)
                Text(written).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button { ui.a = spoken; ui.b = written; ui.on = true } label: { Image(systemName: "pencil") }
                    .buttonStyle(IconButtonStyle()).help("Edit")
                Button {
                    DictionaryFile.removeReplacement(spoken: spoken)
                    model.dictionaryEdited()
                } label: { Image(systemName: "trash") }
                    .buttonStyle(IconButtonStyle()).help("Delete")
            }
        }
    }

    private func save() {
        DictionaryFile.setReplacement(spoken: ui.a, written: ui.b, replacing: spoken)
        ui.on = false
        model.dictionaryEdited()
    }
}

struct LearnedRow: View {
    let model: AppModel
    let item: LearningFile.Item

    var body: some View {
        RowBox {
            Text(item.heard).font(Theme.font(14)).foregroundStyle(Theme.secondary)
            Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.gold)
            Text(item.fixed).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink)
            Text(item.learned ? (item.kept ? "learned · kept" : "learned") : "seen once")
                .font(Theme.font(11)).foregroundStyle(Theme.muted)
            Spacer()
            if !item.kept {
                Button("Keep") {
                    LearningFile.keep(item)
                    model.dictionaryEdited()
                }
                .buttonStyle(QuietButtonStyle())
            }
            Button("Remove") {
                LearningFile.remove(item)
                model.dictionaryEdited()
            }
            .buttonStyle(QuietButtonStyle())
        }
    }
}

// MARK: - Pauses

struct PausesTab: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "Periods at pauses")
                    Caption("Apple puts a period wherever you stop to think. Flow Better already takes it out when the pause comes after a word a sentence can't end on (the, and, my, I'm…) or when Apple starts the next words in lowercase.")

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Period wait").font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(model.periodWait < 0.05 ? "Off" : String(format: "%.1f s", model.periodWait))
                                    .font(Theme.font(14, .semibold)).foregroundStyle(Theme.accent).monospacedDigit()
                            }
                            Slider(value: $model.periodWait, in: Prefs.periodWaitRange, step: 0.1)
                            Caption("A period at a pause shorter than this is dropped and the sentence keeps going. Off keeps them. Heads-up: in your saved recordings, real sentence ends came at shorter pauses (about 0.8 s) than thinking pauses (about 2.6 s), so a wait mostly removes good periods. Try it below before leaving it on.")
                        }
                        .padding(18)
                    }
                    .padding(.top, 4)

                    SectionTitle(text: "Practice").padding(.top, 16)
                    Caption("Dictates into this box only, nothing gets pasted. Move the slider afterward and the result updates.")
                    HStack(spacing: 14) {
                        Button(action: model.togglePractice) {
                            HStack(spacing: 8) {
                                if model.practiceState == .listening { Circle().fill(Color.white).frame(width: 8, height: 8) }
                                Text(practiceButtonLabel)
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle(fill: practiceListening ? Theme.stop : nil))
                        .disabled(model.practiceState == .finishing || (model.dictating && model.practiceState == .idle))
                        if practiceListening { LevelBars(level: model.practiceLevel) }
                        if !model.practiceMessage.isEmpty {
                            Text(model.practiceMessage).font(Theme.font(12)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                    }
                    .padding(.top, 4)

                    CardBox {
                        Text(practiceText)
                            .font(Theme.font(15))
                            .foregroundStyle(practiceText == placeholder ? Theme.muted : Theme.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
                            .padding(18)
                    }

                    let breaks = model.practiceBreaks
                    if model.practiceState == .idle, !breaks.isEmpty {
                        CardBox {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Pauses Apple broke at").font(Theme.font(12, .semibold)).foregroundStyle(Theme.secondary)
                                ForEach(Array(breaks.enumerated()), id: \.offset) { i, b in
                                    HStack(spacing: 8) {
                                        Text("\(i + 1).").font(Theme.font(12)).foregroundStyle(Theme.muted).frame(width: 22, alignment: .trailing)
                                        Text(b.pause.map { String(format: "%.1f s pause", $0) } ?? "pause not measured")
                                            .font(Theme.font(12)).foregroundStyle(Theme.ink).monospacedDigit()
                                        Text(b.outcome).font(Theme.font(12, b.dropped ? .semibold : .regular))
                                            .foregroundStyle(b.dropped ? Theme.accent : Theme.secondary)
                                    }
                                }
                            }
                            .padding(16)
                        }
                    }
                }
                .padding(.horizontal, pagePad)
                .padding(.top, 22)
                .padding(.bottom, 26)
            }
        }
    }

    private var practiceListening: Bool { model.practiceState == .listening || model.practiceState == .starting }
    private var placeholder: String { "Press Start and talk the way you normally would, pauses and all." }

    private var practiceButtonLabel: String {
        switch model.practiceState {
        case .idle: return "Start"
        case .starting, .listening: return "Stop"
        case .finishing: return "Finishing…"
        }
    }

    private var practiceText: String {
        switch model.practiceState {
        case .starting: return model.practiceLive.isEmpty ? "Listening…" : model.practiceLive
        case .listening, .finishing: return model.practiceLive.isEmpty ? "Listening…" : model.practiceLive
        case .idle:
            let result = model.practiceResult
            return result.isEmpty ? placeholder : result
        }
    }
}

/// The overlay's four level bars, in gold.
struct LevelBars: View {
    let level: Float
    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<4, id: \.self) { i in
                let weights: [Float] = [0.55, 1.0, 0.8, 0.45]
                Capsule().fill(Theme.gold)
                    .frame(width: 3, height: CGFloat(4 + 14 * min(1, level * weights[i] * 1.3)))
            }
        }
        .frame(width: 20, height: 18)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

// MARK: - History

struct HistoryTab: View {
    @Bindable var model: AppModel
    @StateObject private var ui = ViewState()

    private var entries: [HistoryFile.Entry] {
        let q = ui.a.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? model.history : model.history.filter { $0.text.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader {
                SearchField(placeholder: "Search what you've dictated", text: $ui.a)
                Button("Refresh") { model.reloadHistory() }.buttonStyle(QuietButtonStyle())
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Caption("Newest first. Click any word to add it to your dictionary.")
                    if !entries.isEmpty {
                        CardRows(items: entries, id: \.id) { entry in
                            HistoryRow(model: model, entry: entry, picked: ui.picked == entry.id ? ui.b : nil) { word in
                                ui.picked = entry.id
                                ui.b = word
                            } onClose: {
                                ui.picked = nil
                            }
                        }
                    } else {
                        Text(model.history.isEmpty ? "No dictations yet." : "Nothing matches.")
                            .font(Theme.font(12)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, pagePad)
                .padding(.top, 22)
                .padding(.bottom, 26)
            }
        }
    }
}

struct HistoryRow: View {
    let model: AppModel
    let entry: HistoryFile.Entry
    let picked: String?
    let onPick: (String) -> Void
    let onClose: () -> Void
    @StateObject private var ui = ViewState()

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE MMM d, h:mm a"
        return f
    }()

    private var tokens: [String] { entry.text.split(separator: " ").map(String.init) }

    /// The text with every word clickable.
    private var linked: AttributedString {
        var out = AttributedString()
        for (i, token) in tokens.enumerated() {
            var piece = AttributedString(token)
            piece.link = URL(string: "fbword:\(i)")
            out += piece
            if i < tokens.count - 1 { out += AttributedString(" ") }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.time.map { HistoryRow.timeFormat.string(from: $0) } ?? "")
                    .font(Theme.font(11, .medium)).foregroundStyle(Theme.muted)
                Spacer()
                Button(ui.on ? "Copied" : "Copy") {
                    Paster.copy(entry.text)
                    ui.on = true
                    let state = ui
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { state.on = false }
                }
                .buttonStyle(QuietButtonStyle())
            }
            Text(linked)
                .font(Theme.font(14))
                .foregroundStyle(Theme.ink)
                .tint(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    if url.scheme == "fbword", let i = Int(url.absoluteString.dropFirst("fbword:".count)), i < tokens.count {
                        onPick(Learner.tidy(tokens[i]))
                    }
                    return .handled
                })
            if let picked {
                AddWordPanel(model: model, heard: picked, onClose: onClose).id(picked)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shown under a history entry after clicking a word: add it as is, or as "heard this, should be that".
struct AddWordPanel: View {
    let model: AppModel
    let word: String
    let onClose: () -> Void
    @StateObject private var ui = ViewState()   // a = heard, b = fixed, c = done message

    init(model: AppModel, heard: String, onClose: @escaping () -> Void) {
        self.model = model
        self.word = heard
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.rowLine).frame(height: 1)
            HStack(spacing: 8) {
                Text("Word").font(Theme.font(12)).foregroundStyle(Theme.secondary).frame(width: 74, alignment: .leading)
                TextField("Word", text: $ui.a).textFieldStyle(BrandTextFieldStyle()).frame(maxWidth: 220)
                Button("Add as a word") {
                    let w = Learner.tidy(ui.a)
                    guard !w.isEmpty else { return }
                    let changed = Learner.addToDictionary(w, heardAs: nil)
                    model.dictionaryEdited()
                    ui.c = changed ? "Added “\(w)”." : "“\(w)” is already in your dictionary."
                }
                .buttonStyle(QuietButtonStyle())
                Spacer()
                Button { onClose() } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).help("Close")
            }
            HStack(spacing: 8) {
                Text("Should be").font(Theme.font(12)).foregroundStyle(Theme.secondary).frame(width: 74, alignment: .leading)
                TextField("Right spelling", text: $ui.b).textFieldStyle(BrandTextFieldStyle()).frame(maxWidth: 220)
                    .onSubmit(addFix)
                Button("Add as a fix", action: addFix).buttonStyle(QuietButtonStyle())
                    .disabled(Learner.tidy(ui.b).isEmpty)
            }
            Caption(ui.c.isEmpty ? "Add as a fix: from now on, when Apple writes the top word you get the spelling below it." : ui.c)
        }
        .onAppear { if ui.a.isEmpty { ui.a = word } }
    }

    private func addFix() {
        let h = Learner.tidy(ui.a), f = Learner.tidy(ui.b)
        guard !h.isEmpty, !f.isEmpty else { return }
        if h.lowercased() == f.lowercased() {
            Learner.addToDictionary(f, heardAs: nil)
        } else {
            DictionaryFile.setReplacement(spoken: h.lowercased(), written: f)
            DictionaryFile.addWord(f)
        }
        model.dictionaryEdited()
        ui.c = "Added: “\(h)” → “\(f)”."
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "Microphone")
                    CardBox {
                        Picker("", selection: Binding(get: { model.micChoice ?? "" },
                                                      set: { model.micChoice = $0.isEmpty ? nil : $0 })) {
                            Text("Automatic (now: \(model.automaticMic))").tag("")
                            ForEach(model.mics, id: \.self) { Text($0).tag($0) }
                            if let choice = model.micChoice, !model.mics.contains(choice) {
                                Text("\(choice) (not plugged in)").tag(choice)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .padding(14)
                    }
                    Caption("Automatic uses a Scarlett audio interface when one is plugged in, otherwise the Mac's default mic. If the mic you pick is unplugged, Flow Better falls back to Automatic and the box says so.")

                    SectionTitle(text: "Options").padding(.top, 16)
                    CardBox {
                        VStack(spacing: 0) {
                            Toggle("Start Flow Better when you log in", isOn: Binding(get: { model.startAtLogin },
                                                                                set: { model.setLoginAction?($0) }))
                                .padding(.horizontal, 18).frame(height: 50)
                            Rectangle().fill(Theme.rowLine).frame(height: 1)
                            Toggle("Remove um and uh", isOn: $model.removeFillers)
                                .padding(.horizontal, 18).frame(height: 50)
                            Rectangle().fill(Theme.rowLine).frame(height: 1)
                            Toggle("Keep the mic ready so the first words aren't cut off", isOn: $model.keepMicWarm)
                                .padding(.horizontal, 18).frame(height: 50)
                        }
                        .toggleStyle(BrandToggleStyle())
                    }

                    SectionTitle(text: "Keys").padding(.top, 16)
                    CardBox {
                        VStack(spacing: 0) {
                            keyLine("⌃⌘", "tap to start, tap again to paste")
                            Rectangle().fill(Theme.rowLine).frame(height: 1)
                            keyLine("Esc", "cancel while dictating")
                            Rectangle().fill(Theme.rowLine).frame(height: 1)
                            keyLine("⌃⌘=", "add the selected word to your dictionary")
                        }
                    }
                }
                .padding(.horizontal, pagePad)
                .padding(.top, 22)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { model.refreshMics() }
    }

    private func keyLine(_ key: String, _ what: String) -> some View {
        HStack(spacing: 12) {
            Text(key).font(Theme.font(13, .semibold)).foregroundStyle(Theme.accent).frame(width: 56, alignment: .leading)
            Text(what).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).frame(height: 46)
    }
}
