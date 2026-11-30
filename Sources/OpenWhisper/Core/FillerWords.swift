import Foundation

/// Removes vocal hesitations (ăă, îî, mmm, hmm, uh, um, er…) from text. Words that can be real
/// ("gen", "adică", "you know") are deliberately left alone.
enum FillerWords {
    private static let tokens = "ă+h*|î{2,}h*|â{2,}|e{3,}h*|h?m{2,}h*|hm+|u+[hm]+|er+m*|ehm+"
    private static let boundary = "\\p{L}\\p{N}_'’-"
    private static let regex = try? NSRegularExpression(
        pattern: "(?<![\(boundary)])(?:\(tokens))(?![\(boundary)])(?:\\s*(?:,|;|…|\\.\\.\\.))?",
        options: [.caseInsensitive])

    static func strip(_ text: String) -> String {
        guard let regex else { return text }
        let out = NSMutableString(string: text)
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: out.length))
        guard !matches.isEmpty else { return text }
        // Back to front so earlier ranges stay valid.
        for m in matches.reversed() {
            let before = out.substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
            let startsSentence = before.isEmpty || ".!?…".contains(before.last ?? " ")
            out.replaceCharacters(in: m.range, with: "")
            if startsSentence { capitalizeNextLetter(in: out, from: m.range.location) }
        }
        var result = out as String
        result = result.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "[ \\t]+([,.;!?…])", with: "$1", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Applies `strip` to a new paragraph when the setting is on, keeping the original for undo.
    static func autoClean(_ p: inout Paragraph) {
        guard AppSettings.shared.autoRemoveFillers else { return }
        let stripped = strip(p.text)
        guard stripped != p.text, !stripped.isEmpty else { return }
        p.originalText = p.text
        p.text = stripped
    }

    private static func capitalizeNextLetter(in s: NSMutableString, from location: Int) {
        var i = location
        while i < s.length {
            let ch = s.substring(with: NSRange(location: i, length: 1))
            if ch.trimmingCharacters(in: .whitespaces).isEmpty { i += 1; continue }
            s.replaceCharacters(in: NSRange(location: i, length: 1), with: ch.uppercased())
            return
        }
    }
}
