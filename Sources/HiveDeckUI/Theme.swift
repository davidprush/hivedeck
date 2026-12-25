import SwiftUI
import AppKit

/// The theme choice shown in Settings, Appearance. System is the default and follows macOS.
public enum HiveDeckThemeMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light
    case huddy
    case slate

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System (default)"
        case .dark: return "Dark"
        case .light: return "Light"
        case .huddy: return "HUDdy"
        case .slate: return "HUDdy Slate"
        }
    }

    public var detail: String {
        switch self {
        case .system: return "Follows macOS"
        case .dark: return "macOS dark appearance"
        case .light: return "macOS light appearance"
        case .huddy: return "Navy HUD"
        case .slate: return "Slate grey HUD"
        }
    }

    /// The look that is drawn. System resolves only to the new Dark or Light.
    public func look(systemIsDark: Bool) -> HiveDeckLook {
        switch self {
        case .system: return systemIsDark ? .dark : .light
        case .dark: return .dark
        case .light: return .light
        case .huddy: return .huddy
        case .slate: return .slate
        }
    }
}

public enum HiveDeckLook: String, Sendable {
    case dark, light, huddy, slate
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

    /// True for the new Dark and Light looks (system type, hairlines, native vibrancy); false for the HUD looks.
    public var isNative = false
    /// Opaque window color. `bg` is the same color, translucent over the vibrancy material in the native looks.
    public var windowColor: Color

    var mono: Font.Design { isNative ? .default : .monospaced }
    var hairline: CGFloat { isNative ? 0.5 : 1 }
    func radius(_ hud: CGFloat) -> CGFloat { isNative ? 10 : hud }
    func badgeRadius(_ hud: CGFloat) -> CGFloat { isNative ? 10 : hud }
    func tracking(_ hud: CGFloat) -> CGFloat { isNative ? 0 : hud }

    /// HUD chrome labels stay uppercase; the native looks show the same words in sentence case.
    func label(_ text: String) -> String {
        guard isNative else { return text }
        let fixed = [
            "MLX": "MLX", "GPU": "GPU", "KV": "KV", "TLS": "TLS", "TB": "TB", "HUDS": "HUDs", "METAL": "Metal",
            "METAL/IOKIT": "Metal/IOKit", "IOKIT": "IOKit", "MACH": "Mach", "WI-FI": "Wi-Fi", "MAC": "Mac", "MACS": "Macs",
            "OWNER": "Owner", "DOCTOR": "Doctor", "WITNESS": "Witness"
        ]
        return text.split(separator: " ", omittingEmptySubsequences: false).enumerated().map { index, word in
            fixed[word.uppercased()] ?? (index == 0 ? word.capitalized : word.lowercased())
        }.joined(separator: " ")
    }

    public static func forLook(_ look: HiveDeckLook) -> HiveDeckPalette {
        switch look {
        case .dark:
            return HiveDeckPalette(
                bg: Color(hex: 0x1e1e1e, alpha: 0.45),
                surface: Color(hex: 0xffffff, alpha: 0.07),
                card: Color(hex: 0xffffff, alpha: 0.06),
                cardHover: Color(hex: 0xffffff, alpha: 0.12),
                border: Color(hex: 0xffffff, alpha: 0.14),
                borderStrong: Color(hex: 0x7c7c80),
                textPrimary: Color(hex: 0xf5f5f7),
                textSecondary: Color(hex: 0xc7c7cc),
                textMuted: Color(hex: 0xa1a1a6),
                blue: Color(hex: 0x0a84ff),
                green: Color(hex: 0x30d158),
                amber: Color(hex: 0xffd60a),
                red: Color(hex: 0xff6961),
                purple: Color(hex: 0xbf5af2),
                teal: Color(hex: 0x40a9c9),
                cyan: Color(hex: 0x64d2ff),
                isNative: true,
                windowColor: Color(hex: 0x1e1e1e)
            )
        case .light:
            return HiveDeckPalette(
                bg: Color(hex: 0xf5f5f7, alpha: 0.42),
                surface: Color(hex: 0xffffff, alpha: 0.55),
                card: Color(hex: 0xffffff, alpha: 0.55),
                cardHover: Color(hex: 0xffffff, alpha: 0.85),
                border: Color(hex: 0x000000, alpha: 0.13),
                borderStrong: Color(hex: 0x7c7c80),
                textPrimary: Color(hex: 0x1d1d1f),
                textSecondary: Color(hex: 0x3f3f43),
                textMuted: Color(hex: 0x5c5c61),
                blue: Color(hex: 0x007aff),
                green: Color(hex: 0x1d7a33),
                amber: Color(hex: 0x8f5000),
                red: Color(hex: 0xd70015),
                purple: Color(hex: 0x8944ab),
                teal: Color(hex: 0x0b7285),
                cyan: Color(hex: 0x0091c2),
                isNative: true,
                windowColor: Color(hex: 0xf5f5f7)
            )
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
                cyan: Color(hex: 0x56d4dd),
                windowColor: Color(hex: 0x0d1117)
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
                cyan: Color(hex: 0x22d3ee),
                windowColor: Color(hex: 0x080d14)
            )
        }
    }
}

/// Window background: native behind-window vibrancy for the new Dark and Light looks, the solid page color for the HUD looks.
public struct WindowBackdrop: View {
    let palette: HiveDeckPalette

    public init(palette: HiveDeckPalette) {
        self.palette = palette
    }

    public var body: some View {
        ZStack {
            if palette.isNative { VibrancyView() }
            palette.bg
            WindowTranslucency(native: palette.isNative)
        }
        .ignoresSafeArea()
    }
}

private struct VibrancyView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Lets the material show through this view's window while a native look is drawn, and puts the window back for the HUD looks.
private struct WindowTranslucency: NSViewRepresentable {
    let native: Bool

    func makeNSView(context: Context) -> WindowView { WindowView() }

    func updateNSView(_ view: WindowView, context: Context) {
        view.native = native
        view.apply()
    }

    final class WindowView: NSView {
        var native = false
        private var original: (opaque: Bool, color: NSColor?)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            // A sheet already draws its own material.
            guard let window, !window.isSheet else { return }
            if native {
                if original == nil {
                    original = (window.isOpaque, window.backgroundColor)
                }
                window.isOpaque = false
                window.backgroundColor = .clear
            } else if let original {
                window.isOpaque = original.opaque
                window.backgroundColor = original.color
                self.original = nil
            }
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
