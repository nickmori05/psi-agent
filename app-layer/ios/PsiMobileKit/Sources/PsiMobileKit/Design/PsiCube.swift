import SwiftUI

/// The Psi cube mark, drawn from the same geometry as Psi Code's activity icon.
public struct PsiCubeShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 48
        let origin = CGPoint(
            x: rect.midX - 24 * scale,
            y: rect.midY - 24 * scale
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        var path = Path()
        path.move(to: point(24, 7))
        path.addLine(to: point(40, 16))
        path.addLine(to: point(40, 32))
        path.addLine(to: point(24, 41))
        path.addLine(to: point(8, 32))
        path.addLine(to: point(8, 16))
        path.closeSubpath()
        return path
    }
}

public struct PsiCubeLinesShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 48
        let origin = CGPoint(
            x: rect.midX - 24 * scale,
            y: rect.midY - 24 * scale
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        var path = Path()
        path.move(to: point(8, 16))
        path.addLine(to: point(24, 25))
        path.addLine(to: point(40, 16))
        path.move(to: point(24, 25))
        path.addLine(to: point(24, 41))
        return path
    }
}

public struct PsiCubeMark: View {
    let size: CGFloat
    let color: Color
    let isSpinning: Bool

    public init(size: CGFloat = 16, color: Color = PsiTheme.accent, isSpinning: Bool = false) {
        self.size = size
        self.color = color
        self.isSpinning = isSpinning
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isSpinning)) { timeline in
            let elapsed = timeline.date.timeIntervalSinceReferenceDate
            let rotation = isSpinning
                ? (elapsed.truncatingRemainder(dividingBy: 1.6) / 1.6) * 360
                : 0
            ZStack {
                PsiCubeShape()
                    .fill(color.opacity(0.16))
                PsiCubeShape()
                    .stroke(color, lineWidth: max(1.4, size * 0.075))
                PsiCubeLinesShape()
                    .stroke(color, lineWidth: max(1.4, size * 0.075))
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(rotation))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct PsiShimmerText: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        TimelineView(.animation) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 2.8) / 2.8
            let center = min(max(phase, 0.16), 0.84)
            Text(text)
                .foregroundStyle(
                    LinearGradient(
                        stops: [
                            .init(color: PsiTheme.muted, location: 0),
                            .init(color: PsiTheme.muted, location: max(0, center - 0.14)),
                            .init(color: PsiTheme.text, location: center),
                            .init(color: PsiTheme.muted, location: min(1, center + 0.14)),
                            .init(color: PsiTheme.muted, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        }
    }
}

public struct PsiWorkingRow: View {
    let label: String
    let showCube: Bool

    public init(label: String = "Working", showCube: Bool = true) {
        self.label = label
        self.showCube = showCube
    }

    public var body: some View {
        HStack(spacing: 8) {
            if showCube {
                PsiCubeMark(size: 14, color: PsiTheme.muted, isSpinning: true)
            }
            PsiShimmerText(label)
                .font(.system(size: 15, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}

public struct PsiTypingDots: View {
    public init() {}

    public var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let wave = sin(time * 5.2 - Double(index) * 0.85)
                    let lift = (wave + 1) * 0.5
                    Circle()
                        .fill(PsiTheme.muted)
                        .frame(width: 6, height: 6)
                        .opacity(0.35 + lift * 0.65)
                        .offset(y: -lift * 3)
                }
            }
        }
        .accessibilityLabel("Working")
    }
}
