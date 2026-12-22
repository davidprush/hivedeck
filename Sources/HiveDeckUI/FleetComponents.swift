import SwiftUI
import HiveDeckCore
import HiveDeckMLX
import HiveDeckResilience

public struct MonoSectionHeader: View {
    let title: String
    let subtitle: String?
    let palette: HiveDeckPalette

    public init(_ title: String, subtitle: String? = nil, palette: HiveDeckPalette) {
        self.title = title
        self.subtitle = subtitle
        self.palette = palette
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .tracking(1.1)
                .foregroundStyle(palette.textSecondary)
            Spacer(minLength: 8)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
            }
        }
    }
}

public struct LinkBadgeView: View {
    let linkType: LinkType
    let palette: HiveDeckPalette
    let compact: Bool

    public init(linkType: LinkType, palette: HiveDeckPalette, compact: Bool = false) {
        self.linkType = linkType
        self.palette = palette
        self.compact = compact
    }

    private var tint: Color {
        switch linkType {
        case .thunderbolt: return palette.blue
        case .ethernet: return palette.amber
        case .wifi: return palette.purple
        case .loopback: return palette.teal
        case .unknown: return palette.textMuted
        }
    }

    public var body: some View {
        Text(compact ? linkType.shortBadge : linkType.rawValue)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(tint.opacity(0.45), lineWidth: 1))
    }
}

public struct MetricBarRow: View {
    let label: String
    let fraction: Double
    let valueText: String
    let tint: Color
    let palette: HiveDeckPalette

    public var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .frame(width: 34, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(palette.border.opacity(0.55))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(tint)
                        .frame(width: max(2, geo.size.width * min(max(fraction, 0), 1)))
                }
            }
            .frame(height: 5)

            Text(valueText)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.textPrimary)
                .frame(minWidth: 44, alignment: .trailing)
        }
    }
}

public struct SparklineView: View {
    let values: [Double]
    let tint: Color
    let palette: HiveDeckPalette

    public var body: some View {
        Canvas { ctx, size in
            let pts = values.isEmpty ? [0.0, 0.0] : (values.count == 1 ? [values[0], values[0]] : values)
            let maxVal = max(pts.max() ?? 1.0, 1.0)
            let stepX = size.width / CGFloat(max(pts.count - 1, 1))

            var line = Path()
            var fill = Path()
            for (idx, v) in pts.enumerated() {
                let x = CGFloat(idx) * stepX
                let norm = CGFloat(min(max(v / maxVal, 0), 1))
                let y = size.height - (norm * (size.height - 4)) - 2
                if idx == 0 {
                    line.move(to: CGPoint(x: x, y: y))
                    fill.move(to: CGPoint(x: x, y: size.height))
                    fill.addLine(to: CGPoint(x: x, y: y))
                } else {
                    line.addLine(to: CGPoint(x: x, y: y))
                    fill.addLine(to: CGPoint(x: x, y: y))
                }
            }
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.closeSubpath()

            ctx.fill(fill, with: .linearGradient(
                Gradient(colors: [tint.opacity(0.28), tint.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            ))
            ctx.stroke(line, with: .color(tint), lineWidth: 1.5)
        }
        .frame(height: 18)
        .background(palette.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
    }
}

public struct FleetNodeCardView: View {
    let node: SwarmNode
    let palette: HiveDeckPalette
    let onSelectComputeRole: (ComputeRole) -> Void
    let onToggleResilience: (ResilienceRole) -> Void
    let onJoin: () -> Void
    let onDrain: () -> Void
    let onRemove: () -> Void
    var onlineTargets: [SwarmNode] = []
    var onReassignRoles: ((String) -> Void)? = nil
    /// Compact mode (narrow/short windows): smaller paddings, footnote folded into the link row.
    var compact: Bool = false

    private var borderTint: Color {
        if node.isOffline { return palette.border.opacity(0.75) }
        switch node.computeRole {
        case .coordinator: return palette.blue.opacity(0.65)
        case .shardedWorker: return palette.purple.opacity(0.45)
        case .draftSpeculator: return palette.teal.opacity(0.45)
        case .standby: return palette.border
        }
    }

    /// Strictly compute local vs remote subtitle so a remote peer never displays "this Mac · runs HiveDeck".
    private var displayFootnote: String {
        if node.isLocal {
            return "this Mac · runs HiveDeck"
        }
        if node.footnote.isEmpty || node.footnote.lowercased().contains("this mac") {
            return "paired · TLS pinned"
        }
        return node.footnote
    }

    private var statusTint: Color {
        switch node.statusBadgeLabel {
        case "SERVING": return palette.green
        case "DRAFTING": return palette.teal
        case "DRAINING": return palette.amber
        case "OFFLINE": return palette.textMuted
        default: return palette.textMuted
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2.5 : 5) {
            // Header: Monogram + Name + Chip + Status Pill
            HStack(alignment: .top, spacing: 8) {
                Text(node.monogram)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.blue)
                    .frame(width: 24, height: 24)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))

                VStack(alignment: .leading, spacing: 1) {
                    Text(node.displayName)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(node.chipName)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(node.statusBadgeLabel)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(statusTint.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(statusTint.opacity(0.5), lineWidth: 1))
            }

            Spacer(minLength: 0)
            // Link row
            HStack(spacing: 6) {
                Text("LINK")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                if node.isOffline {
                    Text("UNREACHABLE")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    Spacer(minLength: 4)
                    Text("last seen \(node.lastSeenSummary)")
                        .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                } else {
                    if node.isLocal {
                        Text("LOCAL")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.textMuted)
                    }
                    LinkBadgeView(linkType: node.linkType, palette: palette, compact: compact)
                    if compact && !displayFootnote.isEmpty {
                        Text("· " + displayFootnote)
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 4)
                    Text(node.formattedLinkMetrics)
                        .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
            // Layer 1: MLX Compute Role segmented control
            VStack(alignment: .leading, spacing: 4) {
                Text("LAYER 1 · MLX COMPUTE ROLE")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                HStack(spacing: 3) {
                    ForEach(ComputeRole.allCases) { role in
                        let selected = node.computeRole == role
                        let roleColor: Color = {
                            switch role {
                            case .coordinator: return palette.blue
                            case .shardedWorker: return palette.purple
                            case .draftSpeculator: return palette.teal
                            case .standby: return palette.borderStrong
                            }
                        }()
                        Button {
                            onSelectComputeRole(role)
                        } label: {
                            Text(role.rawValue)
                                .font(.system(size: compact ? 8.0 : 9.0, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? Color.white : palette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .allowsTightening(true)
                                .fixedSize(horizontal: !compact, vertical: false)
                                .frame(maxWidth: role == .shardedWorker ? nil : .infinity)
                                .padding(.vertical, 3.5)
                                .padding(.horizontal, role == .shardedWorker ? 5 : 3)
                                .background(selected ? roleColor : palette.surface, in: RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? roleColor : palette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(node.isOffline)
                        .layoutPriority(role == .shardedWorker ? 2 : 1)
                    }
                }
            }
            .opacity(node.isOffline ? 0.45 : 1.0)

            Spacer(minLength: 0)
            // Layer 2: Resilience Roles checkboxes
            VStack(alignment: .leading, spacing: 4) {
                Text("LAYER 2 · RESILIENCE ROLES")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                HStack(spacing: 5) {
                    ForEach(ResilienceRole.allCases) { role in
                        let enabled = node.resilience.isEnabled(role)
                        Button {
                            onToggleResilience(role)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: enabled ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 10))
                                    .foregroundStyle(enabled ? palette.green : palette.textMuted)
                                Text(role.rawValue)
                                    .font(.system(size: 10, weight: enabled ? .semibold : .regular))
                                    .minimumScaleFactor(0.7)
                                    .foregroundStyle(enabled ? palette.textPrimary : palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                            .padding(.horizontal, 4)
                            .background(enabled ? palette.green.opacity(0.14) : palette.surface, in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(enabled ? palette.green.opacity(0.6) : palette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(node.isOffline)
                    }
                }
            }
            .opacity(node.isOffline ? 0.45 : 1.0)

            Spacer(minLength: 0)
            // GPU & MEM bars
            VStack(spacing: 3.5) {
                MetricBarRow(
                    label: "GPU",
                    fraction: node.isOffline ? 0 : node.telemetry.gpuUtilizationPercent / 100.0,
                    valueText: node.isOffline ? "—" : String(format: "%.0f%%", node.telemetry.gpuUtilizationPercent),
                    tint: node.isOffline ? palette.borderStrong : palette.blue,
                    palette: palette
                )
                MetricBarRow(
                    label: "MEM",
                    fraction: node.isOffline ? 0 : node.telemetry.memoryFraction,
                    valueText: node.isOffline ? String(format: "— / %.0f GB", node.memoryTotalGB) : String(format: "%.1f / %.0f GB", node.telemetry.memoryUsedGB, node.memoryTotalGB),
                    tint: node.isOffline ? palette.borderStrong : palette.cyan,
                    palette: palette
                )
            }
            .opacity(node.isOffline ? 0.55 : 1.0)

            Spacer(minLength: 0)
            // Decode + Thermal + Footnote
            HStack {
                Text("DECODE")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                Text(node.isOffline ? "—" : (node.telemetry.decodeTokPerSec > 0 ? String(format: "%.1f tok/s", node.telemetry.decodeTokPerSec) : "—"))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(node.isOffline ? palette.textMuted : palette.textPrimary)
                Spacer()
                Text(node.isOffline ? "STATUS" : "THERMAL")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                Text(node.isOffline ? "Auto-reconnect" : node.telemetry.thermal.rawValue)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(node.isOffline ? palette.textMuted : (node.telemetry.thermal == .nominal ? palette.green : palette.amber))
            }

            if !compact && !displayFootnote.isEmpty {
                Text(displayFootnote)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
            // Action Buttons: Reassign Roles (when offline) or Join / Drain + Remove
            HStack(spacing: 6) {
                if node.isOffline {
                    if onlineTargets.count > 1, let onReassignRoles {
                        Menu {
                            ForEach(onlineTargets) { target in
                                Button("Reassign to \(target.displayName)") {
                                    onReassignRoles(target.id)
                                }
                            }
                        } label: {
                            Text("Reassign Roles")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.amber)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3.5)
                                .background(palette.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.amber.opacity(0.55), lineWidth: 1))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                    } else {
                        Button {
                            if let target = onlineTargets.first {
                                onReassignRoles?(target.id)
                            }
                        } label: {
                            Text("Reassign Roles")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.amber)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3.5)
                                .background(palette.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.amber.opacity(0.55), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(onlineTargets.isEmpty)
                        .opacity(onlineTargets.isEmpty ? 0.45 : 1.0)
                    }
                } else if node.lifecycleState == .standby || node.lifecycleState == .paired || node.computeRole == .standby {
                    Button(action: onJoin) {
                        Text("Join")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3.5)
                            .background(palette.blue, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onDrain) {
                        Text("Drain")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3.5)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onRemove) {
                    Text("Remove")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3.5)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.red.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(node.isLocal)
                .opacity(node.isLocal ? 0.45 : 1.0)
            }
        }
        .padding(.horizontal, compact ? 6 : 7)
        .padding(.vertical, compact ? 4 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(node.isOffline ? palette.surface.opacity(0.85) : palette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderTint, style: StrokeStyle(lineWidth: 1.2, dash: node.isOffline ? [5, 3] : []))
        )
    }
}

public struct MiniTelemetryHUDCard: View {
    let node: SwarmNode
    let palette: HiveDeckPalette
    /// Compact mode hides the sparklines so every HUD row fits a shorter middle band.
    var compact: Bool = false

    private var roleTint: Color {
        switch node.computeRole {
        case .coordinator: return palette.blue
        case .shardedWorker: return palette.purple
        case .draftSpeculator: return palette.teal
        case .standby: return palette.textMuted
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(node.monogram)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.blue)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 4))
                Text(node.displayName)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if !node.isOffline && node.resilience.activeRoles.count >= 2 {
                    Text(node.resilience.activeRoles.map(\.rawValue).joined(separator: "+"))
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.green)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(palette.green.opacity(0.14), in: Capsule())
                }
                Text(node.isOffline ? "OFFLINE" : node.computeRole.rawValue)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(node.isOffline ? palette.textMuted : roleTint)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((node.isOffline ? palette.textMuted : roleTint).opacity(0.14), in: Capsule())
            }

            Spacer(minLength: 0)
            MetricBarRow(
                label: "GPU",
                fraction: node.isOffline ? 0 : node.telemetry.gpuUtilizationPercent / 100.0,
                valueText: node.isOffline ? "—" : String(format: "%.0f%%", node.telemetry.gpuUtilizationPercent),
                tint: node.isOffline ? palette.borderStrong : palette.blue,
                palette: palette
            )
            Spacer(minLength: 0)
            MetricBarRow(
                label: "MEM",
                fraction: node.isOffline ? 0 : node.telemetry.memoryFraction,
                valueText: node.isOffline ? "—" : String(format: "%.0f%%", node.telemetry.memoryFraction * 100.0),
                tint: node.isOffline ? palette.borderStrong : palette.cyan,
                palette: palette
            )
            Spacer(minLength: 0)
            MetricBarRow(
                label: "KV HIT",
                fraction: node.isOffline ? 0 : (node.telemetry.kvCacheHitRate ?? 0),
                valueText: node.isOffline ? "—" : (node.telemetry.kvCacheHitRate.map { String(format: "%.0f%%", $0 * 100.0) } ?? "—"),
                tint: node.isOffline ? palette.borderStrong : palette.purple,
                palette: palette
            )

            Spacer(minLength: 0)
            if compact {
                HStack {
                    Text("DECODE")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    Text(node.telemetry.decodeTokPerSec > 0 ? String(format: "%.1f tok/s", node.telemetry.decodeTokPerSec) : "—")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text("PREFILL")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    Text(node.telemetry.prefillTokPerSec > 0 ? String(format: "%.0f tok/s", node.telemetry.prefillTokPerSec) : "—")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                }
            } else {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DECODE tok/s")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    SparklineView(values: node.isOffline ? [] : node.telemetry.decodeHistory, tint: node.isOffline ? palette.borderStrong : palette.blue, palette: palette)
                    Text(!node.isOffline && node.telemetry.decodeTokPerSec > 0 ? String(format: "%.1f", node.telemetry.decodeTokPerSec) : "—")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("PREFILL tok/s")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    SparklineView(values: node.isOffline ? [] : node.telemetry.prefillHistory, tint: node.isOffline ? palette.borderStrong : palette.teal, palette: palette)
                    Text(!node.isOffline && node.telemetry.prefillTokPerSec > 0 ? String(format: "%.0f", node.telemetry.prefillTokPerSec) : "—")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                }
            }
            }

            Spacer(minLength: 0)
            HStack {
                if node.isOffline {
                    Text("LAST SEEN")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    Text(node.lastSeenSummary)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                    Text("OFFLINE")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                } else {
                    Text("THERMAL")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                    Text(node.telemetry.thermal.rawValue)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(node.telemetry.thermal == .nominal ? palette.green : palette.amber)
                    Spacer()
                    LinkBadgeView(linkType: node.linkType, palette: palette, compact: true)
                }
            }
        }
        .padding(7)
        .opacity(node.isOffline ? 0.58 : 1.0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(node.isOffline ? palette.surface.opacity(0.85) : palette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(palette.border, style: StrokeStyle(lineWidth: 1, dash: node.isOffline ? [5, 3] : []))
        )
    }
}

public struct CompositorMetricsCard: View {
    let metrics: CompositorMetrics
    let palette: HiveDeckPalette
    let onRunParity: () -> Void
    let isBusy: Bool
    var compact: Bool = false

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 1 : 3.5) {
            Text("MLX COMPOSITOR · NEURALSPLICE-INSPIRED")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(palette.textSecondary)

            Spacer(minLength: 0)
            compositorRow(
                title: "Prefix cache hit",
                subtitle: "reused prompt tokens",
                value: String(format: "%.0f%%", metrics.prefixCacheHitRate * 100.0),
                tint: palette.textPrimary
            )
            if !compact { Divider().overlay(palette.border) }
            Spacer(minLength: 0)
            compositorRow(
                title: "Speculative accept rate",
                subtitle: "draft token acceptance",
                value: String(format: "%.0f%%", metrics.speculativeAcceptRate * 100.0),
                tint: palette.textPrimary
            )
            if !compact { Divider().overlay(palette.border) }
            Spacer(minLength: 0)
            compositorRow(
                title: "Speedup vs single-Mac",
                subtitle: "coordinator alone = 1.0×",
                value: String(format: "%.1f×", metrics.speedupVsSingleMac),
                tint: palette.green
            )
            if !compact { Divider().overlay(palette.border) }
            Spacer(minLength: 0)
            compositorRow(
                title: "Draft depth",
                subtitle: "adaptive, 0–4 · exact rollback",
                value: "\(metrics.draftDepth)",
                tint: palette.textPrimary
            )
            if !compact { Divider().overlay(palette.border) }
            Spacer(minLength: 0)
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Parity gate")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    if !compact {
                        Text("vs single-Mac reference")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(palette.textMuted)
                    }
                }
                Spacer()
                Button(action: onRunParity) {
                    Text(isBusy ? "…" : metrics.parityStatus.rawValue)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(
                            metrics.parityStatus == .pass ? palette.green :
                            (metrics.parityStatus == .fail ? palette.red : palette.amber)
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }
        }
        .padding(compact ? 5 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
    }

    private func compositorRow(title: String, subtitle: String, value: String, tint: Color) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                if !compact {
                    Text(subtitle)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                }
            }
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
        }
    }
}

public struct TopologyCanvasCard: View {
    let nodes: [SwarmNode]
    let palette: HiveDeckPalette

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("SWARM TOPOLOGY · LIVE DATAFLOW & RESILIENCE")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Text("Owner ↔ Doctor ↔ Witness self-heal ring")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.green)
            }

            if nodes.isEmpty {
                Text("No active nodes in topology.")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 96)
            } else {
                VStack(spacing: 4) {
                    Canvas { ctx, size in
                        let count = max(nodes.count, 1)
                        let padX: CGFloat = 54
                        let usableW = max(size.width - padX * 2, 10)
                        let step = count > 1 ? usableW / CGFloat(count - 1) : 0
                        let yLine: CGFloat = size.height * 0.62

                        // Self-heal ring green dashed arc spans only online nodes
                        let onlineIdx = nodes.indices.filter { !nodes[$0].isOffline }
                        if onlineIdx.count >= 2, let firstOnline = onlineIdx.first, let lastOnline = onlineIdx.last {
                            var arc = Path()
                            let startX = padX + step * CGFloat(firstOnline)
                            let endX = padX + step * CGFloat(lastOnline)
                            arc.move(to: CGPoint(x: startX, y: yLine - 6))
                            arc.addQuadCurve(
                                to: CGPoint(x: endX, y: yLine - 6),
                                control: CGPoint(x: (startX + endX) / 2, y: 6)
                            )
                            ctx.stroke(arc, with: .color(palette.green.opacity(0.65)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        }

                        // Dataflow links between consecutive nodes
                        for i in 0..<(count - 1) {
                            let x1 = padX + step * CGFloat(i)
                            let x2 = padX + step * CGFloat(i + 1)
                            var seg = Path()
                            seg.move(to: CGPoint(x: x1, y: yLine))
                            seg.addLine(to: CGPoint(x: x2, y: yLine))
                            let targetNode = nodes[i + 1]
                            let eitherOffline = nodes[i].isOffline || targetNode.isOffline
                            let linkColor: Color = {
                                if eitherOffline { return palette.textMuted.opacity(0.45) }
                                switch targetNode.linkType {
                                case .thunderbolt: return palette.blue
                                case .wifi: return palette.purple
                                case .ethernet: return palette.amber
                                default: return palette.teal
                                }
                            }()
                            let isIdle = eitherOffline || targetNode.computeRole == .standby
                            ctx.stroke(
                                seg,
                                with: .color(linkColor),
                                style: StrokeStyle(lineWidth: isIdle ? 1.5 : 2.5, dash: isIdle ? [5, 4] : [])
                            )
                        }

                        // Node dots
                        for (i, n) in nodes.enumerated() {
                            let cx = count > 1 ? padX + step * CGFloat(i) : size.width / 2
                            let rect = CGRect(x: cx - 5, y: yLine - 5, width: 10, height: 10)
                            if n.isOffline {
                                ctx.stroke(Path(ellipseIn: rect), with: .color(palette.textMuted), style: StrokeStyle(lineWidth: 1.6, dash: [3, 2]))
                            } else {
                                let dotColor: Color = {
                                    switch n.computeRole {
                                    case .coordinator: return palette.blue
                                    case .shardedWorker: return palette.purple
                                    case .draftSpeculator: return palette.teal
                                    case .standby: return palette.amber
                                    }
                                }()
                                ctx.fill(Path(ellipseIn: rect), with: .color(dotColor))
                            }
                        }
                    }
                    .frame(minHeight: 40, maxHeight: .infinity)

                    HStack(alignment: .top, spacing: 6) {
                        ForEach(nodes) { node in
                            VStack(spacing: 2) {
                                Text(node.displayName)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(node.isOffline ? palette.textMuted : palette.textPrimary)
                                    .lineLimit(1)
                                let resStr = node.resilience.activeRoles.map(\.rawValue).joined(separator: " · ")
                                Text(node.isOffline ? "OFFLINE · \(node.lastSeenSummary)" : (resStr.isEmpty ? node.computeRole.rawValue : "\(node.computeRole.rawValue) · \(resStr)"))
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundStyle(palette.textMuted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
    }
}

public struct LiveSelfHealFeedCard: View {
    let entries: [SwarmFeedEntry]
    let quorum: QuorumStatus
    let palette: HiveDeckPalette
    let onRunDoctor: () -> Void
    let onSimulateSelfHeal: () -> Void
    var compact: Bool = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(quorum.hasQuorum ? palette.green : palette.amber)
                    .frame(width: 7, height: 7)
                Text("LIVE SELF-HEAL & EVENT FEED")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                Spacer()
                Button("Doctor", action: onRunDoctor)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.blue)
                    .buttonStyle(.plain)
                Button("Test Heal", action: onSimulateSelfHeal)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.amber)
                    .buttonStyle(.plain)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entries) { entry in
                        HStack(alignment: .top, spacing: 5) {
                            Text(entry.roleTag)
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(tagColor(for: entry))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(tagColor(for: entry).opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                            Text(entry.message)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(entry.isAlert ? palette.amber : palette.textSecondary)
                                .lineLimit(compact ? 1 : 2)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
    }

    private func tagColor(for entry: SwarmFeedEntry) -> Color {
        if entry.isAlert { return palette.amber }
        switch entry.roleTag {
        case "OWNER": return palette.blue
        case "DOCTOR": return palette.green
        case "WITNESS": return palette.purple
        default: return palette.teal
        }
    }
}
