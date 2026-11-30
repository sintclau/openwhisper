import AppKit
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Sistem"
        case .light: return "Luminos"
        case .dark: return "Întunecat"
        }
    }

    static var current: AppTheme { AppTheme(rawValue: UserDefaults.standard.string(forKey: "appTheme") ?? "") ?? .system }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum TranscriptFont: String, CaseIterable, Identifiable {
    case system, serif, rounded, monospaced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Sistem"
        case .serif: return "Serif"
        case .rounded: return "Rotunjit"
        case .monospaced: return "Monospațiat"
        }
    }
    var design: Font.Design {
        switch self {
        case .system: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        }
    }
    static var current: TranscriptFont { TranscriptFont(rawValue: UserDefaults.standard.string(forKey: "transcriptFont") ?? "") ?? .system }
}

/// Colors assigned to speakers.
enum SpeakerPaletteChoice: String, CaseIterable, Identifiable {
    case standard, vivid, pastel
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "Standard"
        case .vivid: return "Intens"
        case .pastel: return "Pastel"
        }
    }
    var colors: [Color] {
        switch self {
        case .standard: return [.blue, .orange, .green, .purple, .pink, .teal, .indigo, .brown, .red, .mint]
        case .vivid:
            return [Color(red: 0.0, green: 0.45, blue: 1), Color(red: 1, green: 0.5, blue: 0), Color(red: 0.1, green: 0.72, blue: 0.3),
                    Color(red: 0.7, green: 0.2, blue: 0.9), Color(red: 1, green: 0.15, blue: 0.4), Color(red: 0, green: 0.7, blue: 0.75),
                    Color(red: 0.35, green: 0.3, blue: 0.95), Color(red: 0.85, green: 0.65, blue: 0), Color(red: 0.9, green: 0.1, blue: 0.1),
                    Color(red: 0.4, green: 0.8, blue: 0.2)]
        case .pastel:
            return [Color(red: 0.45, green: 0.6, blue: 0.85), Color(red: 0.9, green: 0.65, blue: 0.4), Color(red: 0.5, green: 0.75, blue: 0.55),
                    Color(red: 0.7, green: 0.55, blue: 0.8), Color(red: 0.9, green: 0.55, blue: 0.65), Color(red: 0.45, green: 0.75, blue: 0.75),
                    Color(red: 0.6, green: 0.6, blue: 0.85), Color(red: 0.7, green: 0.6, blue: 0.5), Color(red: 0.85, green: 0.5, blue: 0.5),
                    Color(red: 0.6, green: 0.82, blue: 0.7)]
        }
    }
    static var current: SpeakerPaletteChoice { SpeakerPaletteChoice(rawValue: UserDefaults.standard.string(forKey: "speakerPalette") ?? "") ?? .standard }
}
