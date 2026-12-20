import SwiftUI
import PsiCore

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A compact attachment preview used both in the composer tray and in message rows.
public struct PsiAttachmentThumbnail: View {
    let attachment: MessageAttachment
    let width: CGFloat
    let height: CGFloat

    public init(attachment: MessageAttachment, width: CGFloat = 132, height: CGFloat = 96) {
        self.attachment = attachment
        self.width = width
        self.height = height
    }

    public var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image = platformImage {
                image
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.72)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            } else {
                ZStack {
                    PsiTheme.panel2
                    VStack(spacing: 5) {
                        Image(systemName: "doc.fill")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(PsiTheme.muted)
                        Text(attachment.filename)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(PsiTheme.muted)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 6)
                    }
                }
                .frame(width: width, height: height)
            }

            if platformImage != nil {
                Text(attachment.filename)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.bottom, 6)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(PsiTheme.border, lineWidth: 1)
        )
    }

    private var platformImage: Image? {
        guard FileManager.default.fileExists(atPath: attachment.path) else { return nil }
        #if os(iOS)
        guard let image = UIImage(contentsOfFile: attachment.path) else { return nil }
        return Image(uiImage: image)
        #else
        guard let image = NSImage(contentsOfFile: attachment.path) else { return nil }
        return Image(nsImage: image)
        #endif
    }
}
