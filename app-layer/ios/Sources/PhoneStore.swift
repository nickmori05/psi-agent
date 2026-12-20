import Foundation
import SwiftUI
import PsiCore

@MainActor
final class PhoneStore: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var draft = ""
    @Published var isWorking = false
    @Published var typing = false
    @Published var errorMessage: String?
    @Published var hasConfig = false
    @Published var balance: DeepSeekBalance?
    @Published var accounts: [MailAccount] = []
    @Published var loadingBalance = false
    @Published var loadingAccounts = false

    let bot: Bot = Bot.defaults[0]
    private let service = PsiService()
    private let messagesKey = "psi.phone.messages.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: messagesKey),
           let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            messages = saved
        }
        hasConfig = PilotConfig.load() != nil
    }

    func reloadFromSettings() {
        hasConfig = PilotConfig.load() != nil
        Task {
            await refreshBalance()
            await refreshAccounts()
        }
    }

    func send(_ suggested: String? = nil) {
        let text = (suggested ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking else { return }
        guard hasConfig else {
            errorMessage = "Connect Psi in Settings first."
            return
        }
        if suggested == nil { draft = "" }
        messages.append(ChatMessage(role: .user, content: text))
        errorMessage = nil

        if isAckOrSpec(text) {
            if let index = messages.indices.last { messages[index].reaction = "👍" }
            persist()
            Task { await service.note(text) }
            return
        }

        messages.append(ChatMessage(role: .assistant, content: "On it."))
        typing = true
        isWorking = true
        persist()

        let prompt = "Bot profile: \(bot.name)\nChat instructions: \(bot.systemPrompt)\n\nUser: \(text)"
        Task { @MainActor in
            do {
                let reply = try await service.finalText(for: prompt)
                typing = false
                isWorking = false
                messages.append(ChatMessage(role: .assistant, content: reply))
                persist()
                Task { await refreshBalance() }
            } catch {
                typing = false
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func refreshBalance() async {
        guard hasConfig else { return }
        loadingBalance = true
        let value = await service.balance()
        balance = value
        loadingBalance = false
    }

    func refreshAccounts() async {
        guard hasConfig else { return }
        loadingAccounts = true
        accounts = await service.mailAccounts() ?? []
        loadingAccounts = false
    }

    func gmailOAuthURL() async throws -> URL {
        try await service.gmailOAuthURL()
    }

    func disconnectGmail(_ account: MailAccount) async {
        do {
            try await service.disconnectMailAccount(name: account.name)
            accounts.removeAll { $0.name == account.name }
            persist()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func isAckOrSpec(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let acks = ["ok", "okay", "k", "thanks", "thank you", "ty", "got it", "perfect", "sounds good", "cool", "yes", "yep", "do it", "👍"]
        if acks.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") }) { return true }
        let spec = ["make ", "change ", "use ", "set ", "add ", "remove ", "put ", "keep ", "don't ", "also ", "i want ", "next time ", "from now on ", "this will be for", "this is for", "this bot is for", "this chat is for", "you will be", "your job is", "your role is"]
        return spec.contains(where: { lower.hasPrefix($0) })
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(messages) {
            UserDefaults.standard.set(data, forKey: messagesKey)
        }
    }
}

extension PsiColor {
    var swiftUIColor: Color { Color(red: r, green: g, blue: b) }
}
