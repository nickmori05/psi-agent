import Foundation

public enum MascotShape: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case orb
    case hexBlob
    case starBlob
    case cloudBlob
    case pebbleBlob
    case beanBlob

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .orb: "Orb"
        case .hexBlob: "Hex"
        case .starBlob: "Star"
        case .cloudBlob: "Cloud"
        case .pebbleBlob: "Pebble"
        case .beanBlob: "Bean"
        }
    }
}

public struct PsiColor: Codable, Equatable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    public static let swatches: [PsiColor] = [
        PsiColor(hex: 0x1D9BF0),
        PsiColor(hex: 0xEE3B3B),
        PsiColor(hex: 0x22C55E),
        PsiColor(hex: 0xA855F7)
    ]
}

public struct Bot: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var tagline: String
    public var shape: MascotShape
    public var color: PsiColor
    public var symbolName: String?
    public var customLogoData: Data?
    public var systemPrompt: String
    public var modelOverride: String?
    public var isDefault: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        tagline: String,
        shape: MascotShape,
        color: PsiColor,
        symbolName: String? = nil,
        customLogoData: Data? = nil,
        systemPrompt: String,
        modelOverride: String? = nil,
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.shape = shape
        self.color = color
        self.symbolName = symbolName
        self.customLogoData = customLogoData
        self.systemPrompt = systemPrompt
        self.modelOverride = modelOverride
        self.isDefault = isDefault
    }

    public static let retiredDefaultIDs: Set<UUID> = [
        UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
        UUID(uuidString: "00000000-0000-4000-8000-000000000003")!,
        UUID(uuidString: "00000000-0000-4000-8000-000000000004")!,
        UUID(uuidString: "00000000-0000-4000-8000-000000000005")!,
        UUID(uuidString: "00000000-0000-4000-8000-000000000006")!
    ]

    public static let defaults: [Bot] = [
        Bot(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            name: "Psi",
            tagline: "Your personal AI companion",
            shape: .orb,
            color: PsiColor(hex: 0x1D9BF0),
            systemPrompt: "You are Psi, a fast, thoughtful, and direct personal AI assistant.",
            isDefault: true
        )
    ]
}
