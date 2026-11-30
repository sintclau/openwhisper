import AppKit
import Foundation

enum ExportFormat: String, CaseIterable, Identifiable, Codable {
    case markdown, txt, srt, vtt, html, pdf, docx, json
    var id: String { rawValue }
    var title: String {
        switch self {
        case .markdown: return "Markdown"
        case .txt: return "Text simplu (TXT)"
        case .srt: return "Subtitrare (SRT)"
        case .vtt: return "Subtitrare web (VTT)"
        case .html: return "Pagină web (HTML)"
        case .pdf: return "Document PDF"
        case .docx: return "Microsoft Word (DOCX)"
        case .json: return "Date (JSON)"
        }
    }
    var fileExtension: String { self == .markdown ? "md" : rawValue }
    /// Formats that can be copied to the clipboard / written as UTF-8.
    var isText: Bool { self != .pdf && self != .docx }
}

/// What goes into an export; the last choice is remembered.
struct ExportOptions: Codable, Equatable {
    var format: ExportFormat = .markdown
    var includeTimestamps = true
    var includeSpeakers = true
    var mergeSameSpeaker = false
    var useTranslation = false
    var onlyFavorites = false

    private static let key = "exportOptions"

    static var saved: ExportOptions {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ExportOptions.self, from: $0) } ?? ExportOptions()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

enum TranscriptExporter {
    // MARK: Entry points

    /// Text rendering with default options (timestamps and speakers on); kept for callers that only need a string.
    static func render(_ t: Transcript, as format: ExportFormat, useTranslation: Bool = false) -> String {
        var o = ExportOptions()
        o.format = format
        o.useTranslation = useTranslation
        return render(t, options: o)
    }

    /// Text formats only (PDF/DOCX return an empty string; use `data`).
    static func render(_ t: Transcript, options o: ExportOptions) -> String {
        let ps = paragraphs(t, options: o)
        switch o.format {
        case .markdown:
            return ps.map { p in
                let head = header(p, o) { "**\($0)**" }
                return head.isEmpty ? p.text : "\(head)\n\(p.text)"
            }.joined(separator: "\n\n") + "\n"
        case .txt:
            return ps.map { p in
                let head = header(p, o) { $0 }
                return head.isEmpty ? p.text : "\(head): \(p.text)"
            }.joined(separator: "\n\n") + "\n"
        case .srt:
            return cues(ps, speakers: o.includeSpeakers).enumerated().map { i, c in
                "\(i + 1)\n\(TimeFormat.srt(c.start)) --> \(TimeFormat.srt(c.end))\n\(c.text)\n"
            }.joined(separator: "\n")
        case .vtt:
            return "WEBVTT\n\n" + cues(ps, speakers: o.includeSpeakers).map { c in
                "\(TimeFormat.srt(c.start).replacingOccurrences(of: ",", with: ".")) --> \(TimeFormat.srt(c.end).replacingOccurrences(of: ",", with: "."))\n\(c.text)\n"
            }.joined(separator: "\n")
        case .html: return html(t, ps, o)
        case .json: return json(t, ps, o)
        case .pdf, .docx: return ""
        }
    }

    /// File contents for any format; nil if a binary format could not be produced.
    static func data(_ t: Transcript, options o: ExportOptions) -> Data? {
        switch o.format {
        case .pdf: return pdf(attributed(t, options: o))
        case .docx:
            let a = attributed(t, options: o)
            return try? a.data(from: NSRange(location: 0, length: a.length),
                               documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        case .markdown: return Data(("# \(t.title)\n\n" + render(t, options: o)).utf8)
        default: return Data(render(t, options: o).utf8)
        }
    }

    @discardableResult
    static func write(_ t: Transcript, options: ExportOptions, to url: URL) -> Bool {
        guard let data = data(t, options: options) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    /// Paragraphs after translation, favorites filter and optional merging of same-speaker runs.
    static func paragraphs(_ t: Transcript, options o: ExportOptions) -> [Paragraph] {
        var ps = t.paragraphs
        if o.useTranslation, let tr = t.translation {
            for i in ps.indices { ps[i].text = tr.texts[ps[i].id.uuidString] ?? ps[i].text }
        }
        if o.onlyFavorites { ps = ps.filter { $0.favorite == true } }
        guard o.mergeSameSpeaker else { return ps }
        var out: [Paragraph] = []
        for p in ps {
            if var last = out.last, last.displayName == p.displayName {
                last.end = max(last.end, p.end)
                last.text += " " + p.text
                out[out.count - 1] = last
            } else {
                out.append(p)
            }
        }
        return out
    }

    /// "Speaker [00:01:02]" with whatever the options leave in; `style` decorates the speaker name.
    private static func header(_ p: Paragraph, _ o: ExportOptions, style: (String) -> String) -> String {
        var parts: [String] = []
        if o.includeSpeakers { parts.append(style(p.displayName)) }
        if o.includeTimestamps { parts.append("[\(TimeFormat.clock(p.start))]") }
        return parts.joined(separator: " ")
    }

    // MARK: Subtitles

    /// One cue per ~80 characters, timed proportionally within each paragraph.
    private static func cues(_ ps: [Paragraph], speakers: Bool) -> [(start: Double, end: Double, text: String)] {
        var cues: [(start: Double, end: Double, text: String)] = []
        for p in ps {
            var chunks: [String] = []
            var line = ""
            for word in p.text.split(separator: " ") {
                if !line.isEmpty, line.count + word.count + 1 > 80 { chunks.append(line); line = "" }
                line += (line.isEmpty ? "" : " ") + word
            }
            if !line.isEmpty { chunks.append(line) }
            let total = Double(max(1, chunks.reduce(0) { $0 + $1.count }))
            var cursor = p.start
            for (i, chunk) in chunks.enumerated() {
                let span = (p.end - p.start) * Double(chunk.count) / total
                cues.append((cursor, cursor + span, i == 0 && speakers ? "\(p.displayName): \(chunk)" : chunk))
                cursor += span
            }
        }
        return cues
    }

    // MARK: HTML

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func hex(_ c: NSColor) -> String {
        guard let s = c.usingColorSpace(.sRGB) else { return "#444444" }
        return String(format: "#%02X%02X%02X", Int(s.redComponent * 255), Int(s.greenComponent * 255), Int(s.blueComponent * 255))
    }

    private static func html(_ t: Transcript, _ ps: [Paragraph], _ o: ExportOptions) -> String {
        let body = ps.map { p -> String in
            var head = ""
            if o.includeSpeakers { head += "<span class=\"speaker\" style=\"color:\(hex(NSColor(SpeakerPalette.color(for: p))))\">\(escape(p.displayName))</span>" }
            if o.includeTimestamps { head += "<span class=\"time\">\(TimeFormat.clock(p.start))</span>" }
            let text = escape(p.text).replacingOccurrences(of: "\n", with: "<br>")
            return "<section>\(head.isEmpty ? "" : "<div class=\"head\">\(head)</div>")<p>\(text)</p></section>"
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html lang="ro">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(t.title))</title>
        <style>
        :root { color-scheme: light dark; }
        body { font: 17px/1.65 -apple-system, "Helvetica Neue", sans-serif; max-width: 720px; margin: 48px auto; padding: 0 20px; }
        h1 { font-size: 28px; margin: 0 0 4px; }
        .meta { color: #888; font-size: 14px; margin-bottom: 32px; }
        section { margin: 0 0 22px; }
        .head { display: flex; gap: 10px; align-items: baseline; margin-bottom: 4px; }
        .speaker { font-weight: 600; }
        .time { color: #888; font-size: 13px; font-variant-numeric: tabular-nums; }
        p { margin: 0; }
        </style>
        </head>
        <body>
        <h1>\(escape(t.title))</h1>
        <div class="meta">\(escape(t.date.formatted(date: .long, time: .shortened))) · \(TimeFormat.short(t.duration))</div>
        \(body)
        </body>
        </html>

        """
    }

    // MARK: JSON

    private struct JSONParagraph: Encodable {
        var start: Double
        var end: Double
        var speaker: String?
        var text: String
        var favorite: Bool?
        var words: [JSONWord]?
    }

    private struct JSONWord: Encodable {
        var start: Double
        var end: Double
        var text: String
    }

    private struct JSONDocument: Encodable {
        var title: String
        var date: Date
        var duration: Double
        var model: String
        var paragraphs: [JSONParagraph]
    }

    private static func json(_ t: Transcript, _ ps: [Paragraph], _ o: ExportOptions) -> String {
        let doc = JSONDocument(title: t.title, date: t.date, duration: t.duration, model: t.model, paragraphs: ps.map {
            JSONParagraph(start: ($0.start * 1000).rounded() / 1000, end: ($0.end * 1000).rounded() / 1000,
                          speaker: o.includeSpeakers ? $0.displayName : nil, text: $0.text, favorite: $0.favorite == true ? true : nil,
                          words: WordAlignment.spans(for: $0).map { [text = $0.text] s in
                              JSONWord(start: (s.start * 1000).rounded() / 1000, end: (s.end * 1000).rounded() / 1000,
                                       text: String(text[s.range]))
                          })
        })
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .iso8601
        return ((try? enc.encode(doc)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}") + "\n"
    }

    // MARK: Rich text (PDF, DOCX)

    /// Fixed light colors so the document reads the same regardless of the app's appearance.
    static func attributed(_ t: Transcript, options o: ExportOptions) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, _ font: NSFont, _ color: NSColor, after: CGFloat = 0, line: CGFloat = 3) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = after
            style.lineSpacing = line
            out.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }
        add(t.title + "\n", .systemFont(ofSize: 22, weight: .bold), .black, after: 4)
        add("\(t.date.formatted(date: .long, time: .shortened)) · \(TimeFormat.short(t.duration))\n", .systemFont(ofSize: 11), .darkGray, after: 22)
        for p in paragraphs(t, options: o) {
            if o.includeSpeakers || o.includeTimestamps {
                if o.includeSpeakers { add(p.displayName + (o.includeTimestamps ? "  " : "\n"), .systemFont(ofSize: 11, weight: .semibold), NSColor(SpeakerPalette.color(for: p)), after: 2) }
                if o.includeTimestamps { add(TimeFormat.clock(p.start) + "\n", .monospacedDigitSystemFont(ofSize: 9, weight: .regular), .gray, after: 2) }
            }
            add(p.text + "\n", .systemFont(ofSize: 11), .black, after: 12, line: 3)
        }
        return out
    }

    /// Paginated A4 PDF laid out with TextKit; every page is numbered.
    static func pdf(_ text: NSAttributedString) -> Data? {
        let page = CGSize(width: 595, height: 842), margin: CGFloat = 54
        let content = CGSize(width: page.width - 2 * margin, height: page.height - 2 * margin)
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var containers: [NSTextContainer] = []
        while containers.count < 5000 {
            let c = NSTextContainer(size: content)
            c.lineFragmentPadding = 0
            layout.addTextContainer(c)
            containers.append(c)
            layout.ensureLayout(for: c)
            let range = layout.glyphRange(for: c)
            if range.length == 0 || NSMaxRange(range) >= layout.numberOfGlyphs { break }
        }

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        let footer: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray]
        for (i, c) in containers.enumerated() {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: page.height)
            ctx.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let range = layout.glyphRange(for: c)
            layout.drawBackground(forGlyphRange: range, at: CGPoint(x: margin, y: margin))
            layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: margin, y: margin))
            let label = "\(i + 1) / \(containers.count)" as NSString
            let size = label.size(withAttributes: footer)
            label.draw(at: CGPoint(x: (page.width - size.width) / 2, y: page.height - margin / 2 - size.height / 2), withAttributes: footer)
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}
