import SwiftUI
import PsiCore

private struct PsiOrbShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) * 0.88
        return Path(ellipseIn: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
    }
}

private struct PsiOrganicShape: Shape {
    let baseRadius: Double
    let lobes: Double
    let amplitude: Double
    let phase: Double
    let aspectX: Double
    let aspectY: Double

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let steps = 64
        var path = Path()
        for index in 0...steps {
            let theta = Double(index) / Double(steps) * 2 * .pi
            let radius = side * (baseRadius + amplitude * cos(lobes * theta + phase))
            let point = CGPoint(
                x: center.x + cos(theta) * radius * aspectX,
                y: center.y + sin(theta) * radius * aspectY
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct PsiPebbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side * 0.43
        let steps = 64
        let exponent = 3.2
        let rotation: Double = -0.24
        var path = Path()
        for index in 0...steps {
            let theta = Double(index) / Double(steps) * 2 * .pi
            let cosine = cos(theta)
            let sine = sin(theta)
            let denominator = pow(pow(abs(cosine), exponent) + pow(abs(sine), exponent), 1 / exponent)
            let rawX = (cosine / denominator) * radius
            let rawY = (sine / denominator) * radius
            let x = rawX * cos(rotation) - rawY * sin(rotation)
            let y = rawX * sin(rotation) + rawY * cos(rotation)
            let point = CGPoint(x: center.x + x, y: center.y + y)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct PsiBeanShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let steps = 64
        var path = Path()
        for index in 0...steps {
            let theta = Double(index) / Double(steps) * 2 * .pi
            let radius = side * (0.40 + 0.055 * cos(2 * theta - 0.5) + 0.032 * sin(3 * theta + 0.3))
            let point = CGPoint(
                x: center.x + cos(theta) * radius * 1.07,
                y: center.y + sin(theta) * radius * 0.90
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct PsiMascotSilhouette: Shape {
    let shape: MascotShape

    func path(in rect: CGRect) -> Path {
        switch shape {
        case .orb:
            return PsiOrbShape().path(in: rect)
        case .hexBlob:
            return PsiOrganicShape(baseRadius: 0.44, lobes: 6, amplitude: 0.045, phase: -0.35, aspectX: 1.0, aspectY: 0.96).path(in: rect)
        case .starBlob:
            return PsiOrganicShape(baseRadius: 0.40, lobes: 5, amplitude: 0.095, phase: -0.45, aspectX: 1.02, aspectY: 1.0).path(in: rect)
        case .cloudBlob:
            return PsiOrganicShape(baseRadius: 0.41, lobes: 4, amplitude: 0.075, phase: 0.42, aspectX: 1.02, aspectY: 0.98).path(in: rect)
        case .pebbleBlob:
            return PsiPebbleShape().path(in: rect)
        case .beanBlob:
            return PsiBeanShape().path(in: rect)
        }
    }
}

/// The Grok-family bot mascot with the Psi Code palette.
public struct PsiMascotView: View {
    let shape: MascotShape
    let color: PsiColor
    let size: CGFloat
    let isWorking: Bool

    public init(shape: MascotShape, color: PsiColor, size: CGFloat = 28, isWorking: Bool = false) {
        self.shape = shape
        self.color = color
        self.size = size
        self.isWorking = isWorking
    }

    public var body: some View {
        ZStack {
            PsiMascotSilhouette(shape: shape)
                .fill(Color(rgb: color))
            HStack(spacing: size * 0.105) {
                Capsule().fill(Color(hex: 0x0F0F0F)).frame(width: max(1.6, size * 0.095), height: max(3.6, size * 0.23))
                Capsule().fill(Color(hex: 0x0F0F0F)).frame(width: max(1.6, size * 0.095), height: max(3.6, size * 0.23))
            }
            .rotationEffect(.degrees(eyeTilt))
            .offset(x: size * 0.085, y: -size * 0.03)
        }
        .frame(width: size, height: size)
        .scaleEffect(isWorking ? 1.035 : 1)
        .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: isWorking)
        .accessibilityHidden(true)
    }

    private var eyeTilt: Double {
        switch shape {
        case .orb: -10
        case .hexBlob: -14
        case .starBlob: -8
        case .cloudBlob: -10
        case .pebbleBlob: -14
        case .beanBlob: -12
        }
    }
}
