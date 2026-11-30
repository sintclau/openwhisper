import AppKit
import SwiftUI

/// What the floating overlay currently shows.
enum DictationOverlayState: Equatable {
    case listening
    case transcribing
    case cleaning
    case message(String, ok: Bool)
}

@MainActor
final class DictationOverlayModel: ObservableObject {
    @Published var state: DictationOverlayState = .listening
    @Published var levels: [Float] = Array(repeating: 0, count: 14)
    /// Partial transcript shown above the level meter while recording.
    @Published var preview = ""

    func push(level: Float) {
        levels.removeFirst()
        levels.append(level)
    }
}

private final class DictationOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Small non-activating HUD near the bottom of the main screen.
@MainActor
final class DictationOverlay {
    let model = DictationOverlayModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ state: DictationOverlayState) {
        hideWork?.cancel()
        if state == .listening { model.levels = Array(repeating: 0, count: model.levels.count); model.preview = "" }
        model.state = state
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
    }

    /// Shows a final message, then hides after `seconds`.
    func flash(_ text: String, ok: Bool, seconds: Double = 1.4) {
        show(.message(text, ok: ok))
        hide(after: seconds)
    }

    func hide(after delay: Double = 0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = work
        if delay <= 0 { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }
    }

    private func makePanel() -> NSPanel {
        let p = DictationOverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 104),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: DictationOverlayView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 104)
        p.contentView = host
        return p
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let f = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + 60))
    }
}

private struct DictationOverlayView: View {
    @ObservedObject var model: DictationOverlayModel

    var body: some View {
        VStack(spacing: 6) {
            if model.state == .listening, !model.preview.isEmpty {
                Text(model.preview)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(3).truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.regular.tint(.black.opacity(0.35)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            pill
        }
        .frame(width: 420, height: 104, alignment: .bottom)
        .environment(\.colorScheme, .dark)
    }

    private var pill: some View {
        HStack(spacing: 10) {
            switch model.state {
            case .listening:
                Circle().fill(.red).frame(width: 10, height: 10)
                HStack(spacing: 3) {
                    ForEach(Array(model.levels.enumerated()), id: \.offset) { _, level in
                        Capsule().fill(.white.opacity(0.9))
                            .frame(width: 3, height: 4 + CGFloat(level) * 22)
                    }
                }
                .frame(height: 26)
                .animation(.easeOut(duration: 0.08), value: model.levels)
                Text("Ascult…")
            case .transcribing:
                ProgressView().controlSize(.small).colorScheme(.dark)
                Text("Transcriu…")
            case .cleaning:
                ProgressView().controlSize(.small).colorScheme(.dark)
                Text("Curăț textul…")
            case .message(let text, let ok):
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .yellow)
                Text(text).lineLimit(2)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(minHeight: 40)
        .glassEffect(.regular.tint(.black.opacity(0.35)), in: Capsule())
        .frame(width: 300, height: 48)
    }
}
