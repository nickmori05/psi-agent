import AppKit
import SwiftUI
import PsiCore

// MARK: - Organic Blob Mascot Shapes (matching the Grok Bot icon family)

struct OrbMascotShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) * 0.88
        let circleRect = CGRect(
            x: rect.midX - side / 2,
            y: rect.midY - side / 2,
            width: side,
            height: side
        )
        return Path(ellipseIn: circleRect)
    }
}

struct HexBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        polarOrganicPath(
            in: rect,
            baseRadius: 0.44,
            lobes: 6,
            amplitude: 0.045,
            phase: -0.35,
            aspectX: 1.0,
            aspectY: 0.96
        )
    }
}

struct StarBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        polarOrganicPath(
            in: rect,
            baseRadius: 0.40,
            lobes: 5,
            amplitude: 0.095,
            phase: -0.45,
            aspectX: 1.02,
            aspectY: 1.0
        )
    }
}

struct CloudBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        polarOrganicPath(
            in: rect,
            baseRadius: 0.41,
            lobes: 4,
            amplitude: 0.075,
            phase: 0.42,
            aspectX: 1.02,
            aspectY: 0.98
        )
    }
}

struct PebbleBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side * 0.43
        let steps = 64
        let exponent = 3.2
        let rotation: Double = -0.24

        var path = Path()
        for i in 0...steps {
            let theta = Double(i) / Double(steps) * 2.0 * .pi
            let c = cos(theta)
            let s = sin(theta)
            let denom = pow(pow(abs(c), exponent) + pow(abs(s), exponent), 1.0 / exponent)
            let rawX = (c / denom) * radius
            let rawY = (s / denom) * radius

            let rx = rawX * cos(rotation) - rawY * sin(rotation)
            let ry = rawX * sin(rotation) + rawY * cos(rotation)
            let pt = CGPoint(x: center.x + rx, y: center.y + ry)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

struct BeanBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let steps = 64

        var path = Path()
        for i in 0...steps {
            let theta = Double(i) / Double(steps) * 2.0 * .pi
            let r = side * (
                0.40
                + 0.055 * cos(2 * theta - 0.5)
                + 0.032 * sin(3 * theta + 0.3)
            )
            let pt = CGPoint(
                x: center.x + cos(theta) * r * 1.07,
                y: center.y + sin(theta) * r * 0.90
            )
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

private func polarOrganicPath(
    in rect: CGRect,
    baseRadius: Double,
    lobes: Double,
    amplitude: Double,
    phase: Double,
    aspectX: Double,
    aspectY: Double
) -> Path {
    let side = min(rect.width, rect.height)
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let steps = 64

    var path = Path()
    for i in 0...steps {
        let theta = Double(i) / Double(steps) * 2.0 * .pi
        let r = side * (baseRadius + amplitude * cos(lobes * theta + phase))
        let pt = CGPoint(
            x: center.x + cos(theta) * r * aspectX,
            y: center.y + sin(theta) * r * aspectY
        )
        if i == 0 {
            path.move(to: pt)
        } else {
            path.addLine(to: pt)
        }
    }
    path.closeSubpath()
    return path
}

// MARK: - MascotView

struct MascotView: View {
    let shape: MascotShape
    let color: PsiColor
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            silhouette
                .fill(Color(rgb: color))

            // Signature twin vertical capsule eyes offset slightly upper-right
            HStack(spacing: size * 0.105) {
                Capsule()
                    .fill(Color(hex: 0x0F0F0F))
                    .frame(width: max(1.6, size * 0.095), height: max(3.6, size * 0.23))
                Capsule()
                    .fill(Color(hex: 0x0F0F0F))
                    .frame(width: max(1.6, size * 0.095), height: max(3.6, size * 0.23))
            }
            .rotationEffect(.degrees(eyeTiltDegrees))
            .offset(x: size * 0.085, y: -size * 0.03)
        }
        .frame(width: size, height: size)
    }

    private var eyeTiltDegrees: Double {
        switch shape {
        case .orb: -10
        case .hexBlob: -14
        case .starBlob: -8
        case .cloudBlob: -10
        case .pebbleBlob: -14
        case .beanBlob: -12
        }
    }

    private var silhouette: AnyShape {
        switch shape {
        case .orb: AnyShape(OrbMascotShape())
        case .hexBlob: AnyShape(HexBlobShape())
        case .starBlob: AnyShape(StarBlobShape())
        case .cloudBlob: AnyShape(CloudBlobShape())
        case .pebbleBlob: AnyShape(PebbleBlobShape())
        case .beanBlob: AnyShape(BeanBlobShape())
        }
    }
}

// MARK: - Unified Bot Avatar View (Mascot, SF Symbol Icon, or Custom Image)

struct BotAvatarView: View {
    let shape: MascotShape
    let color: PsiColor
    let symbolName: String?
    let customLogoData: Data?
    var size: CGFloat = 28

    init(bot: Bot, size: CGFloat = 28) {
        self.shape = bot.shape
        self.color = bot.color
        self.symbolName = bot.symbolName
        self.customLogoData = bot.customLogoData
        self.size = size
    }

    init(
        shape: MascotShape,
        color: PsiColor,
        symbolName: String? = nil,
        customLogoData: Data? = nil,
        size: CGFloat = 28
    ) {
        self.shape = shape
        self.color = color
        self.symbolName = symbolName
        self.customLogoData = customLogoData
        self.size = size
    }

    var body: some View {
        if let customLogoData, let nsImage = NSImage(data: customLogoData) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else if let symbolName, !symbolName.isEmpty {
            ZStack {
                Circle()
                    .fill(Color(rgb: color))
                Image(systemName: symbolName)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(isLightBackground ? Color(hex: 0x111111) : Color.white)
            }
            .frame(width: size, height: size)
        } else {
            MascotView(shape: shape, color: color, size: size)
        }
    }

    private var isLightBackground: Bool {
        let luminance = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b
        return luminance > 0.65
    }
}

