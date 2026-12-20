import Foundation

public enum ConnectionMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case psi
    case preview
    case openAICompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .psi: "Psi Cloud (Pilot)"
        case .preview: "Local Preview"
        case .openAICompatible: "OpenAI-Compatible API"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var mode: ConnectionMode
    public var baseURL: String
    public var apiKey: String
    public var defaultModel: String
    public var userName: String
    public var userInitials: String

    public init(
        mode: ConnectionMode = .psi,
        baseURL: String = "",
        apiKey: String = "",
        defaultModel: String = "gpt-4o-mini",
        userName: String = "You",
        userInitials: String = "NM"
    ) {
        self.mode = mode
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.defaultModel = defaultModel
        self.userName = userName
        self.userInitials = userInitials
    }
}

public struct AppStateSnapshot: Codable, Equatable, Sendable {
    public var bots: [Bot]
    public var conversations: [UUID: [ChatMessage]]
    public var selectedBotID: UUID?
    public var settings: AppSettings

    public init(
        bots: [Bot],
        conversations: [UUID: [ChatMessage]],
        selectedBotID: UUID?,
        settings: AppSettings
    ) {
        self.bots = bots
        self.conversations = conversations
        self.selectedBotID = selectedBotID
        self.settings = settings
    }
}
