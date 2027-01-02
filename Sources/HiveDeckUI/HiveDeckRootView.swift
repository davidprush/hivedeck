import SwiftUI
import AppKit
import HiveDeckCore

public struct HiveDeckRootView: View {
    @Bindable var vm: SwarmViewModel
    public let inlineSheetsForSnapshot: Bool
    @State private var windowWidth: CGFloat = 1440
    @State private var windowHeight: CGFloat = 960
    @State private var sideways = SidewaysRows()

    public init(vm: SwarmViewModel, inlineSheetsForSnapshot: Bool = false) {
        self.vm = vm
        self.inlineSheetsForSnapshot = inlineSheetsForSnapshot
    }

    public var body: some View {
        let p = vm.palette
        VStack(spacing: 0) {
            if vm.effectiveShowsTopBar {
                VStack(spacing: 0) {
                    if windowHeight >= 660 {
                        Text("HiveDeck — \(vm.selectedTab.chromeTitle)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 31)
                    }
                    headerBar(p: p)
                        .padding(.leading, windowHeight < 660 ? 78 : 0)
                }
                .background(SuiteBacking(.bar))
                .overlay(alignment: .bottom) { p.border.frame(height: p.hairline) }
            }
            statusStrip(p: p)
                .padding(.leading, vm.effectiveShowsTopBar ? 0 : 76)
                .background(SuiteBacking(.bar))
                .overlay(alignment: .bottom) { p.border.frame(height: p.hairline) }

            // The new Dark and Light looks show the notice inside the status strip, so it never takes height from the page.
            if let banner = vm.statusBanner, !p.isNative {
                HStack(spacing: 10) {
                    Text(banner)
                        .font(.system(size: 11, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if !vm.undoStack.isEmpty {
                        Button("Undo") { vm.undoLastChange() }
                            .font(.system(size: 11, weight: .bold, design: p.mono))
                            .foregroundStyle(p.amber)
                            .buttonStyle(.plain)
                    }
                    Button("Dismiss") { vm.statusBanner = nil }
                        .font(.system(size: 10, design: p.mono))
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
                    case .fleet:
                        fleetDashboard(p: p)
                            .padding(.horizontal, 12)
                            .padding(.vertical, p.isNative && windowHeight < 660 ? 1 : (p.isNative && windowWidth < 1020 ? 4 : 6))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    case .chat:
                        HiveDeckChatView(vm: vm, presentationMode: .tab)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .telemetry:
                        telemetryFullView(p: p)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    case .resilience:
                        ScrollView {
                            ResilienceTabView(vm: vm)
                                .padding(12)
                        }
                    case .settings:
                        SettingsTabView(vm: vm)
                            .padding(.horizontal, 12)
                            .padding(.vertical, p.isNative && windowWidth < 1020 ? 4 : 6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if vm.isChatDrawerOpen && vm.selectedTab != .chat {
                    Divider().overlay(p.border)
                    HiveDeckChatView(
                        vm: vm,
                        presentationMode: .drawer,
                        narrow: p.isNative && windowWidth < 1020,
                        onCloseDrawer: { vm.isChatDrawerOpen = false }
                    )
                    .frame(minWidth: 300, idealWidth: p.isNative && windowWidth < 1020 ? 300 : 360, maxWidth: p.isNative && windowWidth < 1020 ? 300 : 390)
                    .padding(12)
                    .background(SuiteBacking(.side))
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .animation(.easeInOut(duration: 0.16), value: vm.showsTopBar)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowWidth = $0.width; windowHeight = $0.height }
        .background(SuiteBacking(.window))
        .background(SuiteWindowLook(dark: p.isDark, native: p.isNative))
        .overlay {
            if inlineSheetsForSnapshot && vm.showPairingSheet {
                ZStack {
                    Color.black.opacity(p.isDark ? 0.45 : 0.25)
                    PairMacSheetView(vm: vm)
                }
            }
        }
        .toolbarBackgroundVisibility(p.isNative ? .hidden : .automatic, for: .windowToolbar)
        .preferredColorScheme(p.isDark ? .dark : .light)
        .foregroundStyle(p.textPrimary)
        .ignoresSafeArea()
        .environment(\.suitePalette, p)
        .environment(\.suiteAwake, inlineSheetsForSnapshot)
        .sheet(isPresented: Binding(get: { !inlineSheetsForSnapshot && vm.showPairingSheet }, set: { vm.showPairingSheet = $0 })) {
            PairMacSheetView(vm: vm)
                .environment(\.suitePalette, p)
                .environment(\.suiteAwake, false)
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
        HStack(spacing: p.isNative ? 2 : (compact ? 10 : 14)) {
            ForEach(HiveDeckTab.allCases) { tab in
                let active = vm.selectedTab == tab
                Button {
                    vm.selectedTab = tab
                } label: {
                    if p.isNative {
                        Text(tab.chromeTitle)
                            .font(.system(size: compact ? 11 : 12, weight: .semibold))
                            .foregroundStyle(active ? p.onPrimary : p.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, compact ? 8 : 11)
                            .frame(height: 26)
                            .background(active ? p.blue : Color.clear, in: RoundedRectangle(cornerRadius: p.controlRadius))
                            .contentShape(RoundedRectangle(cornerRadius: p.controlRadius))
                    } else {
                        VStack(spacing: 3) {
                            Text(tab.rawValue)
                                .font(.system(size: compact ? 9.5 : 10.5, weight: active ? .bold : .medium, design: p.mono))
                                .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Rectangle()
                                .fill(active ? p.blue : Color.clear)
                                .frame(height: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func appIcon(size: CGFloat) -> some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func headerBar(p: HiveDeckPalette) -> some View {
        ViewThatFits(in: .horizontal) {
            // Wide single-row header (>= 1120 px): balanced 3-slot centered layout so the 5-tab bar sits dead-center under "HiveDeck".
            ZStack {
                HStack(spacing: 14) {
                    HStack(spacing: 10) {
                        if p.isNative { appIcon(size: 17) }
                        VStack(alignment: .leading, spacing: 1) {
                            if !p.isNative {
                                HStack(spacing: 5) {
                                    Circle().fill(p.green).frame(width: 6, height: 6)
                                    Text("HIVEDECK · LIVE")
                                        .font(.system(size: 9, weight: .bold, design: p.mono))
                                        .tracking(p.tracking(1.0))
                                        .foregroundStyle(p.green)
                                }
                            }
                            Text("HiveDeck")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                            Text("MLX swarm control · native SwiftUI · standalone")
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(minWidth: 250, alignment: .leading)

                    Spacer(minLength: 360)

                    HStack(spacing: 12) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(p.label("SWARM · \(vm.plan.visibleNodes.count) MAC\(vm.plan.visibleNodes.count == 1 ? "" : "S")"))
                                .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(vm.plan.offlineNodes.isEmpty ? "\(vm.plan.activeNodes.count) active · \(vm.plan.standbyNodes.count) standby" : "\(vm.plan.activeNodes.count) active · \(vm.plan.offlineNodes.count) offline")
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textMuted)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(minWidth: 250, alignment: .trailing)
                }

                navTabsRow(p: p, compact: false)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            // New Dark and Light in narrow windows: one row, so the Fleet page has the height to show every band.
            if p.isNative {
                HStack(spacing: 8) {
                    appIcon(size: 17)
                    Text("HiveDeck")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .fixedSize()
                    navTabsRow(p: p, compact: true)
                        .padding(.leading, 6)
                    Spacer(minLength: 8)
                    Text("\(vm.plan.visibleNodes.count) Macs · \(vm.plan.activeNodes.count) active")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, windowHeight < 660 ? 1 : 4)
            }

            // Compact two-row header for narrow windows (860x640, 780x560) — all 7 tabs 100% visible, zero clipping
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        if p.isNative { appIcon(size: 17) } else { Circle().fill(p.green).frame(width: 6, height: 6) }
                        Text("HiveDeck")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        if !p.isNative {
                            Text("HIVEDECK · LIVE")
                                .font(.system(size: 8.5, weight: .bold, design: p.mono))
                                .foregroundStyle(p.green)
                        }
                    }
                    Spacer()
                    Text("\(vm.plan.visibleNodes.count) Macs · \(vm.plan.activeNodes.count) active")
                        .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                }
                .frame(minHeight: 24)
                HStack {
                    navTabsRow(p: p, compact: true)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(Color.clear)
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
                Text(vm.isChatDrawerOpen ? "Hide chat" : "Chat drawer")
            }
        }
        .buttonStyle(SuitePush(strong: vm.isChatDrawerOpen, compact: compact))
    }

    private func pairMacButton(p: HiveDeckPalette, compact: Bool) -> some View {
        Button(compact ? "Pair a Mac" : "Pair a Mac…") {
            vm.pairSheetStep = .find
            vm.showPairingSheet = true
        }
        .buttonStyle(SuitePush(strong: true, compact: compact))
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
            VStack(spacing: 0) {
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
                if p.isNative, let banner = vm.statusBanner {
                    Divider().overlay(p.border)
                    nativeNotice(banner, p: p)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                }
            }

            // Compact two-row status strip for narrow windows (860x640 & 780x560) — Chat Drawer & + Pair Mac always 100% visible!
            VStack(alignment: .leading, spacing: p.isNative ? (windowHeight < 660 ? 1 : 4) : 7) {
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
                    if p.isNative, let banner = vm.statusBanner {
                        nativeNotice(banner, p: p)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer(minLength: 4)
                    decodeAndGPUSummary(p: p, showBars: false)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, windowHeight < 660 ? 2 : 5)
        }
        .background(Color.clear)
    }

    private func nativeNotice(_ banner: String, p: HiveDeckPalette) -> some View {
        HStack(spacing: 10) {
            Text(banner)
                .font(.system(size: 10.5))
                .foregroundStyle(p.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .help(banner)
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            if !vm.undoStack.isEmpty {
                Button("Undo") { vm.undoLastChange() }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.blue)
                    .buttonStyle(.plain)
                    .fixedSize()
            }
            Button("Dismiss") { vm.statusBanner = nil }
                .font(.system(size: 10.5))
                .foregroundStyle(p.textMuted)
                .buttonStyle(.plain)
                .fixedSize()
        }
    }

    private func swarmStatePill(stateColor: Color, p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text(p.label("SWARM"))
                .font(.system(size: 10, weight: .bold, design: p.mono))
                .foregroundStyle(p.textSecondary)
            Circle().fill(stateColor).frame(width: 6, height: 6)
            Text(p.isNative ? p.label(vm.plan.swarmState.rawValue).lowercased() : vm.plan.swarmState.rawValue)
                .font(.system(size: 11, weight: p.isNative ? .regular : .bold, design: p.mono))
                .foregroundStyle(p.isNative ? p.textMuted : stateColor)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func modelPill(shortModel: String, p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text(p.label("MODEL"))
                .font(.system(size: 10, weight: .bold, design: p.mono))
                .foregroundStyle(p.textSecondary)
            Text(shortModel)
                .font(.system(size: 11, weight: p.isNative ? .regular : .bold))
                .foregroundStyle(p.isNative ? p.textMuted : p.textPrimary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func distributedPill(p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text("MLX")
                .font(.system(size: 10, weight: .bold, design: p.mono))
                .foregroundStyle(p.textSecondary)
            Text("\(vm.plan.distributionMode.rawValue) · \(vm.plan.shardCount)s")
                .font(.system(size: 11, weight: p.isNative ? .regular : .bold, design: p.mono))
                .foregroundStyle(p.isNative ? p.textMuted : p.textPrimary)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func linksPill(p: HiveDeckPalette, compact: Bool) -> some View {
        HStack(spacing: 5) {
            Text(p.label("LINKS"))
                .font(.system(size: 9, weight: .semibold, design: p.mono))
                .foregroundStyle(p.textMuted)
            ForEach(vm.availableLinks, id: \.self) { link in
                LinkBadgeView(linkType: link, palette: p, compact: compact)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .modifier(StatusPill(palette: p, vertical: 4, stroke: p.border))
    }

    private func decodeAndGPUSummary(p: HiveDeckPalette, showBars: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text(p.label("DECODE"))
                    .font(.system(size: 10, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                Text(String(format: "%.1f tok/s", vm.plan.totalDecodeTokPerSec))
                    .font(.system(size: 11, weight: p.isNative ? .regular : .bold, design: p.mono))
                    .foregroundStyle(p.isNative ? p.textMuted : p.textPrimary)
            }
            .fixedSize(horizontal: true, vertical: false)

            HStack(spacing: 5) {
                Text(p.label("AVG GPU"))
                    .font(.system(size: 10, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                Text(String(format: "%.0f%%", vm.plan.averageGPUPercent))
                    .font(.system(size: 11, weight: p.isNative ? .regular : .bold, design: p.mono))
                    .foregroundStyle(p.isNative ? p.textMuted : p.textPrimary)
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

    @ViewBuilder private func fleetNodeGrid(columns: [GridItem], nodes: [SwarmNode], compact: Bool, tight: Bool, cardWidth: CGFloat?, dense: Bool = false, p: HiveDeckPalette) -> some View {
        if let cardWidth {
            // More Macs than fit side by side at a readable width: one row that scrolls sideways.
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(nodes) { node in
                        nodeCard(node, compact: compact, tight: tight, dense: dense, p: p)
                            .frame(maxHeight: .infinity)
                            .frame(width: cardWidth)
                    }
                }
                .scrollTargetLayout()
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollTargetBehavior(.viewAligned)
            .modifier(SidewaysRow(rows: sideways, index: 0, step: cardWidth + 8))
        } else if columns.count >= max(nodes.count, 1) {
            // Single row: an HStack reports its true content height (LazyVGrid under-reports it,
            // which let the HUD band overlap the node cards on short windows).
            HStack(alignment: .top, spacing: 8) {
                ForEach(nodes) { node in
                    nodeCard(node, compact: compact, tight: tight, dense: dense, p: p)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(nodes) { node in
                    nodeCard(node, compact: compact, tight: tight, dense: dense, p: p)
                }
            }
        }
    }

    private func nodeCard(_ node: SwarmNode, compact: Bool, tight: Bool, dense: Bool = false, p: HiveDeckPalette) -> some View {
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
            compact: compact,
            tight: tight,
            dense: dense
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
            let slimEarly = p.isNative && geo.size.width < 700
            let gap: CGFloat = ((slimEarly && geo.size.height < 575) || (p.isNative && geo.size.height < 475)) ? 1 : (isShort ? 3 : 7)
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
            // New Dark and Light: too many Macs, or too little width beside the chat drawer, to keep the cards readable side by side.
            let slim = p.isNative && geo.size.width < 700
            let sideScroll = p.isNative && ((slim && count > 1) || (isShort && count > 4))
            let flexLower = (isShort && !needsNodeScroll && rows == 1) || sideScroll || slim
            // New Dark and Light: bands keep their full content height and the page scrolls when the window is too short,
            // because overlapping bands would show through the translucent cards.
            let fullBands = p.isNative && flexLower
            // Narrow or very short windows use tighter spacing and shorter labels so every band fits and nothing is cut off.
            let tight = p.isNative && (isNarrowWidth || (fullBands && geo.size.height < 510))
            // Sideways rows always show whole cards; the heading says which Macs are in view and steps through the rest.
            let cardsInView = sideScroll ? min(count, max(1, Int((geo.size.width + 8) / 188))) : max(count, 1)
            let cardGaps = 8 * CGFloat(cardsInView - 1)
            let nodeCardWidth: CGFloat? = sideScroll ? (geo.size.width - cardGaps) / CGFloat(cardsInView) : nil
            let compositorWidth: CGFloat = isNarrowWidth ? 222 : 262
            let hudRowWidth = slim ? geo.size.width : geo.size.width - compositorWidth - 8
            let hudCardWidth: CGFloat = (hudRowWidth - cardGaps) / CGFloat(cardsInView)
            // Beside the chat drawer in a short window: the compositor and topology share one row above the event feed, all in the first view.
            let slimFold = slim && geo.size.height < 575
            let slimLastRow = HStack(alignment: .top, spacing: 8) {
                CompositorMetricsCard(
                    metrics: vm.compositor,
                    palette: p,
                    onRunParity: { vm.runParityGate() },
                    isBusy: vm.isRunningInference,
                    compact: true,
                    dense: slimFold
                )
                .frame(width: slimFold ? 226 : 200)
                TopologyCanvasCard(nodes: visible, palette: p, tight: true, dense: slimFold)
            }
            .fixedSize(horizontal: false, vertical: true)

            let bands = VStack(alignment: .leading, spacing: gap) {
                // Band 1: Swarm Macs — takes its proportional share; cards stretch to fill it.
                MonoSectionHeader(
                    "SWARM MACS · TWO-LAYER ROLE ASSIGNMENT",
                    subtitle: isNarrowWidth || (sideScroll && cardsInView < count) || (!isNarrowWidth && count > 1) ? nil : "Discovered over Bonjour · any Apple Silicon Mac · role changes apply on next request",
                    palette: p
                )
                .overlay(alignment: .trailing) {
                    if sideScroll && cardsInView < count {
                        macStepper(visible, inView: cardsInView, p: p)
                    } else if !isNarrowWidth && count > 1 {
                        rolePresetsPill(p: p)
                    }
                }

                let nodeGrid = fleetNodeGrid(columns: columns, nodes: visible, compact: compactCards, tight: tight, cardWidth: nodeCardWidth, dense: slimFold, p: p)

                if needsNodeScroll && !sideScroll {
                    ScrollView(.vertical, showsIndicators: true) { nodeGrid }
                        .frame(height: shares.top)
                } else if isShort || sideScroll {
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
                    Text(p.label("LIVE GPU HUDS & REAL-TIME TELEMETRY"))
                        .font(.system(size: 10, weight: .semibold, design: p.mono))
                        .tracking(p.tracking(1.0))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    if !isNarrowWidth {
                        Text(p.label("USERLAND METAL/IOKIT · ZERO ADMIN PROMPTS"))
                            .font(.system(size: 9, weight: .bold, design: p.mono))
                            .foregroundStyle(p.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(p.green.opacity(0.12), in: Capsule())
                            .overlay(Capsule().stroke(p.green.opacity(0.5), lineWidth: p.hairline))
                        Spacer()
                    }
                    Text("1 Hz · last 60 s")
                        .font(.system(size: 9.5, design: p.mono))
                        .foregroundStyle(p.textMuted)
                }
                .padding(.top, 2)

                if slim {
                    // Beside the chat drawer: the GPU cards and the event feed each take the full width.
                    fleetHUDRow(nodes: visible, compact: true, tight: true, cardWidth: sideScroll ? hudCardWidth : nil, stackRole: namesNeedOwnLine(visible, cardWidth: hudCardWidth), narrow: true, dense: slimFold, p: p)
                        .fixedSize(horizontal: false, vertical: true)
                    // Beside the chat drawer in a short window: the compositor and topology sit between the GPU cards and the event feed.
                    if slimFold { slimLastRow }
                    LiveSelfHealFeedCard(
                        entries: vm.eventFeed,
                        quorum: vm.quorumStatus,
                        palette: p,
                        onRunDoctor: { vm.runDoctorAudit() },
                        onSimulateSelfHeal: { vm.triggerSelfHealSimulation() },
                        compact: true,
                        tight: true
                    )
                    .frame(minHeight: slimFold ? 92 : 98, maxHeight: .infinity)
                    if !slimFold { slimLastRow }
                } else {
                HStack(alignment: .top, spacing: 8) {
                    fleetHUDRow(nodes: visible, compact: shares.middle < 200, tight: tight, cardWidth: sideScroll ? hudCardWidth : nil, stackRole: tight && namesNeedOwnLine(visible, cardWidth: hudCardWidth), narrow: isNarrowWidth, p: p)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: flexLower && !fullBands ? 96 : nil, maxHeight: flexLower ? .infinity : nil)
                        .frame(height: flexLower ? nil : shares.middle)

                    CompositorMetricsCard(
                        metrics: vm.compositor,
                        palette: p,
                        onRunParity: { vm.runParityGate() },
                        isBusy: vm.isRunningInference,
                        compact: shares.middle < 190
                    )
                    .frame(width: compositorWidth, alignment: .top)
                    .frame(minHeight: flexLower && !fullBands ? 96 : nil, maxHeight: flexLower ? .infinity : nil)
                    .frame(height: flexLower ? nil : shares.middle, alignment: .top)
                }
                .frame(minHeight: flexLower && !fullBands ? 96 : nil, maxHeight: flexLower ? .infinity : nil)
                .frame(height: flexLower ? nil : shares.middle)
                .fixedSize(horizontal: false, vertical: fullBands)
                .layoutPriority(flexLower ? 3 : 0)

                // Band 3: Swarm Topology + Live Self-Heal & Event Feed
                HStack(alignment: .top, spacing: 8) {
                    TopologyCanvasCard(nodes: visible, palette: p, tight: tight)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    LiveSelfHealFeedCard(
                        entries: vm.eventFeed,
                        quorum: vm.quorumStatus,
                        palette: p,
                        onRunDoctor: { vm.runDoctorAudit() },
                        onSimulateSelfHeal: { vm.triggerSelfHealSimulation() },
                        compact: shares.bottom < 150,
                        tight: tight
                    )
                    .frame(width: tight ? (geo.size.width * (count > 4 ? 0.53 : 0.55)).rounded() : (isNarrowWidth ? 260 : 340))
                    .frame(maxHeight: .infinity)
                }
                .frame(minHeight: flexLower ? (tight ? 98 : 92) : nil, maxHeight: flexLower ? .infinity : nil)
                .frame(height: flexLower ? nil : shares.bottom)
                .layoutPriority(flexLower ? 3 : 0)
                }
            }

            if fullBands {
                ScrollView(.vertical) {
                    VStack(spacing: gap) {
                        FillOrGrow(height: geo.size.height) { bands }
                    }
                    .frame(width: geo.size.width)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                bands.frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    /// "Macs 1–4 of 6" with step buttons, for rows that hold more Macs than fit.
    private func macStepper(_ nodes: [SwarmNode], inView: Int, p: HiveDeckPalette) -> some View {
        let last = max(0, nodes.count - inView)
        let first = min(last, sideways.first)
        func step(_ symbol: String, _ name: String, to index: Int, enabled: Bool) -> some View {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { sideways.show(index) }
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(enabled ? p.blue : p.textMuted.opacity(0.4))
                    .frame(width: 18, height: 13)
                    .background(p.surface, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .help(name)
            .accessibilityLabel(name)
        }
        return HStack(spacing: 4) {
            Text("Macs \(first + 1)–\(first + inView) of \(nodes.count)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(p.textSecondary)
                .padding(.trailing, 2)
            step("chevron.left", "Previous Macs", to: max(0, first - inView), enabled: first > 0)
            step("chevron.right", "Next Macs", to: min(last, first + inView), enabled: first < last)
        }
        .fixedSize()
    }

    /// True when a Mac name and its role do not fit side by side in a GPU card, so the role moves to its own line.
    private func namesNeedOwnLine(_ nodes: [SwarmNode], cardWidth: CGFloat) -> Bool {
        nodes.contains { node in
            let name = (node.displayName as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .bold)]).width
            let role = ((node.isOffline ? "Offline" : node.computeRole.compactLabel) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 9, weight: .semibold)]).width
            return name + role + 24 > cardWidth
        }
    }

    /// Live GPU HUD cards laid out on the same dynamic equal-width column rule as the Swarm Macs grid.
    @ViewBuilder
    private func fleetHUDRow(nodes: [SwarmNode], compact: Bool, tight: Bool, cardWidth: CGFloat?, stackRole: Bool, narrow: Bool, dense: Bool = false, p: HiveDeckPalette) -> some View {
        let count = nodes.count
        if let cardWidth {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(nodes) { node in
                        MiniTelemetryHUDCard(node: node, palette: p, compact: compact, tight: tight, stackRole: stackRole, dense: dense)
                            .frame(maxHeight: .infinity)
                            .frame(width: cardWidth)
                    }
                }
                .scrollTargetLayout()
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollTargetBehavior(.viewAligned)
            .modifier(SidewaysRow(rows: sideways, index: 1, step: cardWidth + 8))
        } else if narrow && count >= 3 && false {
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
                        MiniTelemetryHUDCard(node: node, palette: p, compact: compact, tight: tight)
                            .frame(width: 220)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(nodes) { node in
                    MiniTelemetryHUDCard(node: node, palette: p, compact: compact, tight: tight, stackRole: stackRole, dense: dense)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    private func rolePresetsPill(p: HiveDeckPalette) -> some View {
        HStack(spacing: 4) {
            Text(p.label("PRESETS"))
                .font(.system(size: 8.5, weight: .bold, design: p.mono))
                .foregroundStyle(p.textMuted)
                .padding(.trailing, 2)
            ForEach(RolePreset.allCases) { preset in
                let active = vm.activeRolePreset == preset
                Button(preset.rawValue) {
                    vm.applyRolePreset(preset)
                }
                .font(.system(size: 9.5, weight: active ? .bold : .medium, design: p.mono))
                .foregroundStyle(active ? Color.white : p.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(active ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(active ? p.blue : p.border, lineWidth: p.hairline))
                .buttonStyle(.plain)
            }
        }
    }

    private func telemetryFullView(p: HiveDeckPalette) -> some View {
        TelemetryTopologyView(vm: vm)
    }
}

/// Gives its content the visible height, and grows only when the content needs more than that.
private struct FillOrGrow: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) }
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: max(height, sizes.map(\.height).max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

/// Status strip item: a bordered box in the HUD looks; plain text (or a tinted capsule) in the new Dark and Light looks.
private struct StatusPill: ViewModifier {
    let palette: HiveDeckPalette
    let vertical: CGFloat
    let stroke: Color
    var nativeFill: Color? = nil

    func body(content: Content) -> some View {
        if !palette.isNative {
            content
                .padding(.horizontal, 8)
                .padding(.vertical, vertical)
                .background(palette.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: 1))
        } else if let nativeFill {
            content
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(nativeFill, in: Capsule())
                .overlay(Capsule().stroke(stroke, lineWidth: palette.hairline))
        } else {
            content
        }
    }
}

/// Keeps the Mac cards and the GPU cards on the same Macs when either row scrolls sideways.
@MainActor @Observable final class SidewaysRows {
    /// Index of the first Mac in view.
    var first = 0
    var positions = [ScrollPosition(), ScrollPosition()]
    @ObservationIgnored var steps: [CGFloat] = [1, 1]
    @ObservationIgnored var phases: [ScrollPhase] = [.idle, .idle]
    @ObservationIgnored var offsets: [CGFloat] = [0, 0]

    func show(_ index: Int) {
        for row in 0..<2 { positions[row].scrollTo(x: CGFloat(index) * steps[row]) }
    }

    func moved(_ row: Int, to offset: CGFloat) {
        offsets[row] = offset
        let macs = offset / steps[row]
        let index = max(0, Int(macs.rounded()))
        if index != first { first = index }
        // Only the row the user moves leads; the other follows without answering back.
        let other = 1 - row
        let leads = phases[row] == .idle ? phases[other] == .idle : phases[row] != .animating
        if leads, abs(offsets[other] - macs * steps[other]) > 1 { positions[other].scrollTo(x: macs * steps[other]) }
    }
}

private struct SidewaysRow: ViewModifier {
    @Bindable var rows: SidewaysRows
    let index: Int
    /// Card width plus the gap after it.
    let step: CGFloat

    func body(content: Content) -> some View {
        content
            .scrollPosition($rows.positions[index])
            .onScrollPhaseChange { _, phase in rows.phases[index] = phase }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, offset in rows.moved(index, to: offset) }
            .onChange(of: step, initial: true) { _, step in rows.steps[index] = step }
    }
}
