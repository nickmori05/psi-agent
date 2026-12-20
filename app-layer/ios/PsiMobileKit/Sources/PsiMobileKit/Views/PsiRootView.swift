import SwiftUI

public enum PsiRootTab: String, CaseIterable, Identifiable {
    case chat
    case code

    public var id: String { rawValue }
}

@MainActor
public struct PsiRootView: View {
    @StateObject private var chatStore: PsiChatStore
    @StateObject private var codeStore: PsiCodeStore
    @State private var tab: PsiRootTab
    @State private var showSettings = false
    @State private var selectedSession: PsiCodeSessionSummary?
    private let isPreview: Bool

    public init(preview: Bool = false, initialTab: PsiRootTab = .chat) {
        self.isPreview = preview
        _chatStore = StateObject(wrappedValue: PsiChatStore(preview: preview))
        _codeStore = StateObject(wrappedValue: PsiCodeStore(preview: preview))
        _tab = State(initialValue: initialTab)
    }

    public var body: some View {
        ZStack {
            PsiBackground()
            VStack(spacing: 0) {
                header
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings, onDismiss: {
            reloadConnections()
        }) {
            PsiConnectionSettingsView(includeCodeCloud: true) {
                reloadConnections()
                Task { await codeStore.refresh() }
            }
        }
        .sheet(item: $selectedSession) { summary in
            PsiCodeSessionDetailView(summary: summary, store: codeStore)
        }
        .task {
            reloadConnections()
            guard !isPreview, !chatStore.pilotConfigured, !codeStore.hasConfig else { return }
            try? await Task.sleep(for: .milliseconds(350))
            if !chatStore.pilotConfigured, !codeStore.hasConfig { showSettings = true }
        }
        .task {
            guard !isPreview else { return }
            await codeStore.poll()
        }
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                PsiIconButton(systemName: "slider.horizontal.3", accessibilityLabel: "Settings") {
                    showSettings = true
                }
            }
            tabSwitcher
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }

    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            switcherButton(.chat, icon: "bubble.left", label: "Chat")
            switcherButton(.code, label: "Code", isCube: true)
        }
        .padding(2)
        .background(PsiTheme.panel, in: Capsule())
        .overlay(Capsule().stroke(PsiTheme.borderSoft, lineWidth: 1))
    }

    private func switcherButton(_ target: PsiRootTab, icon: String? = nil, label: String, isCube: Bool = false) -> some View {
        let selected = tab == target
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                tab = target
            }
        } label: {
            Group {
                if isCube {
                    PsiCubeMark(
                        size: 14,
                        color: selected ? PsiTheme.text : PsiTheme.muted
                    )
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? PsiTheme.text : PsiTheme.muted)
                }
            }
            .frame(width: 30, height: 26)
            .background(selected ? PsiTheme.panel3 : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .chat:
            chatContent
                .transition(.opacity)
        case .code:
            PsiCodeSessionsView(store: codeStore, onOpenSettings: { showSettings = true }) { summary in
                selectedSession = summary
            }
            .transition(.opacity)
        }
    }

    private var chatContent: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 15) {
                        if !chatStore.pilotConfigured {
                            PsiConnectBanner(title: "Connect your agent to start", actionTitle: "Settings") {
                                showSettings = true
                            }
                            .padding(.bottom, 2)
                        }

                        if chatStore.messages.isEmpty && !chatStore.isWorking {
                            chatEmptyState
                        }

                        ForEach(chatStore.messages) { message in
                            PsiMessageRow(message: message, bot: nil, showAvatar: false)
                        }

                        if chatStore.isWorking {
                            PsiWorkingRow()
                                .padding(.top, 2)
                                .transition(.opacity)
                        }

                        if let errorMessage = chatStore.errorMessage {
                            PsiErrorBanner(message: errorMessage)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("psi-chat-bottom")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .animation(.spring(response: 0.38, dampingFraction: 0.84), value: chatStore.messages.count)
                }
                .scrollIndicators(.hidden)
                .onChange(of: chatStore.messages.count) { _, _ in
                    scrollToBottom(proxy, id: "psi-chat-bottom")
                    PsiHaptics.impact()
                }
                .onChange(of: chatStore.isWorking) { _, _ in
                    scrollToBottom(proxy, id: "psi-chat-bottom")
                }
            }

            PsiComposerBar(
                text: $chatStore.draftText,
                placeholder: "Say something…",
                isBusy: chatStore.isWorking,
                canSend: chatStore.canSend && chatStore.pilotConfigured,
                onSend: { chatStore.sendCurrentMessage() },
                onStop: { chatStore.stop() }
            )
        }
    }

    private var chatEmptyState: some View {
        VStack(spacing: 15) {
            PsiCubeMark(size: 62, color: PsiTheme.accent)
            VStack(spacing: 5) {
                Text("What are we doing?")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(PsiTheme.text)
                Text("Talk, search, open your browser, and run things.")
                    .font(.system(size: 13))
                    .foregroundStyle(PsiTheme.muted)
                    .multilineTextAlignment(.center)
            }
            if chatStore.pilotConfigured {
                VStack(spacing: 8) {
                    suggestion("What's running?")
                    suggestion("Plan my day")
                    suggestion("Check my inbox")
                }
                .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
        .padding(.bottom, 24)
    }

    private func suggestion(_ text: String) -> some View {
        Button {
            chatStore.draftText = text
            chatStore.sendCurrentMessage()
        } label: {
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PsiTheme.muted)
                .frame(maxWidth: 260)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(PsiTheme.panel, in: Capsule())
                .overlay(Capsule().stroke(PsiTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func reloadConnections() {
        chatStore.reloadConnection()
        codeStore.reloadConnection()
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, id: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(id, anchor: .bottom)
        }
    }
}
