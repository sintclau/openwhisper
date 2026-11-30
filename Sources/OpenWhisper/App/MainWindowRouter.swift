import AppKit
import SwiftUI

/// Shows / reopens the main window and keeps the Dock presence in sync with the setting.
@MainActor
enum MainWindow {
    static let id = "main"
    private static weak var window: NSWindow?
    private static var openAction: (() -> Void)?

    static func register(window: NSWindow?, open: OpenWindowAction) {
        self.window = window
        openAction = { open(id: id) }
    }

    /// Brings the main window to the front, recreating it if it was closed.
    static func show(open: OpenWindowAction? = nil) {
        setDockVisible(AppSettings.shared.dockMode != "never")
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else if let open {
            open(id: id)
        } else {
            openAction?()
        }
    }

    /// Applies the Dock setting: always, never, or only while the main window or Settings is open.
    static func applyDockPolicy() {
        switch AppSettings.shared.dockMode {
        case "always": setDockVisible(true)
        case "never": setDockVisible(false)
        default: setDockVisible(hasOpenWindow)
        }
    }

    /// Re-evaluates the Dock icon whenever a window opens or closes.
    static func observeWindows() {
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                // After the close finishes, so the closing window no longer counts as visible.
                DispatchQueue.main.async { MainActor.assumeIsolated { applyDockPolicy() } }
            }
        }
    }

    /// Main window or Settings on screen (not the menu-bar panel, overlays or captions).
    private static var hasOpenWindow: Bool {
        NSApp.windows.contains { w in
            w.isVisible && !(w is NSPanel) && w.styleMask.contains(.titled) && !w.className.contains("MenuBarExtra")
        }
    }

    private static func setDockVisible(_ visible: Bool) {
        let wanted: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        NSApp.setActivationPolicy(wanted)
        if visible { NSApp.activate(ignoringOtherApps: true) }
    }
}

/// Captures the hosting NSWindow of a SwiftUI view.
struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
    }
}
