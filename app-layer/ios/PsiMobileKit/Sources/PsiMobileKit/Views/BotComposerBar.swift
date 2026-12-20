import SwiftUI

struct BotComposerBar: View {
    @Binding var text: String
    let placeholder: String
    let isBusy: Bool
    let canSend: Bool
    let focus: FocusState<Bool>.Binding
    let onAttach: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button(action: onAttach) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BotTheme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(BotTheme.composerSecondary))
            }
            .buttonStyle(BotBubbleButtonStyle())
            .disabled(isBusy)
            .accessibilityLabel("Attach file or photo")

            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 15))
                        .foregroundStyle(BotTheme.textMuted)
                        .allowsHitTesting(false)
                }
                TextField("", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .foregroundStyle(BotTheme.textPrimary)
                    .tint(BotTheme.textPrimary)
                    .lineLimit(1...6)
                    .focused(focus)
                    .onSubmit(onSend)
            }
            .padding(.vertical, 7)

            Button {
                if isBusy { onStop() } else { onSend() }
            } label: {
                ZStack {
                    Circle()
                        .fill(isBusy || canSend ? Color.white : BotTheme.composerSecondary)
                    if isBusy {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(hex: 0x111111))
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isBusy || canSend ? Color(hex: 0x111111) : Color(hex: 0x666666))
                    }
                }
                .frame(width: 30, height: 30)
            }
            .buttonStyle(BotBubbleButtonStyle())
            .disabled(!isBusy && !canSend)
            .accessibilityLabel(isBusy ? "Stop" : "Send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(BotTheme.composerFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(focus.wrappedValue ? BotTheme.composerFocusBorder : BotTheme.composerBorder, lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.top, 5)
        .padding(.bottom, 8)
    }
}
