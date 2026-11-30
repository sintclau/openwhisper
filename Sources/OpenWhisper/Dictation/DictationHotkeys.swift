import AppKit
import Carbon.HIToolbox

/// Push-to-talk (hold the configured modifier key) and Esc to cancel. The toggle shortcut lives in `GlobalHotkeys`.
@MainActor
final class DictationHotkeys {
    var onPushStart: (() -> Void)?
    var onPushEnd: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Whether Esc should be treated as cancel right now.
    var isRecording: () -> Bool = { false }

    private var pushKeyDown = false
    private var monitors: [Any] = []

    func install() {
        guard monitors.isEmpty else { return }
        let flags: (NSEvent) -> Void = { [weak self] e in
            MainActor.assumeIsolated { self?.handleFlags(e) }
        }
        let keys: (NSEvent) -> Void = { [weak self] e in
            MainActor.assumeIsolated { self?.handleKey(e) }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { e in flags(e); return e }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in keys(e); return e }) { monitors.append(m) }
    }

    private func handleFlags(_ e: NSEvent) {
        let key = AppSettings.shared.pushToTalkKey
        guard key != .off, e.keyCode == key.keyCode else {
            // Another modifier joined while holding the push key (or the key was reconfigured): it's a shortcut.
            if pushKeyDown { pushKeyDown = false; onCancel?() }
            return
        }
        let down = e.modifierFlags.contains(key.flag)
        if down, !pushKeyDown {
            pushKeyDown = true
            onPushStart?()
        } else if !down, pushKeyDown {
            pushKeyDown = false
            onPushEnd?()
        }
    }

    private func handleKey(_ e: NSEvent) {
        if e.keyCode == UInt16(kVK_Escape), isRecording() { onCancel?(); return }
        if pushKeyDown { pushKeyDown = false; onCancel?() }
    }
}
