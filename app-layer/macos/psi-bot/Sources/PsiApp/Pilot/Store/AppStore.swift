import AppKit
import Foundation
import Observation
import PsiCore

@MainActor
@Observable
final class AppStore {
    var bots: [Bot]
    var selectedBotID: UUID
    var conversations: [UUID: [ChatMessage]]
    var settings: AppSettings

    var draftText: String = ""
    var pendingAttachments: [MessageAttachment] = []

    var isGenerating: Bool = false
    var typingBotID: UUID? = nil
    var activeErrorMessage: String? = nil

    var showNewBotSheet: Bool = false
    var showDirectorySheet: Bool = false
    var showSettingsSheet: Bool = false
    var showBotPopover: Bool = false

    private let persistence: PersistenceManager
    private let aiClient: any AIStreamingClient
    private let psiService = PsiService()
    private var responseTask: Task<Void, Never>?
    private var activeTaskBotID: UUID?
    private var activeAssistantMessageID: UUID?
    private var activeAssistantText = ""
    private var sawAssistantForTask = false

    init(
        persistence: PersistenceManager = PersistenceManager(),
        aiClient: any AIStreamingClient = AIService()
    ) {
        self.persistence = persistence
        self.aiClient = aiClient

        if let snapshot = persistence.load(), !snapshot.bots.isEmpty {
            let prunedBots = snapshot.bots.filter { !Bot.retiredDefaultIDs.contains($0.id) }
            var resolvedBots = prunedBots.isEmpty ? Bot.defaults : prunedBots
            let didPrune = resolvedBots.count != snapshot.bots.count

            var prunedConversations = snapshot.conversations
            for retiredID in Bot.retiredDefaultIDs {
                prunedConversations.removeValue(forKey: retiredID)
            }

            // White is no longer a bot color (white sent text needs contrast).
            for index in resolvedBots.indices where resolvedBots[index].color.r > 0.95
                && resolvedBots[index].color.g > 0.95 && resolvedBots[index].color.b > 0.95 {
                resolvedBots[index].color = PsiColor(hex: 0x1D9BF0)
            }
            self.bots = resolvedBots
            self.conversations = prunedConversations
            var resolvedSettings = snapshot.settings
            if resolvedSettings.mode == .preview && PilotConfig.load() != nil {
                resolvedSettings.mode = .psi
            }
            self.settings = resolvedSettings
            if let savedID = snapshot.selectedBotID,
               resolvedBots.contains(where: { $0.id == savedID }) {
                self.selectedBotID = savedID
            } else {
                self.selectedBotID = resolvedBots[0].id
            }

            if didPrune {
                self.persist()
            }
        } else {
            let defaults = Bot.defaults
            self.bots = defaults
            self.selectedBotID = defaults[0].id
            self.conversations = [:]
            self.settings = AppSettings()
        }
    }

    var selectedBot: Bot {
        bots.first(where: { $0.id == selectedBotID }) ?? bots[0]
    }

    var currentMessages: [ChatMessage] {
        conversations[selectedBotID] ?? []
    }

    var canSendCurrentDraft: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty
    }

    var isCurrentBotTyping: Bool {
        isGenerating && typingBotID == selectedBotID
    }

    func selectBot(_ bot: Bot) {
        guard bot.id != selectedBotID else { return }
        // Switching threads must not cancel a task running in another bot's thread.
        selectedBotID = bot.id
        activeErrorMessage = nil
        showBotPopover = false
        persist()
    }

    func selectBot(atIndex index: Int) {
        guard bots.indices.contains(index) else { return }
        selectBot(bots[index])
    }

    func sendCurrentMessage() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !pendingAttachments.isEmpty else { return }
        guard !isGenerating else { return }

        let bot = selectedBot
        var userMessage = ChatMessage(
            role: .user,
            content: trimmed,
            attachments: pendingAttachments
        )
        let isPromptSpecification = shouldGenerateChatPrompt(trimmed)
        let reactsInsteadOfReplying = isPromptSpecification || shouldReactInsteadOfReplying(trimmed)
        if reactsInsteadOfReplying {
            userMessage.reaction = "👍"
        }

        var thread = conversations[bot.id] ?? []
        thread.append(userMessage)
        conversations[bot.id] = thread

        draftText = ""
        pendingAttachments = []
        activeErrorMessage = nil
        persist()

        if isPromptSpecification {
            Task { await generateChatPrompt(for: bot, description: trimmed) }
            return
        }

        if reactsInsteadOfReplying {
            // A spec/acknowledgement: remember it in the shared backend history
            // so every bot knows, but do not generate a chat reply.
            Task { await psiService.note("[\(bot.name)] \(trimmed)") }
            return
        }

        thread.append(ChatMessage(role: .assistant, content: "On it."))
        conversations[bot.id] = thread
        persist()
        requestReply(for: bot)
    }

    func retryLastMessage() {
        guard !isGenerating else { return }
        let bot = selectedBot
        let thread = conversations[bot.id] ?? []

        guard !thread.isEmpty else {
            activeErrorMessage = nil
            return
        }

        activeErrorMessage = nil
        requestReply(for: bot)
    }

    func regenerateMessage(_ message: ChatMessage) {
        guard !isGenerating else { return }
        let bot = selectedBot
        var thread = conversations[bot.id] ?? []
        guard let idx = thread.firstIndex(where: { $0.id == message.id }) else { return }
        thread = Array(thread.prefix(idx))
        conversations[bot.id] = thread
        activeErrorMessage = nil
        persist()
        requestReply(for: bot)
    }

    func stopGenerating() {
        responseTask?.cancel()
        responseTask = nil
        isGenerating = false
        typingBotID = nil
        activeTaskBotID = nil
        activeAssistantMessageID = nil
        activeAssistantText = ""
        sawAssistantForTask = false
        if settings.mode == .psi {
            Task { await psiService.stop() }
        }
    }

    func clearCurrentConversation() {
        stopGenerating()
        conversations[selectedBotID] = []
        activeErrorMessage = nil
        persist()
    }

    func addBot(
        name: String,
        tagline: String = "",
        shape: MascotShape,
        color: PsiColor,
        symbolName: String? = nil,
        customLogoData: Data? = nil,
        systemPrompt: String = "You are a helpful personal AI assistant.",
        modelOverride: String? = nil
    ) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }

        let bot = Bot(
            name: cleanName,
            tagline: tagline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Personal AI bot"
                : tagline.trimmingCharacters(in: .whitespacesAndNewlines),
            shape: shape,
            color: color,
            symbolName: symbolName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
                ? nil
                : symbolName?.trimmingCharacters(in: .whitespacesAndNewlines),
            customLogoData: customLogoData,
            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            modelOverride: modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
                ? nil
                : modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
            isDefault: false
        )
        bots.append(bot)
        selectedBotID = bot.id
        activeErrorMessage = nil
        persist()
    }

    func updateBot(_ updated: Bot) {
        guard let index = bots.firstIndex(where: { $0.id == updated.id }) else { return }
        bots[index] = updated
        persist()
    }

    func deleteBot(_ bot: Bot) {
        guard bots.count > 1 else { return }
        if selectedBotID == bot.id {
            stopGenerating()
        }
        bots.removeAll(where: { $0.id == bot.id })
        conversations.removeValue(forKey: bot.id)
        if !bots.contains(where: { $0.id == selectedBotID }), let first = bots.first {
            selectedBotID = first.id
        }
        showBotPopover = false
        persist()
    }

    func updateSettings(_ newSettings: AppSettings) {
        settings = newSettings
        activeErrorMessage = nil
        persist()
    }

    func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func presentAttachmentPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Attach files"
        panel.prompt = "Attach"

        if panel.runModal() == .OK {
            addAttachments(from: panel.urls)
        }
    }

    func addAttachments(from urls: [URL]) {
        for url in urls {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attributes?[.size] as? Int) ?? 0
            let preview = Self.readTextPreview(from: url, maxBytes: 12_000)
            let attachment = MessageAttachment(
                filename: url.lastPathComponent,
                path: url.path,
                sizeBytes: size,
                textPreview: preview
            )
            pendingAttachments.append(attachment)
        }
    }

    func removeAttachment(_ attachment: MessageAttachment) {
        pendingAttachments.removeAll(where: { $0.id == attachment.id })
    }

    // MARK: - Private helpers

    private func requestReply(for bot: Bot) {
        let botID = bot.id
        let historySnapshot = conversations[botID] ?? []
        let settingsSnapshot = settings

        isGenerating = true
        // The task is running. Do not show the reply bubble yet.
        typingBotID = nil
        activeErrorMessage = nil

        if settings.mode == .psi {
            startPsiReply(for: bot, prompt: historySnapshot.last(where: { $0.role == .user })?.content ?? "")
            return
        }

        let client = aiClient
        responseTask?.cancel()
        responseTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Placeholder for the real "start the computer / do the task"
                // window. The dots are deliberately absent here.
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }

                let fullReply = try await client.fetchResponse(
                    bot: bot,
                    history: historySnapshot,
                    settings: settingsSnapshot
                )
                guard !Task.isCancelled else { return }

                // About to speak: show the three-dot bubble briefly, then reply.
                self.typingBotID = botID
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                self.completeReply(fullReply, for: botID)
            } catch is CancellationError {
                self.isGenerating = false
                self.typingBotID = nil
                self.responseTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.failReply(error.localizedDescription)
            }
        }
    }

    private func completeReply(_ content: String, for botID: UUID) {
        let assistantMessage = ChatMessage(
            role: .assistant,
            content: content,
            isStreaming: false
        )
        var thread = conversations[botID] ?? []
        thread.append(assistantMessage)
        conversations[botID] = thread

        isGenerating = false
        typingBotID = nil
        responseTask = nil
        persist()
    }

    private func failReply(_ errorMessage: String) {
        isGenerating = false
        typingBotID = nil
        responseTask = nil
        activeErrorMessage = errorMessage
    }

    private func shouldGenerateChatPrompt(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "this will be for", "this is for", "this bot is for", "this chat is for",
            "you will be", "your job is", "your role is", "set your prompt",
            "change your prompt", "for my business", "side of my business"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    private func generateChatPrompt(for bot: Bot, description: String) async {
        let instruction = """
        You are configuring a personal AI bot named \(bot.name). The user describes its purpose as: "\(description)".
        Write a concise, chat-specific system prompt for this bot in 60-100 words. Describe its role, tone, and what it should focus on. Return only the prompt text, no quotes or preamble.
        """
        do {
            let prompt = try await psiService.finalText(for: instruction)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty, let index = bots.firstIndex(where: { $0.id == bot.id }) else { return }
            bots[index].systemPrompt = prompt
            persist()
        } catch {
            activeErrorMessage = error.localizedDescription
        }
    }

    private func shouldReactInsteadOfReplying(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty, text.count <= 220, !lower.hasSuffix("?") else { return false }
        let acknowledgements = ["ok", "okay", "thanks", "thank you", "perfect", "sounds good", "cool", "yes", "yep", "got it", "nice"]
        if acknowledgements.contains(lower) { return true }
        let specPrefixes = [
            "make ", "change ", "use ", "set ", "add ", "remove ", "put ", "keep ",
            "don't ", "do not ", "remember ", "note ", "update ", "turn ", "move ",
            "rename ", "style ", "wire ", "connect ", "also ", "i want ", "next time ",
            "from now on ", "please make "
        ]
        return specPrefixes.contains(where: { lower.hasPrefix($0) })
    }

    private func startPsiReply(for bot: Bot, prompt: String) {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            isGenerating = false
            return
        }
        let contextualPrompt = """
        Bot profile: \(bot.name)
        Chat instructions: \(bot.systemPrompt)

        User: \(prompt)
        """
        activeTaskBotID = bot.id
        activeAssistantMessageID = nil
        activeAssistantText = ""
        sawAssistantForTask = false
        typingBotID = nil

        responseTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.psiService.run(text: contextualPrompt) { event in
                    Task { @MainActor [weak self] in
                        self?.handlePsiEvent(event, botID: bot.id)
                    }
                }
                await MainActor.run {
                    self.finishPsiReply(for: bot.id)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.isGenerating = false
                    self.typingBotID = nil
                }
            } catch {
                await MainActor.run {
                    self.isGenerating = false
                    self.typingBotID = nil
                    self.activeErrorMessage = error.localizedDescription
                    self.activeTaskBotID = nil
                }
            }
        }
    }

    @MainActor
    private func handlePsiEvent(_ event: PsiEvent, botID: UUID) {
        guard activeTaskBotID == botID else { return }
        switch event.name {
        case "assistant", "assistant_delta":
            guard let text = event.string("text"), !text.isEmpty else { return }
            if let messageID = activeAssistantMessageID {
                var thread = conversations[botID] ?? []
                if let idx = thread.firstIndex(where: { $0.id == messageID }) {
                    thread[idx].content += text
                    conversations[botID] = thread
                    persist()
                }
            } else {
                activeAssistantText += text
                if !sawAssistantForTask {
                    sawAssistantForTask = true
                    typingBotID = botID
                    let firstText = activeAssistantText
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(600))
                        guard let self, self.activeTaskBotID == botID,
                              self.activeAssistantMessageID == nil else { return }
                        self.typingBotID = nil
                        let message = ChatMessage(role: .assistant, content: firstText, isStreaming: true)
                        self.activeAssistantMessageID = message.id
                        var thread = self.conversations[botID] ?? []
                        thread.append(message)
                        self.conversations[botID] = thread
                        self.persist()
                    }
                }
            }
        case "done":
            let finalText = event.string("text") ?? activeAssistantText
            if let messageID = activeAssistantMessageID {
                var thread = conversations[botID] ?? []
                if let idx = thread.firstIndex(where: { $0.id == messageID }) {
                    if !finalText.isEmpty {
                        thread[idx].content = finalText
                    }
                    thread[idx].isStreaming = false
                    conversations[botID] = thread
                }
            } else if !finalText.isEmpty {
                var thread = conversations[botID] ?? []
                thread.append(ChatMessage(role: .assistant, content: finalText))
                conversations[botID] = thread
            }
            finishPsiReply(for: botID)
        case "ask":
            if let question = event.string("question"), !question.isEmpty {
                var thread = conversations[botID] ?? []
                thread.append(ChatMessage(role: .assistant, content: question))
                conversations[botID] = thread
            }
            finishPsiReply(for: botID)
        case "error":
            if let message = event.string("message") {
                activeErrorMessage = message
            }
            finishPsiReply(for: botID)
        default:
            break
        }
    }

    @MainActor
    private func finishPsiReply(for botID: UUID) {
        guard activeTaskBotID == botID else { return }
        if let messageID = activeAssistantMessageID {
            var thread = conversations[botID] ?? []
            if let idx = thread.firstIndex(where: { $0.id == messageID }) {
                thread[idx].isStreaming = false
                conversations[botID] = thread
            }
        }
        isGenerating = false
        typingBotID = nil
        activeTaskBotID = nil
        activeAssistantMessageID = nil
        activeAssistantText = ""
        sawAssistantForTask = false
        responseTask = nil
        persist()
    }

    private func persist() {
        let snapshot = AppStateSnapshot(
            bots: bots,
            conversations: conversations,
            selectedBotID: selectedBotID,
            settings: settings
        )
        try? persistence.save(snapshot)
    }

    private static func readTextPreview(from url: URL, maxBytes: Int) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        let slice = data.prefix(maxBytes)
        guard let text = String(data: slice, encoding: .utf8), !text.contains("\u{0000}") else {
            return nil
        }
        return text
    }
}
