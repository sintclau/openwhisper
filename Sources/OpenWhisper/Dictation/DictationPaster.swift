import AppKit
import ApplicationServices

/// Puts text on the pasteboard and (when allowed) sends Cmd+V to the frontmost app.
@MainActor
enum DictationPaster {
    enum Result { case pasted, copiedOnly }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func promptForAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func deliver(_ text: String) -> Result {
        let pb = NSPasteboard.general
        guard AppSettings.shared.autoPaste, isTrusted else {
            pb.clearContents()
            pb.setString(text, forType: .string)
            return .copiedOnly
        }
        let saved = snapshot(pb)
        pb.clearContents()
        pb.setString(text, forType: .string)
        let changeCount = pb.changeCount
        postCommandV()
        // Only restore if nobody copied something newer in the meantime.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if pb.changeCount == changeCount { restore(saved, to: pb) }
        }
        return .pasted
    }

    private static func snapshot(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private static func restore(_ saved: [[(NSPasteboard.PasteboardType, Data)]], to pb: NSPasteboard) {
        pb.clearContents()
        let items = saved.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }

    private static func postCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) // 'v'
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }
}
