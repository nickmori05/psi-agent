import Foundation

/// Local-only Pilot connection settings. Secrets live outside the repo and
/// outside the app bundle, in ~/.psi/pilot.json.
public struct PilotConfig: Codable, Sendable {
    public var baseURL: String
    public var controlURL: String
    public var accessClientID: String
    public var accessClientSecret: String
    public var controlToken: String

    enum CodingKeys: String, CodingKey {
        case baseURL = "base_url"
        case controlURL = "control_url"
        case accessClientID = "access_client_id"
        case accessClientSecret = "access_client_secret"
        case controlToken = "control_token"
    }

    public init(
        baseURL: String,
        controlURL: String,
        accessClientID: String,
        accessClientSecret: String,
        controlToken: String
    ) {
        self.baseURL = baseURL
        self.controlURL = controlURL
        self.accessClientID = accessClientID
        self.accessClientSecret = accessClientSecret
        self.controlToken = controlToken
    }

    public static func load() -> PilotConfig? {
#if os(iOS)
        let data = PilotKeychain.load() ?? {
            guard let url = Bundle.main.url(forResource: "pilot", withExtension: "json") else { return nil }
            return try? Data(contentsOf: url)
        }()
        guard let data,
              let config = try? JSONDecoder().decode(PilotConfig.self, from: data),
              !config.baseURL.isEmpty else {
            return nil
        }
#else
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".psi/pilot.json")
        guard let data = try? Data(contentsOf: path),
              let config = try? JSONDecoder().decode(PilotConfig.self, from: data),
              !config.baseURL.isEmpty else {
            return nil
        }
#endif
        return config
    }

    public func save() throws {
        let data = try JSONEncoder().encode(self)
#if os(iOS)
        PilotKeychain.save(data)
#else
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".psi/pilot.json")
        try data.write(to: path, options: .atomic)
#endif
    }
}

#if os(iOS)
import Security

private enum PilotKeychain {
    static let service = "com.psi.pilot"
    static let account = "config"

    static func save(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
}
#endif

public struct PsiEvent: Sendable {
    public let name: String
    public let payload: Data

    public init(name: String, payload: Data) {
        self.name = name
        self.payload = payload
    }

    public func string(_ key: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            return nil
        }
        return object[key] as? String
    }

    public func int(_ key: String) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            return nil
        }
        return object[key] as? Int
    }
}

public enum PsiServiceError: LocalizedError, Sendable {
    case notConfigured
    case invalidURL
    case http(Int, String)
    case stream(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Pilot is not configured. Add ~/.psi/pilot.json."
        case .invalidURL:
            return "Invalid Psi endpoint."
        case let .http(code, body):
            return body.isEmpty ? "Psi returned HTTP \(code)." : "Psi HTTP \(code): \(body)"
        case let .stream(message):
            return message
        }
    }
}

public actor PsiService {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func run(text: String, onEvent: @escaping @Sendable (PsiEvent) -> Void) async throws {
        guard let config = PilotConfig.load() else {
            throw PsiServiceError.notConfigured
        }
        try await wake(config)
        try await submit(config: config, text: text)

        let finalText = try await waitForFinal(config: config, prompt: text)
        let assistantPayload = try JSONSerialization.data(withJSONObject: ["text": finalText])
        onEvent(PsiEvent(name: "assistant", payload: assistantPayload))
        // Let the UI show the three-dot bubble before the final message lands.
        try await Task.sleep(for: .milliseconds(700))
        onEvent(PsiEvent(name: "done", payload: assistantPayload))
    }

    private func waitForFinal(config: PilotConfig, prompt: String) async throws -> String {
        let deadline = Date().addingTimeInterval(900)
        while Date() < deadline {
            if let messages = await historyMessages(config) {
                if let userIndex = messages.lastIndex(where: {
                    ($0["role"] as? String) == "user" && (($0["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                }) {
                    if let reply = messages[(userIndex + 1)...].last(where: { ($0["role"] as? String) == "assistant" }),
                       let text = reply["text"] as? String {
                        return text
                    }
                }
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw PsiServiceError.stream("Psi did not finish before the 15-minute Pilot deadline.")
    }

    private func historyMessages(_ config: PilotConfig) async -> [[String: Any]]? {
        guard let url = endpoint(config.baseURL, "/api/history") else { return nil }
        var request = URLRequest(url: url)
        applyAccessHeaders(&request, config: config)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messages = object["messages"] as? [[String: Any]] else {
            return nil
        }
        return messages
    }

    public func finalText(for instruction: String) async throws -> String {
        final class Box: @unchecked Sendable {
            var text = ""
        }
        let box = Box()
        try await run(text: instruction) { event in
            if event.name == "done" {
                box.text = event.string("text") ?? ""
            }
        }
        return box.text
    }

    public func note(_ text: String) async {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/note") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyAccessHeaders(&request, config: config)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text])
        _ = try? await session.data(for: request)
    }

    public func stop() async {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/stop") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyAccessHeaders(&request, config: config)
        _ = try? await session.data(for: request)
    }

    private func wake(_ config: PilotConfig) async throws {
        if let url = endpoint(config.controlURL, "/wake") {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(config.controlToken)", forHTTPHeaderField: "Authorization")
            _ = try? await session.data(for: request)
        }

        for _ in 0..<75 {
            if await isHealthy(config) { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw PsiServiceError.stream("Psi did not wake within 75 seconds.")
    }

    private func isHealthy(_ config: PilotConfig) async -> Bool {
        guard let url = endpoint(config.baseURL, "/api/health") else { return false }
        var request = URLRequest(url: url)
        applyAccessHeaders(&request, config: config)
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func submit(config: PilotConfig, text: String) async throws {
        guard let url = endpoint(config.baseURL, "/api/task") else {
            throw PsiServiceError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyAccessHeaders(&request, config: config)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 || http.statusCode == 202 else {
            throw PsiServiceError.http((response as? HTTPURLResponse)?.statusCode ?? 0, String(data: data, encoding: .utf8) ?? "")
        }
    }

    private func consumeEvents(config: PilotConfig, onEvent: @escaping @Sendable (PsiEvent) -> Void) async throws {
        guard let url = endpoint(config.baseURL, "/api/events?replay=0") else {
            throw PsiServiceError.invalidURL
        }
        var request = URLRequest(url: url)
        applyAccessHeaders(&request, config: config)
        request.timeoutInterval = 900
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw PsiServiceError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "")
        }

        var eventName = ""
        var dataLines: [String] = []

        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
            } else if line.isEmpty {
                if !eventName.isEmpty {
                    let payload = Data(dataLines.joined(separator: "\n").utf8)
                    onEvent(PsiEvent(name: eventName, payload: payload))
                    if eventName == "done" { return }
                    if eventName == "error" { return }
                }
                eventName = ""
                dataLines.removeAll(keepingCapacity: true)
            }
        }
    }

    /// Latest VM desktop frame as JPEG. Returns nil while the box is asleep or unreachable.
    public func desktopFrame(width: Int = 480) async -> Data? {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/desktop/frame?w=\(max(160, min(1920, width)))") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        applyAccessHeaders(&request, config: config)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              !data.isEmpty else {
            return nil
        }
        return data
    }

    /// Relay a mouse/keyboard event to the VM. Coordinates are in 1920x1080 space.
    public func desktopInput(_ event: [String: Any]) async {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/desktop/input") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyAccessHeaders(&request, config: config)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: event)
        _ = try? await session.data(for: request)
    }

    /// DeepSeek credit balance, fetched by the VM so no API key touches the phone.
    public func balance() async -> DeepSeekBalance? {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/balance") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        applyAccessHeaders(&request, config: config)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["ok"] as? Bool) == true,
              let raw = object["balance"] as? [String: Any],
              let encoded = try? JSONSerialization.data(withJSONObject: raw) else {
            return nil
        }
        return try? JSONDecoder().decode(DeepSeekBalance.self, from: encoded)
    }

    public func mailAccounts() async -> [MailAccount]? {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/mail/accounts") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        applyAccessHeaders(&request, config: config)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["ok"] as? Bool) == true else {
            return nil
        }
        let raw = object["accounts"] ?? []
        guard let encoded = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode([MailAccount].self, from: encoded)
    }

    /// Begins the official Google OAuth flow. The app opens the returned URL
    /// in ASWebAuthenticationSession; the callback stores the account server-side.
    public func disconnectMailAccount(name: String) async throws {
        guard let config = PilotConfig.load(),
              let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = endpoint(config.baseURL, "/api/mail/accounts/\(encoded)") else {
            throw PsiServiceError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 20
        applyAccessHeaders(&request, config: config)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw PsiServiceError.http((response as? HTTPURLResponse)?.statusCode ?? 0, String(data: data, encoding: .utf8) ?? "")
        }
    }

    public func gmailOAuthURL() async throws -> URL {
        guard let config = PilotConfig.load(),
              let url = endpoint(config.baseURL, "/api/oauth/gmail/start") else {
            throw PsiServiceError.notConfigured
        }
        try await wake(config)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        applyAccessHeaders(&request, config: config)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        guard http?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["ok"] as? Bool) == true,
              let auth = object["auth_url"] as? String,
              let authURL = URL(string: auth) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw PsiServiceError.http(http?.statusCode ?? 0, body)
        }
        return authURL
    }

    private func endpoint(_ base: String, _ path: String) -> URL? {
        var trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return URL(string: trimmed + path)
    }

    private func applyAccessHeaders(_ request: inout URLRequest, config: PilotConfig) {
        request.setValue(config.accessClientID, forHTTPHeaderField: "CF-Access-Client-Id")
        request.setValue(config.accessClientSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        request.setValue("PsiPilot/1.0", forHTTPHeaderField: "User-Agent")
    }
}
