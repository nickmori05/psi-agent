import Foundation

/// Baked-in connection to the always-on chat harness. The Bot app ships with
/// this config so the user never has to sign in or enter a URL.
public struct PsiChatBackendConfig: Codable, Equatable, Sendable {
    public var baseURL: String
    public var token: String

    public var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public init(baseURL: String, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    public static func bundled() -> PsiChatBackendConfig? {
        guard let url = Bundle.main.url(forResource: "chat-backend", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(PsiChatBackendConfig.self, from: data),
              config.isConfigured else {
            return nil
        }
        return config
    }
}

public struct PsiChatReply: Decodable, Sendable {
    public let reply: String
    public let conversationID: String
    public let usedComputer: Bool

    private enum CodingKeys: String, CodingKey {
        case reply
        case conversationID = "conversation_id"
        case usedComputer = "used_computer"
    }
}

public enum PsiChatBackendError: LocalizedError, Sendable {
    case notConfigured
    case invalidURL
    case http(Int, String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "The chat backend is not configured."
        case .invalidURL:
            return "The chat backend URL is invalid."
        case let .http(code, body):
            return body.isEmpty ? "Chat backend HTTP \(code)." : "Chat backend HTTP \(code): \(body)"
        case let .decoding(message):
            return "Could not read the chat backend response: \(message)"
        }
    }
}

public struct PsiChatBackendClient: Sendable {
    private let config: PsiChatBackendConfig
    private let session: URLSession

    public init(config: PsiChatBackendConfig, session: URLSession? = nil) {
        self.config = config
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = 300
            configuration.timeoutIntervalForResource = 360
            self.session = URLSession(configuration: configuration)
        }
    }

    public func chat(text: String, conversationID: String) async throws -> PsiChatReply {
        guard config.isConfigured else { throw PsiChatBackendError.notConfigured }
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/api/chat") else {
            throw PsiChatBackendError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.token.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "text": text,
            "conversation_id": conversationID
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PsiChatBackendError.invalidURL }
        guard (200...299).contains(http.statusCode) else {
            struct ErrorEnvelope: Decodable { let error: String? }
            let body = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error ?? ""
            throw PsiChatBackendError.http(http.statusCode, body)
        }
        do {
            return try JSONDecoder().decode(PsiChatReply.self, from: data)
        } catch {
            throw PsiChatBackendError.decoding(error.localizedDescription)
        }
    }
}
