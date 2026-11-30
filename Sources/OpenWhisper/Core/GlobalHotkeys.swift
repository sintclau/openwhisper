import AppKit
import Carbon.HIToolbox
import Combine

private let hotkeySignature = OSType(0x4F575348) // 'OWSH'

/// Registers every configurable global shortcut (Carbon hot keys) and re-registers when the settings change.
/// The push-to-talk modifier key is handled separately by `DictationHotkeys`.
@MainActor
final class GlobalHotkeys: ObservableObject {
    static let shared = GlobalHotkeys()

    /// Actions whose combination is taken by the system or another app.
    @Published private(set) var unavailable: Set<HotkeyAction> = []

    private var refs: [HotkeyAction: EventHotKeyRef] = [:]
    private var registered: [HotkeyAction: Shortcut] = [:]
    private var suspended = false
    private var started = false
    private var observer: AnyCancellable?

    func start() {
        guard !started else { return }
        started = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == hotkeySignature, let action = HotkeyAction(rawValue: Int(id.id)) else {
                return OSStatus(eventNotHandledErr)
            }
            DispatchQueue.main.async { GlobalHotkeys.perform(action) }
            return noErr
        }, 1, &spec, nil, nil)
        // objectWillChange fires before the new value is stored, so reload on the next turn.
        observer = AppSettings.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.reload() }
        }
        reload()
    }

    /// Unregisters everything while a shortcut is being recorded, so the old combinations don't fire.
    func setSuspended(_ value: Bool) {
        suspended = value
        reload()
    }

    private static func perform(_ action: HotkeyAction) {
        switch action {
        case .dictation: DictationController.shared.toggle()
        case .captions: LiveCaptionController.shared.toggle()
        case .meeting:
            if CaptureCoordinator.shared.sheet == nil { MainWindow.show() }
            CaptureCoordinator.shared.toggleMeeting()
        }
    }

    private func reload() {
        let settings = AppSettings.shared
        let wanted = suspended ? [:] : Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.compactMap { action in
            settings[keyPath: action.keyPath].map { (action, $0) }
        })
        guard wanted != registered else { return }
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs = [:]
        var failed: Set<HotkeyAction> = []
        var taken: [Shortcut] = []
        for action in HotkeyAction.allCases {
            guard let shortcut = wanted[action], !taken.contains(shortcut) else { continue } // duplicates: first wins
            taken.append(shortcut)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                             EventHotKeyID(signature: hotkeySignature, id: UInt32(action.rawValue)),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs[action] = ref } else { failed.insert(action) }
        }
        registered = wanted
        if !suspended { unavailable = failed }
    }
}
