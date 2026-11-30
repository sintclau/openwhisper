import AppKit
import SwiftUI

enum AITab: String, CaseIterable, Identifiable {
    case summary, chat, prompts, translation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .summary: "Rezumat"
        case .chat: "Chat"
        case .prompts: "Prompturi"
        case .translation: "Traducere"
        }
    }
}

/// "AI" tab of the transcript inspector: summary, chat, prompts and translation.
struct AIPanel: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject private var ai: AIViewModel
    @AppStorage("aiTab") private var tabRaw = AITab.summary.rawValue

    init(vm: TranscriptViewModel) {
        self.vm = vm
        ai = vm.ai
    }

    private var tab: AITab { AITab(rawValue: tabRaw) ?? .summary }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Secțiune", selection: $tabRaw) {
                ForEach(AITab.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .padding(.horizontal, 12).padding(.bottom, 8)
            if let error = ai.error {
                HStack(alignment: .top) {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
                    Spacer()
                    Button { ai.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.bottom, 6)
            }
            Divider()
            switch tab {
            case .summary: ScrollView { SummaryTab(vm: vm, ai: ai).padding(14) }
            case .chat: ChatTab(vm: vm, ai: ai)
            case .prompts: ScrollView { PromptsTab(vm: vm, ai: ai).padding(14) }
            case .translation: ScrollView { TranslationTab(vm: vm, ai: ai).padding(14) }
            }
        }
    }
}

private func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// Spinner + status + stop button shown while a job runs.
private struct RunningHeader: View {
    @ObservedObject var ai: AIViewModel
    var body: some View {
        HStack(spacing: 8) {
            if let p = ai.progress { ProgressView(value: p).frame(maxWidth: 120) } else { ProgressView().controlSize(.small) }
            Text(ai.status ?? "Se generează…").font(.callout).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Button("Oprește") { ai.cancel() }.controlSize(.small)
        }
    }
}

// MARK: Summary

private struct SummaryTab: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject var ai: AIViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ai.job == .summary {
                RunningHeader(ai: ai)
                MarkdownText(text: ai.streaming)
            } else if let summary = vm.transcript.summary {
                HStack {
                    Button { copyToPasteboard(summary) } label: { Label("Copiază", systemImage: "doc.on.doc") }
                    Button { ai.summarize() } label: { Label("Regenerează", systemImage: "arrow.clockwise") }.disabled(ai.isBusy)
                    Spacer()
                    Button(role: .destructive) { ai.deleteSummary() } label: { Image(systemName: "trash") }.help("Șterge rezumatul")
                }
                .controlSize(.small)
                MarkdownText(text: summary) { ai.seek(to: $0) }
            } else {
                ContentUnavailableView {
                    Label("Fără rezumat", systemImage: "text.badge.star")
                } description: {
                    Text("Generează un rezumat structurat: puncte cheie, decizii și acțiuni.")
                } actions: {
                    Button("Rezumă") { ai.summarize() }.buttonStyle(.glassProminent).disabled(ai.isBusy)
                }
            }
            if ai.job != .summary, ai.isBusy { Text("Altă operațiune AI rulează.").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Chat

private struct ChatTab: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject var ai: AIViewModel
    @State private var draft = ""

    private var messages: [ChatMessage] { vm.transcript.chat ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            if messages.isEmpty && ai.job != .chat {
                ContentUnavailableView("Întreabă transcrierea", systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text("Ex.: „Ce s-a hotărât despre buget?”. Răspunsurile citează momente pe care poți da clic."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(messages) { bubble($0.role == "user", $0.text) }
                            if ai.job == .chat {
                                if ai.streaming.isEmpty { ProgressView().controlSize(.small).padding(8) } else { bubble(false, ai.streaming) }
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(12)
                    }
                    .onChange(of: ai.streaming) { proxy.scrollTo("end") }
                    .onChange(of: messages.count) { proxy.scrollTo("end") }
                    .onAppear { proxy.scrollTo("end") }
                }
            }
            Divider()
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Întreabă despre transcriere…", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4).onSubmit(send)
                if ai.job == .chat {
                    Button { ai.cancel() } label: { Image(systemName: "stop.circle.fill") }.help("Oprește")
                } else {
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill") }
                        .disabled(ai.isBusy || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .buttonStyle(.plain).font(.title2).padding(10)
            if !messages.isEmpty {
                Button("Șterge conversația", role: .destructive) { ai.clearChat() }
                    .buttonStyle(.link).controlSize(.small).disabled(ai.isBusy).padding(.bottom, 8)
            }
        }
    }

    private func send() {
        guard !ai.isBusy else { return }
        ai.ask(draft)
        draft = ""
    }

    @ViewBuilder private func bubble(_ isUser: Bool, _ text: String) -> some View {
        HStack {
            if isUser { Spacer(minLength: 30) }
            Group {
                if isUser { Text(text).textSelection(.enabled) } else { MarkdownText(text: text) { ai.seek(to: $0) } }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(isUser ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 10))
            .contextMenu { Button("Copiază") { copyToPasteboard(text) } }
            if !isUser { Spacer(minLength: 30) }
        }
    }
}

// MARK: Prompts

private struct PromptsTab: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject var ai: AIViewModel
    @ObservedObject private var library = AIPromptLibrary.shared
    @Environment(\.openSettings) private var openSettings
    @State private var selected: UUID?

    private var current: AIPrompt? { library.prompts.first { $0.id == selected } ?? library.prompts.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Prompt", selection: Binding(get: { current?.id }, set: { selected = $0 })) {
                    ForEach(library.prompts) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden()
                Button("Rulează") { if let p = current { ai.run(p) } }
                    .buttonStyle(.glassProminent).disabled(ai.isBusy || current == nil)
            }
            Button("Gestionează prompturile…") { SettingsNavigator.open(.aiPrompts, using: openSettings) }
                .buttonStyle(.link).controlSize(.small)

            if case .prompt = ai.job {
                RunningHeader(ai: ai)
                MarkdownText(text: ai.streaming)
                Divider()
            }
            let results = vm.transcript.aiResults ?? []
            if results.isEmpty, ai.job == nil {
                ContentUnavailableView("Fără rezultate", systemImage: "sparkles",
                                       description: Text("Alege un prompt și rulează-l pe această transcriere."))
            }
            ForEach(results) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(r.title).font(.headline)
                        Spacer()
                        Text(r.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        Button { copyToPasteboard(r.text) } label: { Image(systemName: "doc.on.doc") }.help("Copiază")
                        Button(role: .destructive) { ai.deleteResult(r.id) } label: { Image(systemName: "trash") }.help("Șterge")
                    }
                    .buttonStyle(.plain)
                    MarkdownText(text: r.text) { ai.seek(to: $0) }
                }
                .padding(10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Translation

private struct TranslationTab: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject var ai: AIViewModel
    @AppStorage("translationLanguage") private var language = "Română"
    @State private var custom = ""

    private static let languages: [(label: String, model: String)] = [
        ("Română", "Romanian"), ("English", "English"), ("Deutsch", "German"), ("Français", "French"),
        ("Español", "Spanish"), ("Italiano", "Italian"), ("Magyar", "Hungarian"),
    ]
    private static let customTag = "__custom"

    private var target: (label: String, model: String)? {
        if language == Self.customTag {
            let c = custom.trimmingCharacters(in: .whitespaces)
            return c.isEmpty ? nil : (c, c)
        }
        return Self.languages.first { $0.label == language }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Limbă țintă", selection: $language) {
                ForEach(Self.languages, id: \.label) { Text($0.label).tag($0.label) }
                Text("Altă limbă…").tag(Self.customTag)
            }
            if language == Self.customTag { TextField("Limba (ex. Polski, 日本語)", text: $custom) }
            if ai.job == .translation {
                RunningHeader(ai: ai)
            } else {
                Button { if let t = target { ai.translate(to: t.label, modelName: t.model) } } label: {
                    Label(vm.transcript.translation == nil ? "Traduce transcrierea" : "Traduce din nou", systemImage: "globe")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).controlSize(.large).disabled(ai.isBusy || target == nil)
            }
            if let tr = vm.transcript.translation {
                Divider()
                LabeledContent("Traducere", value: tr.language)
                LabeledContent("Generată", value: tr.date.formatted(date: .abbreviated, time: .shortened))
                Picker("Afișare", selection: $vm.showTranslation) {
                    Text("Original").tag(false)
                    Text("Traducere").tag(true)
                }
                .pickerStyle(.segmented)
                Button("Șterge traducerea", role: .destructive) { ai.deleteTranslation() }.disabled(ai.isBusy)
            }
            Text("Se traduce paragraf cu paragraf, cu păstrarea vorbitorilor și a marcajelor de timp. Exporturile folosesc traducerea cât timp este afișată.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
