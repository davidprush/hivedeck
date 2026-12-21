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
                            .padding(.vertical, 8)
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
                        Text("\(vm.plan.activeNodes.count) active · \(vm.plan.standbyNodes.count) standby")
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

    private func fleetDashboard(p: HiveDeckPalette) -> some View {
        let visible = vm.plan.visibleNodes
        return GeometryReader { geo in
            let isCompactHeight = geo.size.height < 640
            let isNarrowWidth = geo.size.width < 1020
            let bottomRowHeight: CGFloat = isCompactHeight ? 108 : 122
            let middleRowHeight: CGFloat = isCompactHeight ? 146 : 162

            VStack(alignment: .leading, spacing: isCompactHeight ? 6 : 8) {
                // Section 1: Swarm Macs Two-Layer Role Assignment (fills flexible upper viewport; internal scroll only if 5+ Macs or narrow)
                MonoSectionHeader(
                    "SWARM MACS · TWO-LAYER ROLE ASSIGNMENT",
                    subtitle: isNarrowWidth ? nil : "Discovered over Bonjour · any Apple Silicon Mac · role changes apply on next request",
                    palette: p
                )

                ScrollView(.vertical, showsIndicators: visible.count > 4 || isCompactHeight) {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: isNarrowWidth ? 235 : 240, maximum: 460), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(visible) { node in
                            FleetNodeCardView(
                                node: node,
                                palette: p,
                                onSelectComputeRole: { role in vm.requestComputeRoleChange(nodeID: node.id, role: role) },
                                onToggleResilience: { res in vm.requestToggleResilience(nodeID: node.id, role: res) },
                                onJoin: { vm.requestJoin(nodeID: node.id) },
                                onDrain: { vm.requestDrain(nodeID: node.id) },
                                onRemove: { vm.requestRemove(nodeID: node.id) }
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Section 2: Live GPU HUDs (Left) + MLX Compositor (Right)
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

                HStack(alignment: .top, spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: isNarrowWidth || visible.count > 4) {
                        HStack(alignment: .top, spacing: 8) {
                            let cardW = max(175, (geo.size.width - (isNarrowWidth ? 236 : 276) - CGFloat(max(visible.count - 1, 0)) * 8) / CGFloat(max(min(visible.count, 4), 1)))
                            ForEach(visible) { node in
                                MiniTelemetryHUDCard(node: node, palette: p)
                                    .frame(width: isNarrowWidth ? 186 : cardW)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: middleRowHeight)

                    CompositorMetricsCard(
                        metrics: vm.compositor,
                        palette: p,
                        onRunParity: { vm.runParityGate() },
                        isBusy: vm.isRunningInference
                    )
                    .frame(width: isNarrowWidth ? 222 : 262, height: middleRowHeight, alignment: .top)
                }
                .frame(height: middleRowHeight)

                // Section 3: Swarm Topology (Left) + Live Self-Heal & Event Feed (Right) — ALWAYS 100% visible at bottom!
                HStack(alignment: .top, spacing: 8) {
                    TopologyCanvasCard(nodes: visible, palette: p)
                        .frame(maxWidth: .infinity, maxHeight: bottomRowHeight)

                    LiveSelfHealFeedCard(
                        entries: vm.eventFeed,
                        quorum: vm.quorumStatus,
                        palette: p,
                        onRunDoctor: { vm.runDoctorAudit() },
                        onSimulateSelfHeal: { vm.triggerSelfHealSimulation() }
                    )
                    .frame(width: isNarrowWidth ? 260 : 340, height: bottomRowHeight)
                }
                .frame(height: bottomRowHeight)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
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
