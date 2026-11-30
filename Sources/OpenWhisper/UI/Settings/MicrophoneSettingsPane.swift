import SwiftUI

struct MicrophoneSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var devices: [AudioInputDevice] = AudioDevices.inputDevices()

    private var missingSelection: Bool {
        !settings.inputDeviceUID.isEmpty && !devices.contains { $0.uid == settings.inputDeviceUID }
    }

    var body: some View {
        Form {
            Section {
                Picker("Dispozitiv de intrare", selection: $settings.inputDeviceUID) {
                    Text("Implicit sistem").tag("")
                    ForEach(devices) { Text($0.name).tag($0.uid) }
                    if missingSelection { Text("Dispozitiv indisponibil").tag(settings.inputDeviceUID) }
                }
            } footer: {
                if settings.inputDeviceUID.isEmpty {
                    Text("Folosește microfonul implicit al sistemului\(AudioDevices.defaultInputName().map { ": \($0)" } ?? "").")
                } else if missingSelection {
                    Text("Dispozitivul ales nu este conectat; se folosește microfonul implicit al sistemului.")
                } else {
                    Text("Se aplică dictării și înregistrărilor vocale.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { devices = AudioDevices.inputDevices() }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            devices = AudioDevices.inputDevices()
        }
    }
}
