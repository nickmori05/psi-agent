import SwiftUI
import PsiCore
import PhotosUI
import UniformTypeIdentifiers

@MainActor
public struct BotRootView: View {
    @StateObject private var store: BotStore
    @State private var showBotsFeed: Bool
    @State private var showAddBot = false
    @State private var actionMessage: ChatMessage?
    @State private var renameBotID: UUID?
    @State private var renameText = ""
    @State private var showAttachmentMenu = false
    @State private var showPhotosPicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var isImportingAttachments = false
    @State private var swipeOffset: CGFloat = 0
    @FocusState private var composerFocused: Bool

    public init(preview: Bool = false, initialChatListOpen: Bool = false) {
        _store = StateObject(wrappedValue: BotStore(preview: preview))
        _showBotsFeed = State(initialValue: initialChatListOpen)
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                BotTheme.canvasBackground.ignoresSafeArea()

                BotFeedView(
                    store: store,
                    onSelect: { bot in
                        composerFocused = false
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            store.selectBot(bot)
                            showBotsFeed = false
                            swipeOffset = 0
                        }
                        PsiHaptics.impact()
                    },
                    onAdd: {
                        closeBotsFeed()
                        showAddBot = true
                    },
                    onBack: closeBotsFeed
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(showBotsFeed)
                .accessibilityHidden(!showBotsFeed)

                chatScreen
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .offset(x: showBotsFeed ? proxy.size.width : swipeOffset)
                    .allowsHitTesting(!showBotsFeed)
                    .accessibilityHidden(showBotsFeed)
                    .simultaneousGesture(backSwipeGesture(width: proxy.size.width))

                if let actionMessage {
                    BotMessageActionOverlay(
                        message: actionMessage,
                        botName: store.selectedBot.name,
                        onReaction: { emoji in
                            let next = actionMessage.reaction == emoji ? nil : emoji
                            store.setReaction(for: actionMessage.id, reaction: next)
                            closeActionMenu()
                            PsiHaptics.impact()
                        },
                        onReply: {
                            store.startReply(to: actionMessage)
                            closeActionMenu()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(120))
                                composerFocused = true
                            }
                        },
                        onCopy: {
                            let copied = actionMessage.content.isEmpty
                                ? actionMessage.attachments.map(\.filename).joined(separator: "\n")
                                : actionMessage.content
                            PsiClipboard.copy(copied)
                            closeActionMenu()
                            PsiHaptics.success()
                        },
                        onDismiss: closeActionMenu
                    )
                    .zIndex(3)
                    .transition(.opacity)
                }
            }
        }
        .background(BotTheme.canvasBackground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showAddBot) {
            BotAddSheet(store: store)
        }
        .alert("Rename Bot", isPresented: renamePresented) {
            TextField("Bot name", text: $renameText)
            Button("Save") {
                if let id = renameBotID {
                    store.renameBot(id: id, name: renameText)
                    PsiHaptics.success()
                }
                renameBotID = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                renameBotID = nil
            }
        } message: {
            Text("This changes the bot's name in the feed and chat header.")
        }
        .confirmationDialog("Add attachment", isPresented: $showAttachmentMenu, titleVisibility: .visible) {
            Button("Photo Library") { showPhotosPicker = true }
            Button("Files") { showFileImporter = true }
            Button("Cancel", role: .cancel) {}
        }
        .photosPicker(
            isPresented: $showPhotosPicker,
            selection: $selectedPhotos,
            maxSelectionCount: 5,
            matching: .images
        )
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case let .success(urls):
                importFiles(urls)
            case let .failure(error):
                store.errorMessage = error.localizedDescription
            }
        }
        .onChange(of: showBotsFeed) { _, open in
            if open {
                composerFocused = false
                actionMessage = nil
            }
        }
        .modifier(BotKeyboardToolbarModifier(focus: $composerFocused))
    }

    private var chatScreen: some View {
        VStack(spacing: 0) {
            header
            chat
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BotTheme.canvasBackground)
    }

    private var header: some View {
        ZStack {
            HStack {
                BotBubbleIconButton(systemName: "line.3.horizontal", label: "Bots") {
                    composerFocused = false
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        swipeOffset = 0
                        showBotsFeed = true
                    }
                }
                Spacer()
            }

            Button {
                beginRenaming(store.selectedBot)
            } label: {
                PsiBotAvatar(bot: store.selectedBot, size: 28)
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .background(Capsule().fill(BotTheme.pillFill))
                    .overlay(Capsule().stroke(BotTheme.pillBorder, lineWidth: 1))
            }
            .buttonStyle(BotBubbleButtonStyle())
            .accessibilityLabel("Rename \(store.selectedBot.name)")
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if store.currentMessages.isEmpty && !store.isCurrentBotTyping {
                        emptyState
                    }

                    ForEach(store.currentMessages) { message in
                        PsiMessageRow(
                            message: message,
                            bot: store.selectedBot,
                            showAvatar: false,
                            showTimestamp: false,
                            assistantBubbleColor: BotTheme.assistantBubble,
                            userBubbleColor: store.selectedBot.color.swiftUIColor,
                            userTextColor: .white,
                            assistantTextColor: BotTheme.textPrimary,
                            bubbleCornerRadius: 18,
                            bubbleTail: true,
                            textSelectable: false
                        )
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 0.35) {
                            composerFocused = false
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                actionMessage = message
                            }
                            PsiHaptics.impact()
                        }
                    }

                    if store.isCurrentBotTyping {
                        HStack {
                            PsiTypingDots()
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    BotTheme.assistantBubble,
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(Color.white.opacity(0.05), lineWidth: 0.5)
                                )
                            Spacer()
                        }
                        .transition(.opacity)
                    }

                    if let errorMessage = store.errorMessage {
                        errorRow(errorMessage)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("bot-bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)
                .animation(.spring(response: 0.38, dampingFraction: 0.84), value: store.currentMessages.count)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
            .onChange(of: store.currentMessages.count) { _, _ in
                scrollToBottom(proxy)
                PsiHaptics.impact()
            }
            .onChange(of: store.isCurrentBotTyping) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: store.selectedBotID) { _, _ in
                scrollToBottom(proxy)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            PsiBotAvatar(bot: store.selectedBot, size: 48)
            Text(store.selectedBot.name)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(BotTheme.textPrimary)
            Text(store.selectedBot.tagline)
                .font(.system(size: 13))
                .foregroundStyle(BotTheme.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 110)
        .padding(.bottom, 18)
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if let reply = store.replyTarget {
                replyStrip(reply)
            }
            if !store.pendingAttachments.isEmpty || isImportingAttachments {
                attachmentTray
            }
            BotComposerBar(
                text: $store.draftText,
                placeholder: "Message \(store.selectedBot.name)",
                isBusy: store.isGenerating,
                canSend: store.canSend,
                focus: $composerFocused,
                onAttach: { showAttachmentMenu = true },
                onSend: { store.sendCurrentMessage() },
                onStop: { store.stopGenerating() }
            )
        }
    }

    private func replyStrip(_ message: ChatMessage) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(store.selectedBot.color.swiftUIColor)
                .frame(width: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.role == .user ? "Replying to you" : "Replying to \(store.selectedBot.name)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(BotTheme.textSecondary)
                Text(message.content.isEmpty ? "Attachment" : message.content.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12))
                    .foregroundStyle(BotTheme.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button {
                store.cancelReply()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(BotTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(BotTheme.pillFill))
            }
            .buttonStyle(BotBubbleButtonStyle())
            .accessibilityLabel("Cancel reply")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(BotTheme.pillFill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(BotTheme.pillBorder, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    private var attachmentTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                if isImportingAttachments {
                    ProgressView()
                        .tint(BotTheme.textSecondary)
                        .frame(width: 40, height: 58)
                }
                ForEach(store.pendingAttachments) { attachment in
                    ZStack(alignment: .topTrailing) {
                        PsiAttachmentThumbnail(attachment: attachment, width: 78, height: 58)
                        Button {
                            store.removeAttachment(attachment)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Color.black.opacity(0.7), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                        .accessibilityLabel("Remove \(attachment.filename)")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 5)
        }
    }

    private func errorRow(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(hex: 0xEF4444))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(BotTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(BotTheme.pillFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(BotTheme.pillBorder, lineWidth: 1))
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameBotID != nil },
            set: { if !$0 { renameBotID = nil } }
        )
    }

    private func beginRenaming(_ bot: Bot) {
        composerFocused = false
        renameBotID = bot.id
        renameText = bot.name
    }

    private func backSwipeGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard !showBotsFeed,
                      value.startLocation.x < 44,
                      value.translation.width > 0,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                swipeOffset = min(value.translation.width, width)
            }
            .onEnded { value in
                guard !showBotsFeed else { return }
                let projected = max(value.translation.width, value.predictedEndTranslation.width)
                let shouldOpen = value.startLocation.x < 44 && projected > max(80, width * 0.28)
                if shouldOpen {
                    composerFocused = false
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                        swipeOffset = 0
                        showBotsFeed = true
                    }
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                        swipeOffset = 0
                    }
                }
            }
    }

    private func closeBotsFeed() {
        composerFocused = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            swipeOffset = 0
            showBotsFeed = false
        }
    }

    private func closeActionMenu() {
        withAnimation(.easeOut(duration: 0.14)) {
            actionMessage = nil
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImportingAttachments = true
        defer {
            isImportingAttachments = false
            selectedPhotos = []
        }
        var imported: [MessageAttachment] = []
        for (index, item) in items.enumerated() {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let filename = "Photo-\(index + 1)-\(UUID().uuidString.prefix(8)).\(ext)"
                imported.append(try await PsiAttachmentProcessor.importData(data, filename: filename))
            } catch {
                store.errorMessage = "Could not attach photo: \(error.localizedDescription)"
            }
        }
        store.addAttachments(imported)
    }

    private func importFiles(_ urls: [URL]) {
        Task { @MainActor in
            isImportingAttachments = true
            defer { isImportingAttachments = false }
            var imported: [MessageAttachment] = []
            for url in urls {
                do {
                    imported.append(try await PsiAttachmentProcessor.importFile(at: url))
                } catch {
                    store.errorMessage = "Could not attach \(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
            store.addAttachments(imported)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo("bot-bottom", anchor: .bottom)
        }
    }
}
