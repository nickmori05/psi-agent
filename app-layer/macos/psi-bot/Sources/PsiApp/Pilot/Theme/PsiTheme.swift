import SwiftUI
import PsiCore

enum PsiTheme {
    static let railBackground = Color(hex: 0x0A0A0A)
    static let canvasBackground = Color(hex: 0x121212)
    static let surfaceElevated = Color(hex: 0x1A1A1A)
    static let hairline = Color(hex: 0x1B1B1B)

    static let railSelectedFill = Color(hex: 0x1E1E1E)
    static let railHoverFill = Color(hex: 0x161616)

    static let pillFill = Color(hex: 0x1C1C1C)
    static let pillHoverFill = Color(hex: 0x262626)
    static let pillBorder = Color(hex: 0x2B2B2B)

    static let composerFill = Color(hex: 0x181818)
    static let composerBorder = Color(hex: 0x2B2B2B)
    static let composerFocusBorder = Color(hex: 0x3E3E3E)
    static let composerSecondaryBtn = Color(hex: 0x262626)
    static let composerSecondaryBtnHover = Color(hex: 0x323232)

    static let userBubbleFill = Color(hex: 0x222222)
    static let userBubbleBorder = Color(hex: 0x2E2E2E)
    static let codeBlockFill = Color(hex: 0x171717)

    static let textPrimary = Color(hex: 0xF2F2F2)
    static let textSecondary = Color(hex: 0x9A9A9A)
    static let textMuted = Color(hex: 0x6C6C6C)

    static let railWidth: CGFloat = 64
    static let contentMaxWidth: CGFloat = 680
    static let composerMaxWidth: CGFloat = 660
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    init(rgb: PsiColor, opacity: Double = 1.0) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: opacity)
    }
}
