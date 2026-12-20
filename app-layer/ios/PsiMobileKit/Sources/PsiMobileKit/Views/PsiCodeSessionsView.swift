import SwiftUI
import PsiCore

struct PsiCodeSessionsView: View {
    @ObservedObject var store: PsiCodeStore
    let onOpenSettings: () -> Void
    let onSelect: (PsiCodeSessionSummary) -> Void
    @State private var renameSessionID: String?
    @State private var renameText = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !store.hasConfig {
                    connectState
                        .padding(.top, 4)
                } else {
                    if let errorMessage = store.errorMessage {
                        PsiErrorBanner(message: errorMessage)
                            .padding(.bottom, 6)
                    }

                    if store.isLoading && store.sessions.isEmpty {
                        loadingState
                    } else if store.sessions.isEmpty {
                        emptyState
                    } else {
                        feed
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .alert("Rename chat", isPresented: renamePresented) {
            TextField("Chat name", text: $renameText)
            Button("Rename") {
                if let id = renameSessionID {
                    store.renameSession(id: id, title: renameText)
                    PsiHaptics.success()
                }
                renameSessionID = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                renameSessionID = nil
            }
        } message: {
            Text("This changes the chat title on this phone.")
        }
    }

    private var loadingState: some View {
        HStack(spacing: 9) {
            PsiCubeMark(size: 15, color: PsiTheme.muted, isSpinning: true)
            PsiShimmerText("Reading sessions")
                .font(.system(size: 14, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 26)
    }

    private var connectState: some View {
        VStack(alignment: .leading, spacing: 12) {
            PsiConnectBanner(title: "Connect code history", actionTitle: "Settings") {
                onOpenSettings()
            }
            Text("The cloud service is a read-only mirror. Your Mac must be running the desktop app to upload chat history and live running status.")
                .font(.system(size: 12))
                .foregroundStyle(PsiTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            PsiCubeMark(size: 48, color: PsiTheme.muted2)
            Text("No sessions yet")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PsiTheme.text)
            Text("Start a chat on your Mac. Running sessions and recent history will appear here.")
                .font(.system(size: 12.5))
                .foregroundStyle(PsiTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    private var feed: some View {
        let sessions = store.feedSessions
        return VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                sessionRow(session)
                if index < sessions.count - 1 {
                    Rectangle()
                        .fill(PsiTheme.borderSoft)
                        .frame(height: 0.5)
                        .padding(.leading, 26)
                }
            }
        }
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameSessionID != nil },
            set: { if !$0 { renameSessionID = nil } }
        )
    }

    private func sessionRow(_ session: PsiCodeSessionSummary) -> some View {
        HStack(spacing: 10) {
            PsiCubeMark(
                size: 16,
                color: session.running ? PsiTheme.working : PsiTheme.muted2,
                isSpinning: session.running
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(store.displayTitle(for: session))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PsiTheme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(session.repoName.isEmpty ? session.repo : session.repoName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(PsiTheme.muted2)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.running ? "Working" : "Done")
                    .font(.system(size: 10.5, weight: session.running ? .semibold : .regular))
                    .foregroundStyle(session.running ? PsiTheme.working : PsiTheme.muted2)
                if session.activeSubagents > 0 {
                    Text("\(session.activeSubagents) agent\(session.activeSubagents == 1 ? "" : "s")")
                        .font(.system(size: 10))
                        .foregroundStyle(PsiTheme.muted2)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 2)
        .background(
            session.running ? PsiTheme.working.opacity(0.035) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .psiChatRowActions(
            onTap: { onSelect(session) },
            onLongPress: {
                renameSessionID = session.id
                renameText = store.displayTitle(for: session)
                PsiHaptics.impact()
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Rename") {
            renameSessionID = session.id
            renameText = store.displayTitle(for: session)
        }
    }
}

struct PsiCodeSessionDetailView: View {
    let summary: PsiCodeSessionSummary
    @ObservedObject var store: PsiCodeStore
    @Environment(\.dismiss) private var dismiss
    @State private var detail: PsiCodeSessionDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showRename = false
    @State private var renameText = ""

    var body: some View {
        ZStack {
            PsiBackground()
            VStack(spacing: 0) {
                topBar
                head
                content
            }
        }
        .preferredColorScheme(.dark)
        .alert("Rename chat", isPresented: $showRename) {
            TextField("Chat name", text: $renameText)
            Button("Rename") {
                store.renameSession(id: summary.id, title: renameText)
                PsiHaptics.success()
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes the chat title on this phone.")
        }
        .task {
            await loadDetail()
            while !Task.isCancelled {
                guard detail?.running ?? summary.running else { break }
                try? await Task.sleep(for: .seconds(4))
                await loadDetail(silent: true)
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Back")
                }
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(PsiTheme.muted)
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(store.displayTitle(for: summary))
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(PsiTheme.text)
                .lineLimit(2)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.45) {
                    renameText = store.displayTitle(for: summary)
                    showRename = true
                    PsiHaptics.impact()
                }
            HStack(spacing: 6) {
                Text(summary.repoName.isEmpty ? summary.repo : summary.repoName)
                Text("·")
                Text(summary.running || (detail?.running ?? false) ? "Working" : "Done")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(PsiTheme.muted)
            if let detail, detail.running {
                HStack(spacing: 8) {
                    PsiCubeMark(size: 13, color: PsiTheme.working, isSpinning: true)
                    PsiShimmerText("Active now")
                        .font(.system(size: 11.5, weight: .semibold))
                    if detail.activeSubagents > 0 {
                        Text("· \(detail.activeSubagents) agent\(detail.activeSubagents == 1 ? "" : "s")")
                            .font(.system(size: 11))
                            .foregroundStyle(PsiTheme.muted2)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PsiTheme.borderSoft).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let detail {
            if detail.messages.isEmpty {
                VStack(spacing: 10) {
                    PsiCubeMark(size: 36, color: PsiTheme.muted2)
                    Text("No messages in this snapshot yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(PsiTheme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 15) {
                            ForEach(detail.messages) { message in
                                PsiCodeMessageRow(message: message)
                            }
                            if detail.running {
                                PsiWorkingRow(label: "Working", showCube: true)
                                    .padding(.top, 2)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("code-detail-bottom")
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear {
                        proxy.scrollTo("code-detail-bottom", anchor: .bottom)
                    }
                    .onChange(of: detail.messages.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("code-detail-bottom", anchor: .bottom)
                        }
                    }
                }
            }
        } else if isLoading {
            VStack(spacing: 10) {
                PsiWorkingRow(label: "Reading session", showCube: true)
            }
            .padding(.horizontal, 18)
            .padding(.top, 24)
            Spacer()
        } else if let errorMessage {
            PsiErrorBanner(message: errorMessage, retryTitle: "Retry") {
                Task { await loadDetail() }
            }
            .padding(18)
            Spacer()
        } else {
            Spacer()
        }
    }

    private func loadDetail(silent: Bool = false) async {
        if !silent { isLoading = true }
        do {
            detail = try await store.fetchDetail(id: summary.id)
            errorMessage = nil
        } catch {
            if detail == nil { errorMessage = error.localizedDescription }
        }
        isLoading = false
    }
}

private struct PsiCodeMessageRow: View {
    let message: PsiCodeMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.tools.isEmpty {
                toolSummary
            }
            if !message.text.isEmpty {
                PsiMessageRow(
                    message: ChatMessage(
                        role: message.role == "user" ? .user : .assistant,
                        content: message.text,
                        timestamp: Date()
                    ),
                    bot: nil,
                    showAvatar: false,
                    showTimestamp: false
                )
            }
        }
    }

    private var toolSummary: some View {
        let working = message.tools.contains(where: { $0.status == "working" })
        let commands = message.tools.filter { ["bash", "run_command", "shell"].contains($0.name) }
        let title: String
        if working {
            title = "Working"
        } else if commands.count == message.tools.count && commands.count > 1 {
            title = "Ran \(commands.count) commands"
        } else if message.tools.count == 1 {
            title = "Ran 1 step"
        } else {
            title = "Ran \(message.tools.count) steps"
        }
        return HStack(spacing: 7) {
            PsiCubeMark(size: 12, color: working ? PsiTheme.working : PsiTheme.muted2, isSpinning: working)
            Text(title)
                .font(.system(size: 11.5, weight: working ? .semibold : .medium))
                .foregroundStyle(working ? PsiTheme.working : PsiTheme.muted2)
        }
    }
}
