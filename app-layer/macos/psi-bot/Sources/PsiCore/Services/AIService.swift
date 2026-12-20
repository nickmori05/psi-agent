import Foundation

public enum SSEParseResult: Equatable, Sendable {
    case delta(String)
    case done
    case ignore
}

public enum AIServiceError: LocalizedError, Sendable {
    case invalidURL
    case httpError(Int, String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid API endpoint URL. Check Settings."
        case let .httpError(code, body):
            if body.isEmpty {
                return "Server returned HTTP \(code)"
            }
            return "HTTP \(code): \(body)"
        case let .networkError(message):
            return message
        }
    }
}

public protocol AIStreamingClient: Sendable {
    func fetchResponse(
        bot: Bot,
        history: [ChatMessage],
        settings: AppSettings
    ) async throws -> String

    func streamResponse(
        bot: Bot,
        history: [ChatMessage],
        settings: AppSettings
    ) -> AsyncThrowingStream<String, Error>
}

public enum OpenAICompatibleParser {
    private struct ChunkEnvelope: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }
            struct Message: Decodable {
                let content: String?
            }
            let delta: Delta?
            let message: Message?
        }
        let choices: [Choice]?
        let content: String?
        let response: String?
        let message: String?
    }

    public static func chatCompletionsURL(from baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              parsed.host != nil else {
            return nil
        }

        let clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        if clean.hasSuffix("/chat/completions") {
            return URL(string: clean)
        }
        if clean.hasSuffix("/v1") {
            return URL(string: clean + "/chat/completions")
        }
        return URL(string: clean + "/v1/chat/completions")
    }

    public static func parseSSELine(_ line: String) -> SSEParseResult {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else {
            return .ignore
        }

        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            return .done
        }
        guard !payload.isEmpty, let data = payload.data(using: .utf8) else {
            return .ignore
        }

        guard let chunk = try? JSONDecoder().decode(ChunkEnvelope.self, from: data),
              let first = chunk.choices?.first else {
            return .ignore
        }

        if let deltaContent = first.delta?.content, !deltaContent.isEmpty {
            return .delta(deltaContent)
        }
        if let messageContent = first.message?.content, !messageContent.isEmpty {
            return .delta(messageContent)
        }
        return .ignore
    }

    public static func parseCompletionJSON(_ data: Data) -> String? {
        guard !data.isEmpty,
              let envelope = try? JSONDecoder().decode(ChunkEnvelope.self, from: data) else {
            return nil
        }

        if let choiceContent = envelope.choices?.first?.message?.content, !choiceContent.isEmpty {
            return choiceContent
        }
        if let deltaContent = envelope.choices?.first?.delta?.content, !deltaContent.isEmpty {
            return deltaContent
        }
        if let content = envelope.content, !content.isEmpty {
            return content
        }
        if let response = envelope.response, !response.isEmpty {
            return response
        }
        if let message = envelope.message, !message.isEmpty {
            return message
        }
        return nil
    }
}

public struct AIService: AIStreamingClient {
    public init() {}

    public func fetchResponse(
        bot: Bot,
        history: [ChatMessage],
        settings: AppSettings
    ) async throws -> String {
        switch settings.mode {
        case .psi, .preview:
            try await Task.sleep(nanoseconds: 1_350_000_000)
            return buildPreviewResponse(bot: bot, history: history)
        case .openAICompatible:
            return try await fetchOpenAICompatible(bot: bot, history: history, settings: settings)
        }
    }

    public func streamResponse(
        bot: Bot,
        history: [ChatMessage],
        settings: AppSettings
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let full = try await fetchResponse(bot: bot, history: history, settings: settings)
                    continuation.yield(full)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func buildPreviewResponse(bot: Bot, history: [ChatMessage]) -> String {
        let lastUserPrompt = history.last(where: { $0.role == .user })?.content ?? ""
        let attachmentCount = history.last(where: { $0.role == .user })?.attachments.count ?? 0

        let attachmentNote = attachmentCount > 0
            ? " I also received \(attachmentCount) attached file\(attachmentCount == 1 ? "" : "s")."
            : ""

        return """
        Hey — **\(bot.name)** is live in local preview mode.\(attachmentNote)

        You said: _"\(lastUserPrompt.trimmingCharacters(in: .whitespacesAndNewlines))"_

        When you're ready to connect your personal AI backend, click your `NM` avatar in the bottom-left (or press `⌘,`), switch to **OpenAI-Compatible API**, and enter your endpoint URL.
        """
    }

    private func fetchOpenAICompatible(
        bot: Bot,
        history: [ChatMessage],
        settings: AppSettings
    ) async throws -> String {
        guard let url = OpenAICompatibleParser.chatCompletionsURL(from: settings.baseURL) else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        let trimmedKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        let modelName: String = {
            if let override = bot.modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty {
                return override
            }
            let fallback = settings.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return fallback.isEmpty ? "gpt-4o-mini" : fallback
        }()

        var apiMessages: [[String: String]] = []
        if !bot.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            apiMessages.append([
                "role": "system",
                "content": bot.systemPrompt
            ])
        }

        for msg in history where msg.role != .system {
            var body = msg.content
            if !msg.attachments.isEmpty {
                let snippets = msg.attachments.compactMap { attachment -> String? in
                    if let preview = attachment.textPreview, !preview.isEmpty {
                        return "[File: \(attachment.filename)]\n\(preview)"
                    }
                    return "[Attached file: \(attachment.filename) (\(attachment.formattedSize))]"
                }
                if !snippets.isEmpty {
                    body = (body.isEmpty ? "" : body + "\n\n") + snippets.joined(separator: "\n\n")
                }
            }
            apiMessages.append([
                "role": msg.role.rawValue,
                "content": body
            ])
        }

        let payload: [String: Any] = [
            "model": modelName,
            "messages": apiMessages,
            "stream": false
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)

            if let httpResponse = response as? HTTPURLResponse,
               !(200...299).contains(httpResponse.statusCode) {
                var errorSnippet = ""
                for try await line in bytes.lines {
                    errorSnippet += line
                    if errorSnippet.count > 240 { break }
                }
                throw AIServiceError.httpError(
                    httpResponse.statusCode,
                    errorSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }

            let contentType = (response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Type")?
                .lowercased() ?? ""

            if contentType.contains("text/event-stream") {
                var buffer = ""
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    switch OpenAICompatibleParser.parseSSELine(line) {
                    case let .delta(chunk):
                        buffer += chunk
                    case .done:
                        break
                    case .ignore:
                        continue
                    }
                }
                let finalReply = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !finalReply.isEmpty else {
                    throw AIServiceError.networkError("Empty response from server")
                }
                return finalReply
            } else {
                var rawData = Data()
                for try await byte in bytes {
                    try Task.checkCancellation()
                    rawData.append(byte)
                }
                if let parsed = OpenAICompatibleParser.parseCompletionJSON(rawData) {
                    return parsed
                }
                // Fallback if a server returned SSE lines without setting text/event-stream
                if let text = String(data: rawData, encoding: .utf8) {
                    var sseBuffer = ""
                    for line in text.components(separatedBy: .newlines) {
                        if case let .delta(chunk) = OpenAICompatibleParser.parseSSELine(line) {
                            sseBuffer += chunk
                        }
                    }
                    if !sseBuffer.isEmpty {
                        return sseBuffer
                    }
                }
                throw AIServiceError.networkError("Empty or unreadable response from server")
            }
        } catch let error as AIServiceError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AIServiceError.networkError(error.localizedDescription)
        }
    }
}
