import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum PsiClipboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    static func readString() -> String? {
        #if os(iOS)
        UIPasteboard.general.string
        #else
        NSPasteboard.general.string(forType: .string)
        #endif
    }
}

private struct PsiMarkdownSegment: Identifiable {
    enum Kind {
        case prose(String)
        case code(language: String, code: String)
    }
    let id = UUID()
    let kind: Kind
}

/// Markdown rendering that keeps the Psi Code palette, including fenced code cards.
public struct PsiMarkdown: View {
    let text: String
    let textColor: Color
    let size: CGFloat
    let selectable: Bool

    public init(_ text: String, textColor: Color = PsiTheme.text, size: CGFloat = 15, selectable: Bool = true) {
        self.text = text
        self.textColor = textColor
        self.size = size
        self.selectable = selectable
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Self.parseSegments(text)) { segment in
                switch segment.kind {
                case let .prose(prose):
                    if let attributed = try? AttributedString(
                        markdown: prose,
                        options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    ) {
                        Text(attributed)
                            .font(.system(size: size))
                            .foregroundStyle(textColor)
                            .lineSpacing(4)
                            .modifier(PsiTextSelectability(selectable: selectable))
                    } else {
                        Text(prose)
                            .font(.system(size: size))
                            .foregroundStyle(textColor)
                            .lineSpacing(4)
                            .modifier(PsiTextSelectability(selectable: selectable))
                    }
                case let .code(language, code):
                    PsiCodeBlockCard(language: language, code: code, selectable: selectable)
                }
            }
        }
    }

    private static func parseSegments(_ input: String) -> [PsiMarkdownSegment] {
        let lines = input.components(separatedBy: "\n")
        var segments: [PsiMarkdownSegment] = []
        var buffer: [String] = []
        var inCode = false
        var language = ""

        for line in lines {
            if line.hasPrefix("```") {
                if inCode {
                    segments.append(.init(kind: .code(language: language, code: buffer.joined(separator: "\n"))))
                    buffer.removeAll()
                    language = ""
                    inCode = false
                } else {
                    let prose = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !prose.isEmpty { segments.append(.init(kind: .prose(prose))) }
                    buffer.removeAll()
                    language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            if inCode {
                segments.append(.init(kind: .code(language: language, code: buffer.joined(separator: "\n"))))
            } else {
                let prose = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !prose.isEmpty { segments.append(.init(kind: .prose(prose))) }
            }
        }
        return segments
    }
}

private struct PsiCodeBlockCard: View {
    let language: String
    let code: String
    let selectable: Bool
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(PsiTheme.muted2)
                Spacer()
                Button {
                    PsiClipboard.copy(code)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.3))
                        copied = false
                    }
                } label: {
                    Text(copied ? "Copied" : "Copy")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PsiTheme.muted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PsiTheme.panel2)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(PsiTheme.text)
                    .modifier(PsiTextSelectability(selectable: selectable))
                    .padding(12)
            }
        }
        .background(PsiTheme.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(PsiTheme.border, lineWidth: 1))
    }
}


private struct PsiTextSelectability: ViewModifier {
    let selectable: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if selectable {
            content.textSelection(.enabled)
        } else {
            content
        }
    }
}
