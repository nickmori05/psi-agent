import Foundation

/// The Psi Code Cloud reply shape, including live presence from the Mac mirror.
public struct PsiCodeSessionSummary: Identifiable, Decodable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let repo: String
    public let repoName: String
    public let updatedAt: String
    public let status: String
    public let syncedAt: Double
    public let messageCount: Int
    public let running: Bool
    public let activeSubagents: Int

    private enum CodingKeys: String, CodingKey {
        case id, title, repo, repoName, updatedAt, status, syncedAt, messageCount, running, activeSubagents
    }

    public init(
        id: String,
        title: String,
        repo: String = "psi",
        repoName: String = "psi",
        updatedAt: String = "",
        status: String = "read",
        syncedAt: Double = 0,
        messageCount: Int = 0,
        running: Bool = false,
        activeSubagents: Int = 0
    ) {
        self.id = id
        self.title = title
        self.repo = repo
        self.repoName = repoName
        self.updatedAt = updatedAt
        self.status = status
        self.syncedAt = syncedAt
        self.messageCount = messageCount
        self.running = running
        self.activeSubagents = activeSubagents
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled chat"
        repo = try container.decodeIfPresent(String.self, forKey: .repo) ?? ""
        repoName = try container.decodeIfPresent(String.self, forKey: .repoName) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "read"
        syncedAt = try container.decodeIfPresent(Double.self, forKey: .syncedAt) ?? 0
        messageCount = try container.decodeIfPresent(Int.self, forKey: .messageCount) ?? 0
        running = try container.decodeIfPresent(Bool.self, forKey: .running) ?? false
        activeSubagents = try container.decodeIfPresent(Int.self, forKey: .activeSubagents) ?? 0
    }

    public static func preview(
        id: String,
        title: String,
        repoName: String = "psi",
        running: Bool = false,
        activeSubagents: Int = 0,
        messageCount: Int = 0
    ) -> PsiCodeSessionSummary {
        PsiCodeSessionSummary(
            id: id,
            title: title,
            repo: repoName,
            repoName: repoName,
            updatedAt: "now",
            status: "read",
            syncedAt: Date().timeIntervalSince1970,
            messageCount: messageCount,
            running: running,
            activeSubagents: activeSubagents
        )
    }
}

public struct PsiCodeTool: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let label: String
    public let status: String

    private enum CodingKeys: String, CodingKey { case id, name, label, status }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "tool"
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? name
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "done"
    }
}

public struct PsiCodeMessage: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let role: String
    public let text: String
    public let time: String?
    public let tools: [PsiCodeTool]

    private enum CodingKeys: String, CodingKey { case id, role, text, time, tools }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        time = try container.decodeIfPresent(String.self, forKey: .time)
        tools = try container.decodeIfPresent([PsiCodeTool].self, forKey: .tools) ?? []
    }
}

public struct PsiCodeSessionDetail: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let repo: String
    public let repoName: String
    public let updatedAt: String
    public let status: String
    public let syncedAt: Double
    public let messageCount: Int
    public let running: Bool
    public let activeSubagents: Int
    public let messages: [PsiCodeMessage]

    private enum CodingKeys: String, CodingKey {
        case id, title, repo, repoName, updatedAt, status, syncedAt, messageCount, running, activeSubagents, messages
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled chat"
        repo = try container.decodeIfPresent(String.self, forKey: .repo) ?? ""
        repoName = try container.decodeIfPresent(String.self, forKey: .repoName) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "read"
        syncedAt = try container.decodeIfPresent(Double.self, forKey: .syncedAt) ?? 0
        messageCount = try container.decodeIfPresent(Int.self, forKey: .messageCount) ?? 0
        running = try container.decodeIfPresent(Bool.self, forKey: .running) ?? false
        activeSubagents = try container.decodeIfPresent(Int.self, forKey: .activeSubagents) ?? 0
        messages = try container.decodeIfPresent([PsiCodeMessage].self, forKey: .messages) ?? []
    }
}

/// Credentials for the read-only Psi Code Cloud API. Kept in the iOS Keychain.
public struct PsiCodeCloudConfig: Codable, Equatable, Sendable {
    public var baseURL: String
    public var accessClientID: String
    public var accessClientSecret: String

    public var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !accessClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !accessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public init(
        baseURL: String = "https://code.example.com",
        accessClientID: String = "",
        accessClientSecret: String = ""
    ) {
        self.baseURL = baseURL
        self.accessClientID = accessClientID
        self.accessClientSecret = accessClientSecret
    }

    public static func load() -> PsiCodeCloudConfig? {
        guard let data = PsiMobileKeychain.load(service: "com.psi.mobile.code-cloud", account: "config"),
              let config = try? JSONDecoder().decode(PsiCodeCloudConfig.self, from: data) else {
            return nil
        }
        return config
    }

    public func save() throws {
        let data = try JSONEncoder().encode(self)
        try PsiMobileKeychain.save(data, service: "com.psi.mobile.code-cloud", account: "config")
    }
}

public enum PsiCodeCloudError: LocalizedError, Sendable {
    case notConfigured
    case invalidURL
    case http(Int, String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Connect code history in Settings."
        case .invalidURL:
            return "The code history URL is invalid."
        case let .http(code, body):
            return body.isEmpty ? "Code history returned HTTP \(code)." : "Code history HTTP \(code): \(body)"
        case let .decoding(message):
            return "Could not read code history data: \(message)"
        }
    }
}

public struct PsiCodeCloudClient: Sendable {
    private let config: PsiCodeCloudConfig
    private let session: URLSession

    public init(config: PsiCodeCloudConfig, session: URLSession? = nil) {
        self.config = config
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = 20
            self.session = URLSession(configuration: configuration)
        }
    }

    public func listSessions() async throws -> [PsiCodeSessionSummary] {
        let data = try await get(path: "/cloud/api/sessions")
        struct Envelope: Decodable { let sessions: [PsiCodeSessionSummary] }
        do {
            return try JSONDecoder().decode(Envelope.self, from: data).sessions
        } catch {
            throw PsiCodeCloudError.decoding(error.localizedDescription)
        }
    }

    public func session(id: String) async throws -> PsiCodeSessionDetail {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let data = try await get(path: "/cloud/api/sessions/\(escaped)")
        struct Envelope: Decodable { let session: PsiCodeSessionDetail }
        do {
            return try JSONDecoder().decode(Envelope.self, from: data).session
        } catch {
            throw PsiCodeCloudError.decoding(error.localizedDescription)
        }
    }

    private func get(path: String) async throws -> Data {
        guard config.isConfigured else { throw PsiCodeCloudError.notConfigured }
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.lowercased().hasSuffix("/cloud") { base.removeLast(6) }
        guard let url = URL(string: base + path) else { throw PsiCodeCloudError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(config.accessClientID.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "CF-Access-Client-Id")
        request.setValue(config.accessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "CF-Access-Client-Secret")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PsiCodeCloudError.invalidURL }
        guard (200...299).contains(http.statusCode) else {
            struct ErrorEnvelope: Decodable { let error: String? }
            let body = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error ?? ""
            throw PsiCodeCloudError.http(http.statusCode, body)
        }
        return data
    }
}
