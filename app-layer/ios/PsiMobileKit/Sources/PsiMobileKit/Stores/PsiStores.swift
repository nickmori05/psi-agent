import Foundation
import SwiftUI
import PsiCore

/// The normal Psi personal-assistant thread.
@MainActor
public final class PsiChatStore: ObservableObject {
    @Published public var messages: [ChatMessage]
    @Published public var draftText = ""
    @Published public var isWorking = false
    @Published public var errorMessage: String?
    @Published public var pilotConfigured: Bool

    private let psiService = PsiService()
    private let storageURL: URL
    private var responseTask: Task<Void, Never>?
    private let isPreview: Bool

    public init(preview: Bool = false) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.storageURL = support
            .appendingPathComponent("PsiMobile", isDirectory: true)
            .appendingPathComponent("chat.json", isDirectory: false)
        self.isPreview = preview
        self.pilotConfigured = PilotConfig.load() != nil
        if preview {
            self.pilotConfigured = true
            self.messages = [
                ChatMessage(role: .user, content: "What’s running?"),
                ChatMessage(role: .assistant, content: "Two Code chats are live. The session feed is still working — 3 subagents are running.")
            ]
        } else {
            self.messages = Self.loadMessages(storageURL)
        }
    }

    public var canSend: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func reloadConnection() {
        pilotConfigured = PilotConfig.load() != nil
        if pilotConfigured { errorMessage = nil }
    }

    public func sendCurrentMessage() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isWorking else { return }
        guard pilotConfigured else {
            errorMessage = "Connect your agent in Settings first."
            return
        }

        messages.append(ChatMessage(role: .user, content: trimmed))
        draftText = ""
        errorMessage = nil
        isWorking = true
        persist()
        PsiHaptics.impact()

        responseTask?.cancel()
        responseTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let reply = try await self.psiService.finalText(for: trimmed)
                try Task.checkCancellation()
                self.messages.append(ChatMessage(role: .assistant, content: reply))
                self.responseTask = nil
                self.isWorking = false
                self.persist()
                PsiHaptics.success()
            } catch is CancellationError {
                self.responseTask = nil
                self.isWorking = false
            } catch {
                self.responseTask = nil
                self.isWorking = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func stop() {
        responseTask?.cancel()
        responseTask = nil
        isWorking = false
        if pilotConfigured {
            Task { await psiService.stop() }
        }
    }

    private func persist() {
        guard !isPreview else { return }
        try? FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(messages) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private static func loadMessages(_ url: URL) -> [ChatMessage] {
        guard let data = try? Data(contentsOf: url),
              let messages = try? JSONDecoder().decode([ChatMessage].self, from: data) else {
            return []
        }
        return messages
    }
}

/// Read-only Psi Code Cloud session list plus live running presence.
@MainActor
public final class PsiCodeStore: ObservableObject {
    @Published public var sessions: [PsiCodeSessionSummary] = []
    @Published public var isLoading = false
    @Published public var errorMessage: String?
    @Published public var hasConfig: Bool
    @Published public var lastUpdated: Date?
    @Published public var titleOverrides: [String: String] = [:]

    private var client: PsiCodeCloudClient?
    private let isPreview: Bool
    private static let overridesKey = "psi-code-session-title-overrides"

    public init(preview: Bool = false) {
        self.isPreview = preview
        if preview {
            self.hasConfig = true
            self.sessions = PsiCodeStore.previewSessions
        } else {
            self.hasConfig = PsiCodeCloudConfig.load()?.isConfigured == true
            self.titleOverrides = Self.loadOverrides()
            self.client = PsiCodeCloudConfig.load().flatMap { config in
                config.isConfigured ? PsiCodeCloudClient(config: config) : nil
            }
        }
    }

    public var runningSessions: [PsiCodeSessionSummary] {
        sessions.filter(\.running)
    }

    public var recentSessions: [PsiCodeSessionSummary] {
        sessions.filter { !$0.running }
    }

    public var runningCount: Int { runningSessions.count }

    /// Running chats float to the top, then the most recently synced work.
    public var feedSessions: [PsiCodeSessionSummary] {
        sessions.sorted { lhs, rhs in
            if lhs.running != rhs.running { return lhs.running }
            if lhs.syncedAt != rhs.syncedAt { return lhs.syncedAt > rhs.syncedAt }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    public func displayTitle(for session: PsiCodeSessionSummary) -> String {
        titleOverrides[session.id] ?? session.title
    }

    public func displayTitle(for id: String, fallback: String) -> String {
        titleOverrides[id] ?? fallback
    }

    public func renameSession(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            titleOverrides.removeValue(forKey: id)
        } else {
            titleOverrides[id] = trimmed
        }
        persistOverrides()
    }

    private func persistOverrides() {
        guard !isPreview else { return }
        if let data = try? JSONEncoder().encode(titleOverrides) {
            UserDefaults.standard.set(data, forKey: Self.overridesKey)
        }
    }

    private static func loadOverrides() -> [String: String] {
        guard let data = UserDefaults.standard.data(forKey: overridesKey),
              let overrides = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return overrides
    }

    public func reloadConnection() {
        if let config = PsiCodeCloudConfig.load(), config.isConfigured {
            client = PsiCodeCloudClient(config: config)
            hasConfig = true
            errorMessage = nil
        } else {
            client = nil
            hasConfig = false
        }
    }

    public func refresh() async {
        guard let client else {
            errorMessage = PsiCodeCloudError.notConfigured.localizedDescription
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            sessions = try await client.listSessions()
            errorMessage = nil
            lastUpdated = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    public func fetchDetail(id: String) async throws -> PsiCodeSessionDetail {
        guard let client else { throw PsiCodeCloudError.notConfigured }
        return try await client.session(id: id)
    }

    private static let previewSessions: [PsiCodeSessionSummary] = [
        PsiCodeSessionSummary.preview(
            id: "preview-running",
            title: "Wire the session feed",
            repoName: "psi",
            running: true,
            activeSubagents: 3,
            messageCount: 14
        ),
        PsiCodeSessionSummary.preview(
            id: "preview-recent",
            title: "Tighten the Code prompt",
            repoName: "psi",
            running: false,
            activeSubagents: 0,
            messageCount: 28
        )
    ]
}
