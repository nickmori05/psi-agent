import Foundation

public enum MessageRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

public struct MessageAttachment: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var filename: String
    public var path: String
    public var sizeBytes: Int
    public var textPreview: String?

    public init(
        id: UUID = UUID(),
        filename: String,
        path: String,
        sizeBytes: Int,
        textPreview: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.path = path
        self.sizeBytes = sizeBytes
        self.textPreview = textPreview
    }

    public var formattedSize: String {
        if sizeBytes < 1024 {
            return "\(sizeBytes) B"
        } else if sizeBytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(sizeBytes) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(sizeBytes) / (1024.0 * 1024.0))
        }
    }
}

public struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var role: MessageRole
    public var content: String
    public var attachments: [MessageAttachment]
    public var timestamp: Date
    public var isStreaming: Bool
    public var reaction: String?
    public var replyPreview: String?
    public var replyRole: MessageRole?

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        attachments: [MessageAttachment] = [],
        timestamp: Date = Date(),
        isStreaming: Bool = false,
        reaction: String? = nil,
        replyPreview: String? = nil,
        replyRole: MessageRole? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.attachments = attachments
        self.timestamp = timestamp
        self.isStreaming = isStreaming
        self.reaction = reaction
        self.replyPreview = replyPreview
        self.replyRole = replyRole
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, content, attachments, timestamp, reaction, replyPreview, replyRole
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.role = try container.decode(MessageRole.self, forKey: .role)
        self.content = try container.decode(String.self, forKey: .content)
        self.attachments = try container.decodeIfPresent([MessageAttachment].self, forKey: .attachments) ?? []
        self.timestamp = try container.decode(Date.self, forKey: .timestamp)
        self.isStreaming = false
        self.reaction = try container.decodeIfPresent(String.self, forKey: .reaction)
        self.replyPreview = try container.decodeIfPresent(String.self, forKey: .replyPreview)
        self.replyRole = try container.decodeIfPresent(MessageRole.self, forKey: .replyRole)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(role, forKey: .role)
        try container.encode(content, forKey: .content)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encodeIfPresent(reaction, forKey: .reaction)
        try container.encodeIfPresent(replyPreview, forKey: .replyPreview)
        try container.encodeIfPresent(replyRole, forKey: .replyRole)
    }
}

public enum ConversationMarkdownExporter {
    public static func export(bot: Bot, messages: [ChatMessage]) -> String {
        var lines: [String] = ["# Conversation with \(bot.name)", ""]
        if messages.isEmpty {
            lines.append("_No messages yet._")
            return lines.joined(separator: "\n")
        }

        for message in messages {
            let speaker = message.role == .user ? "You" : bot.name
            lines.append("## \(speaker)")
            if !message.attachments.isEmpty {
                let names = message.attachments.map(\.filename).joined(separator: ", ")
                lines.append("_Attachments: \(names)_")
                lines.append("")
            }
            lines.append(message.content)
            lines.append("")
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
