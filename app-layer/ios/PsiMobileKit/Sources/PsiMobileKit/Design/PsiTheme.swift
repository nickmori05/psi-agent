import SwiftUI
import PsiCore
#if os(iOS)
import UIKit
#endif

/// The visual language of Psi Code, shared by the Bot and Psi iOS apps.
public enum PsiTheme {
    public static let background = Color(hex: 0x0E0F10)
    public static let panel = Color(hex: 0x111213)
    public static let panel2 = Color(hex: 0x1A1B1D)
    public static let panel3 = Color(hex: 0x202124)

    public static let border = Color(hex: 0x292A2E)
    public static let borderSoft = Color(hex: 0x222327)
    public static let text = Color(hex: 0xECECEF)
    public static let muted = Color(hex: 0x8D9097)
    public static let muted2 = Color(hex: 0x63666D)

    public static let accent = Color(hex: 0x5B9DFF)
    public static let sendBlue = Color(hex: 0x0A84FF)
    public static let working = Color(hex: 0x5FD48A)
    public static let danger = Color(hex: 0xE06B6B)

    public static let userBubble = Color(hex: 0x2D2E30)
    public static let userBubbleText = Color(hex: 0xE8E8EB)
    public static let userTime = Color(hex: 0x6D727B)
    public static let codeBackground = Color(hex: 0x17181B)
    public static let assistantBubble = Color(hex: 0x25272B)

    public static let contentMaxWidth: CGFloat = 760
    public static let compactWidth: CGFloat = 680
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    init(rgb: PsiColor, opacity: Double = 1.0) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: opacity)
    }
}

public extension PsiColor {
    var swiftUIColor: Color { Color(rgb: self) }
}

/// A neutral, full-bleed Psi Code surface.
public struct PsiBackground: View {
    public init() {}

    public var body: some View {
        ZStack {
            PsiTheme.background.ignoresSafeArea()
            LinearGradient(
                colors: [Color(hex: 0x121416), PsiTheme.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }
}

/// Common chrome for both apps.
public struct PsiIconButton: View {
    let systemName: String
    let accessibilityLabel: String
    let action: () -> Void
    var size: CGFloat = 34

    public init(systemName: String, size: CGFloat = 34, accessibilityLabel: String? = nil, action: @escaping () -> Void) {
        self.systemName = systemName
        self.size = size
        self.accessibilityLabel = accessibilityLabel ?? systemName
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(PsiTheme.muted)
                .frame(width: size, height: size)
                .background(PsiTheme.panel2, in: Circle())
                .overlay(Circle().stroke(PsiTheme.borderSoft, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

public struct PsiPillButton: View {
    let title: String
    let icon: String?
    let action: () -> Void

    public init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(PsiTheme.text)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(PsiTheme.panel2, in: Capsule())
            .overlay(Capsule().stroke(PsiTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

public struct PsiSectionLabel: View {
    let title: String
    let trailing: String?

    public init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    public var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.1)
                .foregroundStyle(PsiTheme.muted2)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(PsiTheme.muted2)
            }
        }
    }
}

public enum PsiHaptics {
    public static func impact() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    public static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}

extension View {
    /// A chat row has two distinct actions: open on tap and rename on a held press.
    func psiChatRowActions(onTap: @escaping () -> Void, onLongPress: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.45)
                    .onEnded { _ in onLongPress() }
                    .exclusively(before: TapGesture().onEnded { onTap() })
            )
    }
}
