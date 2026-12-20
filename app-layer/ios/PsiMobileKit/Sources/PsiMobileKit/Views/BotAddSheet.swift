import SwiftUI
import PsiCore

private enum BotIconMode: String, CaseIterable, Identifiable {
    case grok
    case symbol

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grok: "Grok Bot"
        case .symbol: "Symbol"
        }
    }
}

struct BotAddSheet: View {
    @ObservedObject var store: BotStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var tagline = ""
    @State private var iconMode: BotIconMode = .grok
    @State private var shape: MascotShape = .starBlob
    @State private var symbolName = "star.fill"
    @State private var color = PsiColor(hex: 0x1D9BF0)
    @State private var systemPrompt = "You are a helpful personal AI assistant."

    private let symbols = [
        "star.fill", "sparkles", "magnifyingglass", "hammer.fill",
        "bolt.fill", "book.fill", "globe", "brain.head.profile",
        "heart.fill", "wand.and.stars", "terminal.fill", "paperplane.fill"
    ]

    private var previewBot: Bot {
        Bot(
            name: name.isEmpty ? "New Bot" : name,
            tagline: tagline.isEmpty ? "Personal AI bot" : tagline,
            shape: shape,
            color: color,
            symbolName: iconMode == .symbol ? symbolName : nil,
            systemPrompt: systemPrompt
        )
    }

    var body: some View {
        ZStack {
            BotTheme.canvasBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("New Bot")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(BotTheme.textPrimary)
                        Spacer()
                        Button("Cancel") { dismiss() }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BotTheme.textSecondary)
                            .buttonStyle(.plain)
                    }

                    HStack(spacing: 14) {
                        PsiBotAvatar(bot: previewBot, size: 72)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(previewBot.name)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(BotTheme.textPrimary)
                            Text(previewBot.tagline)
                                .font(.system(size: 12))
                                .foregroundStyle(BotTheme.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(BotTheme.pillFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(BotTheme.pillBorder, lineWidth: 1))

                    field("Name", text: $name)
                    field("Tagline", text: $tagline)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Icon")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(BotTheme.textSecondary)

                        HStack(spacing: 3) {
                            ForEach(BotIconMode.allCases) { mode in
                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        iconMode = mode
                                    }
                                } label: {
                                    Text(mode.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(iconMode == mode ? BotTheme.textPrimary : BotTheme.textMuted)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 32)
                                        .background(
                                            iconMode == mode ? BotTheme.surfaceElevated : Color.clear,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background(BotTheme.pillFill, in: Capsule())
                        .overlay(Capsule().stroke(BotTheme.pillBorder, lineWidth: 1))

                        if iconMode == .grok {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                                ForEach(MascotShape.allCases) { item in
                                    Button {
                                        shape = item
                                    } label: {
                                        VStack(spacing: 4) {
                                            PsiMascotView(shape: item, color: color, size: 32)
                                            Text(item.displayName)
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(shape == item ? BotTheme.textPrimary : BotTheme.textMuted)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(BotTheme.pillFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(shape == item ? Color.white.opacity(0.6) : BotTheme.pillBorder, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                                ForEach(symbols, id: \.self) { symbol in
                                    Button {
                                        symbolName = symbol
                                    } label: {
                                        Image(systemName: symbol)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(symbol == symbolName ? BotTheme.textPrimary : BotTheme.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 40)
                                            .background(
                                                symbol == symbolName ? BotTheme.surfaceElevated : BotTheme.pillFill,
                                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .stroke(symbol == symbolName ? Color.white.opacity(0.6) : BotTheme.pillBorder, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Color")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(BotTheme.textSecondary)
                        HStack(spacing: 12) {
                            ForEach(Array(PsiColor.swatches.enumerated()), id: \.offset) { _, swatch in
                                Button {
                                    color = swatch
                                } label: {
                                    Circle()
                                        .fill(swatch.swiftUIColor)
                                        .frame(width: 28, height: 28)
                                        .overlay(Circle().stroke(Color.white.opacity(swatch == color ? 0.95 : 0), lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Chat instructions")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(BotTheme.textSecondary)
                        TextEditor(text: $systemPrompt)
                            .font(.system(size: 13))
                            .foregroundStyle(BotTheme.textPrimary)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                            .padding(8)
                            .background(BotTheme.composerFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(BotTheme.pillBorder, lineWidth: 1))
                    }

                    let canCreate = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        store.addBot(
                            name: name,
                            tagline: tagline,
                            shape: shape,
                            color: color,
                            symbolName: iconMode == .symbol ? symbolName : nil,
                            systemPrompt: systemPrompt
                        )
                        dismiss()
                    } label: {
                        Text("Create Bot")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(canCreate ? Color(hex: 0x111111) : BotTheme.textMuted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                canCreate ? Color.white : BotTheme.composerSecondary,
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canCreate)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(BotTheme.textSecondary)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(BotTheme.textPrimary)
                .tint(BotTheme.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(BotTheme.composerFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(BotTheme.pillBorder, lineWidth: 1))
        }
    }
}
