import SwiftUI

/// Lightweight Markdown renderer (headings, bullets, inline styles). With `onSeek`, `[hh:mm:ss]` becomes a link.
struct MarkdownText: View {
    let text: String
    var onSeek: ((Double) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                line(raw)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "owseek", let host = url.host(), let seconds = Double(host) else { return .systemAction }
            onSeek?(seconds)
            return .handled
        })
    }

    @ViewBuilder private func line(_ raw: String) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let indent = CGFloat(raw.prefix { $0 == " " }.count / 2) * 12
        if trimmed.isEmpty {
            Color.clear.frame(height: 3)
        } else if case let level = trimmed.prefix(while: { $0 == "#" }).count, level > 0, level <= 6, trimmed.dropFirst(level).first == " " {
            Text(inline(String(trimmed.dropFirst(level + 1))))
                .font(level == 1 ? .title3.bold() : level == 2 ? .headline : .subheadline.bold())
                .padding(.top, 6)
        } else if let bullet = bulletText(trimmed) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(bullet.marker).foregroundStyle(.secondary)
                Text(inline(bullet.body))
            }
            .padding(.leading, indent)
        } else {
            Text(inline(trimmed))
        }
    }

    private func bulletText(_ s: String) -> (marker: String, body: String)? {
        for p in ["- [ ] ", "- [x] ", "- ", "* ", "• "] where s.hasPrefix(p) {
            let marker = p == "- [ ] " ? "☐" : p == "- [x] " ? "☑" : "•"
            return (marker, String(s.dropFirst(p.count)))
        }
        if let dot = s.firstIndex(of: "."), dot != s.startIndex, s[..<dot].allSatisfy(\.isNumber),
           s[s.index(after: dot)...].hasPrefix(" ") {
            return (String(s[...dot]), String(s[s.index(after: dot)...]).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    private func inline(_ s: String) -> AttributedString {
        let source = onSeek == nil ? s : Self.linkTimestamps(s)
        return (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    private static let timestamp = try? NSRegularExpression(pattern: "\\[(\\d{1,2}):(\\d{2})(?::(\\d{2}))?\\]")

    /// Rewrites `[00:12:34]` as `[\[00:12:34\]](owseek://754)`.
    private static func linkTimestamps(_ s: String) -> String {
        guard let timestamp else { return s }
        let ns = s as NSString
        var out = s
        for m in timestamp.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let parts = (1...3).map { m.range(at: $0).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: $0))) }
            let nums = parts.compactMap { $0 }
            let seconds = nums.count == 3 ? nums[0] * 3600 + nums[1] * 60 + nums[2] : nums[0] * 60 + nums[1]
            let label = ns.substring(with: m.range)
            guard let r = Range(m.range, in: out) else { continue }
            out.replaceSubrange(r, with: "[\\[\(label.dropFirst().dropLast())\\]](owseek://\(seconds))")
        }
        return out
    }
}
