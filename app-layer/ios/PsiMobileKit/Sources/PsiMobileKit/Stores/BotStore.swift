import Foundation
import SwiftUI
import PsiCore

/// State for the multi-bot "Bot" app. Personas, threads, and UI state are local;
/// the actual conversation lives in the always-on Psi Chat harness.
@MainActor
public final class BotStore: ObservableObject {
    @Published public var bots: [Bot]
    @Published public var selectedBotID: UUID
    @Published public var conversations: [UUID: [ChatMessage]]
    @Published public var settings: AppSettings
    @Published public var draftText = ""
    @Published public var pendingAttachments: [MessageAttachment] = []
    @Published public var replyTarget: ChatMessage?
    @Published public var isGenerating = false
    @Published public var typingBotID: UUID?
    @Published public var errorMessage: String?
    @Published public var backendAvailable: Bool

    private let persistence: PersistenceManager
    private let chatClient: PsiChatBackendClient?
    private var responseTask: Task<Void, Never>?
    private let isPreview: Bool

    private static var defaultBots: [Bot] {
        [
            Bot(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                name: "Assistant",
                tagline: "Your personal AI companion",
                shape: .orb,
                color: PsiColor(hex: 0x1D9BF0),
                symbolName: "star.fill",
                systemPrompt: "You are a fast, thoughtful, and direct personal AI assistant.",
                isDefault: true
            ),
            Bot(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000010")!,
                name: "Scout",
                tagline: "Research and signal",
                shape: .hexBlob,
                color: PsiColor(hex: 0x22C55E),
                symbolName: "magnifyingglass",
                systemPrompt: "You are Scout, a sharp research agent. Search the web, find the signal, cite sources, and bring back a short brief.",
                isDefault: false
            ),
            Bot(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000011")!,
                name: "Builder",
                tagline: "Code and ship",
                shape: .starBlob,
                color: PsiColor(hex: 0x1D9BF0),
                symbolName: "hammer.fill",
                systemPrompt: "You are Builder, a pragmatic coding agent. Prefer working code, tests, and clear verification.",
                isDefault: false
            )
        ]
    }

    public init(preview: Bool = false) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let fileURL = support
            .appendingPathComponent("BotMobile", isDirectory: true)
            .appendingPathComponent("state.json", isDirectory: false)
        self.persistence = PersistenceManager(fileURL: fileURL)
        self.isPreview = preview
        let backendConfig = preview ? nil : PsiChatBackendConfig.bundled()
        self.chatClient = backendConfig.map { PsiChatBackendClient(config: $0) }
        self.backendAvailable = preview || backendConfig != nil

        if preview {
            let defaults = Self.defaultBots
            let now = Date()
            self.bots = defaults
            self.selectedBotID = defaults[0].id
            self.conversations = [
                defaults[0].id: [
                    ChatMessage(role: .user, content: "Give me a quick read on the day.", timestamp: now.addingTimeInterval(-2 * 3600)),
                    ChatMessage(role: .assistant, content: "Morning. I’m caught up on the inbox and the desktop is warm. I can run a browser task or just help you think.", timestamp: now.addingTimeInterval(-2 * 3600 + 70))
                ],
                defaults[1].id: [
                    ChatMessage(role: .user, content: "Find three quiet places to work near me.", timestamp: now.addingTimeInterval(-5 * 3600)),
                    ChatMessage(role: .assistant, content: "I found three good candidates with strong Wi-Fi and low noise. Want the shortlist?", timestamp: now.addingTimeInterval(-5 * 3600 + 120))
                ],
                defaults[2].id: [
                    ChatMessage(role: .user, content: "Fix the login redirect and add a test.", timestamp: now.addingTimeInterval(-55 * 60)),
                    ChatMessage(role: .assistant, content: "Patched the redirect, added a regression test, and verified the flow end to end.", timestamp: now.addingTimeInterval(-54 * 60))
                ]
            ]
            self.settings = AppSettings()
            return
        }

        if let snapshot = persistence.load(), !snapshot.bots.isEmpty {
            let bots = snapshot.bots
            self.bots = bots
            self.conversations = snapshot.conversations
            self.settings = snapshot.settings
            if let selected = snapshot.selectedBotID, bots.contains(where: { $0.id == selected }) {
                self.selectedBotID = selected
            } else {
                self.selectedBotID = bots[0].id
            }
        } else {
            let defaults = Self.defaultBots
            self.bots = defaults
            self.selectedBotID = defaults[0].id
            self.conversations = [:]
            self.settings = AppSettings()
        }

        // Persist the first-launch personas immediately so bot state exists even
        // before the first message is sent.
        persist()
    }

    public var selectedBot: Bot {
        bots.first(where: { $0.id == selectedBotID }) ?? bots[0]
    }

    public var currentMessages: [ChatMessage] {
        conversations[selectedBotID] ?? []
    }

    public var canSend: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty
    }

    public var isCurrentBotTyping: Bool {
        isGenerating && typingBotID == selectedBotID
    }

    public func selectBot(_ bot: Bot) {
        guard bot.id != selectedBotID else { return }
        selectedBotID = bot.id
        pendingAttachments = []
        replyTarget = nil
        errorMessage = nil
        persist()
    }

    public func addBot(
        name: String,
        tagline: String,
        shape: MascotShape,
        color: PsiColor,
        symbolName: String?,
        systemPrompt: String
    ) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let bot = Bot(
            name: name,
            tagline: tagline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Personal AI bot" : tagline,
            shape: shape,
            color: color,
            symbolName: symbolName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : symbolName,
            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "You are a helpful personal AI assistant."
                : systemPrompt,
            isDefault: false
        )
        bots.append(bot)
        selectedBotID = bot.id
        conversations[bot.id] = []
        errorMessage = nil
        persist()
    }

    public func renameBot(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = bots.firstIndex(where: { $0.id == id }) else { return }
        bots[index].name = trimmed
        errorMessage = nil
        persist()
    }

    public func deleteBot(_ bot: Bot) {
        guard bots.count > 1 else { return }
        if selectedBotID == bot.id { stopGenerating() }
        bots.removeAll(where: { $0.id == bot.id })
        conversations.removeValue(forKey: bot.id)
        if !bots.contains(where: { $0.id == selectedBotID }), let first = bots.first {
            selectedBotID = first.id
        }
        persist()
    }

    public func clearConversation() {
        stopGenerating()
        conversations[selectedBotID] = []
        pendingAttachments = []
        replyTarget = nil
        errorMessage = nil
        persist()
    }

    public func addAttachments(_ attachments: [MessageAttachment]) {
        guard !attachments.isEmpty else { return }
        pendingAttachments.append(contentsOf: attachments)
        errorMessage = nil
    }

    public func removeAttachment(_ attachment: MessageAttachment) {
        pendingAttachments.removeAll(where: { $0.id == attachment.id })
    }

    public func startReply(to message: ChatMessage) {
        replyTarget = message
    }

    public func cancelReply() {
        replyTarget = nil
    }

    public func setReaction(for messageID: UUID, reaction: String?) {
        var thread = conversations[selectedBotID] ?? []
        guard let index = thread.firstIndex(where: { $0.id == messageID }) else { return }
        thread[index].reaction = reaction
        conversations[selectedBotID] = thread
        persist()
    }

    public func sendCurrentMessage() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        guard !trimmed.isEmpty || !attachments.isEmpty, !isGenerating else { return }
        guard let chatClient, backendAvailable else {
            errorMessage = "Chat backend unavailable."
            return
        }

        let bot = selectedBot
        let reply = replyTarget
        let attachmentContext = attachments.enumerated().map { index, attachment in
            var lines = ["\(index + 1). \(attachment.filename) (\(attachment.formattedSize))"]
            if let preview = attachment.textPreview?.trimmingCharacters(in: .whitespacesAndNewlines), !preview.isEmpty {
                lines.append(String(preview.prefix(6000)))
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
        let userText = trimmed.isEmpty ? "See the attached files." : trimmed
        let replyContext = reply.map { target in
            "Replying to \(target.role == .user ? "the user" : "you"): \"\(String(target.content.prefix(800)))\"\n"
        } ?? ""
        let promptParts = [
            "Bot profile: \(bot.name)",
            "Chat instructions: \(bot.systemPrompt)",
            replyContext,
            attachmentContext.isEmpty ? "" : "Attachments:\n\(attachmentContext)\n",
            "User: \(userText)"
        ].filter { !$0.isEmpty }
        let prompt = promptParts.joined(separator: "\n")

        var thread = conversations[bot.id] ?? []
        thread.append(ChatMessage(
            role: .user,
            content: trimmed,
            attachments: attachments,
            replyPreview: reply?.content,
            replyRole: reply?.role
        ))
        conversations[bot.id] = thread
        draftText = ""
        pendingAttachments = []
        replyTarget = nil
        errorMessage = nil
        typingBotID = bot.id
        isGenerating = true
        persist()
        PsiHaptics.impact()

        responseTask?.cancel()
        responseTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await chatClient.chat(
                    text: prompt,
                    conversationID: "bot-\(bot.id.uuidString.lowercased())"
                )
                try Task.checkCancellation()
                self.finishReply(result.reply, for: bot.id)
            } catch is CancellationError {
                self.finishCancellation()
            } catch {
                self.failReply(error.localizedDescription, for: bot.id)
            }
        }
    }

    public func stopGenerating() {
        responseTask?.cancel()
        responseTask = nil
        isGenerating = false
        typingBotID = nil
    }

    private func finishReply(_ text: String, for botID: UUID) {
        var thread = conversations[botID] ?? []
        thread.append(ChatMessage(role: .assistant, content: text))
        conversations[botID] = thread
        responseTask = nil
        isGenerating = false
        typingBotID = nil
        persist()
        PsiHaptics.success()
    }

    private func finishCancellation() {
        responseTask = nil
        isGenerating = false
        typingBotID = nil
    }

    private func failReply(_ message: String, for _: UUID) {
        responseTask = nil
        isGenerating = false
        typingBotID = nil
        errorMessage = message
    }

    private func persist() {
        guard !isPreview else { return }
        let snapshot = AppStateSnapshot(
            bots: bots,
            conversations: conversations,
            selectedBotID: selectedBotID,
            settings: settings
        )
        try? persistence.save(snapshot)
    }
}
