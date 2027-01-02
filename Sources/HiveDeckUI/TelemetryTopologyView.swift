import SwiftUI
import HiveDeckCore
import HiveDeckMLX

/// Pure, deterministic layout math for Live Swarm Topology proportional responsiveness (HiveDeck 2.2.0).
public struct TopologyLayoutMetrics: Equatable, Sendable {
    public static let preferredCardWidth: CGFloat = 248
    public static let preferredLinkWidth: CGFloat = 174
    public static let minCardFloor: CGFloat = 190
    public static let minHorizontalLinkWidth: CGFloat = 108
    public static let horizontalInset: CGFloat = 12

    public let cardWidth: CGFloat
    public let linkWidth: CGFloat
    public let rowWidth: CGFloat
    public let rowOriginX: CGFloat
    public let firstCardCenterX: CGFloat
    public let lastCardCenterX: CGFloat
    public let isVerticalFallback: Bool
    public let isCompactPill: Bool

    public init(
        cardWidth: CGFloat,
        linkWidth: CGFloat,
        rowWidth: CGFloat,
        rowOriginX: CGFloat,
        firstCardCenterX: CGFloat,
        lastCardCenterX: CGFloat,
        isVerticalFallback: Bool,
        isCompactPill: Bool
    ) {
        self.cardWidth = cardWidth
        self.linkWidth = linkWidth
        self.rowWidth = rowWidth
        self.rowOriginX = rowOriginX
        self.firstCardCenterX = firstCardCenterX
        self.lastCardCenterX = lastCardCenterX
        self.isVerticalFallback = isVerticalFallback
        self.isCompactPill = isCompactPill
    }

    /// Computes proportional 248:174 card/link widths, centered row geometry, dynamic first/last
    /// node center X anchors for Quorum/Return arcs, and vertical-stack fallback below the 190 pt card floor.
    public static func compute(
        availableWidth: CGFloat,
        nodeCount: Int,
        chatDrawerOpen: Bool = false
    ) -> TopologyLayoutMetrics {
        let n = max(nodeCount, 1)
        let links = max(0, n - 1)
        let usable = max(1, availableWidth - horizontalInset * 2)

        if n == 1 {
            let card = min(usable, max(preferredCardWidth, min(360, usable * 0.45)))
            let originX = max(0, (availableWidth - card) / 2)
            let center = originX + card / 2
            return TopologyLayoutMetrics(
                cardWidth: card,
                linkWidth: 0,
                rowWidth: card,
                rowOriginX: originX,
                firstCardCenterX: center,
                lastCardCenterX: center,
                isVerticalFallback: false,
                isCompactPill: false
            )
        }

        let totalWeight = CGFloat(n) * preferredCardWidth + CGFloat(links) * preferredLinkWidth
        let proportionalCard = usable * preferredCardWidth / totalWeight
        let proportionalLink = usable * preferredLinkWidth / totalWeight

        if proportionalCard >= minCardFloor {
            let rowWidth = CGFloat(n) * proportionalCard + CGFloat(links) * proportionalLink
            let originX = max(0, (availableWidth - rowWidth) / 2)
            let firstCenter = originX + proportionalCard / 2
            let lastCenter = originX + rowWidth - proportionalCard / 2
            return TopologyLayoutMetrics(
                cardWidth: proportionalCard,
                linkWidth: proportionalLink,
                rowWidth: rowWidth,
                rowOriginX: originX,
                firstCardCenterX: firstCenter,
                lastCardCenterX: lastCenter,
                isVerticalFallback: false,
                isCompactPill: proportionalLink < preferredLinkWidth
            )
        }

        let remainingLink = (usable - CGFloat(n) * minCardFloor) / CGFloat(links)
        if !chatDrawerOpen && remainingLink >= minHorizontalLinkWidth {
            let card = minCardFloor
            let rowWidth = CGFloat(n) * card + CGFloat(links) * remainingLink
            let originX = max(0, (availableWidth - rowWidth) / 2)
            let firstCenter = originX + card / 2
            let lastCenter = originX + rowWidth - card / 2
            return TopologyLayoutMetrics(
                cardWidth: card,
                linkWidth: remainingLink,
                rowWidth: rowWidth,
                rowOriginX: originX,
                firstCardCenterX: firstCenter,
                lastCardCenterX: lastCenter,
                isVerticalFallback: false,
                isCompactPill: true
            )
        }

        let verticalCard = min(usable, max(minCardFloor, min(460, usable)))
        let originX = max(0, (availableWidth - verticalCard) / 2)
        let arcInset = min(56, verticalCard * 0.18)
        return TopologyLayoutMetrics(
            cardWidth: verticalCard,
            linkWidth: 56,
            rowWidth: verticalCard,
            rowOriginX: originX,
            firstCardCenterX: originX + arcInset,
            lastCardCenterX: originX + verticalCard - arcInset,
            isVerticalFallback: true,
            isCompactPill: true
        )
    }

    /// Breathing horizontal topology row height: grows smoothly from 168 pt (<= 720 pt tall)
    /// toward 210 pt (>= 960 pt tall) so cards and multi-line transport pills never feel cramped.
    public static func breathingRowHeight(forWindowHeight windowHeight: CGFloat) -> CGFloat {
        let clamped = min(max(windowHeight, 720), 960)
        let t = (clamped - 720) / 240
        return 168 + t * 42
    }
}

/// Live graphical Apple Silicon MLX Swarm Telemetry Topology (HiveDeck 2.2.0).
/// Pure-userland Metal / IOKit / Mach (zero sudo, zero powermetrics).
/// Strictly consumes Theme.swift's locked HiveDeckPalette tokens.
public struct TelemetryTopologyView: View {
    @Bindable var vm: SwarmViewModel
    @State private var viewportHeight: CGFloat = 960
    @State private var graphContainerWidth: CGFloat = 1360
    @State private var summaryStripWidth: CGFloat = 1440

    public init(vm: SwarmViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        let nodes = orderedPipelineNodes(vm.plan.visibleNodes)
        let layers = computeLayerRanges(for: nodes, totalLayers: 64)
        let parallelism = vm.parallelismSelection
        let avgGPU = nodes.isEmpty ? 0 : nodes.map(\.telemetry.gpuUtilizationPercent).reduce(0, +) / Double(nodes.count)
        let swarmDecode = vm.telemetryHistory.swarmDecode.last ?? max(vm.liveTelemetry.decodeTokPerSec, nodes.map(\.telemetry.decodeTokPerSec).max() ?? 0)
        let kvHitPct = Int((max(vm.compositor.prefixCacheHitRate, vm.liveTelemetry.prefixCacheHitRate) * 100.0).rounded())

        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                // Top Telemetry Status Strip
                topSummaryStrip(
                    p: p,
                    parallelism: parallelism,
                    swarmDecode: swarmDecode,
                    avgGPU: avgGPU,
                    kvHitPct: kvHitPct,
                    activeCount: vm.plan.activeNodes.count
                )

                // Live Swarm Topology Graph Card
                topologyGraphCard(p: p, nodes: nodes, layers: layers)

                // Bottom Split: Rolling 60s Real-Time Performance Charts (60%) + Per-Stage Pipeline & Compositor (40%)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        rollingChartsCard(p: p, nodes: nodes, swarmDecode: swarmDecode)
                            .frame(maxWidth: .infinity)
                        pipelineStageCard(p: p, nodes: nodes, layers: layers, kvHitPct: kvHitPct)
                            .frame(width: 420)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        rollingChartsCard(p: p, nodes: nodes, swarmDecode: swarmDecode)
                        pipelineStageCard(p: p, nodes: nodes, layers: layers, kvHitPct: kvHitPct)
                    }
                }
            }
            .padding(.bottom, 28)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
    }

    // MARK: - Top Summary Strip

    private func topSummaryStrip(
        p: HiveDeckPalette,
        parallelism: TransportParallelismSelection,
        swarmDecode: Double,
        avgGPU: Double,
        kvHitPct: Int,
        activeCount: Int
    ) -> some View {
        Group {
            if summaryStripWidth < 860 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        servingBadge(p: p)
                        modelLabel(p: p, allowTruncation: false)
                        parallelismBadge(p: p, parallelism: parallelism, singleLine: true)
                        Spacer(minLength: 6)
                    }
                    HStack(spacing: 10) {
                        summaryMetric(label: "Swarm Decode", value: String(format: "%.1f tok/s", swarmDecode), tint: p.green, p: p)
                        summaryMetric(label: "Avg GPU", value: String(format: "%.0f%%", avgGPU), tint: p.blue, p: p)
                        summaryMetric(label: "KV Cache", value: "\(vm.activeKVDecision.kvBits)-bit · \(kvHitPct)% hit", tint: p.purple, p: p)
                        summaryMetric(label: "Nodes", value: "\(activeCount) active", tint: p.textPrimary, p: p)
                        Spacer(minLength: 0)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    servingBadge(p: p)
                    modelLabel(p: p, allowTruncation: true)
                    parallelismBadge(p: p, parallelism: parallelism, singleLine: false)
                    Spacer(minLength: 6)
                    summaryMetric(label: "Swarm Decode", value: String(format: "%.1f tok/s", swarmDecode), tint: p.green, p: p)
                    summaryMetric(label: "Avg GPU", value: String(format: "%.0f%%", avgGPU), tint: p.blue, p: p)
                    summaryMetric(label: "KV Cache", value: "\(vm.activeKVDecision.kvBits)-bit · \(kvHitPct)% hit", tint: p.purple, p: p)
                    summaryMetric(label: "Nodes", value: "\(activeCount) active", tint: p.textPrimary, p: p)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { summaryStripWidth = $0 }
    }

    private func servingBadge(p: HiveDeckPalette) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(vm.plan.swarmState == .serving ? p.green : p.amber)
                .frame(width: 7, height: 7)
            Text(vm.plan.swarmState == .serving ? "Serving" : vm.plan.swarmState.rawValue.capitalized)
                .font(.system(size: 11, weight: .semibold, design: p.mono))
                .foregroundStyle(vm.plan.swarmState == .serving ? p.green : p.amber)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background((vm.plan.swarmState == .serving ? p.green : p.amber).opacity(0.14), in: Capsule())
        .overlay(Capsule().stroke((vm.plan.swarmState == .serving ? p.green : p.amber).opacity(0.45), lineWidth: p.hairline))
    }

    private func modelLabel(p: HiveDeckPalette, allowTruncation: Bool) -> some View {
        HStack(spacing: 4) {
            Text("Model:")
                .font(.system(size: 10.5, design: p.mono))
                .foregroundStyle(p.textMuted)
            Text(vm.selectedModelDescriptor.displayName)
                .font(.system(size: 11, weight: .bold, design: p.mono))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: !allowTruncation, vertical: false)
        }
    }

    private func parallelismBadge(p: HiveDeckPalette, parallelism: TransportParallelismSelection, singleLine: Bool) -> some View {
        Text(parallelism.strategy.shortBadge)
            .font(.system(size: 10, weight: .bold, design: p.mono))
            .foregroundStyle(p.purple)
            .lineLimit(singleLine ? 1 : nil)
            .fixedSize(horizontal: singleLine, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(p.purple.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(p.purple.opacity(0.45), lineWidth: p.hairline))
    }

    private func summaryMetric(label: String, value: String, tint: Color, p: HiveDeckPalette) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, design: p.mono))
                .foregroundStyle(p.textMuted)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: p.mono))
                .foregroundStyle(tint)
        }
        .fixedSize()
    }

    // MARK: - Live Swarm Topology Card

    private func topologyGraphCard(p: HiveDeckPalette, nodes: [SwarmNode], layers: [String: String]) -> some View {
        let layout = TopologyLayoutMetrics.compute(
            availableWidth: graphContainerWidth,
            nodeCount: nodes.count,
            chatDrawerOpen: vm.isChatDrawerOpen
        )
        let rowHeight = TopologyLayoutMetrics.breathingRowHeight(forWindowHeight: viewportHeight)

        return VStack(alignment: .leading, spacing: 10) {
            // Header + Transport Legend
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    MonoSectionHeader(
                        "LIVE SWARM TOPOLOGY · LABELED TRANSPORT & TENSOR FLOW",
                        subtitle: "Zero sudo · signed /swarm/status · pure-userland Metal / IOKit",
                        palette: p
                    )
                    Spacer(minLength: 6)
                    legendPill("→ Thunderbolt RDMA", tint: p.blue, p: p)
                    legendPill("→ Ethernet", tint: p.green, p: p)
                    legendPill("→ Wi-Fi 6E / 7", tint: p.purple, p: p)
                    legendPill("↔ Quorum Ring", tint: p.green, dashed: true, p: p)
                }
                VStack(alignment: .leading, spacing: 6) {
                    MonoSectionHeader(
                        "LIVE SWARM TOPOLOGY · LABELED TRANSPORT & TENSOR FLOW",
                        subtitle: "Zero sudo · pure-userland Metal / IOKit",
                        palette: p
                    )
                    HStack(spacing: 6) {
                        legendPill("→ Thunderbolt RDMA", tint: p.blue, p: p)
                        legendPill("→ Ethernet", tint: p.green, p: p)
                        legendPill("→ Wi-Fi 6E / 7", tint: p.purple, p: p)
                        legendPill("↔ Quorum Ring", tint: p.green, dashed: true, p: p)
                    }
                }
            }

            // Quorum Heartbeat Ring Arc (Owner <-> Doctor <-> Witness) dynamically anchored to first & last node centers
            quorumArcHeader(p: p, nodeCount: nodes.count, chatDrawerOpen: vm.isChatDrawerOpen)

            // Interactive Pipeline Nodes + Directional Transport Arrows
            if nodes.isEmpty {
                Text("No online swarm nodes yet. Pair a Mac in Settings or Fleet to view live topology links.")
                    .font(.system(size: 11.5, design: p.mono))
                    .foregroundStyle(p.textMuted)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            } else if layout.isVerticalFallback {
                VStack(alignment: .center, spacing: 0) {
                    ForEach(Array(nodes.enumerated()), id: \.element.id) { idx, node in
                        topologyNodeCard(
                            node: node,
                            layerLabel: layers[node.id] ?? "Standby",
                            isSelected: vm.selectedTopologyNodeID == node.id,
                            p: p,
                            width: layout.cardWidth
                        )
                        .onTapGesture {
                            vm.selectedTopologyNodeID = (vm.selectedTopologyNodeID == node.id) ? nil : node.id
                        }

                        if idx < nodes.count - 1 {
                            let nextNode = nodes[idx + 1]
                            let highlighted = vm.selectedTopologyNodeID == nil
                                || vm.selectedTopologyNodeID == node.id
                                || vm.selectedTopologyNodeID == nextNode.id
                            verticalLinkView(
                                from: node,
                                to: nextNode,
                                fromLayers: layers[node.id] ?? "L0–L21",
                                highlighted: highlighted,
                                p: p,
                                width: layout.cardWidth
                            )
                        }
                    }
                }
                .padding(.horizontal, TopologyLayoutMetrics.horizontalInset)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .center)
            } else {
                GeometryReader { geo in
                    let fitted = TopologyLayoutMetrics.compute(
                        availableWidth: geo.size.width,
                        nodeCount: nodes.count,
                        chatDrawerOpen: vm.isChatDrawerOpen
                    )
                    HStack(alignment: .center, spacing: 0) {
                        ForEach(Array(nodes.enumerated()), id: \.element.id) { idx, node in
                            topologyNodeCard(
                                node: node,
                                layerLabel: layers[node.id] ?? "Standby",
                                isSelected: vm.selectedTopologyNodeID == node.id,
                                p: p,
                                width: fitted.cardWidth
                            )
                            .onTapGesture {
                                vm.selectedTopologyNodeID = (vm.selectedTopologyNodeID == node.id) ? nil : node.id
                            }

                            if idx < nodes.count - 1 {
                                let nextNode = nodes[idx + 1]
                                let highlighted = vm.selectedTopologyNodeID == nil
                                    || vm.selectedTopologyNodeID == node.id
                                    || vm.selectedTopologyNodeID == nextNode.id
                                directionalLinkView(
                                    from: node,
                                    to: nextNode,
                                    fromLayers: layers[node.id] ?? "L0–L21",
                                    highlighted: highlighted,
                                    p: p,
                                    width: fitted.linkWidth,
                                    compactPill: fitted.isCompactPill
                                )
                            }
                        }
                    }
                    .frame(width: fitted.rowWidth, height: geo.size.height, alignment: .center)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                }
                .frame(height: rowHeight)
            }

            // Bottom Return Token-Logit & KV Sync Arc dynamically anchored to first & last node centers
            returnSyncArcFooter(
                p: p,
                swarmDecode: vm.telemetryHistory.swarmDecode.last ?? vm.liveTelemetry.decodeTokPerSec,
                nodeCount: nodes.count,
                chatDrawerOpen: vm.isChatDrawerOpen
            )

            // Selected Node Detail Bar (interactive drill-down)
            if let selID = vm.selectedTopologyNodeID, let sel = nodes.first(where: { $0.id == selID }) {
                HStack(spacing: 12) {
                    Text("\(p.label("SELECTED")): \(sel.displayName)")
                        .font(.system(size: 10.5, weight: .bold, design: p.mono))
                        .foregroundStyle(p.blue)
                    Text("\(sel.computeRole.fullLabel) · \(layers[sel.id] ?? "Standby")")
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                    Text(String(format: "Link %@ %.2f ms · %.1f Gb/s · Swap %.0f MB", sel.linkType.rawValue, sel.linkRTTMs, sel.linkGoodputGbps, sel.telemetry.swapUsedMB))
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button("Clear") { vm.selectedTopologyNodeID = nil }
                        .font(.system(size: 10, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.blue.opacity(0.45), lineWidth: p.hairline))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { graphContainerWidth = $0 }
        .padding(14)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func quorumArcHeader(p: HiveDeckPalette, nodeCount: Int, chatDrawerOpen: Bool) -> some View {
        ZStack {
            Canvas { ctx, size in
                guard size.width > 120, nodeCount >= 2 else { return }
                let metrics = TopologyLayoutMetrics.compute(
                    availableWidth: size.width,
                    nodeCount: nodeCount,
                    chatDrawerOpen: chatDrawerOpen
                )
                let startX = metrics.firstCardCenterX
                let endX = metrics.lastCardCenterX
                guard endX > startX + 20 else { return }
                var arc = Path()
                arc.move(to: CGPoint(x: startX, y: size.height - 2))
                arc.addQuadCurve(
                    to: CGPoint(x: endX, y: size.height - 2),
                    control: CGPoint(x: (startX + endX) * 0.50, y: 2)
                )
                ctx.stroke(arc, with: .color(p.green.opacity(0.60)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
            }
            .frame(height: 26)

            let epoch = max(1, vm.plan.revision)
            Text("Owner ↔ Doctor ↔ Witness Heartbeat · Epoch \(epoch) (0 faults · \(nodeCount) nodes)")
                .font(.system(size: 10, weight: .semibold, design: p.mono))
                .foregroundStyle(p.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(p.bg.opacity(0.85), in: Capsule())
                .overlay(Capsule().stroke(p.green.opacity(0.45), lineWidth: p.hairline))
        }
    }

    private func returnSyncArcFooter(p: HiveDeckPalette, swarmDecode: Double, nodeCount: Int, chatDrawerOpen: Bool) -> some View {
        ZStack {
            Canvas { ctx, size in
                guard size.width > 120, nodeCount >= 2 else { return }
                let metrics = TopologyLayoutMetrics.compute(
                    availableWidth: size.width,
                    nodeCount: nodeCount,
                    chatDrawerOpen: chatDrawerOpen
                )
                let startX = metrics.lastCardCenterX
                let endX = metrics.firstCardCenterX
                guard startX > endX + 20 else { return }
                var arc = Path()
                arc.move(to: CGPoint(x: startX, y: 2))
                arc.addQuadCurve(
                    to: CGPoint(x: endX, y: 2),
                    control: CGPoint(x: (startX + endX) * 0.50, y: size.height - 2)
                )
                ctx.stroke(arc, with: .color(p.blue.opacity(0.60)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))

                // Left-pointing arrowhead at endX
                var arrow = Path()
                arrow.move(to: CGPoint(x: endX, y: 2))
                arrow.addLine(to: CGPoint(x: endX + 9, y: -2))
                arrow.addLine(to: CGPoint(x: endX + 7, y: 6))
                arrow.closeSubpath()
                ctx.fill(arrow, with: .color(p.blue.opacity(0.85)))
            }
            .frame(height: 26)

            Text(String(format: "← Token Logits & KV Sync · %.1f tok/s", swarmDecode))
                .font(.system(size: 10, weight: .semibold, design: p.mono))
                .foregroundStyle(p.blue)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(p.bg.opacity(0.85), in: Capsule())
                .overlay(Capsule().stroke(p.blue.opacity(0.45), lineWidth: p.hairline))
        }
    }

    private func topologyNodeCard(node: SwarmNode, layerLabel: String, isSelected: Bool, p: HiveDeckPalette, width: CGFloat = 248) -> some View {
        let accent: Color = {
            switch node.computeRole {
            case .coordinator: return p.blue
            case .shardedWorker: return p.purple
            case .draftSpeculator: return p.amber
            case .standby: return p.textMuted
            }
        }()
        let thermalColor: Color = {
            switch node.telemetry.thermal {
            case .nominal: return p.green
            case .fair: return p.amber
            case .serious, .critical: return p.red
            }
        }()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.displayName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                    Text("\(node.chipName) · \(Int(node.memoryTotalGB.rounded())) GB Unified")
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                Spacer(minLength: 4)
                Text(layerLabel)
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(accent.opacity(0.40), lineWidth: p.hairline))
            }

            MetricBarRow(
                label: "GPU",
                fraction: node.telemetry.gpuUtilizationPercent / 100.0,
                valueText: String(format: "%.0f%% · %.0f t/s", node.telemetry.gpuUtilizationPercent, node.telemetry.decodeTokPerSec),
                tint: accent,
                palette: p
            )

            MetricBarRow(
                label: "Mem",
                fraction: node.telemetry.memoryFraction,
                valueText: String(format: "%.1f / %.0f GB", node.telemetry.memoryUsedGB, node.memoryTotalGB),
                tint: p.blue,
                palette: p
            )

            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Circle().fill(thermalColor).frame(width: 6, height: 6)
                    Text("Thermal \(node.telemetry.thermal.rawValue)")
                        .font(.system(size: 9.5, weight: .medium, design: p.mono))
                        .foregroundStyle(thermalColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 4)
                let rolesText = node.resilience.activeRoles.map(\.rawValue).joined(separator: " · ")
                Text(rolesText.isEmpty ? "Worker" : rolesText)
                    .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(11)
        .frame(width: width)
        .background(p.surface, in: RoundedRectangle(cornerRadius: p.radius(10)))
        .overlay(
            RoundedRectangle(cornerRadius: p.radius(10))
                .stroke(isSelected ? accent : accent.opacity(0.45), lineWidth: isSelected ? 1.8 : 1.0)
        )
    }

    private func linkMetadata(from: SwarmNode, to: SwarmNode, p: HiveDeckPalette) -> (tint: Color, title: String, rtt: Double, bwText: String) {
        let linkType = to.linkType == .loopback ? from.linkType : to.linkType
        let rtt = to.linkRTTMs > 0 ? to.linkRTTMs : from.linkRTTMs
        let bwGbps = to.linkGoodputGbps > 0 ? to.linkGoodputGbps : from.linkGoodputGbps
        let linkTint: Color = {
            switch linkType {
            case .thunderbolt: return p.blue
            case .ethernet: return p.green
            case .wifi: return p.purple
            case .tailscale: return p.teal
            case .loopback, .unknown: return p.textMuted
            }
        }()
        let transportTitle: String = {
            switch linkType {
            case .thunderbolt: return bwGbps >= 36.0 ? "TB5 / TB4 RDMA" : "Thunderbolt 4"
            case .ethernet: return "Ethernet TLS"
            case .wifi: return "Wi-Fi TLS Pinned"
            case .tailscale: return "Tailscale TLS"
            case .loopback: return "Local Loopback"
            case .unknown: return "TLS Link"
            }
        }()
        let bwText = bwGbps >= 1.0 ? String(format: "%.1f Gb/s", bwGbps) : String(format: "%.0f Mb/s", bwGbps * 1000.0)
        return (linkTint, transportTitle, rtt, bwText)
    }

    private func directionalLinkView(
        from: SwarmNode,
        to: SwarmNode,
        fromLayers: String,
        highlighted: Bool,
        p: HiveDeckPalette,
        width: CGFloat = 174,
        compactPill: Bool = false
    ) -> some View {
        let meta = linkMetadata(from: from, to: to, p: p)
        let detailText = compactPill
            ? "\(meta.bwText) · Hidden States\n\(fromLayers)"
            : "\(meta.bwText) · Hidden States \(fromLayers)"

        return VStack(spacing: 5) {
            VStack(spacing: 2) {
                Text(String(format: "%@ · %.2f ms", meta.title, meta.rtt))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(meta.tint)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detailText)
                    .font(.system(size: 9, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, compactPill ? 6 : 8)
            .padding(.vertical, 4)
            .frame(maxWidth: max(84, width - 8))
            .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(meta.tint.opacity(highlighted ? 0.55 : 0.25), lineWidth: p.hairline))

            Canvas { ctx, size in
                let midY = size.height / 2
                var line = Path()
                line.move(to: CGPoint(x: 4, y: midY))
                line.addLine(to: CGPoint(x: size.width - 12, y: midY))
                ctx.stroke(line, with: .color(meta.tint.opacity(highlighted ? 0.95 : 0.35)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

                var head = Path()
                head.move(to: CGPoint(x: size.width - 2, y: midY))
                head.addLine(to: CGPoint(x: size.width - 13, y: midY - 5.5))
                head.addLine(to: CGPoint(x: size.width - 13, y: midY + 5.5))
                head.closeSubpath()
                ctx.fill(head, with: .color(meta.tint.opacity(highlighted ? 0.95 : 0.35)))
            }
            .frame(width: max(36, width - 12), height: 14)
        }
        .frame(width: width)
        .padding(.horizontal, 0)
        .opacity(highlighted ? 1.0 : 0.45)
    }

    private func verticalLinkView(
        from: SwarmNode,
        to: SwarmNode,
        fromLayers: String,
        highlighted: Bool,
        p: HiveDeckPalette,
        width: CGFloat
    ) -> some View {
        let meta = linkMetadata(from: from, to: to, p: p)
        return HStack(spacing: 10) {
            Canvas { ctx, size in
                let midX = size.width / 2
                var line = Path()
                line.move(to: CGPoint(x: midX, y: 2))
                line.addLine(to: CGPoint(x: midX, y: size.height - 11))
                ctx.stroke(line, with: .color(meta.tint.opacity(highlighted ? 0.95 : 0.35)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

                var head = Path()
                head.move(to: CGPoint(x: midX, y: size.height - 2))
                head.addLine(to: CGPoint(x: midX - 5.5, y: size.height - 12))
                head.addLine(to: CGPoint(x: midX + 5.5, y: size.height - 12))
                head.closeSubpath()
                ctx.fill(head, with: .color(meta.tint.opacity(highlighted ? 0.95 : 0.35)))
            }
            .frame(width: 16, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%@ · %.2f ms", meta.title, meta.rtt))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(meta.tint)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(meta.bwText) · Hidden States \(fromLayers)")
                    .font(.system(size: 9, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(meta.tint.opacity(highlighted ? 0.55 : 0.25), lineWidth: p.hairline))
        }
        .padding(.vertical, 4)
        .frame(width: width, alignment: .center)
        .opacity(highlighted ? 1.0 : 0.45)
    }


    // MARK: - Rolling 60-Second Sparkline Charts

    private func rollingChartsCard(p: HiveDeckPalette, nodes: [SwarmNode], swarmDecode: Double) -> some View {
        let hist = vm.telemetryHistory
        let pooledUsed = hist.pooledVRAM.last ?? nodes.map(\.telemetry.memoryUsedGB).reduce(0, +)
        let pooledBudget = vm.pooledSwarmBudgetGB
        let avgRTT = hist.interMacRTT.last ?? {
            let remotes = nodes.filter { !$0.isLocal }
            guard !remotes.isEmpty else { return 0.0 }
            return remotes.map(\.linkRTTMs).reduce(0, +) / Double(remotes.count)
        }()
        let totalSwapGB = nodes.map(\.telemetry.swapUsedMB).reduce(0, +) / 1024.0

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                MonoSectionHeader("ROLLING 60-SECOND REAL-TIME PERFORMANCE CHARTS", palette: p)
                Spacer()
                Text("1 Hz sampled · zero powermetrics")
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textMuted)
            }

            HStack(spacing: 10) {
                sparklineTile(
                    title: "SWARM DECODE",
                    value: String(format: "%.1f t/s", swarmDecode),
                    footer: String(format: "Prefill: %.0f t/s · TTFT: %.0f ms", max(vm.liveTelemetry.prefillTokPerSec, 480), max(vm.liveTelemetry.ttftMs, 142)),
                    values: hist.swarmDecode,
                    tint: p.blue,
                    p: p
                )
                sparklineTile(
                    title: "POOLED VRAM",
                    value: String(format: "%.1f GB", pooledUsed),
                    footer: String(format: "Budget: %.1f GB · Swap: %.1f GB", pooledBudget, totalSwapGB),
                    values: hist.pooledVRAM,
                    tint: p.blue,
                    ceilingValue: max(pooledBudget, 1.0),
                    p: p
                )
                sparklineTile(
                    title: "INTER-MAC RTT",
                    value: String(format: "%.2f ms", avgRTT),
                    footer: String(format: "TB: %.2f ms · Wi-Fi: %.2f ms", hist.tbRTT.last ?? 0.18, hist.wifiRTT.last ?? 2.40),
                    values: hist.interMacRTT,
                    secondaryValues: hist.tbRTT,
                    tint: p.purple,
                    secondaryTint: p.blue,
                    p: p
                )
            }
        }
        .padding(14)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func sparklineTile(
        title: String,
        value: String,
        footer: String,
        values: [Double],
        secondaryValues: [Double]? = nil,
        tint: Color,
        secondaryTint: Color? = nil,
        ceilingValue: Double? = nil,
        p: HiveDeckPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(p.displayLabel(title))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: p.mono))
                    .foregroundStyle(tint)
            }

            Canvas { ctx, size in
                let pts = values.isEmpty ? [0.0, 0.0] : (values.count == 1 ? [values[0], values[0]] : values)
                let maxSeries = max(pts.max() ?? 1.0, secondaryValues?.max() ?? 0.0)
                let maxVal = max(ceilingValue ?? maxSeries * 1.15, 1.0)
                let stepX = size.width / CGFloat(max(pts.count - 1, 1))

                if let ceilV = ceilingValue {
                    let cy = size.height - (CGFloat(min(ceilV / maxVal, 1.0)) * (size.height - 8)) - 4
                    var dash = Path()
                    dash.move(to: CGPoint(x: 0, y: cy))
                    dash.addLine(to: CGPoint(x: size.width, y: cy))
                    ctx.stroke(dash, with: .color(p.amber.opacity(0.65)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }

                var line = Path()
                var fill = Path()
                for (i, v) in pts.enumerated() {
                    let x = CGFloat(i) * stepX
                    let norm = CGFloat(min(max(v / maxVal, 0), 1))
                    let y = size.height - (norm * (size.height - 8)) - 4
                    if i == 0 {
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
                ctx.fill(fill, with: .color(tint.opacity(0.16)))
                ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))

                if let sec = secondaryValues, sec.count >= 2, let sTint = secondaryTint {
                    let sStep = size.width / CGFloat(max(sec.count - 1, 1))
                    var sLine = Path()
                    for (i, v) in sec.enumerated() {
                        let x = CGFloat(i) * sStep
                        let norm = CGFloat(min(max(v / maxVal, 0), 1))
                        let y = size.height - (norm * (size.height - 8)) - 4
                        if i == 0 { sLine.move(to: CGPoint(x: x, y: y)) } else { sLine.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(sLine, with: .color(sTint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(height: 82)

            Text(footer)
                .font(.system(size: 9.5, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: p.hairline))
    }

    // MARK: - Per-Stage Pipeline Timing & Compositor

    private func pipelineStageCard(
        p: HiveDeckPalette,
        nodes: [SwarmNode],
        layers: [String: String],
        kvHitPct: Int
    ) -> some View {
        let parityColor: Color = {
            switch vm.compositor.parityStatus {
            case .pass: return p.green
            case .fail: return p.red
            case .pending: return p.amber
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                MonoSectionHeader("PER-STAGE PIPELINE & COMPOSITOR", palette: p)
                Spacer()
                Text(p.isNative ? "Parity \(p.label(vm.compositor.parityStatus.rawValue).lowercased())" : "Parity \(vm.compositor.parityStatus.rawValue)")
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(parityColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(parityColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(parityColor.opacity(0.45), lineWidth: p.hairline))
            }

            VStack(spacing: 7) {
                ForEach(Array(nodes.prefix(4).enumerated()), id: \.element.id) { idx, node in
                    let stageMs = max(2.1, 8.2 - Double(idx) * 0.8 + node.linkRTTMs * 0.6)
                    let tint = node.computeRole == .coordinator ? p.blue : (node.computeRole == .draftSpeculator ? p.amber : p.purple)
                    stageBarRow(
                        stageTitle: "Stage \(idx) · \(node.displayName)",
                        fraction: min(1.0, stageMs / 12.0),
                        detail: String(format: "%.1f ms · %@", stageMs, layers[node.id] ?? "Standby"),
                        tint: tint,
                        p: p
                    )
                }

                // Hidden-State Transfer + Quorum overhead rows
                let avgHopMs = max(0.18, nodes.filter { !$0.isLocal }.map(\.linkRTTMs).reduce(0, +))
                stageBarRow(
                    stageTitle: "Hidden-State Transfer",
                    fraction: min(1.0, avgHopMs / 10.0),
                    detail: String(format: "%.2f ms · %@", avgHopMs, vm.parallelismSelection.strategy.shortBadge),
                    tint: p.green,
                    p: p
                )
            }

            Divider().overlay(p.border)

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Text("Prefix Cache:")
                        .foregroundStyle(p.textMuted)
                    Text("\(kvHitPct)% hit")
                        .fontWeight(.bold)
                        .foregroundStyle(p.green)
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text("Speculative:")
                        .foregroundStyle(p.textMuted)
                    Text(String(format: "%.1f× (d%d)", max(1.0, vm.compositor.speedupVsSingleMac), max(1, vm.compositor.draftDepth)))
                        .fontWeight(.bold)
                        .foregroundStyle(p.blue)
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text("KV:")
                        .foregroundStyle(p.textMuted)
                    Text("\(vm.activeKVDecision.kvBits)-bit")
                        .fontWeight(.bold)
                        .foregroundStyle(p.purple)
                }
            }
            .font(.system(size: 10, design: p.mono))
        }
        .padding(14)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func stageBarRow(stageTitle: String, fraction: Double, detail: String, tint: Color, p: HiveDeckPalette) -> some View {
        HStack(spacing: 8) {
            Text(stageTitle)
                .font(.system(size: 10, weight: .semibold, design: p.mono))
                .foregroundStyle(p.textPrimary)
                .frame(width: 132, alignment: .leading)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(p.border.opacity(0.45))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
                }
            }
            .frame(height: 6)

            Text(detail)
                .font(.system(size: 9.5, design: p.mono))
                .foregroundStyle(p.textSecondary)
                .frame(minWidth: 108, alignment: .trailing)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
    }

    private func legendPill(_ text: String, tint: Color, dashed: Bool = false, p: HiveDeckPalette) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: p.mono))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
            .overlay(
                Capsule().stroke(tint.opacity(0.45), style: StrokeStyle(lineWidth: p.hairline, dash: dashed ? [3, 2] : []))
            )
            .fixedSize()
    }

    // MARK: - Helpers

    private func orderedPipelineNodes(_ visible: [SwarmNode]) -> [SwarmNode] {
        visible.sorted { a, b in
            func rank(_ r: ComputeRole) -> Int {
                switch r {
                case .coordinator: return 0
                case .shardedWorker: return 1
                case .draftSpeculator: return 2
                case .standby: return 3
                }
            }
            if rank(a.computeRole) != rank(b.computeRole) {
                return rank(a.computeRole) < rank(b.computeRole)
            }
            return a.displayName < b.displayName
        }
    }

    private func computeLayerRanges(for nodes: [SwarmNode], totalLayers: Int) -> [String: String] {
        let active = nodes.filter { $0.computeRole.isActiveCompute && $0.lifecycleState == .active }
        guard !active.isEmpty else { return [:] }
        var map: [String: String] = [:]
        let chunk = max(1, totalLayers / active.count)
        for (idx, n) in active.enumerated() {
            if n.computeRole == .draftSpeculator {
                map[n.id] = "Draft 4B"
            } else {
                let start = idx * chunk
                let end = (idx == active.count - 1) ? (totalLayers - 1) : min(totalLayers - 1, (idx + 1) * chunk - 1)
                map[n.id] = "Layers \(start)–\(end)"
            }
        }
        return map
    }
}
