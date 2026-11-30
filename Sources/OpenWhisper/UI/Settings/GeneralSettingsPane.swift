import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var cliLink = CommandLineInstaller.installedLink
    @State private var cliError: String?

    var body: some View {
        Form {
            Section {
                Picker("Iconiță în Dock", selection: $settings.dockMode) {
                    Text("Doar cât e deschisă o fereastră").tag("whileOpen")
                    Text("Mereu").tag("always")
                    Text("Niciodată").tag("never")
                }
                .onChange(of: settings.dockMode) { MainWindow.applyDockPolicy() }
                Toggle("Pornește la autentificare", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fără iconiță în Dock, aplicația rămâne doar în bara de meniu și nu apare în Cmd+Tab.")
                    if SMAppService.mainApp.status == .requiresApproval {
                        Text("Aprobă OpenWhisper în Setări Sistem › General › Elemente de autentificare.")
                    }
                    if let launchError { Text(launchError).foregroundStyle(.red) }
                }
            }

            Section {
                LabeledContent("Comanda `openwhisper`") {
                    Text(cliLink?.path(percentEncoded: false) ?? "Neinstalată")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if cliLink == nil {
                    Button("Instalează comanda `openwhisper`", action: installCLI)
                } else {
                    Button("Dezinstalează comanda", role: .destructive) { uninstallCLI() }
                }
            } header: { Text("Linie de comandă") } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Exemplu: openwhisper transcribe ședință.m4a --format srt --output ~/Desktop. Vezi openwhisper --help.")
                    if !FileManager.default.fileExists(atPath: CommandLineInstaller.target) {
                        Text("Aplicația trebuie copiată în /Applications pentru ca legătura să funcționeze.")
                    }
                    if let cliError { Text(cliError).foregroundStyle(.red) }
                }
            }

            Section("Date") {
                LabeledContent("Folder date") {
                    Text(AppSettings.supportDirectory.path(percentEncoded: false))
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Button("Arată în Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([AppSettings.supportDirectory])
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func installCLI() {
        do { cliLink = try CommandLineInstaller.install(); cliError = nil } catch {
            cliError = "Nu am putut instala comanda: \(error.localizedDescription)"
        }
    }

    private func uninstallCLI() {
        do { try CommandLineInstaller.uninstall(); cliError = nil } catch {
            cliError = "Nu am putut elimina comanda: \(error.localizedDescription)"
        }
        cliLink = CommandLineInstaller.installedLink
    }

    private func setLaunchAtLogin(_ on: Bool) {
        launchError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchError = "Nu am putut modifica pornirea la autentificare: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct ShortcutsSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var hotkeys = GlobalHotkeys.shared

    var body: some View {
        Form {
            Section {
                ForEach(HotkeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        ShortcutRecorder(shortcut: Binding(get: { settings[keyPath: action.keyPath] },
                                                           set: { settings[keyPath: action.keyPath] = $0 }))
                    }
                }
                ForEach(Array(settings.shortcutConflicts.enumerated()), id: \.offset) { _, pair in
                    warning("„\(pair.0.title)” și „\(pair.1.title)” au aceeași combinație; funcționează doar prima.")
                }
                ForEach(HotkeyAction.allCases.filter(hotkeys.unavailable.contains)) { action in
                    warning("„\(action.title)”: combinația este deja folosită de sistem sau de altă aplicație.")
                }
            } header: { Text("Scurtături globale") } footer: {
                Text("Fiecare combinație are nevoie de cel puțin un modificator (⌃ ⌥ ⇧ ⌘), în afara tastelor F. Esc anulează înregistrarea, Delete șterge scurtătura.")
            }

            Section {
                Picker("Tasta push-to-talk", selection: $settings.pushToTalkKey) {
                    ForEach(PushToTalkKey.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Anulează dictarea") { keycap("Esc") }
            } footer: {
                Text(settings.pushToTalkKey == .off
                     ? "Push-to-talk este dezactivat; folosește scurtătura de pornire/oprire."
                     : "Ține apăsat \(settings.pushToTalkKey.shortName) cât vorbești; eliberează pentru a transcrie și lipi textul."
                     + (settings.pushToTalkKey == .fn ? " Setează „Apasă tasta 🌐 pentru” la „Nu face nimic” în Setări Sistem › Tastatură." : ""))
            }

            Section {
                Button("Restabilește implicitele") { settings.resetShortcuts() }
            }
        }
        .formStyle(.grouped)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange).font(.callout)
    }

    private func keycap(_ text: String) -> some View {
        Text(text)
            .font(.system(.body, design: .rounded).weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
