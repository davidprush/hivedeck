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
        case .system: return "System"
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

    /// The look that is drawn. System resolves only to the native Dark or Light.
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
    public let bar: Color
    public let side: Color
    public let surface: Color
    public let card: Color
    public let cardHover: Color
    public let field: Color
    public let border: Color
    public let borderStrong: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let blue: Color
    public let onPrimary: Color
    public let green: Color
    public let amber: Color
    public let red: Color
    public let purple: Color
    public let teal: Color
    public let cyan: Color

    /// True for the native Dark and Light looks (system type, hairlines, four-surface vibrancy); false for the HUD looks.
    public var isNative: Bool = false
    public var isDark: Bool = true
    /// Opaque window tint color (Scintora 1.2.1 window token).
    public var windowColor: Color

    public var mono: Font.Design { isNative ? .default : .monospaced }
    public var hairline: CGFloat { isNative ? 0.5 : 1 }
    public var panelRadius: CGFloat { isNative ? 12 : 10 }
    public var controlRadius: CGFloat { isNative ? 7 : 6 }

    public func radius(_ hud: CGFloat) -> CGFloat { isNative ? 12 : hud }
    public func badgeRadius(_ hud: CGFloat) -> CGFloat { isNative ? 10 : hud }
    public func tracking(_ hud: CGFloat) -> CGFloat { isNative ? 0 : hud }

    /// Controls on a panel let its material show through (Scintora Material.swift).
    public var knob: Color { isNative ? .white.opacity(isDark ? 0.09 : 0.75) : field }
    public var well: Color { isNative ? .white.opacity(isDark ? 0.08 : 0.80) : field }
    public var track: Color { isNative ? (isDark ? .white.opacity(0.07) : .black.opacity(0.055)) : field }

    /// Four-surface behind-window blur specs matching ScintoraUI/Material.swift:28-32.
    public func glassSpec(for surface: SuiteSurface) -> (material: NSVisualEffectView.Material, tint: Color, amount: Double) {
        switch surface {
        case .window: return (.underWindowBackground, windowColor, isDark ? 0.55 : 0.45)
        case .bar:    return (.titlebar, bar, 0.35)
        case .side:   return (.sidebar, side, 0.20)
        case .panel:  return (.popover, card, isDark ? 0.35 : 0.45)
        }
    }

    public func solidSurface(for surface: SuiteSurface) -> Color {
        switch surface {
        case .window: return windowColor
        case .bar:    return bar
        case .side:   return side
        case .panel:  return card
        }
    }

    /// HUD chrome labels stay uppercase; the native looks show the same words in sentence case.
    public func label(_ text: String) -> String {
        guard isNative else { return text }
        return Self.sentenceCaseLabel(text)
    }

    private static let preservedLabelTerms: [String: String] = {
        var terms: [String: String] = [
            "HUDS": "HUDs", "METAL": "Metal", "METAL/IOKIT": "Metal/IOKit", "IOKIT": "IOKit", "MACH": "Mach",
            "WI-FI": "Wi-Fi", "MAC": "Mac", "MACS": "Macs", "OWNER": "Owner", "DOCTOR": "Doctor",
            "WITNESS": "Witness", "TOK/S": "tok/s", "HIVEDECK": "HiveDeck",
            "NEURALSPLICE-INSPIRED": "NeuralSplice-inspired", "RUN_CMD": "run_cmd",
            "TAILSCALE": "Tailscale", "OPENAI": "OpenAI", "SEARXNG": "SearXNG", "HUGGING FACE": "Hugging Face", "DEC": "Dec"
        ]
        for acronym in [
            "MLX", "GPU", "GPUS", "CPU", "CPUS", "KV", "TLS", "TB", "TB4", "TB5", "API", "APIS", "MCP",
            "VRAM", "RAM", "RDMA", "CLI", "HTTP", "HTTPS", "TCP", "UDP", "RTT", "GB", "MB", "KB",
            "HF", "HUD", "IP", "LAN", "SSH", "ID", "IDS", "URL", "JSON", "RPC", "TTFT", "MIT",
            "HTML", "RAG", "MOE", "SHA", "SSL", "DNS", "SSD", "AI", "LLM", "TS", "IO", "SSE",
            "MXFP4", "JACCL", "ANE", "SDK", "UI", "OS", "USB", "FPS", "GGUF"
        ] {
            terms[acronym] = acronym
        }
        terms["GPUS"] = "GPUs"
        terms["CPUS"] = "CPUs"
        terms["APIS"] = "APIs"
        terms["MOE"] = "MoE"
        return terms
    }()

    private static let labelTermPattern: NSRegularExpression = {
        let keys = preservedLabelTerms.keys.sorted {
            $0.count == $1.count ? $0 < $1 : $0.count > $1.count
        }
        let alternatives = keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        // Match terms surrounded by punctuation or hyphens, without changing parts of ordinary words.
        let pattern = "(?i)(?<![A-Za-z_])(?:" + alternatives + ")(?![A-Za-z_])|[0-9]+[bB](?![A-Za-z])"
        return try! NSRegularExpression(pattern: pattern)
    }()

    static func sentenceCaseLabel(_ text: String) -> String {
        let ns = text as NSString
        let matches = labelTermPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result = ""
        var cursor = 0

        func appendPlain(_ plain: String) {
            guard !plain.isEmpty else { return }
            var part = plain.lowercased()
            if result.isEmpty {
                // Capitalize the first letter of the first word only.
                let firstEnd = part.firstIndex(of: " ") ?? part.endIndex
                let first = String(part[..<firstEnd])
                if let letter = first.firstIndex(where: { $0.isLetter }) {
                    let next = first.index(after: letter)
                    let capped = String(first[..<letter]) + first[letter].uppercased() + String(first[next...])
                    part = capped + String(part[firstEnd...])
                }
            }
            result += part
        }

        for match in matches {
            let range = match.range
            appendPlain(ns.substring(with: NSRange(location: cursor, length: range.location - cursor)))
            let token = ns.substring(with: range)
            if let kept = preservedLabelTerms[token.uppercased()] {
                result += kept
            } else {
                result += token.uppercased() // Model parameter counts, such as 4B and 70B.
            }
            cursor = range.location + range.length
        }
        appendPlain(ns.substring(from: cursor))
        return result
    }

    /// Display-only conversion for dynamic values; already mixed-case names and identifiers stay intact.
    public func displayLabel(_ text: String) -> String {
        guard isNative, text.rangeOfCharacter(from: .letters) != nil, text == text.uppercased() else { return text }
        return label(text)
    }

    public static func forLook(_ look: HiveDeckLook) -> HiveDeckPalette {
        switch look {
        case .dark:
            // Exact Scintora 1.2.1 Dark tokens
            return HiveDeckPalette(
                bg: Color(hex: 0x1e1e1e, alpha: 0.55),
                bar: Color(hex: 0x222224),
                side: Color(hex: 0x1a1a1c),
                surface: Color(.sRGB, white: 1.0, opacity: 0.07),
                card: Color(hex: 0x28282b),
                cardHover: Color(.sRGB, white: 1.0, opacity: 0.12),
                field: Color(hex: 0x141416),
                border: Color(.sRGB, white: 1.0, opacity: 0.13),
                borderStrong: Color(.sRGB, white: 1.0, opacity: 0.22),
                textPrimary: Color(hex: 0xf5f5f7),
                textSecondary: Color(hex: 0xc7c7cc),
                textMuted: Color(hex: 0x98989d),
                blue: Color(hex: 0x0a84ff),
                onPrimary: Color(hex: 0xffffff),
                green: Color(hex: 0x30d158),
                amber: Color(hex: 0xffd60a),
                red: Color(hex: 0xff6961),
                purple: Color(hex: 0xbf5af2),
                teal: Color(hex: 0x40a9c9),
                cyan: Color(hex: 0x64d2ff),
                isNative: true,
                isDark: true,
                windowColor: Color(hex: 0x1e1e1e)
            )
        case .light:
            // Exact Scintora 1.2.1 Light tokens
            return HiveDeckPalette(
                bg: Color(hex: 0xf5f5f7, alpha: 0.45),
                bar: Color(hex: 0xf0f0f2),
                side: Color(hex: 0xeaeae9),
                surface: Color(.sRGB, white: 1.0, opacity: 0.55),
                card: Color(hex: 0xffffff),
                cardHover: Color(.sRGB, white: 1.0, opacity: 0.85),
                field: Color(hex: 0xffffff),
                border: Color(.sRGB, white: 0.0, opacity: 0.11),
                borderStrong: Color(.sRGB, white: 0.0, opacity: 0.18),
                textPrimary: Color(hex: 0x1d1d1f),
                textSecondary: Color(hex: 0x3f3f43),
                textMuted: Color(hex: 0x6e6e73),
                blue: Color(hex: 0x007aff),
                onPrimary: Color(hex: 0xffffff),
                green: Color(hex: 0x1d7a33),
                amber: Color(hex: 0x8f5000),
                red: Color(hex: 0xd70015),
                purple: Color(hex: 0x8944ab),
                teal: Color(hex: 0x0b7285),
                cyan: Color(hex: 0x0091c2),
                isNative: true,
                isDark: false,
                windowColor: Color(hex: 0xf5f5f7)
            )
        case .slate:
            // Exact Scintora 1.2.1 HUDdy Slate tokens
            return HiveDeckPalette(
                bg: Color(hex: 0x0d1117),
                bar: Color(hex: 0x11161e),
                side: Color(hex: 0x12161d),
                surface: Color(hex: 0x11161e),
                card: Color(hex: 0x161b22),
                cardHover: Color(hex: 0x1c232d),
                field: Color(hex: 0x11161e),
                border: Color(hex: 0x30363d),
                borderStrong: Color(hex: 0x484f58),
                textPrimary: Color(hex: 0xe6edf3),
                textSecondary: Color(hex: 0xa9b3bf),
                textMuted: Color(hex: 0x8d96a1),
                blue: Color(hex: 0x4493f8),
                onPrimary: Color(hex: 0xffffff),
                green: Color(hex: 0x3fb950),
                amber: Color(hex: 0xd29922),
                red: Color(hex: 0xf85149),
                purple: Color(hex: 0xbc8cff),
                teal: Color(hex: 0x2dd4bf),
                cyan: Color(hex: 0x56d4dd),
                isNative: false,
                isDark: true,
                windowColor: Color(hex: 0x0d1117)
            )
        case .huddy:
            // Exact Scintora 1.2.1 HUDdy tokens
            return HiveDeckPalette(
                bg: Color(hex: 0x070d16),
                bar: Color(hex: 0x0a1420),
                side: Color(hex: 0x0b1422),
                surface: Color(hex: 0x0b1523),
                card: Color(hex: 0x0f1c2e),
                cardHover: Color(hex: 0x16263b),
                field: Color(hex: 0x0b1523),
                border: Color(hex: 0x1e3a5f),
                borderStrong: Color(hex: 0x2d5a8e),
                textPrimary: Color(hex: 0xebf5ff),
                textSecondary: Color(hex: 0x9dc0e0),
                textMuted: Color(hex: 0x7fa3c7),
                blue: Color(hex: 0x38bdf8),
                onPrimary: Color(hex: 0x04121f),
                green: Color(hex: 0x34d399),
                amber: Color(hex: 0xfbbf24),
                red: Color(hex: 0xfb7185),
                purple: Color(hex: 0xc084fc),
                teal: Color(hex: 0x2dd4bf),
                cyan: Color(hex: 0x22d3ee),
                isNative: false,
                isDark: true,
                windowColor: Color(hex: 0x070d16)
            )
        }
    }
}

/// Window background: Scintora's behind-window .underWindowBackground material for native Dark/Light,
/// solid page color for HUDdy / HUDdy Slate.
public struct WindowBackdrop: View {
    let palette: HiveDeckPalette

    public init(palette: HiveDeckPalette) {
        self.palette = palette
    }

    public var body: some View {
        SuiteBacking(.window)
            .environment(\.suitePalette, palette)
            .background(SuiteWindowLook(dark: palette.isDark, native: palette.isNative))
            .ignoresSafeArea()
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
