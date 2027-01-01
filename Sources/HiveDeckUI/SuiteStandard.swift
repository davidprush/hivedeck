import SwiftUI
import AppKit

/// Scintora 1.2.1 interface standard components (matching ScintoraUI/Material.swift faab01e).
public enum SuiteSurface: Sendable { case window, bar, side, panel }

/// Behind-window NSVisualEffectView matching ScintoraUI/Material.swift:7-17.
public struct SuiteGlass: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let dark: Bool
    public let awake: Bool

    public init(material: NSVisualEffectView.Material, dark: Bool, awake: Bool = false) {
        self.material = material
        self.dark = dark
        self.awake = awake
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        updateNSView(v, context: context)
        return v
    }

    public func updateNSView(_ v: NSVisualEffectView, context: Context) {
        if v.material != material { v.material = material }
        let wantState: NSVisualEffectView.State = awake ? .active : .followsWindowActiveState
        if v.state != wantState { v.state = wantState }
        let wantName: NSAppearance.Name = dark ? .darkAqua : .aqua
        if v.appearance?.name != wantName { v.appearance = NSAppearance(named: wantName) }
    }
}

public extension EnvironmentValues {
    @Entry var suitePalette: HiveDeckPalette = HiveDeckPalette.forLook(.dark)
    @Entry var suiteAwake: Bool = false
}

/// Four-surface blurred backing matching ScintoraUI/Material.swift:27-32 and 41-49.
/// HUDdy and HUDdy Slate remain solid by design.
public struct SuiteBacking: View {
    @Environment(\.suitePalette) private var p
    @Environment(\.suiteAwake) private var awake
    public let surface: SuiteSurface

    public init(_ surface: SuiteSurface) {
        self.surface = surface
    }

    public var body: some View {
        if p.isNative {
            let g = p.glassSpec(for: surface)
            ZStack {
                SuiteGlass(material: g.material, dark: p.isDark, awake: awake)
                g.tint.opacity(g.amount)
            }
            .accessibilityHidden(true)
        } else {
            p.solidSurface(for: surface)
        }
    }
}

/// Sets the hosting NSWindow's appearance and transparency to match ScintoraUI/Material.swift:51-56
/// and ScintoraUI/AppDelegate.swift:80 (isOpaque = false, backgroundColor = .clear).
public struct SuiteWindowLook: NSViewRepresentable {
    public let dark: Bool
    public let native: Bool

    public init(dark: Bool, native: Bool) {
        self.dark = dark
        self.native = native
    }

    public final class Probe: NSView {
        var dark = true { didSet { apply() } }
        var native = true { didSet { apply() } }
        public override func viewDidMoveToWindow() { apply() }
        func apply() {
            guard let w = window else { return }
            let want: NSAppearance.Name = dark ? .darkAqua : .aqua
            if w.appearance?.name != want { w.appearance = NSAppearance(named: want) }
            if !w.isSheet {
                if native {
                    if w.isOpaque { w.isOpaque = false }
                    if w.backgroundColor != .clear { w.backgroundColor = .clear }
                } else {
                    if !w.isOpaque { w.isOpaque = true }
                }
            }
        }
    }

    public func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.dark = dark
        v.native = native
        return v
    }

    public func updateNSView(_ v: Probe, context: Context) {
        if v.dark != dark { v.dark = dark }
        if v.native != native { v.native = native }
    }
}

/// HUD corner brackets for HUDdy / HUDdy Slate panels (ScintoraUI/Material.swift:58-64).
public struct SuiteCorners: Shape {
    public init() {}
    public func path(in r: CGRect) -> Path {
        var p = Path()
        for (x, sx) in [(r.minX, 1.0), (r.maxX, -1.0)] {
            for (y, sy) in [(r.minY, 1.0), (r.maxY, -1.0)] {
                p.addRect(CGRect(x: min(x, x + 14 * sx), y: min(y, y + 2 * sy), width: 14, height: 2))
                p.addRect(CGRect(x: min(x, x + 2 * sx), y: min(y, y + 14 * sy), width: 2, height: 14))
            }
        }
        return p
    }
}

/// Scintora Push button style (24 pt tall, 11.5 pt semibold, 7 pt control corner).
public struct SuitePush: ButtonStyle {
    @Environment(\.suitePalette) private var p
    @Environment(\.isEnabled) private var enabled
    public var strong: Bool
    public var bad: Bool
    public var wide: Bool
    public var compact: Bool

    public init(strong: Bool = false, bad: Bool = false, wide: Bool = false, compact: Bool = false) {
        self.strong = strong
        self.bad = bad
        self.wide = wide
        self.compact = compact
    }

    public func makeBody(configuration c: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: p.controlRadius)
        c.label
            .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold, design: p.mono))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(strong ? p.onPrimary : (bad ? p.red : p.textPrimary))
            .padding(.horizontal, compact ? 8 : 11)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: compact ? 22 : 24)
            .background(strong ? p.blue : p.knob, in: shape)
            .overlay(shape.strokeBorder(strong ? Color.clear : p.border, lineWidth: p.hairline))
            .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(shape)
    }
}

/// Scintora Chip badge (10 pt semibold, 10 pt native / 3 pt HUD corner, hairline stroke).
public struct SuiteChip: View {
    @Environment(\.suitePalette) private var p
    public let text: String
    public let tone: Color
    public let compact: Bool

    public init(_ text: String, _ tone: Color, compact: Bool = false) {
        self.text = text
        self.tone = tone
        self.compact = compact
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: p.isNative ? 10 : 3)
        Text(p.isNative ? text.suiteTitle : text)
            .font(.system(size: compact ? 9 : 10, weight: .semibold, design: p.mono))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(tone)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2 : 3)
            .background(tone.opacity(p.isDark ? 0.13 : 0.08), in: shape)
            .overlay(shape.strokeBorder(tone.opacity(0.45), lineWidth: p.hairline))
    }
}

/// Scintora Panel container (33 pt header, sentence-case title in Dark/Light, SuiteBacking(.panel), 12 pt corner).
public struct SuitePanel<Content: View>: View {
    @Environment(\.suitePalette) private var p
    let title: String
    let note: String
    @ViewBuilder let content: Content

    public init(_ title: String, _ note: String = "", @ViewBuilder _ content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: p.panelRadius)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(p.isNative ? title.suiteTitle : title.uppercased())
                    .font(p.isNative ? .system(size: 12.5, weight: .semibold) : .system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(p.isNative ? p.textSecondary : p.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 33)
            p.border.frame(height: p.hairline)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SuiteBacking(.panel))
        .clipShape(shape)
        .overlay(shape.strokeBorder(p.border, lineWidth: p.hairline))
        .overlay { if !p.isNative { SuiteCorners().fill(p.blue).allowsHitTesting(false) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Scintora Row (12.5 pt label, 11 pt muted note, right-aligned control, min height 32 pt, bottom hairline).
public struct SuiteRow<Control: View>: View {
    @Environment(\.suitePalette) private var p
    let name: String
    let note: String
    let divider: Bool
    let compact: Bool
    @ViewBuilder let control: Control

    public init(_ name: String, _ note: String = "", divider: Bool = true, compact: Bool = false, @ViewBuilder control: () -> Control) {
        self.name = name
        self.note = note
        self.divider = divider
        self.compact = compact
        self.control = control()
    }

    public var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: compact ? 11 : 12.5))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: compact ? 9.5 : 11))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control
                .font(.system(size: compact ? 11 : 12))
                .foregroundStyle(p.textSecondary)
        }
        .padding(.vertical, compact ? 2 : 4)
        .frame(minHeight: compact ? 26 : 32)
        .overlay(alignment: .bottom) {
            if divider { p.border.opacity(0.65).frame(height: p.hairline) }
        }
    }
}

/// Scintora Switch (mini toggle switch inside a SuiteRow).
public struct SuiteSwitch: View {
    let name: String
    let note: String
    let divider: Bool
    let compact: Bool
    @Binding var on: Bool

    public init(_ name: String, _ note: String = "", divider: Bool = true, compact: Bool = false, _ on: Binding<Bool>) {
        self.name = name
        self.note = note
        self.divider = divider
        self.compact = compact
        _on = on
    }

    public var body: some View {
        SuiteRow(name, note, divider: divider, compact: compact) {
            Toggle(name, isOn: $on)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}

/// Scintora Entry (24 pt plain TextField on well with 7 pt corner and hairline border).
public struct SuiteEntry: View {
    @Environment(\.suitePalette) private var p
    let placeholder: String
    @Binding var text: String
    var mono: Bool = false
    var secure: Bool = false

    public init(_ placeholder: String, _ text: Binding<String>, mono: Bool = false, secure: Bool = false) {
        self.placeholder = placeholder
        _text = text
        self.mono = mono
        self.secure = secure
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: p.controlRadius)
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 11.5, design: mono ? .monospaced : p.mono))
        .foregroundStyle(p.textPrimary)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(p.well, in: shape)
        .overlay(shape.strokeBorder(p.border, lineWidth: p.hairline))
    }
}

/// Scintora Segments (segmented control on track with 7 pt corner).
public struct SuiteSegments<T: Equatable>: View {
    @Environment(\.suitePalette) private var p
    let options: [(T, String)]
    let disabledValues: [T]
    @Binding var value: T
    var compact: Bool = false

    public init(_ options: [(T, String)], _ value: Binding<T>, disabledValues: [T] = [], compact: Bool = false) {
        self.options = options
        self.disabledValues = disabledValues
        _value = value
        self.compact = compact
    }

    public var body: some View {
        let outer = RoundedRectangle(cornerRadius: p.controlRadius)
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let opt = options[i]
                let on = opt.0 == value
                let isDisabled = disabledValues.contains(opt.0)
                let inner = RoundedRectangle(cornerRadius: max(2, p.controlRadius - 1))
                Button {
                    if !isDisabled { value = opt.0 }
                } label: {
                    Text(opt.1)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: on ? .semibold : .regular, design: p.mono))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(isDisabled ? p.textMuted : (on ? p.textPrimary : p.textSecondary))
                        .frame(maxWidth: .infinity)
                        .frame(height: compact ? 20 : 22)
                        .background(
                            on ? (p.isNative ? (p.isDark ? Color(.sRGB, white: 0.39) : Color.white) : p.blue.opacity(0.28)) : Color.clear,
                            in: inner
                        )
                        .contentShape(inner)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(p.track, in: outer)
        .overlay(outer.strokeBorder(p.border, lineWidth: p.hairline))
    }
}

public extension String {
    /// Converts uppercase panel/section headings to Scintora sentence case while preserving technical acronyms.
    var suiteTitle: String {
        let acronyms: Set<String> = [
            "MLX", "GPU", "KV", "TLS", "TB", "HUD", "HUDs", "Mac", "Macs", "API", "MCP", "VRAM", "RDMA",
            "CLI", "HTTP", "TCP", "RTT", "GB", "Wi-Fi", "IOKit", "Metal", "Metal/IOKit", "Mach", "RAM", "CPU",
            "LAN", "SSH", "ID", "URL", "JSON", "RPC", "OpenAI"
        ]
        let acronymMap: [String: String] = Dictionary(uniqueKeysWithValues: acronyms.map { ($0.uppercased(), $0) })
        let words = self.split(separator: " ", omittingEmptySubsequences: false)
        return words.enumerated().map { idx, raw in
            let s = String(raw)
            if let exact = acronymMap[s.uppercased()] { return exact }
            if s.hasPrefix("v") && s.dropFirst().first?.isNumber == true { return s }
            if s.contains("127.0.0.1") || s.contains("://") || s.hasPrefix("_") { return s }
            let isAllCaps = s.count > 1 && s == s.uppercased() && s.rangeOfCharacter(from: .letters) != nil
            if isAllCaps {
                return idx == 0 ? s.capitalized : s.lowercased()
            }
            return s
        }.joined(separator: " ")
    }
}
