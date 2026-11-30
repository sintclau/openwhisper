import Foundation

struct LLMMessage {
    let role: String
    let content: String
    static func system(_ s: String) -> LLMMessage { .init(role: "system", content: s) }
    static func user(_ s: String) -> LLMMessage { .init(role: "user", content: s) }
    static func assistant(_ s: String) -> LLMMessage { .init(role: "assistant", content: s) }
}

enum LLMError: LocalizedError {
    case unavailable(String)
    case http(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .unavailable(let m): "Modelul local nu este disponibil: \(m)"
        case .http(let c): "Serverul LLM a răspuns cu eroarea \(c)."
        case .empty: "Modelul nu a returnat niciun text."
        }
    }
}

/// OpenAI-compatible chat client for the local LLM (MLX `mlx_lm.server` or Ollama), with SSE streaming.
enum LLMClient {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 300   // long prompts take a while before the first token
        c.timeoutIntervalForResource = 3600
        return URLSession(configuration: c)
    }()

    /// Starts the MLX server when needed and waits until it answers.
    static func ensureReady() async throws {
        guard AppSettings.shared.usesMLX else { return }
        await MLXServer.shared.ensureRunning(force: true)
        if await !MLXServer.shared.waitUntilReady() {
            throw LLMError.unavailable(await MLXServer.shared.status.label)
        }
    }

    private static func request(_ messages: [LLMMessage], temperature: Double, maxTokens: Int, stream: Bool) throws -> URLRequest {
        let settings = AppSettings.shared
        guard let url = URL(string: settings.llmBaseURL + "/v1/chat/completions") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": settings.llmModel,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "temperature": temperature, "max_tokens": maxTokens, "stream": stream,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Single non-streaming completion; `<think>` blocks are removed.
    static func complete(_ messages: [LLMMessage], temperature: Double = 0.2, maxTokens: Int = 2048) async throws -> String {
        try await ensureReady()
        let (data, response) = try await session.data(for: request(messages, temperature: temperature, maxTokens: maxTokens, stream: false))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw LLMError.http(http.statusCode) }
        struct Reply: Decodable {
            struct Choice: Decodable { struct Msg: Decodable { let content: String? }; let message: Msg }
            let choices: [Choice]
        }
        guard let content = try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content else { throw LLMError.empty }
        return visible(content).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Streams content deltas (`data: {...choices[0].delta.content}` SSE lines).
    static func stream(_ messages: [LLMMessage], temperature: Double = 0.3, maxTokens: Int = 2048) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await ensureReady()
                    let req = try request(messages, temperature: temperature, maxTokens: maxTokens, stream: true)
                    let (bytes, response) = try await session.bytes(for: req)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw LLMError.http(http.statusCode) }
                    struct Chunk: Decodable {
                        struct Choice: Decodable { struct Delta: Decodable { let content: String? }; let delta: Delta? }
                        let choices: [Choice]
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        if let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(payload.utf8)),
                           let delta = chunk.choices.first?.delta?.content, !delta.isEmpty {
                            continuation.yield(delta)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Streams a completion, reporting the visible text so far; returns the final text.
    @MainActor
    static func run(_ messages: [LLMMessage], temperature: Double = 0.3, maxTokens: Int = 2048,
                    onPartial: (String) -> Void) async throws -> String {
        var raw = ""
        for try await delta in stream(messages, temperature: temperature, maxTokens: maxTokens) {
            raw += delta
            onPartial(visible(raw))
        }
        try Task.checkCancellation()
        let text = visible(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { throw LLMError.empty }
        return text
    }

    /// Removes complete `<think>…</think>` blocks and a still-open trailing one.
    static func visible(_ text: String) -> String {
        var s = DictationTextCleaner.stripThinking(text)
        if let open = s.range(of: "<think>") { s = String(s[..<open.lowerBound]) }
        return s
    }
}
