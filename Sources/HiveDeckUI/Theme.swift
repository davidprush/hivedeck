import SwiftUI

public enum HiveDeckThemeMode: String, CaseIterable, Identifiable, Sendable {
    case huddy = "HUDdy"
    case slate = "SLATE"

    public var id: String { rawValue }
}

public struct HiveDeckPalette: Sendable {
    public let bg: Color
    public let surface: Color
    public let card: Color
    public let cardHover: Color
    public let border: Color
    public let borderStrong: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let blue: Color
    public let green: Color
    public let amber: Color
    public let red: Color
    public let purple: Color
    public let teal: Color
    public let cyan: Color

    public static func forMode(_ mode: HiveDeckThemeMode) -> HiveDeckPalette {
        switch mode {
        case .slate:
            return HiveDeckPalette(
                bg: Color(hex: 0x0d1117),
                surface: Color(hex: 0x11161e),
                card: Color(hex: 0x161b22),
                cardHover: Color(hex: 0x1c232d),
                border: Color(hex: 0x30363d),
                borderStrong: Color(hex: 0x484f58),
                textPrimary: Color(hex: 0xe6edf3),
                textSecondary: Color(hex: 0x9da7b3),
                textMuted: Color(hex: 0x6e7681),
                blue: Color(hex: 0x4493f8),
                green: Color(hex: 0x3fb950),
                amber: Color(hex: 0xd29922),
                red: Color(hex: 0xf85149),
                purple: Color(hex: 0xbc8cff),
                teal: Color(hex: 0x2dd4bf),
                cyan: Color(hex: 0x56d4dd)
            )
        case .huddy:
            return HiveDeckPalette(
                bg: Color(hex: 0x080d14),
                surface: Color(hex: 0x0c1420),
                card: Color(hex: 0x101c2c),
                cardHover: Color(hex: 0x16263b),
                border: Color(hex: 0x1e3a5f),
                borderStrong: Color(hex: 0x2b5282),
                textPrimary: Color(hex: 0xebf5ff),
                textSecondary: Color(hex: 0x8fb5d9),
                textMuted: Color(hex: 0x5b7c9e),
                blue: Color(hex: 0x38bdf8),
                green: Color(hex: 0x34d399),
                amber: Color(hex: 0xfbbf24),
                red: Color(hex: 0xfb7185),
                purple: Color(hex: 0xc084fc),
                teal: Color(hex: 0x2dd4bf),
                cyan: Color(hex: 0x22d3ee)
            )
        }
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
