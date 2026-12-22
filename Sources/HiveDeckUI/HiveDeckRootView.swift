import SwiftUI
import HiveDeckCore

public struct HiveDeckRootView: View {
    @Bindable var vm: SwarmViewModel

    public init(vm: SwarmViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        VStack(spacing: 0) {
            headerBar(p: p)
            Divider().overlay(p.border)
            statusStrip(p: p)
            Divider().overlay(p.border)

            if let banner = vm.statusBanner {
                HStack(spacing: 10) {
                    Text(banner)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if !vm.undoStack.isEmpty {
                        Button("Undo") { vm.undoLastChange() }
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.amber)
                            .buttonStyle(.plain)
                    }
                    Button("Dismiss") { vm.statusBanner = nil }
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(p.surface)
                Divider().overlay(p.border)
            }

            HStack(spacing: 0) {
                Group {
                    switch vm.selectedTab {
                    case .fleet, .roles:
                        fleetDashboard(p: p)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    case .chat:
                        HiveDeckChatView(vm: vm, presentationMode: .tab)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .telemetry:
                        telemetryFullView(p: p)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    case .models:
                        ScrollView {
                            ModelsInferenceTabView(vm: vm)
                                .padding(12)
                        }
                    case .resilience:
                        ScrollView {
                            ResilienceTabView(vm: vm)
                                .padding(12)
                        }
                    case .settings:
                        ScrollView {
                            SettingsTabView(vm: vm)
                                .padding(12)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if vm.isChatDrawerOpen && vm.selectedTab != .chat {
                    Divider().overlay(p.border)
                    HiveDeckChatView(
                        vm: vm,
                        presentationMode: .drawer,
                        onCloseDrawer: { vm.isChatDrawerOpen = false }
                    )
                    .frame(minWidth: 300, idealWidth: 360, maxWidth: 390)
                    .padding(12)
                    .background(p.surface)
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .background(p.bg)
        .foregroundStyle(p.textPrimary)
        .sheet(isPresented: $vm.showPairingSheet) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Pair a Mac (6-Digit TLS-Pinned Code)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Button("Close") { vm.showPairingSheet = false }
                        .buttonStyle(.bordered)
                }
                PairingCardPanel(vm: vm)
            }
            .padding(18)
            .frame(minWidth: 560, minHeight: 420)
            .background(p.bg)
        }
        .alert(item: $vm.pendingPreview) { preview in
            Alert(
                title: Text("\(preview.kind.rawValue) \(preview.nodeName)?"),
                message: Text(preview.summary + (preview.warnings.isEmpty ? "" : "\n\n" + preview.warnings.map(\.message).joined(separator: "\n"))),
                primaryButton: .default(Text("Confirm [y]")) {
                    vm.confirmPendingPreview()
                },
                secondaryButton: .cancel(Text("Cancel [n]")) {
                    vm.cancelPendingPreview()
                }
            )
        }
    }

    private func navTabsRow(p: HiveDeckPalette, compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 14) {
            ForEach(HiveDeckTab.allCases) { tab in
                let active = vm.selectedTab == tab
                Button {
                    vm.selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Text(tab.rawValue)
                            .font(.system(size: compact ? 9.5 : 10.5, weight: active ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Rectangle()
                            .fill(active ? p.blue : Color.clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func themeTogglePill(p: HiveDeckPalette) -> some View {
        HStack(spacing: 2) {
            ForEach(HiveDeckThemeMode.allCases) { mode in
                let selected = vm.themeMode == mode
                Button(mode.rawValue) { vm.themeMode = mode }
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(selected ? .white : p.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(selected ? p.blue : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                    .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
    }

    private func headerBar(p: HiveDeckPalette) -> some View {
        ViewThatFits(in: .horizontal) {
            // Wide single-row header (>= ~1120 px)
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Circle().fill(p.green).frame(width: 6, height: 6)
                        Text("HIVEDECK · LIVE")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(1.0)
                            .foregroundStyle(p.green)
                    }
                    Text("HiveDeck")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("MLX swarm control · native SwiftUI · standalone")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 10)
                navTabsRow(p: p, compact: false)
                Spacer(minLength: 10)

                HStack(spacing: 12) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("SWARM · \(vm.plan.visibleNodes.count) MAC\(vm.plan.visibleNodes.count == 1 ? "" : "S")")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(vm.plan.offlineNodes.isEmpty ? "\(vm.plan.activeNodes.count) active · \(vm.plan.standbyNodes.count) standby" : "\(vm.plan.activeNodes.count) active · \(vm.plan.offlineNodes.count) offline")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(p.textMuted)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    themeTogglePill(p: p)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            // Compact two-row header for narrow windows (860x640, 780x560) — all 7 tabs 100% visible, zero clipping
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Circle().fill(p.green).frame(width: 6, height: 6)
                        Text("HiveDeck")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        Text("HIVEDECK · LIVE")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.green)
                    }
                    Spacer()
                    Text("\(vm.plan.visibleNodes.count) Macs · \(vm.plan.activeNodes.count) active")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.textSecondary)
                    themeTogglePill(p: p)
                }
                HStack {
                    navTabsRow(p: p, compact: true)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(p.surface)
    }

    private func chatDrawerButton(p: HiveDeckPalette, compact: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                vm.toggleChatDrawer()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: vm.isChatDrawerOpen ? "sidebar.right" : "bubble.left.and.bubble.right")
                    .font(.system(size: compact ? 9.5 : 10.5))
                Text(vm.isChatDrawerOpen ? "Hide Chat" : "Chat Drawer")
                    .font(.system(size: compact ? 10 : 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(vm.isChatDrawerOpen ? .white : p.textPrimary)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 5 : 6)
            .background(vm.isChatDrawerOpen ? p.teal.opacity(0.85) : p.card, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(vm.isChatDrawerOpen ? p.teal : p.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func pairMacButton(p: HiveDeckPalette, compact: Bool) -> some View {
        Button {
            vm.showPairingSheet = true
        } label: {
            Text(compact ? "+ Pair Mac" : "+ Pair Mac (6-Digit Code)")
                .font(.system(size: compact ? 10 : 11, weight: .bold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 9 : 12)
                .padding(.vertical, compact ? 5 : 6)
                .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func statusStrip(p: HiveDeckPalette) -> some View {
        let stateColor: Color = {
            switch vm.plan.swarmState {
            case .serving: return p.green
            case .draining: return p.amber
            case .degraded: return p.red
            case .idle: return p.textMuted
            }
        }()
        let shortModel = vm.plan.modelID.split(separator: "/").last.map(String.init) ?? vm.plan.modelID

        return ViewThatFits(in: .horizontal) {
            // Wide single-row status strip
            HStack(spacing: 10) {
                swarmStatePill(stateColor: stateColor, p: p)
                modelPill(shortModel: shortModel, p: p)
                distributedPill(p: p)
                linksPill(p: p, compact: false)
                Spacer(minLength: 8)
                decodeAndGPUSummary(p: p, showBars: true)
                chatDrawerButton(p: p, compact: false)
                pairMacButton(p: p, compact: false)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)

            // Compact two-row status strip for narrow windows (860x640 & 780x560) — Chat Drawer & + Pair Mac always 100% visible!
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    swarmStatePill(stateColor: stateColor, p: p)
                    modelPill(shortModel: shortModel, p: p)
                    distributedPill(p: p)
                    Spacer(minLength: 4)
                    chatDrawerButton(p: p, compact: true)
                    pairMacButton(p: p, compact: true)
                }
                HStack(spacing: 8) {
                    linksPill(p: p, compact: true)
                    Spacer(minLength: 4)
                    decodeAndGPUSummary(p: p, showBars: false)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
        }
        .background(p.bg)
    }

    private func swarmStatePill(stateColor: Color, p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text("SWARM")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textMuted)
            Circle().fill(stateColor).frame(width: 6, height: 6)
            Text(vm.plan.swarmState.rawValue)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(stateColor)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(p.card, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(stateColor.opacity(0.45), lineWidth: 1))
    }

    private func modelPill(shortModel: String, p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text("MODEL")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textMuted)
            Text(shortModel)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(p.card, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
    }

    private func distributedPill(p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text("MLX")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textMuted)
            Text("\(vm.plan.distributionMode.rawValue) · \(vm.plan.shardCount)s")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(p.textPrimary)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(p.card, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
    }

    private func linksPill(p: HiveDeckPalette, compact: Bool) -> some View {
        HStack(spacing: 5) {
            Text("LINKS")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textMuted)
            ForEach(vm.availableLinks, id: \.self) { link in
                LinkBadgeView(linkType: link, palette: p, compact: compact)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(p.card, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
    }

    private func decodeAndGPUSummary(p: HiveDeckPalette, showBars: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 0) {
                Text("SWARM DECODE")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                Text(String(format: "%.1f tok/s", vm.plan.totalDecodeTokPerSec))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textPrimary)
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .trailing, spacing: 0) {
                Text("AVG GPU")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                Text(String(format: "%.0f%%", vm.plan.averageGPUPercent))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textPrimary)
            }
            .fixedSize(horizontal: true, vertical: false)

            if showBars {
                HStack(alignment: .bottom, spacing: 2) {
                    let bars = [0.35, 0.55, 0.45, 0.72, 0.62, 0.80, 0.68, 0.52]
                    ForEach(bars.indices, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(idx < 6 ? p.blue : p.borderStrong)
                            .frame(width: 4, height: CGFloat(6 + bars[idx] * 14))
                    }
                }
            }
        }
    }

    @ViewBuilder private func fleetNodeGrid(columns: [GridItem], nodes: [SwarmNode], compact: Bool, p: HiveDeckPalette) -> some View {
        if columns.count >= max(nodes.count, 1) {
            // Single row: an HStack reports its true content height (LazyVGrid under-reports it,
            // which let the HUD band overlap the node cards on short windows).
            HStack(alignment: .top, spacing: 8) {
                ForEach(nodes) { node in
                    nodeCard(node, compact: compact, p: p)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(nodes) { node in
                    nodeCard(node, compact: compact, p: p)
                }
            }
        }
    }

    private func nodeCard(_ node: SwarmNode, compact: Bool, p: HiveDeckPalette) -> some View {
        FleetNodeCardView(
            node: node,
            palette: p,
            onSelectComputeRole: { role in vm.requestComputeRoleChange(nodeID: node.id, role: role) },
            onToggleResilience: { res in vm.requestToggleResilience(nodeID: node.id, role: res) },
            onJoin: { vm.requestJoin(nodeID: node.id) },
            onDrain: { vm.requestDrain(nodeID: node.id) },
            onRemove: { vm.requestRemove(nodeID: node.id) },
            onlineTargets: vm.onlineReassignTargets(excluding: node.id),
            onReassignRoles: { targetID in vm.requestReassignRoles(fromNodeID: node.id, toNodeID: targetID) },
            compact: compact
        )
    }

    /// Proportional vertical shares for the three Fleet bands (Swarm Macs / GPU HUDs+Compositor / Topology+Feed) with floors.
    static func fleetBandShares(avail: CGFloat, rows: Int, isShort: Bool, compactCards: Bool) -> (top: CGFloat, middle: CGFloat, bottom: CGFloat) {
        let topFloor: CGFloat = rows > 1 ? (isShort ? 300 : 380) : (compactCards ? 232 : 196)
        let bottomFloor: CGFloat = isShort ? 128 : 124
        let middleFloor: CGFloat = isShort ? 118 : 150
        var topH = max(topFloor, avail * (rows > 1 ? 0.56 : 0.37))
        var bottomH = max(bottomFloor, avail * 0.25)
        var middleH = avail - topH - bottomH
        if middleH < middleFloor {
            let deficit = middleFloor - middleH
            let topSlack = max(0, topH - topFloor)
            let bottomSlack = max(0, bottomH - bottomFloor)
            let fromTop = min(topSlack, deficit * 0.6)
            topH -= fromTop
            bottomH -= min(bottomSlack, deficit - fromTop)
            middleH = avail - topH - bottomH
        }
        return (topH, middleH, bottomH)
    }

    private func fleetDashboard(p: HiveDeckPalette) -> some View {
        let visible = vm.plan.visibleNodes
        return GeometryReader { geo in
            let isShort = geo.size.height < 720
            let isNarrowWidth = geo.size.width < 1020
            let gap: CGFloat = isShort ? 3 : 7
            let count = visible.count
            // Dynamic equal-width columns: min(max(nodeCount, 1), 4) on wide viewports,
            // 2 columns on narrow windows when 3+ Macs are linked (5+ wraps and scrolls inside the band).
            let wideCols = min(max(count, 1), 4)
            // Narrow windows keep up to 4 Macs on ONE row (2-column stacking clips Drain/Remove + lower bands at 860x640).
            let cols = wideCols
            let rows = Int(ceil(Double(max(count, 1)) / Double(cols)))
            let columns = Array(repeating: GridItem(.flexible(minimum: 120), spacing: 8), count: cols)
            let needsNodeScroll = count > 4 && rows > 2
            let compactCards = geo.size.width < 1180 || geo.size.height < 820 || rows > 1

            let sectionHeaderH: CGFloat = 16
            let hudHeaderH: CGFloat = 18
            let avail = max(200, geo.size.height - sectionHeaderH - hudHeaderH - gap * 4 - 2)
            let shares = Self.fleetBandShares(avail: avail, rows: rows, isShort: isShort, compactCards: compactCards)
            // Short windows: node band hugs its content; middle/bottom split the remaining height
            // proportionally (middle ~56%) instead of using fixed shares that can undershoot.
            let flexLower = isShort && !needsNodeScroll && rows == 1


            VStack(alignment: .leading, spacing: gap) {
                // Band 1: Swarm Macs — takes its proportional share; cards stretch to fill it.
                MonoSectionHeader(
                    "SWARM MACS · TWO-LAYER ROLE ASSIGNMENT",
                    subtitle: isNarrowWidth ? nil : "Discovered over Bonjour · any Apple Silicon Mac · role changes apply on next request",
                    palette: p
                )

                let nodeGrid = fleetNodeGrid(columns: columns, nodes: visible, compact: compactCards, p: p)

                if needsNodeScroll {
                    ScrollView(.vertical, showsIndicators: true) { nodeGrid }
                        .frame(height: shares.top)
                } else if isShort {
                    // Short windows: the node band takes exactly its compact content height so
                    // Drain/Remove can never be pushed under the HUD band; lower bands share the rest.
                    nodeGrid
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    nodeGrid
                        .frame(height: shares.top, alignment: .top)
                }

                // Band 2: Live GPU HUDs (Left) + MLX Compositor (Right)
                HStack(alignment: .center, spacing: 8) {
                    Text("LIVE GPU HUDS & REAL-TIME TELEMETRY")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    if !isNarrowWidth {
                        Text("USERLAND METAL/IOKIT · ZERO ADMIN PROMPTS")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(p.green.opacity(0.12), in: Capsule())
                            .overlay(Capsule().stroke(p.green.opacity(0.5), lineWidth: 1))
                        Spacer()
                    }
                    Text("1 Hz · last 60 s")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                }
                .padding(.top, 2)

                HStack(alignment: .top, spacing: 8) {
                    fleetHUDRow(nodes: visible, compact: shares.middle < 200, narrow: isNarrowWidth, p: p)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: flexLower ? 96 : nil, maxHeight: flexLower ? .infinity : nil)
                        .frame(height: flexLower ? nil : shares.middle)

                    CompositorMetricsCard(
                        metrics: vm.compositor,
                        palette: p,
                        onRunParity: { vm.runParityGate() },
                        isBusy: vm.isRunningInference,
                        compact: shares.middle < 190
                    )
                    .frame(width: isNarrowWidth ? 222 : 262, alignment: .top)
                    .frame(minHeight: flexLower ? 96 : nil, maxHeight: flexLower ? .infinity : nil)
                    .frame(height: flexLower ? nil : shares.middle, alignment: .top)
                }
                .frame(minHeight: flexLower ? 96 : nil, maxHeight: flexLower ? .infinity : nil)
                .frame(height: flexLower ? nil : shares.middle)
                .layoutPriority(flexLower ? 3 : 0)

                // Band 3: Swarm Topology + Live Self-Heal & Event Feed
                HStack(alignment: .top, spacing: 8) {
                    TopologyCanvasCard(nodes: visible, palette: p)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    LiveSelfHealFeedCard(
                        entries: vm.eventFeed,
                        quorum: vm.quorumStatus,
                        palette: p,
                        onRunDoctor: { vm.runDoctorAudit() },
                        onSimulateSelfHeal: { vm.triggerSelfHealSimulation() },
                        compact: shares.bottom < 150
                    )
                    .frame(width: isNarrowWidth ? 260 : 340)
                    .frame(maxHeight: .infinity)
                }
                .frame(minHeight: flexLower ? 92 : nil, maxHeight: flexLower ? .infinity : nil)
                .frame(height: flexLower ? nil : shares.bottom)
                .layoutPriority(flexLower ? 3 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    /// Live GPU HUD cards laid out on the same dynamic equal-width column rule as the Swarm Macs grid.
    @ViewBuilder
    private func fleetHUDRow(nodes: [SwarmNode], compact: Bool, narrow: Bool, p: HiveDeckPalette) -> some View {
        let count = nodes.count
        if narrow && count >= 3 && false {
            // Narrow windows: 2-column bounded grid (scrolls vertically only inside this band).
            ScrollView(.vertical, showsIndicators: count > 4) {
                LazyVGrid(columns: [GridItem(.flexible(minimum: 120), spacing: 8), GridItem(.flexible(minimum: 120), spacing: 8)], spacing: 8) {
                    ForEach(nodes) { node in
                        MiniTelemetryHUDCard(node: node, palette: p, compact: true)
                    }
                }
            }
        } else if count > 4 {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(nodes) { node in
                        MiniTelemetryHUDCard(node: node, palette: p, compact: compact)
                            .frame(width: 220)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(nodes) { node in
                    MiniTelemetryHUDCard(node: node, palette: p, compact: compact)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    private func telemetryFullView(p: HiveDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MonoSectionHeader("PURE-USERLAND METAL / IOKIT / MACH TELEMETRY", subtitle: "Zero sudo · zero powermetrics · 1 Hz signed /swarm/status", palette: p)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 380), spacing: 12)], spacing: 12) {
                ForEach(vm.plan.visibleNodes) { node in
                    MiniTelemetryHUDCard(node: node, palette: p)
                }
            }
        }
    }
}
