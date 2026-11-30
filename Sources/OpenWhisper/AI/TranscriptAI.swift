import Foundation

/// Prompt building, chunking and LLM calls for the transcript AI features.
@MainActor
enum TranscriptAI {
    /// ~6k tokens per chunk.
    static let chunkChars = 20_000
    /// Above this the full text is not sent in one go.
    static let maxContextChars = 24_000

    // MARK: Text

    static func lines(_ t: Transcript) -> [String] {
        t.paragraphs.map { "[\(TimeFormat.clock($0.start))] \($0.displayName): \($0.text)" }
    }

    /// Groups lines into chunks of at most `limit` characters (a single longer line stays alone).
    static func chunk(_ lines: [String], limit: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for line in lines {
            if !current.isEmpty, current.count + line.count + 1 > limit {
                chunks.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n") + line
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: Prompts

    private static let summarySystem = """
    You summarize transcripts of meetings, calls and recordings. Write in the same language as the transcript and refer to speakers by the names shown. \
    Output Markdown with exactly these sections (translate the headings into the transcript's language; for Romanian use "## Rezumat", "## Puncte cheie", "## Decizii", "## Acțiuni"):
    - Summary: 4-8 sentences.
    - Key points: a bulleted list; add the [hh:mm:ss] timestamp of the moment when useful.
    - Decisions: bullets; omit the section if there were none.
    - Action items: bullets formatted "**Owner** - task (deadline if stated)"; name the owner only when it is clear from the text; omit the section if there are none.
    Never invent facts, names or numbers. No preamble and no closing remarks.
    """

    private static let notesSystem = """
    You condense one part of a long transcript into detailed notes for later summarization. Keep the language of the transcript. \
    Use bullets covering topics, facts, decisions, action items with owners, names, numbers; keep the [hh:mm:ss] timestamps of important points. Output only the notes.
    """

    /// Condenses every chunk into notes (non-streaming), reporting progress.
    private static func notes(for chunks: [String], status: (String) -> Void) async throws -> String {
        var parts: [String] = []
        for (i, c) in chunks.enumerated() {
            try Task.checkCancellation()
            status("Se analizează partea \(i + 1) din \(chunks.count)…")
            parts.append(try await LLMClient.complete([.system(notesSystem), .user(c)], temperature: 0.2, maxTokens: 1500))
        }
        return parts.enumerated().map { "### Part \($0.offset + 1)\n\($0.element)" }.joined(separator: "\n\n")
    }

    /// The transcript, or condensed notes when it is too long for one request.
    private static func context(_ t: Transcript, status: (String) -> Void) async throws -> (text: String, condensed: Bool) {
        let text = lines(t).joined(separator: "\n")
        if text.count <= maxContextChars { return (text, false) }
        return (try await notes(for: chunk(lines(t), limit: chunkChars), status: status), true)
    }

    static func summarize(_ t: Transcript, status: (String) -> Void, partial: (String) -> Void) async throws -> String {
        let ctx = try await context(t, status: status)
        status("Se scrie rezumatul…")
        let user = ctx.condensed ? "Notes from consecutive parts of the transcript:\n\n\(ctx.text)" : "Transcript:\n\n\(ctx.text)"
        return try await LLMClient.run([.system(summarySystem), .user(user)], temperature: 0.2, onPartial: partial)
    }

    static func run(_ prompt: AIPrompt, on t: Transcript, status: (String) -> Void, partial: (String) -> Void) async throws -> String {
        let ctx = try await context(t, status: status)
        status("Se generează…")
        let label = ctx.condensed ? "Notes from consecutive parts of the transcript" : "Transcript"
        let system = "You work on a transcript of a recording. Follow the user's instructions exactly and write in the language the instructions or transcript call for. Output Markdown, no preamble."
        let user: String
        if prompt.text.contains("{{transcript}}") {
            user = prompt.text.replacingOccurrences(of: "{{transcript}}", with: ctx.text)
        } else {
            user = "\(prompt.text)\n\n\(label):\n\n\(ctx.text)"
        }
        return try await LLMClient.run([.system(system), .user(user)], temperature: 0.3, maxTokens: 3000, onPartial: partial)
    }

    // MARK: Chat

    /// Whole transcript when it fits; otherwise the chunks that overlap most with the question, in time order.
    static func chatContext(_ t: Transcript, question: String) -> (text: String, partial: Bool) {
        let all = lines(t)
        let full = all.joined(separator: "\n")
        if full.count <= maxContextChars { return (full, false) }
        let chunks = chunk(all, limit: 3000)
        let terms = Set(fold(question).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 })
        let scored = chunks.enumerated().map { i, c -> (Int, Int) in
            let words = Set(fold(c).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            return (i, terms.intersection(words).count)
        }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        var picked: [Int] = []
        var size = 0
        for (i, _) in scored where size + chunks[i].count <= chunkChars {
            picked.append(i)
            size += chunks[i].count
        }
        return (picked.sorted().map { chunks[$0] }.joined(separator: "\n[…]\n"), true)
    }

    private static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    static func chat(_ t: Transcript, history: [ChatMessage], question: String, partial: (String) -> Void) async throws -> String {
        let ctx = chatContext(t, question: question + " " + (history.last(where: { $0.role == "user" })?.text ?? ""))
        let system = """
        You answer questions about the transcript below. Reply in the language of the question. Use only the transcript; if the answer is not there, say so. \
        When you refer to a moment, cite its timestamp exactly as [hh:mm:ss]. Be concise; Markdown is allowed.\(ctx.partial ? " The transcript is long: only the excerpts most relevant to the question are shown." : "")

        Transcript:
        \(ctx.text)
        """
        var messages: [LLMMessage] = [.system(system)]
        messages += history.suffix(8).map { $0.role == "user" ? .user($0.text) : .assistant($0.text) }
        messages.append(.user(question))
        return try await LLMClient.run(messages, temperature: 0.2, maxTokens: 1500, onPartial: partial)
    }

    // MARK: Translation

    /// Translates paragraphs in batches; returns texts keyed by paragraph id.
    static func translate(_ t: Transcript, to language: String, progress: (Double) -> Void) async throws -> [String: String] {
        let system = """
        You are a professional translator. Translate each numbered paragraph into \(language). Reply with the same numbering "[n] translated text", one entry per number, in order. \
        Do not merge, split, omit or comment on paragraphs. Keep names, numbers and technical terms accurate.
        """
        var batches: [[Paragraph]] = []
        var current: [Paragraph] = []
        var size = 0
        for p in t.paragraphs where !p.text.trimmingCharacters(in: .whitespaces).isEmpty {
            if !current.isEmpty, size + p.text.count > 2500 || current.count >= 15 {
                batches.append(current)
                current = []
                size = 0
            }
            current.append(p)
            size += p.text.count
        }
        if !current.isEmpty { batches.append(current) }

        var result: [String: String] = [:]
        for (b, batch) in batches.enumerated() {
            try Task.checkCancellation()
            progress(Double(b) / Double(max(1, batches.count)))
            let user = batch.enumerated().map { "[\($0.offset + 1)] " + $0.element.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
            let reply = try await LLMClient.complete([.system(system), .user(user)], temperature: 0.1, maxTokens: 4000)
            let parsed = parseNumbered(reply)
            for (i, p) in batch.enumerated() { result[p.id.uuidString] = parsed[i + 1] ?? p.text }
        }
        progress(1)
        return result
    }

    private static func parseNumbered(_ text: String) -> [Int: String] {
        var out: [Int: String] = [:]
        var last: Int?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), let close = line.firstIndex(of: "]"), let n = Int(line[line.index(after: line.startIndex)..<close]) {
                out[n] = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
                last = n
            } else if let last {
                out[last, default: ""] += " " + line
            }
        }
        return out
    }
}
