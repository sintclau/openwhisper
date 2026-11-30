import AppKit
import SwiftUI

/// Custom dictation prompts and per-app rules.
struct DictationPromptsSettingsPane: View {
    @ObservedObject private var store = DictationPromptStore.shared

    private func targetPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Mod global (din Dictare)").tag(DictationPromptStore.Target.global)
            Text("Curățare simplă").tag(DictationPromptStore.Target.light)
            Text("Structurat ca prompt").tag(DictationPromptStore.Target.prompt)
            if !store.prompts.isEmpty { Divider() }
            ForEach(store.prompts) { Text($0.name).tag($0.id.uuidString) }
        }
    }

    var body: some View {
        Form {
            Section {
                Button { store.prompts.append(DictationPrompt(name: "Prompt nou", instruction: "")) } label: {
                    Label("Adaugă prompt de dictare", systemImage: "plus")
                }
            } footer: {
                Text("Instrucțiunea descrie cum se rescrie textul dictat (ex. „Rescrie ca un email formal”). Regulile de curățare de bază rămân active.")
            }

            ForEach($store.prompts) { $prompt in
                Section {
                    TextField("Nume", text: $prompt.name)
                    TextEditor(text: $prompt.instruction).frame(minHeight: 70)
                    Button("Șterge", role: .destructive) {
                        store.prompts.removeAll { $0.id == prompt.id }
                        let id = prompt.id.uuidString
                        if store.defaultTarget == id { store.defaultTarget = DictationPromptStore.Target.global }
                        store.rules.removeAll { $0.target == id }
                    }
                }
            }

            Section {
                targetPicker("Implicit", selection: $store.defaultTarget)
                ForEach($store.rules) { $rule in
                    HStack {
                        appIcon(rule.bundleId)
                        VStack(alignment: .leading) {
                            Text(rule.appName)
                            Text(rule.bundleId).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        targetPicker("", selection: $rule.target).labelsHidden().fixedSize()
                        Button(role: .destructive) { store.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                    }
                }
                Menu("Adaugă regulă pentru aplicație…") {
                    ForEach(runningApps, id: \.bundleIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "") { addRule(bundleId: app.bundleIdentifier, name: app.localizedName) }
                    }
                    Divider()
                    Button("Alege din Applications…") { pickFromApplications() }
                }
            } header: { Text("Reguli pe aplicație") } footer: {
                Text("Prompt-ul se alege automat după aplicația activă în momentul în care începe dictarea.")
            }
        }
        .formStyle(.grouped)
    }

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }

    @ViewBuilder private func appIcon(_ bundleId: String) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28)
        } else {
            Image(systemName: "app.dashed").frame(width: 28, height: 28)
        }
    }

    private func addRule(bundleId: String?, name: String?) {
        guard let bundleId, !store.rules.contains(where: { $0.bundleId == bundleId }) else { return }
        store.rules.append(DictationAppRule(bundleId: bundleId, appName: name ?? bundleId,
                                            target: store.prompts.first?.id.uuidString ?? DictationPromptStore.Target.light))
    }

    private func pickFromApplications() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url) else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        addRule(bundleId: bundle.bundleIdentifier, name: name)
    }
}
