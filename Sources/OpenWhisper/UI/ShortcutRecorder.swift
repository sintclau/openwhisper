import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Click, then press a combination: Esc cancels, Delete clears. Global hot keys are suspended while recording.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var recording = false
    @State private var monitor: Any?

    /// Stops the recorder that is currently listening (only one at a time).
    @MainActor private static var cancelActive: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Button { if recording { stop() } else { begin() } } label: {
                Text(recording ? "Apasă combinația…" : shortcut?.display ?? "Înregistrează")
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(recording || shortcut == nil ? .secondary : .primary)
                    .frame(minWidth: 120)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: recording ? 1.5 : 0))
            }
            .buttonStyle(.plain)
            if shortcut != nil, !recording {
                Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless).help("Șterge scurtătura")
            }
        }
        .onDisappear { stop() }
    }

    private func begin() {
        Self.cancelActive?()
        recording = true
        GlobalHotkeys.shared.setSuspended(true)
        Self.cancelActive = { stop() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) }
            return nil
        }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Self.cancelActive = nil
        GlobalHotkeys.shared.setSuspended(false)
    }

    private func handle(_ event: NSEvent) {
        let mods = Shortcut.carbonModifiers(event.modifierFlags)
        switch Int(event.keyCode) {
        case kVK_Escape: stop()
        case kVK_Delete where mods == 0, kVK_ForwardDelete where mods == 0: shortcut = nil; stop()
        default:
            let candidate = Shortcut(keyCode: UInt32(event.keyCode), modifiers: mods)
            if candidate.isValid { shortcut = candidate; stop() } else { NSSound.beep() }
        }
    }
}
