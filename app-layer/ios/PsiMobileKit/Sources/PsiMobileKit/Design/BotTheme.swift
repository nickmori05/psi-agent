import SwiftUI

enum BotTheme {
    static let canvasBackground = Color(hex: 0x121212)
    static let railBackground = Color(hex: 0x0A0A0A)
    static let surfaceElevated = Color(hex: 0x1A1A1A)
    static let hairline = Color(hex: 0x1B1B1B)
    static let pillFill = Color(hex: 0x1C1C1C)
    static let pillBorder = Color(hex: 0x2B2B2B)
    static let assistantBubble = Color(hex: 0x2C2C2E)
    static let composerFill = Color(hex: 0x181818)
    static let composerBorder = Color(hex: 0x2B2B2B)
    static let composerFocusBorder = Color(hex: 0x3E3E3E)
    static let composerSecondary = Color(hex: 0x262626)
    static let textPrimary = Color(hex: 0xF2F2F2)
    static let textSecondary = Color(hex: 0x9A9A9A)
    static let textMuted = Color(hex: 0x6C6C6C)
    static let working = Color(hex: 0x5FD48A)
}

struct BotBubbleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct BotBubbleIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BotTheme.textPrimary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(BotTheme.pillFill))
                .overlay(Circle().stroke(BotTheme.pillBorder, lineWidth: 1))
        }
        .buttonStyle(BotBubbleButtonStyle())
        .accessibilityLabel(label)
    }
}

struct BotKeyboardDismissHandle: View {
    let dismiss: () -> Void

    var body: some View {
        Capsule()
            .fill(BotTheme.textSecondary.opacity(0.55))
            .frame(width: 120, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onEnded { value in
                        if value.translation.height > 16 {
                            dismiss()
                        }
                    }
            )
            .onTapGesture(perform: dismiss)
            .accessibilityLabel("Dismiss keyboard")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { dismiss() }
    }
}

struct BotKeyboardToolbarModifier: ViewModifier {
    let focus: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                BotKeyboardDismissHandle {
                    focus.wrappedValue = false
                }
                Spacer()
            }
        }
        #else
        content
        #endif
    }
}
