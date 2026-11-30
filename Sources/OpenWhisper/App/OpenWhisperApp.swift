import SwiftUI

/// Entry point: CLI invocations never create an NSApplication (no Dock icon, no window); everything else runs the app.
@main
enum Launcher {
    static func main() {
        if CommandLineMode.isRequested {
            CommandLineMode.start()
            dispatchMain()
        }
        OpenWhisperApp.main()
    }
}

struct OpenWhisperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Window("OpenWhisper", id: MainWindow.id) {
            MainWindowView()
                .frame(minWidth: 940, minHeight: 600)
                .tint(Brand.color)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1180, height: 760)

        MenuBarExtra {
            MenuBarContent()
                .tint(Brand.color)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .tint(Brand.color)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            MainWindow.applyDockPolicy()
            MainWindow.observeWindows()
            EngineStatus.shared.start()
        }
        // Warm up the Whisper model in the background so the first dictation is fast.
        Task { try? await TranscriptionEngine.shared.prepare() }
        DictationController.shared.start()
        MainActor.assumeIsolated {
            GlobalHotkeys.shared.start()
            WatchedFolders.shared.start()
        }
        Task { @MainActor in MLXServer.shared.ensureRunning() }
    }

    /// Closing the window keeps the app (and dictation) alive in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicking the Dock icon reopens the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { MainWindow.show() } }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { MLXServer.shared.stop() }
    }
}
