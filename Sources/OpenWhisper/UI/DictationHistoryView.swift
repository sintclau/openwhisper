import SwiftUI

struct DictationCard: View {
    let entry: DictationEntry
    @State private var expanded = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(DayGroups.time(entry.date)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button {
                    DictationController.shared.copy(entry.cleaned)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: { Label(copied ? "Copiat" : "Copiază", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Copiază textul curățat")
            }
            Text(entry.cleaned)
                .lineLimit(expanded ? nil : 2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if entry.raw != entry.cleaned {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Label(expanded ? "Ascunde textul brut" : "Arată textul brut", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
                .buttonStyle(.link)
                if expanded {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.raw).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Copiază textul brut") { DictationController.shared.copy(entry.raw) }
                            .buttonStyle(.link).font(.caption)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .cardBackground()
    }
}

/// Sidebar "Dictări": history of menu-bar dictations, grouped by day.
struct DictationHistoryView: View {
    @ObservedObject private var controller = DictationController.shared
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if controller.history.isEmpty {
                ContentUnavailableView {
                    Label("Nicio dictare încă", systemImage: "character.cursor.ibeam")
                } description: {
                    Text("Ține apăsat ⌥ dreapta sau apasă ⌃⌥Space pentru a dicta în orice aplicație. Dictările apar aici.")
                } actions: {
                    Button("Configurează dictarea") { SettingsNavigator.open(.dictation, using: openSettings) }
                        .buttonStyle(.glassProminent).controlSize(.large)
                }
            } else {
                PageScroll(maxWidth: 900) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(DayGroups.group(controller.history, date: \.date), id: \.title) { group in
                            DayHeader(title: group.title)
                            ForEach(group.items) { DictationCard(entry: $0) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Dictări")
        .navigationSubtitle("\(controller.history.count) dictări")
    }
}
