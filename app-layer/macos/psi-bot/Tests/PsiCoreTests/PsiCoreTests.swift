import Foundation
import Testing
@testable import PsiCore

@Suite("PsiCore Tests")
struct PsiCoreTests {
    @Test("Default bots contain only the main Psi bot and retire old extras")
    func defaultBotsAreValid() {
        let bots = Bot.defaults
        #expect(bots.count == 1)
        #expect(bots[0].name == "Psi")
        #expect(bots[0].shape == .orb)
        #expect(Bot.retiredDefaultIDs.count == 5)
        #expect(!Bot.retiredDefaultIDs.contains(bots[0].id))
    }

    @Test("SSE parser extracts delta chunks, done signal, and ignores non-data lines")
    func sseLineParsing() {
        let chunkLine = #"data: {"id":"1","choices":[{"delta":{"content":"Hello"}}]}"#
        #expect(OpenAICompatibleParser.parseSSELine(chunkLine) == .delta("Hello"))

        let doneLine = "data: [DONE]"
        #expect(OpenAICompatibleParser.parseSSELine(doneLine) == .done)

        #expect(OpenAICompatibleParser.parseSSELine("") == .ignore)
        #expect(OpenAICompatibleParser.parseSSELine(": keepalive") == .ignore)
        #expect(OpenAICompatibleParser.parseSSELine("data: {malformed") == .ignore)
        #expect(OpenAICompatibleParser.parseSSELine(#"data: {"choices":[{"delta":{}}]}"#) == .ignore)
    }

    @Test("Chat completions URL normalizes base paths cleanly")
    func chatCompletionsURLNormalization() {
        #expect(
            OpenAICompatibleParser.chatCompletionsURL(from: "http://localhost:11434")?.absoluteString
            == "http://localhost:11434/v1/chat/completions"
        )
        #expect(
            OpenAICompatibleParser.chatCompletionsURL(from: "http://localhost:11434/v1")?.absoluteString
            == "http://localhost:11434/v1/chat/completions"
        )
        #expect(
            OpenAICompatibleParser.chatCompletionsURL(from: "http://localhost:11434/v1/")?.absoluteString
            == "http://localhost:11434/v1/chat/completions"
        )
        #expect(
            OpenAICompatibleParser.chatCompletionsURL(from: "https://api.example.com/v1/chat/completions")?.absoluteString
            == "https://api.example.com/v1/chat/completions"
        )
        #expect(OpenAICompatibleParser.chatCompletionsURL(from: "") == nil)
        #expect(OpenAICompatibleParser.chatCompletionsURL(from: "not a url") == nil)
    }

    @Test("PersistenceManager round-trips snapshot cleanly")
    func persistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PsiCoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("state.json")
        let manager = PersistenceManager(fileURL: fileURL)

        #expect(manager.load() == nil)

        let bots = Bot.defaults
        let psiID = bots[0].id
        let message = ChatMessage(
            role: .user,
            content: "Hello Psi",
            attachments: [MessageAttachment(filename: "notes.txt", path: "/tmp/notes.txt", sizeBytes: 42)],
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let settings = AppSettings(
            mode: .openAICompatible,
            baseURL: "http://localhost:11434/v1",
            apiKey: "test-key",
            defaultModel: "llama3.2",
            userName: "Alex",
            userInitials: "NM"
        )
        let snapshot = AppStateSnapshot(
            bots: bots,
            conversations: [psiID: [message]],
            selectedBotID: psiID,
            settings: settings
        )

        try manager.save(snapshot)
        let loaded = manager.load()
        #expect(loaded == snapshot)
    }

    @Test("Markdown exporter formats conversation cleanly")
    func markdownExportFormatting() {
        let bot = Bot.defaults[0]
        let messages = [
            ChatMessage(role: .user, content: "Hi there"),
            ChatMessage(role: .assistant, content: "Hello! How can I help?")
        ]
        let exported = ConversationMarkdownExporter.export(bot: bot, messages: messages)
        #expect(exported.contains("# Conversation with Psi"))
        #expect(exported.contains("## You"))
        #expect(exported.contains("Hi there"))
        #expect(exported.contains("## Psi"))
        #expect(exported.contains("Hello! How can I help?"))
    }

    @Test("Custom bot logos (symbol and image data) round-trip cleanly")
    func customBotLogosRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PsiCoreLogoTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = PersistenceManager(fileURL: tempDir.appendingPathComponent("state.json"))
        let samplePNG = Data([0x89, 0x50, 0x4E, 0x47])
        let symbolBot = Bot(
            name: "Code",
            tagline: "Coding helper",
            shape: .orb,
            color: PsiColor(hex: 0x1D9BF0),
            symbolName: "terminal.fill",
            systemPrompt: "Help with code."
        )
        let imageBot = Bot(
            name: "Custom",
            tagline: "Custom logo",
            shape: .orb,
            color: PsiColor(hex: 0xFFFFFF),
            customLogoData: samplePNG,
            systemPrompt: "Custom assistant."
        )
        let snapshot = AppStateSnapshot(
            bots: [Bot.defaults[0], symbolBot, imageBot],
            conversations: [:],
            selectedBotID: symbolBot.id,
            settings: AppSettings()
        )

        try manager.save(snapshot)
        let loaded = manager.load()
        #expect(loaded == snapshot)
        #expect(loaded?.bots[1].symbolName == "terminal.fill")
        #expect(loaded?.bots[2].customLogoData == samplePNG)
    }

    @Test("Completion JSON parser handles OpenAI choices and simple response fallbacks")
    func completionJSONParsing() {
        let openAIJSON = Data(#"{"choices":[{"message":{"role":"assistant","content":"Full reply ready."}}]}"#.utf8)
        #expect(OpenAICompatibleParser.parseCompletionJSON(openAIJSON) == "Full reply ready.")

        let simpleJSON = Data(#"{"response":"Custom server reply"}"#.utf8)
        #expect(OpenAICompatibleParser.parseCompletionJSON(simpleJSON) == "Custom server reply")

        #expect(OpenAICompatibleParser.parseCompletionJSON(Data("{}".utf8)) == nil)
        #expect(OpenAICompatibleParser.parseCompletionJSON(Data("not json".utf8)) == nil)
    }
}
