import SwiftUI

/// Toolbar capsule that opens a searchable language list (autos, RO/EN/recent on top, then all languages).
struct LanguageCapsulePicker: View {
    @Binding var selection: String
    @ObservedObject private var settings = AppSettings.shared
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            ToolbarCapsuleLabel(caption: "Limbă", symbol: "globe",
                                valueTitle: Languages.shortTitle(selection, allowed: settings.allowedLanguages))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .popover(isPresented: $open, arrowEdge: .bottom) {
            LanguageList(selection: $selection) { open = false }
        }
    }
}

private struct LanguageList: View {
    @Binding var selection: String
    let onPick: () -> Void
    @ObservedObject private var settings = AppSettings.shared
    @State private var query = ""

    private var frequent: [WhisperLanguage] {
        (["ro", "en"] + settings.recentLanguages.filter { $0 != "ro" && $0 != "en" })
            .map { WhisperLanguage(code: $0, name: Languages.name($0)) }
    }

    private var matches: [WhisperLanguage] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return Languages.all.filter {
            $0.name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.code.caseInsensitiveCompare(q) == .orderedSame
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Caută limbă…", text: $query).textFieldStyle(.roundedBorder).padding(8)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        row(Languages.auto)
                        row(Languages.autoAny)
                        header("Frecvente")
                        ForEach(frequent) { row($0.code) }
                        header("Toate limbile")
                        ForEach(Languages.all) { row($0.code) }
                    } else if matches.isEmpty {
                        Text("Nicio limbă găsită").foregroundStyle(.secondary).padding(12)
                    } else {
                        ForEach(matches) { row($0.code) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(width: 260, height: 380)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
    }

    private func row(_ code: String) -> some View {
        LanguageRow(title: Languages.title(code), subtitle: Languages.subtitle(code, allowed: settings.allowedLanguages),
                    selected: selection == code) {
            selection = code
            settings.noteRecentLanguage(code)
            onPick()
        }
    }
}

private struct LanguageRow: View {
    let title: String
    let subtitle: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Color.accentColor.opacity(0.15) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Settings-form picker with the same choices (autos, then every language).
struct LanguagePicker: View {
    let title: String
    @Binding var selection: String
    /// Extra first choice (value, title), e.g. "same as dictation".
    var inherit: (value: String, title: String)?

    var body: some View {
        Picker(title, selection: $selection) {
            if let inherit {
                Text(inherit.title).tag(inherit.value)
                Divider()
            }
            Text(Languages.title(Languages.auto)).tag(Languages.auto)
            Text(Languages.title(Languages.autoAny)).tag(Languages.autoAny)
            Divider()
            ForEach(Languages.all) { Text($0.name).tag($0.code) }
        }
    }
}

/// Multi-select of the languages automatic detection may pick from.
struct AllowedLanguagesRow: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var open = false
    @State private var query = ""

    private var filtered: [WhisperLanguage] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? Languages.all : Languages.all.filter { $0.name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var body: some View {
        LabeledContent("Limbi permise la detectare automată") {
            Button(settings.allowedLanguages.map(Languages.name).joined(separator: ", ")) { open.toggle() }
                .popover(isPresented: $open, arrowEdge: .bottom) { list }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            TextField("Caută limbă…", text: $query).textFieldStyle(.roundedBorder).padding(8)
            Divider()
            List(filtered) { language in
                let on = settings.allowedLanguages.contains(language.code)
                Toggle(language.name, isOn: Binding(get: { on }, set: { set(language.code, $0) }))
                    .disabled(on && settings.allowedLanguages.count == 1)
            }
        }
        .frame(width: 260, height: 380)
    }

    private func set(_ code: String, _ on: Bool) {
        var codes = settings.allowedLanguages.filter { $0 != code }
        if on { codes.append(code) }
        settings.allowedLanguages = Languages.all.map(\.code).filter(codes.contains)
    }
}
