import SwiftUI
import PsiCore

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The desktop bot's avatar rules: a chosen image, an SF Symbol badge, or the
/// organic mascot shape fallback.
public struct PsiBotAvatar: View {
    let bot: Bot
    public var size: CGFloat

    public init(bot: Bot, size: CGFloat = 28) {
        self.bot = bot
        self.size = size
    }

    public var body: some View {
        if bot.customLogoData != nil {
            PsiBotLogoView(data: bot.customLogoData, size: size)
        } else if let symbol = bot.symbolName?.trimmingCharacters(in: .whitespacesAndNewlines), !symbol.isEmpty {
            ZStack {
                Circle().fill(Color(rgb: bot.color))
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(isLightBackground ? Color(hex: 0x111111) : Color.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        } else {
            PsiMascotView(shape: bot.shape, color: bot.color, size: size)
        }
    }

    private var isLightBackground: Bool {
        let luminance = 0.299 * bot.color.r + 0.587 * bot.color.g + 0.114 * bot.color.b
        return luminance > 0.65
    }
}

private struct PsiBotLogoView: View {
    let data: Data?
    let size: CGFloat

    var body: some View {
        #if os(iOS)
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            fallback
        }
        #else
        if let data, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            fallback
        }
        #endif
    }

    private var fallback: some View {
        Circle()
            .fill(PsiTheme.panel2)
            .frame(width: size, height: size)
    }
}
