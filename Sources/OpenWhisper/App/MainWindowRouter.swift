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

    static func applyDockPolicy() {
        let wanted: NSApplication.ActivationPolicy = AppSettings.shared.showInDock ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        NSApp.setActivationPolicy(wanted)
        if wanted == .regular { NSApp.activate(ignoringOtherApps: true) }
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
