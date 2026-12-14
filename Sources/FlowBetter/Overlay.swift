import AppKit
import SwiftUI

@Observable
final class OverlayModel {
    enum Mode { case listening, finishing, message }
    var mode: Mode = .listening
    var text = ""
    var level: Float = 0
    var message = ""
    var note = ""
    /// Something wrong mid-dictation (no sound, engine stopped): shown instead of the words.
    var problem = ""
}

/// The small box at the bottom of the screen. It never takes focus, so the cursor stays where you were typing.
@MainActor
final class Overlay {
    let model = OverlayModel()
    private var hideWork: DispatchWorkItem?
    /// Moves on with every show, so a fade-out that started earlier can't hide the box shown after it.
    private var showCount = 0
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 120),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: OverlayView(model: model))
        return panel
    }()

    func showListening() {
        hideWork?.cancel()
        model.mode = .listening
        model.text = ""
        model.level = 0
        model.note = ""
        model.problem = ""
        reveal()
    }

    private func reveal() {
        showCount += 1
        place()
        NSAnimationContext.runAnimationGroup { ctx in   // replaces any fade-out still running
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFrontRegardless()
    }

    func showFinishing() { model.mode = .finishing }

    func show(message: String, for seconds: Double = 2.5) {
        hideWork?.cancel()
        model.mode = .message
        model.message = message
        reveal()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        let shown = showCount
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.showCount == shown else { return }   // shown again since: leave it up
                self.panel.orderOut(nil)
            }
        })
    }

    /// Bottom center of whichever screen the mouse is on.
    private func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 28))
    }
}

struct OverlayView: View {
    let model: OverlayModel

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 12) {
                indicator
                Text(label)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isPlaceholder ? Color.white.opacity(0.55) : Color.white)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(nil, value: model.text)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.84)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .frame(width: 640, height: 112)
        .padding(10)
    }

    private var isPlaceholder: Bool { model.mode == .listening && model.text.isEmpty }

    private var label: String {
        switch model.mode {
        case .message: return model.message
        case .listening:
            if !model.problem.isEmpty { return model.problem }
            if !model.text.isEmpty { return model.text }
            return model.note.isEmpty ? "Listening…  (⌃⌘ to paste, Esc to cancel)" : "Listening…  (\(model.note))"
        case .finishing: return model.text.isEmpty ? "Finishing…" : model.text
        }
    }

    @ViewBuilder private var indicator: some View {
        switch model.mode {
        case .listening:
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let weights: [Float] = [0.55, 1.0, 0.8, 0.45]
                    Capsule()
                        .fill(Color(red: 0xFC / 255.0, green: 0xBC / 255.0, blue: 0x04 / 255.0))   // gold #FCBC04
                        .frame(width: 3, height: CGFloat(4 + 14 * min(1, model.level * weights[i] * 1.3)))
                }
            }
            .frame(width: 20, height: 18)
            .animation(.easeOut(duration: 0.08), value: model.level)
        case .finishing:
            ProgressView().controlSize(.small).tint(.white).frame(width: 20, height: 18)
        case .message:
            Image(systemName: "info.circle").foregroundStyle(.white.opacity(0.8)).frame(width: 20, height: 18)
        }
    }
}
