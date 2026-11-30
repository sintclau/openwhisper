import Foundation
import Carbon.HIToolbox
import SwiftUI

/// Global user preferences, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// WhisperKit model folder name from argmaxinc/whisperkit-coreml.
    @AppStorage("whisperModel") var whisperModel = "openai_whisper-large-v3-v20240930_turbo"
    /// Dictation language: a Whisper code, "auto" (detect among `allowedLanguages`) or "auto-any"; see `Languages`.
    @AppStorage("language") var language = "ro"
    /// Language for file transcription; "auto" picks among `allowedLanguages` (Romanian/English by default) per speaker turn.
    @AppStorage("transcriptLanguage") var transcriptLanguage = "auto"
    /// Comma separated Whisper codes the "auto" choice may detect.
    @AppStorage("allowedLanguages") private var allowedLanguagesRaw = "ro,en"
    /// Last languages picked from the toolbar menu, newest first.
    @AppStorage("recentLanguages") private var recentLanguagesRaw = ""

    var allowedLanguages: [String] {
        get { allowedLanguagesRaw.split(separator: ",").map(String.init) }
        set { allowedLanguagesRaw = newValue.joined(separator: ",") }
    }
    var recentLanguages: [String] { recentLanguagesRaw.split(separator: ",").map(String.init) }

    func noteRecentLanguage(_ code: String) {
        guard Languages.isValid(code), code != Languages.auto, code != Languages.autoAny else { return }
        recentLanguagesRaw = ([code] + recentLanguages.filter { $0 != code }).prefix(3).joined(separator: ",")
    }

    // MARK: Shortcuts (see `GlobalHotkeys`); an empty string means "no shortcut".

    @AppStorage("shortcutDictation") private var dictationShortcutRaw = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)).stored
    @AppStorage("shortcutCaptions") private var captionsShortcutRaw = Shortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | optionKey)).stored
    @AppStorage("shortcutMeeting") private var meetingShortcutRaw = ""
    @AppStorage("pushToTalkKey") private var pushToTalkRaw = PushToTalkKey.rightOption.rawValue

    var dictationShortcut: Shortcut? {
        get { Shortcut(stored: dictationShortcutRaw) }
        set { dictationShortcutRaw = newValue?.stored ?? "" }
    }
    var captionsShortcut: Shortcut? {
        get { Shortcut(stored: captionsShortcutRaw) }
        set { captionsShortcutRaw = newValue?.stored ?? "" }
    }
    var meetingShortcut: Shortcut? {
        get { Shortcut(stored: meetingShortcutRaw) }
        set { meetingShortcutRaw = newValue?.stored ?? "" }
    }
    var pushToTalkKey: PushToTalkKey {
        get { PushToTalkKey(rawValue: pushToTalkRaw) ?? .rightOption }
        set { pushToTalkRaw = newValue.rawValue }
    }

    func resetShortcuts() {
        dictationShortcutRaw = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)).stored
        captionsShortcutRaw = Shortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | optionKey)).stored
        meetingShortcutRaw = ""
        pushToTalkRaw = PushToTalkKey.rightOption.rawValue
    }

    /// Pairs of our own actions configured with the same combination.
    var shortcutConflicts: [(HotkeyAction, HotkeyAction)] {
        let all = HotkeyAction.allCases
        return all.enumerated().flatMap { i, a in
            all.dropFirst(i + 1).compactMap { b in
                guard let s = self[keyPath: a.keyPath], s == self[keyPath: b.keyPath] else { return nil }
                return (a, b)
            }
        }
    }
    /// Comma/newline separated terms fed to Whisper as prompt and to the cleanup LLM.
    @AppStorage("vocabulary") var vocabulary = "Claude, Claude Code, prompt, API, Swift, Python, commit, deploy, refactor"

    @AppStorage("cleanupEnabled") var cleanupEnabled = true
    @AppStorage("ollamaModel") var ollamaModel = "qwen2.5:7b"
    @AppStorage("ollamaURL") var ollamaURL = "http://localhost:11434"
    /// "mlx" (default, local mlx_lm.server managed by the app) or "ollama".
    @AppStorage("llmBackend") var llmBackend = "mlx"
    @AppStorage("mlxModel") var mlxModel = "mlx-community/Qwen2.5-7B-Instruct-4bit"
    @AppStorage("mlxPort") var mlxPort = 18741

    /// Strip vocal hesitations (ăă, mmm, uh…) from new transcripts; see `FillerWords`.
    @AppStorage("autoRemoveFillers") var autoRemoveFillers = true

    var usesMLX: Bool { llmBackend != "ollama" }
    /// Base URL (without /v1) of the active LLM backend.
    var llmBaseURL: String {
        usesMLX ? "http://127.0.0.1:\(mlxPort)" : ollamaURL.trimmingCharacters(in: .whitespaces)
    }
    var llmModel: String { usesMLX ? mlxModel : ollamaModel }

    /// Paste into the frontmost app after dictation (otherwise only copy to clipboard).
    @AppStorage("autoPaste") var autoPaste = true
    /// Cosine similarity threshold for matching a diarized speaker to an enrolled voice.
    @AppStorage("speakerMatchThreshold") var speakerMatchThreshold = 0.65

    /// Show the app in the Dock and Cmd+Tab switcher (regular activation policy).
    /// Dock icon: "whileOpen" (only while a window is open), "always" or "never".
    @AppStorage("dockMode") var dockMode = "whileOpen"

    /// CoreAudio UID of the chosen input device; empty = system default.
    @AppStorage("inputDeviceUID") var inputDeviceUID = ""

    /// Show the partial transcript in the dictation overlay while recording.
    @AppStorage("dictationLivePreview") var dictationLivePreview = true

    /// Per-process overrides set by CLI flags; never persisted.
    enum Overrides {
        static var model: String?
        static var language: String?
        static var translate = false
    }

    /// Model actually used by the engine (CLI `--model` wins over the stored setting).
    var activeModel: String { Overrides.model ?? whisperModel }

    /// Turns a stored language choice into engine parameters.
    func selection(for choice: String) -> LanguageSelection {
        switch choice {
        case Languages.auto: return LanguageSelection(language: nil, allowed: allowedLanguages.isEmpty ? nil : allowedLanguages)
        case Languages.autoAny: return LanguageSelection(language: nil, allowed: nil)
        default: return LanguageSelection(language: choice, allowed: nil)
        }
    }
    var dictationSelection: LanguageSelection { selection(for: Overrides.language ?? language) }
    var transcriptSelection: LanguageSelection { selection(for: Overrides.language ?? transcriptLanguage) }
    var captionSelection: LanguageSelection {
        let own = CaptionSettings.shared.language
        return selection(for: Overrides.language ?? (own == CaptionSettings.sameAsDictation ? language : own))
    }

    var vocabularyTerms: [String] {
        vocabulary.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static var supportDirectory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenWhisper", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
