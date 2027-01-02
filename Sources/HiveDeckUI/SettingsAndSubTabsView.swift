import SwiftUI
import HiveDeckCore
import HiveDeckMLX

/// Pure, deterministic viewport breakpoints for the unified viewport-locked Settings + Models grid (HiveDeck 2.2.0).
public struct SettingsViewportMetrics: Equatable, Sendable {
    public static let minTwoColumnModelCardWidth: CGFloat = 380

    public let compact: Bool
    public let twoColumn: Bool
    public let narrowPane: Bool
    public let wrapThemeSegments: Bool
    public let cardPadding: CGFloat
    public let gap: CGFloat
    public let pairingColumnWidth: CGFloat
    public let catalogAvailableWidth: CGFloat
    public let catalogColumnCount: Int

    public static func compute(size: CGSize) -> SettingsViewportMetrics {
        let compact = size.width < 1020 || size.height < 720
        let narrowPane = size.width < 680
        let twoColumn = size.width < 860
        let wrapThemeSegments = size.width < 560
        let cardPadding: CGFloat = compact ? 8 : 10
        let gap: CGFloat = compact ? 6 : 8
        let usableW = max(240, size.width - gap)
        let pairingFrac: CGFloat = twoColumn ? 0.43 : 0.37
        let pairingW = narrowPane ? max(240, size.width) : max(260, min(520, floor(usableW * pairingFrac)))
        let catalogOuterW = narrowPane ? size.width : max(220, size.width - pairingW - gap)
        let catalogInnerW = max(180, catalogOuterW - cardPadding * 2)
        let catalogCols = catalogInnerW >= (minTwoColumnModelCardWidth * 2 + gap) ? 2 : 1
        return SettingsViewportMetrics(
            compact: compact,
            twoColumn: twoColumn,
            narrowPane: narrowPane,
            wrapThemeSegments: wrapThemeSegments,
            cardPadding: cardPadding,
            gap: gap,
            pairingColumnWidth: pairingW,
            catalogAvailableWidth: catalogInnerW,
            catalogColumnCount: catalogCols
        )
    }
}

/// Fleet-parity capsule status badge (9 pt bold, 0.14 tint fill, 0.5 pt hairline stroke).
struct FleetCapsuleBadge: View {
    let text: String
    let tint: Color
    let palette: HiveDeckPalette
    var compact: Bool = false

    var body: some View {
        Text(palette.label(text))
            .font(.system(size: 9, weight: .bold, design: palette.mono))
            .foregroundStyle(tint)
            .lineLimit(1)
            .truncationMode(.tail)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 6 : 7)
            .padding(.vertical, compact ? 2 : 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: palette.hairline))
    }
}

public struct PairingCardPanel: View {
    @Bindable var vm: SwarmViewModel
    public var compact: Bool
    public var internalPeerScroll: Bool
    /// Settings shows this Mac's code masked until Reveal is confirmed. The Pair a Mac sheet keeps it visible.
    public var masksCode: Bool

    public init(vm: SwarmViewModel, compact: Bool = false, internalPeerScroll: Bool = false, masksCode: Bool = false) {
        self.vm = vm
        self.compact = compact
        self.internalPeerScroll = internalPeerScroll
        self.masksCode = masksCode
    }

    public var body: some View {
        let p = vm.palette
        let pad: CGFloat = compact ? 8 : 10
        let sp: CGFloat = compact ? 6 : 8

        VStack(alignment: .leading, spacing: sp) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        PanelDot(palette: p)
                        Text(p.label("PAIR A NEW MAC · 6-DIGIT CODE"))
                            .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                            .tracking(p.tracking(0.8))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Text("TLS pinned · Bonjour discovery · manual host fallback · expires in \(vm.pairingRemainingText)")
                        .font(.system(size: compact ? 9 : 10, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 4)
                FleetCapsuleBadge(text: "TLS PINNED", tint: p.blue, palette: p, compact: compact)
            }

            // 6 monospaced digit boxes
            if masksCode {
                MaskedCodeView(code: vm.pairingCode, style: .digitBoxes,
                               fontSize: compact ? 17 : 21, fontDesign: p.mono,
                               textColor: p.textPrimary, buttonColor: p.blue,
                               boxFill: p.surface, boxStroke: p.borderStrong, boxStrokeWidth: p.hairline,
                               boxHeight: compact ? 28 : 38, boxSpacing: compact ? 5 : 7, compact: compact)
            } else {
            HStack(spacing: compact ? 5 : 7) {
                ForEach(Array(vm.pairingCode.enumerated()), id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.system(size: compact ? 17 : 21, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: compact ? 28 : 38)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.borderStrong, lineWidth: p.hairline))
                }
            }
            }

            HStack(spacing: 8) {
                Text("Fingerprint:")
                    .font(.system(size: compact ? 9.5 : 10.5, weight: .medium, design: p.mono))
                    .foregroundStyle(p.textMuted)
                if masksCode {
                    MaskedCodeView(
                        code: vm.settingsFingerprintDisplay,
                        label: "TLS fingerprint",
                        style: .plain,
                        fontSize: compact ? 9.5 : 10.5,
                        fontDesign: .monospaced,
                        textColor: p.textSecondary,
                        buttonColor: p.blue,
                        compact: true
                    )
                } else {
                    Text(vm.settingsFingerprintDisplay)
                        .font(.system(size: compact ? 9 : 10, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                if vm.listeningPort > 0 {
                    Text("Port: \(vm.listeningPort)")
                        .font(.system(size: compact ? 9 : 10, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Rotate code") {
                    vm.regeneratePairingCode()
                }
                .buttonStyle(SuitePush(compact: compact))
            }

            Divider().overlay(p.border)

            // Bonjour Discovered Peers (internally scrollable when embedded in viewport-locked Settings)
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                HStack(spacing: 6) {
                    Text(p.label("BONJOUR DISCOVERED PEERS (_hivedeck._tcp)"))
                        .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if internalPeerScroll {
                        FleetCapsuleBadge(text: "SCROLLS INSIDE SECTION", tint: p.blue, palette: p, compact: true)
                    }
                }

                if internalPeerScroll {
                    ScrollView(.vertical, showsIndicators: true) {
                        peerListContent(p: p)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    peerListContent(p: p)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: internalPeerScroll ? .infinity : nil, alignment: .topLeading)

            Divider().overlay(p.border)

            // Manual IP / Host Fallback
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                Text(p.label("JOIN PEER · ORDERED HOST / IP / TAILSCALE FALLBACK"))
                    .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                HStack(spacing: compact ? 5 : 7) {
                    TextField("Host(s) in order (e.g. 192.0.2.10, peer.local, peer.example.ts.net)", text: $vm.manualHost)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: compact ? 10 : 11))
                    TextField("Port", text: $vm.manualPort)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: compact ? 10 : 11))
                        .frame(width: compact ? 52 : 64)
                    TextField("6-digit code", text: $vm.manualCode)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: compact ? 10 : 11))
                        .frame(width: compact ? 74 : 88)
                    Button {
                        vm.pairManually()
                    } label: {
                        Text(vm.isPairingInFlight ? "Pairing…" : "Pair Now")
                            .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, compact ? 8 : 10)
                            .padding(.vertical, compact ? 4 : 5)
                            .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isPairingInFlight)
                }

                if let err = vm.pairingErrorMessage {
                    Text(err)
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.red)
                        .lineLimit(2)
                }
                if let ok = vm.pairingSuccessMessage {
                    Text(ok)
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.green)
                        .lineLimit(2)
                }

                HStack(spacing: compact ? 5 : 7) {
                    Text(p.label("TAILSCALE ENDPOINT"))
                        .font(.system(size: 9, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                    TextField("Optional (e.g. mac.example.ts.net or 100.64.0.10)", text: $vm.localTailscaleEndpoint)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: compact ? 10 : 10.5))
                    Button("Save") {
                        vm.saveLocalTailscaleEndpoint(vm.localTailscaleEndpoint)
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(p.blue)
                    .buttonStyle(.plain)
                }
                if let tsStatus = vm.tailscaleEndpointStatus {
                    Text(tsStatus)
                        .font(.system(size: 9.5, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
            }
        }
        .padding(pad)
        .frame(maxWidth: .infinity, maxHeight: internalPeerScroll ? .infinity : nil, alignment: .topLeading)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    @ViewBuilder
    private func peerListContent(p: HiveDeckPalette) -> some View {
        if vm.discoveredPeers.isEmpty {
            Text("Listening over Thunderbolt Bridge, Ethernet, and Wi-Fi… For cross-subnet or Tailscale peers, enter ordered addresses below.")
                .font(.system(size: 10, design: p.mono))
                .foregroundStyle(p.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: compact ? 4 : 5) {
                ForEach(vm.discoveredPeers) { peer in
                    HStack(spacing: 6) {
                        LinkBadgeView(linkType: peer.linkType, palette: p)
                        Text(peer.displayName)
                            .font(.system(size: compact ? 11 : 12, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(1)
                        Text(peer.host)
                            .font(.system(size: 10, design: p.mono))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        Button("Fill Host") {
                            vm.manualHost = peer.host
                            if peer.port > 0 { vm.manualPort = String(peer.port) }
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.blue)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, compact ? 5 : 6)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }
}

public struct ModelsInferenceTabView: View {
    @Bindable var vm: SwarmViewModel

    public var body: some View {
        ModelsAdvisorView(vm: vm)
    }
}

public struct ResilienceTabView: View {
    @Bindable var vm: SwarmViewModel

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 14) {
            MonoSectionHeader("RESILIENCE · OWNER / DOCTOR / WITNESS", subtitle: vm.quorumStatus.summary, palette: p)

            HStack(spacing: 10) {
                Button("Run Doctor Health Audit") { vm.runDoctorAudit() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)

                Button("Simulate Worker Drop (Self-Heal Gate)") { vm.triggerSelfHealSimulation() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.amber)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(p.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.amber.opacity(0.5), lineWidth: p.hairline))
                    .buttonStyle(.plain)
            }

            if let report = vm.doctorReport {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(report.checks) { item in
                        HStack {
                            Text(p.displayLabel(item.status.rawValue))
                                .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                .foregroundStyle(item.status == .pass ? p.green : (item.status == .warn ? p.amber : p.red))
                                .frame(width: 44, alignment: .leading)
                            Text(item.name)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Spacer()
                            Text(item.detail)
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                        }
                        .padding(8)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(12)
                .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
                .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
            }

            LiveSelfHealFeedCard(
                entries: vm.eventFeed,
                quorum: vm.quorumStatus,
                palette: p,
                onRunDoctor: { vm.runDoctorAudit() },
                onSimulateSelfHeal: { vm.triggerSelfHealSimulation() }
            )
        }
    }
}

struct SettingsHeaderTextAttribute: TextAttribute {
    enum Part { case heading, note }
    let part: Part
}

/// Settings-only header: one line beside the full note when both fit; otherwise the note moves below.
struct SettingsSectionHeader: View {
    let title: String
    let subtitle: String
    let palette: HiveDeckPalette

    private var heading: Text {
        Text(palette.label(title.uppercased())).customAttribute(SettingsHeaderTextAttribute(part: .heading))
    }

    private var note: Text {
        Text(subtitle).customAttribute(SettingsHeaderTextAttribute(part: .note))
    }

    private func headingView(flexible: Bool = false) -> some View {
        heading
            .font(.system(size: 10.5, weight: .semibold, design: palette.mono))
            .tracking(palette.tracking(1.1))
            .foregroundStyle(palette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .minimumScaleFactor(flexible ? 0.85 : 1)
            .fixedSize(horizontal: !flexible, vertical: true)
    }

    private func noteView(wrapping: Bool = false) -> some View {
        note
            .font(.system(size: 10.5, weight: .regular, design: palette.mono))
            .foregroundStyle(palette.textMuted)
            .lineLimit(wrapping ? nil : 1)
            .fixedSize(horizontal: !wrapping, vertical: true)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                headingView()
                Spacer(minLength: 8)
                noteView()
            }
            VStack(alignment: .leading, spacing: 2) {
                headingView()
                noteView()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                headingView(flexible: true)
                noteView(wrapping: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Unified Viewport-Locked Settings + Models View (HiveDeck 2.2.0).
/// Zero outer window ScrollView: 3-band GeometryReader grid with Fleet typography/card parity.
/// Only the Bonjour discovered peers list, long MLX prompt output, and 10-model catalog scroll internally.
public struct SettingsTabView: View {
    public static let heading = "SETTINGS · MODELS, PAIRING, WEB RESEARCH, API BRIDGE & APPEARANCE"
    static let headerNote = "Zero system password prompts · pure userland · 100% MIT Swift"
    @Bindable var vm: SwarmViewModel
    @State private var showAllCompactSettings: Bool = false

    public init(vm: SwarmViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        let hw = vm.effectiveHardwareProfile
        let selectedAssess = vm.selectedModelAssessment
        let activeNodes = vm.plan.activeNodes
        let pooledTotalRAM = activeNodes.map(\.memoryTotalGB).reduce(0, +)
        let pooledBudget = vm.pooledSwarmBudgetGB
        let localUsedGB = vm.plan.visibleNodes.first(where: \.isLocal)?.telemetry.memoryUsedGB ?? max(4.2, hw.physicalRAMGB - hw.availableMemoryGB)
        let localHeadroomGB = max(0, hw.safeSingleMacGPUBudgetGB - min(localUsedGB, hw.safeSingleMacGPUBudgetGB * 0.6))

        GeometryReader { geo in
            let layout = SettingsViewportMetrics.compute(size: geo.size)
            let prioritizeFitTable = layout.compact && !layout.narrowPane && geo.size.height < 680 && vm.showModelFitMatrix && !showAllCompactSettings
            let content = VStack(alignment: .leading, spacing: layout.gap) {
                SettingsSectionHeader(
                    title: Self.heading,
                    subtitle: Self.headerNote,
                    palette: p
                )

                // BAND 1: Top Live Budget & Scope Row
                if layout.narrowPane {
                    VStack(alignment: .leading, spacing: layout.gap) {
                        compactCombinedBudgetCard(
                            p: p,
                            hw: hw,
                            activeWiredGB: localUsedGB,
                            headroomGB: localHeadroomGB,
                            activeCount: activeNodes.count,
                            pooledBudget: pooledBudget,
                            pooledTotalRAM: pooledTotalRAM,
                            layout: layout
                        )
                        scopeAndKVPolicyCard(
                            p: p,
                            activeCount: activeNodes.count,
                            pooledTotalRAM: pooledTotalRAM,
                            layout: layout
                        )
                    }
                } else if layout.twoColumn {
                    HStack(alignment: .top, spacing: layout.gap) {
                        compactCombinedBudgetCard(
                            p: p,
                            hw: hw,
                            activeWiredGB: localUsedGB,
                            headroomGB: localHeadroomGB,
                            activeCount: activeNodes.count,
                            pooledBudget: pooledBudget,
                            pooledTotalRAM: pooledTotalRAM,
                            layout: layout
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                        scopeAndKVPolicyCard(
                            p: p,
                            activeCount: activeNodes.count,
                            pooledTotalRAM: pooledTotalRAM,
                            layout: layout
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(alignment: .top, spacing: layout.gap) {
                        singleMacBudgetCard(p: p, hw: hw, activeWiredGB: localUsedGB, headroomGB: localHeadroomGB, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        pooledSwarmBudgetCard(p: p, activeCount: activeNodes.count, pooledBudget: pooledBudget, pooledTotalRAM: pooledTotalRAM, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        scopeAndKVPolicyCard(p: p, activeCount: activeNodes.count, pooledTotalRAM: pooledTotalRAM, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                // BAND 2: Middle Settings Row (collapses into a compact strip on short 780x560 viewports so the fit table gets priority height)
                if prioritizeFitTable {
                    HStack(spacing: 8) {
                        Text("Web research, local API bridge & appearance")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Expand settings") {
                            showAllCompactSettings = true
                        }
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(p.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
                    .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
                } else if layout.narrowPane {
                    VStack(alignment: .leading, spacing: layout.gap) {
                        webSearchCard(p: p, layout: layout)
                        localAPIBridgeCard(p: p, layout: layout)
                        appearanceAndRuntimeCard(p: p, layout: layout)
                    }
                } else if layout.twoColumn {
                    VStack(alignment: .leading, spacing: layout.gap) {
                        if showAllCompactSettings && geo.size.height < 680 {
                            HStack {
                                Spacer()
                                Button("Compact for fit table") {
                                    showAllCompactSettings = false
                                }
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(p.blue)
                                .buttonStyle(.plain)
                            }
                        }
                        HStack(alignment: .top, spacing: layout.gap) {
                            webSearchCard(p: p, layout: layout)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            localAPIBridgeCard(p: p, layout: layout)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .fixedSize(horizontal: false, vertical: true)

                        compactAppearanceStrip(p: p, layout: layout)
                    }
                } else {
                    HStack(alignment: .top, spacing: layout.gap) {
                        webSearchCard(p: p, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        localAPIBridgeCard(p: p, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        appearanceAndRuntimeCard(p: p, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                // BAND 3: Bottom Workspace (stacks cleanly in ScrollView on narrow panes)
                if layout.narrowPane {
                    VStack(alignment: .leading, spacing: layout.gap) {
                        PairingCardPanel(vm: vm, compact: true, internalPeerScroll: false, masksCode: true)
                            .frame(maxWidth: .infinity)
                        verifiedMLXPromptCard(p: p, selectedAssess: selectedAssess, layout: layout)
                            .frame(maxWidth: .infinity)
                        modelCatalogCard(
                            p: p,
                            selectedAssess: selectedAssess,
                            activeNodes: activeNodes,
                            pooledBudget: pooledBudget,
                            layout: layout
                        )
                        .frame(maxWidth: .infinity, minHeight: 280)
                    }
                } else {
                    HStack(alignment: .top, spacing: layout.gap) {
                        Group {
                            if prioritizeFitTable {
                                ScrollView(.vertical, showsIndicators: true) {
                                    PairingCardPanel(vm: vm, compact: true, internalPeerScroll: false, masksCode: true)
                                }
                            } else {
                                PairingCardPanel(vm: vm, compact: layout.compact, internalPeerScroll: true, masksCode: true)
                            }
                        }
                        .frame(width: layout.pairingColumnWidth)
                        .frame(maxHeight: .infinity)
                        .clipped()

                        VStack(alignment: .leading, spacing: layout.gap) {
                            if !prioritizeFitTable {
                                verifiedMLXPromptCard(p: p, selectedAssess: selectedAssess, layout: layout)
                            }

                            modelCatalogCard(
                                p: p,
                                selectedAssess: selectedAssess,
                                activeNodes: activeNodes,
                                pooledBudget: pooledBudget,
                                layout: layout
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }

            if layout.narrowPane {
                ScrollView(.vertical, showsIndicators: true) {
                    content
                        .frame(width: max(200, geo.size.width - 4), alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: - Band 1 Cards (Live Budgets & Scope)

    private func singleMacBudgetCard(
        p: HiveDeckPalette,
        hw: HardwareMemoryProfile,
        activeWiredGB: Double,
        headroomGB: Double,
        layout: SettingsViewportMetrics
    ) -> some View {
        let isFocused = vm.modelAdvisorScope == .singleMac
        let fraction = min(1.0, activeWiredGB / max(hw.safeSingleMacGPUBudgetGB, 1.0))

        return VStack(alignment: .leading, spacing: layout.compact ? 4 : 6) {
            HStack(spacing: 6) {
                Text(p.label("SINGLE-MAC LIVE BUDGET (THIS NODE)"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                FleetCapsuleBadge(text: "UNIFIED TRUTH", tint: p.blue, palette: p, compact: layout.compact)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f GB", hw.safeSingleMacGPUBudgetGB))
                    .font(.system(size: layout.compact ? 16 : 19, weight: .bold, design: p.mono))
                    .foregroundStyle(p.blue)
                Text(String(format: "of %.1f GB Metal safe working set", hw.physicalRAMGB))
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(p.border.opacity(0.45))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(p.blue)
                        .frame(width: max(4, barGeo.size.width * fraction))
                }
            }
            .frame(height: 5)
            Text(String(format: "Active wired: %.1f GB · Free headroom: %.1f GB · Swap: %.1f GB", activeWiredGB, headroomGB, hw.swapUsedGB))
                .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(isFocused ? p.blue : p.border, lineWidth: isFocused ? 1.2 : p.hairline))
    }

    private func pooledSwarmBudgetCard(
        p: HiveDeckPalette,
        activeCount: Int,
        pooledBudget: Double,
        pooledTotalRAM: Double,
        layout: SettingsViewportMetrics
    ) -> some View {
        let isFocused = vm.modelAdvisorScope == .pooledSwarm && activeCount > 1
        let selectedGB = vm.selectedModelDescriptor.estimatedMemoryGB
        let fraction = min(1.0, selectedGB / max(pooledBudget, 1.0))

        return VStack(alignment: .leading, spacing: layout.compact ? 4 : 6) {
            HStack(spacing: 6) {
                Text(p.label("POOLED \(max(1, activeCount))-MAC SWARM BUDGET (ONLINE)"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                FleetCapsuleBadge(
                    text: activeCount > 1 ? "UNLOCKED IN 2.1.0" : "SOLO NODE",
                    tint: activeCount > 1 ? p.green : p.textMuted,
                    palette: p,
                    compact: layout.compact
                )
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f GB", pooledBudget))
                    .font(.system(size: layout.compact ? 16 : 19, weight: .bold, design: p.mono))
                    .foregroundStyle(activeCount > 1 ? p.blue : p.textSecondary)
                Text(String(format: "of %.1f GB pooled (%d Macs)", pooledTotalRAM, max(1, activeCount)))
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(p.border.opacity(0.45))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(p.green)
                        .frame(width: max(4, barGeo.size.width * fraction))
                }
            }
            .frame(height: 5)
            Text(activeCount > 1 ? "\(vm.parallelismSelection.strategy.shortBadge) · Unlocks 35B–70B swarm models" : "Pair 2+ Apple Silicon Macs to pool unified GPU budgets")
                .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(isFocused ? p.green : p.border, lineWidth: isFocused ? 1.2 : p.hairline))
    }

    private func compactCombinedBudgetCard(
        p: HiveDeckPalette,
        hw: HardwareMemoryProfile,
        activeWiredGB: Double,
        headroomGB: Double,
        activeCount: Int,
        pooledBudget: Double,
        pooledTotalRAM: Double,
        layout: SettingsViewportMetrics
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(p.label("LIVE GPU BUDGETS (SINGLE & SWARM)"))
                    .font(.system(size: 10, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                FleetCapsuleBadge(text: "UNIFIED TRUTH", tint: p.blue, palette: p, compact: true)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: "Single: %.1f / %.0f GB", hw.safeSingleMacGPUBudgetGB, hw.physicalRAMGB))
                        .font(.system(size: 11.5, weight: .bold, design: p.mono))
                        .foregroundStyle(p.blue)
                    Text(String(format: "Wired %.1f GB · Swap %.1f GB", activeWiredGB, hw.swapUsedGB))
                        .font(.system(size: 9, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
                Divider().frame(height: 24).overlay(p.border)
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: "Swarm: %.1f / %.0f GB", pooledBudget, pooledTotalRAM))
                        .font(.system(size: 11.5, weight: .bold, design: p.mono))
                        .foregroundStyle(activeCount > 1 ? p.green : p.textSecondary)
                    Text("\(max(1, activeCount)) Macs · \(vm.parallelismSelection.strategy.shortBadge)")
                        .font(.system(size: 9, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
            }
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func scopeAndKVPolicyCard(
        p: HiveDeckPalette,
        activeCount: Int,
        pooledTotalRAM: Double,
        layout: SettingsViewportMetrics
    ) -> some View {
        VStack(alignment: .leading, spacing: layout.compact ? 5 : 7) {
            HStack(spacing: 6) {
                Text(p.label("ACTIVE SCOPE & KV POLICY"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                FleetCapsuleBadge(text: "ADAPTIVE", tint: p.purple, palette: p, compact: layout.compact)
            }

            SuiteSegments(
                [
                    (ModelAdvisorScope.singleMac, "Single Mac"),
                    (ModelAdvisorScope.pooledSwarm, activeCount > 1 ? "\(activeCount)-Mac Swarm (\(Int(pooledTotalRAM.rounded())) GB)" : "Swarm (Offline)")
                ],
                Binding(
                    get: { activeCount > 1 ? vm.modelAdvisorScope : .singleMac },
                    set: { vm.setModelAdvisorScope($0) }
                ),
                disabledValues: activeCount > 1 ? [] : [.pooledSwarm],
                compact: layout.compact
            )

            Text("KV Cache: Auto 8-bit → 4-bit (active: \(vm.activeKVDecision.kvBits)-bit) · Swap Cap: 2.0 GB")
                .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                .foregroundStyle(p.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func scopePill(
        title: String,
        active: Bool,
        enabled: Bool = true,
        p: HiveDeckPalette,
        compact: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 10 : 10.5, weight: active ? .bold : .medium, design: p.mono))
                .foregroundStyle(active ? Color.white : (enabled ? p.textPrimary : p.textMuted))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, compact ? 8 : 10)
                .padding(.vertical, compact ? 4 : 5)
                .background(active ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? p.blue : p.border, lineWidth: p.hairline))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Band 2 Cards (Web Search, Local API Bridge, Appearance & Runtime)

    private func webSearchCard(p: HiveDeckPalette, layout: SettingsViewportMetrics) -> some View {
        VStack(alignment: .leading, spacing: layout.compact ? 5 : 7) {
            HStack(spacing: 5) {
                PanelDot(palette: p)
                Text(p.label("WEB SEARCH & RESEARCH MODE"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                FleetCapsuleBadge(text: "FENCING: ALWAYS ON", tint: p.green, palette: p, compact: layout.compact)
            }

            SuiteSegments(
                WebSearchProvider.allCases.map { prov in
                    let label: String = layout.narrowPane ? {
                        switch prov {
                        case .duckDuckGoLite: return "DuckDuckGo"
                        case .brave: return "Brave"
                        case .searxng: return "SearXNG"
                        }
                    }() : prov.rawValue
                    return (prov, label)
                },
                $vm.webSearchSettings.provider,
                compact: layout.compact
            )

            Text(vm.webSearchSettings.provider.subtitle)
                .font(.system(size: layout.compact ? 9.5 : 10.5))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)

            // Fixed-height provider configuration slot so switching DuckDuckGo / Brave / SearXNG never shifts card height
            Group {
                if vm.webSearchSettings.provider == .brave {
                    HStack(spacing: 6) {
                        Text("Brave API Key")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .fixedSize()
                        SuiteEntry("Optional X-Subscription-Token…", $vm.webSearchSettings.braveAPIKey, mono: true, secure: true)
                    }
                } else if vm.webSearchSettings.provider == .searxng {
                    HStack(spacing: 6) {
                        Text("SearXNG URL")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .fixedSize()
                        SuiteEntry("http://127.0.0.1:8080", $vm.webSearchSettings.searxngBaseURL, mono: true)
                    }
                } else {
                    Text("Choosing Brave Search API shows its key field here; SearXNG shows its base URL field.")
                        .font(.system(size: layout.compact ? 9 : 10))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: layout.compact ? 24 : 28, maxHeight: layout.compact ? 24 : 28, alignment: .leading)

            Spacer(minLength: 0)

            Text("Untrusted web content stays fenced from prompts and tool calls.")
                .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func localAPIBridgeCard(p: HiveDeckPalette, layout: SettingsViewportMetrics) -> some View {
        VStack(alignment: .leading, spacing: layout.compact ? 5 : 7) {
            HStack(spacing: 5) {
                PanelDot(palette: p)
                Text(p.label("LOCAL API BRIDGE · LOOPBACK ONLY (127.0.0.1:11435)"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                FleetCapsuleBadge(
                    text: vm.apiBridgeRunning ? "RUNNING" : "OFF (DEFAULT)",
                    tint: vm.apiBridgeRunning ? p.green : p.textMuted,
                    palette: p,
                    compact: layout.compact
                )
            }

            SuiteSwitch(
                "Enable OpenAI-compatible local API",
                "Loopback 127.0.0.1:11435/v1 (GET /v1/models, POST /v1/chat/completions)",
                divider: true,
                compact: layout.compact,
                Binding(get: { vm.apiBridgeConfig.enabled }, set: { vm.toggleLocalAPIBridge($0) })
            )

            SuiteSwitch(
                "Enable MCP Server Endpoint",
                "POST /mcp JSON-RPC 2.0 tools honoring workspace & memory guardrails",
                divider: false,
                compact: layout.compact,
                Binding(get: { vm.apiBridgeConfig.mcpEnabled }, set: { vm.toggleMCPServer($0) })
            )
            .disabled(!vm.apiBridgeConfig.enabled)

            Spacer(minLength: 0)

            Text(vm.apiBridgeStatusText)
                .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                .foregroundStyle(vm.apiBridgeRunning ? p.green : p.textMuted)
                .lineLimit(1)
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func appearanceAndRuntimeCard(p: HiveDeckPalette, layout: SettingsViewportMetrics) -> some View {
        VStack(alignment: .leading, spacing: layout.compact ? 5 : 6) {
            HStack(spacing: 5) {
                PanelDot(palette: p)
                Text(p.label("APPEARANCE & RUNTIME"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 4)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Theme")
                    .font(.system(size: layout.compact ? 11 : 12, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text("System follows macOS and never resolves to HUDdy or HUDdy Slate.")
                    .font(.system(size: layout.compact ? 9 : 10))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            if layout.wrapThemeSegments {
                VStack(spacing: 4) {
                    SuiteSegments(
                        [HiveDeckThemeMode.system, .dark, .light].map { ($0, $0.title) },
                        Binding(get: { vm.themeMode }, set: { vm.selectTheme($0) }),
                        compact: true
                    )
                    SuiteSegments(
                        [HiveDeckThemeMode.huddy, .slate].map { ($0, $0.title) },
                        Binding(get: { vm.themeMode }, set: { vm.selectTheme($0) }),
                        compact: true
                    )
                }
            } else {
                SuiteSegments(
                    HiveDeckThemeMode.allCases.map { ($0, $0.title) },
                    Binding(get: { vm.themeMode }, set: { vm.selectTheme($0) }),
                    compact: layout.compact
                )
            }

            HStack(spacing: 6) {
                Text("Telemetry Engine")
                    .font(.system(size: layout.compact ? 10.5 : 11.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .fixedSize()
                Spacer(minLength: 4)
                Text("Pure Userland Metal + IOKit + Mach (0 sudo, 0 LaunchDaemons)")
                    .font(.system(size: layout.compact ? 9 : 9.5, design: p.mono))
                    .foregroundStyle(p.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Divider().overlay(p.border)

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Local Fleet State")
                        .font(.system(size: layout.compact ? 10.5 : 11.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("Clear saved peers, rotate cluster key, and return this Mac to solo mode")
                        .font(.system(size: layout.compact ? 9 : 9.5, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 4)
                Button {
                    vm.resetLocalFleet()
                } label: {
                    Text("Reset local fleet")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(p.red)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.red.opacity(0.55), lineWidth: p.hairline))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    /// Slim single-row Appearance & Runtime strip used below 860 pt wide so 780×560 keeps zero outer scroll.
    private func compactAppearanceStrip(p: HiveDeckPalette, layout: SettingsViewportMetrics) -> some View {
        HStack(spacing: 8) {
            Text(p.label("THEME"))
                .font(.system(size: 10, weight: .semibold, design: p.mono))
                .foregroundStyle(p.textSecondary)
            HStack(spacing: 4) {
                ForEach(HiveDeckThemeMode.allCases) { mode in
                    let selected = vm.themeMode == mode
                    Button {
                        vm.selectTheme(mode)
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 10, weight: selected ? .bold : .medium))
                            .foregroundStyle(selected ? Color.white : p.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(selected ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? p.blue : p.border, lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 4)
            Text("Pure Userland Metal + IOKit")
                .font(.system(size: 9.5, design: p.mono))
                .foregroundStyle(p.green)
                .lineLimit(1)
            Button {
                vm.resetLocalFleet()
            } label: {
                Text("Reset local fleet")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(p.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.red.opacity(0.55), lineWidth: p.hairline))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, layout.cardPadding)
        .padding(.vertical, 6)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    // MARK: - Band 3 Right Cards (Verified MLX Prompt + 10-Model Catalog)

    private func verifiedMLXPromptCard(
        p: HiveDeckPalette,
        selectedAssess: MemoryPreflightAssessment,
        layout: SettingsViewportMetrics
    ) -> some View {
        VStack(alignment: .leading, spacing: layout.compact ? 5 : 7) {
            HStack(spacing: 6) {
                Text(p.label("VERIFIED MLX PROMPT · OUT-OF-PROCESS WORKER"))
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text(String(format: "Decode %.1f t/s · TTFT %.0f ms · %d-bit KV · Prefix %.0f%%", vm.liveTelemetry.decodeTokPerSec, vm.liveTelemetry.ttftMs, vm.activeKVDecision.kvBits, vm.compositor.prefixCacheHitRate * 100))
                    .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            HStack(alignment: .center, spacing: layout.compact ? 6 : 8) {
                TextField("Enter prompt for verified Apple Silicon MLX inference", text: $vm.promptInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: layout.compact ? 11 : 12))

                Button {
                    vm.runInferencePrompt()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill").font(.system(size: 9))
                        Text(vm.isRunningInference ? "Running…" : "Run MLX prompt")
                    }
                    .font(.system(size: layout.compact ? 10.5 : 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, layout.compact ? 8 : 11)
                    .padding(.vertical, layout.compact ? 5 : 6)
                    .background((vm.isRunningInference || !selectedAssess.allowed) ? p.textMuted : p.blue, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(vm.isRunningInference || !selectedAssess.allowed)

                Button {
                    vm.runParityGate()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                        Text("Run Parity Gate")
                    }
                    .font(.system(size: layout.compact ? 10.5 : 11.5, weight: .semibold))
                    .foregroundStyle(p.green)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, layout.compact ? 8 : 11)
                    .padding(.vertical, layout.compact ? 5 : 6)
                    .background(p.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.green.opacity(0.50), lineWidth: p.hairline))
                }
                .buttonStyle(.plain)
                .disabled(vm.isRunningInference || !selectedAssess.allowed)

                if vm.isRunningInference {
                    Button {
                        vm.cancelInference()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill").font(.system(size: 8.5))
                            Text("Stop (Esc)")
                        }
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(p.red, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }
            }

            // Bounded internal ScrollView for prompt output, errors & parity verdict
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 4) {
                    if let err = vm.inferenceErrorMessage {
                        Text(err)
                            .font(.system(size: 10, design: p.mono))
                            .foregroundStyle(p.red)
                    }
                    if let res = vm.lastInferenceResult {
                        HStack(spacing: 8) {
                            Text(p.label(res.usedRealMLX ? "LIVE MLX WORKER" : "STUB WORKER"))
                                .font(.system(size: 9, weight: .bold, design: p.mono))
                                .foregroundStyle(p.green)
                            Text(String(format: "Prefill %.1f tok/s · Decode %.1f tok/s · TTFT %.0f ms · %d-bit KV · Draft d%d", res.prefillTokPerSec, res.decodeTokPerSec, res.ttftMs, res.kvBitsUsed, res.draftDepthUsed))
                                .font(.system(size: 9.5, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(1)
                        }
                        Text(res.generatedText)
                            .font(.system(size: 11))
                            .foregroundStyle(p.textPrimary)
                            .textSelection(.enabled)
                    }
                    if let parity = vm.lastParityResult {
                        HStack(spacing: 6) {
                            Text(p.label(parity.passed ? "PARITY PASS" : "PARITY FAIL"))
                                .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                .foregroundStyle(parity.passed ? p.green : p.red)
                            Text(parity.summary)
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textPrimary)
                        }
                    }
                    if vm.inferenceErrorMessage == nil && vm.lastInferenceResult == nil && vm.lastParityResult == nil {
                        Text("Results, errors and the parity verdict appear here; Stop (Esc) appears while a prompt is running. Longer output scrolls inside this card.")
                            .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                            .foregroundStyle(p.textMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: layout.compact ? 18 : 22, maxHeight: layout.compact ? 36 : 54)
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func modelCatalogCard(
        p: HiveDeckPalette,
        selectedAssess: MemoryPreflightAssessment,
        activeNodes: [SwarmNode],
        pooledBudget: Double,
        layout: SettingsViewportMetrics
    ) -> some View {
        let scopeText = vm.modelAdvisorScope == .pooledSwarm && activeNodes.count > 1
            ? "\(activeNodes.count)-Mac Swarm"
            : "Single Mac"
        let columns: [GridItem] = Array(
            repeating: GridItem(.flexible(minimum: 180), spacing: layout.gap),
            count: layout.catalogColumnCount
        )

        return VStack(alignment: .leading, spacing: layout.compact ? 5 : 7) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.label("VERIFIED DEC 2026 OPTIMAL MLX MODELS · \(MLXModelDescriptor.curatedCatalog.count) MODELS"))
                        .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !layout.twoColumn {
                        Text("Verified Hugging Face IDs & licenses · Scope: \(scopeText)")
                            .font(.system(size: layout.compact ? 9 : 10, design: p.mono))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Button("Fit table") { vm.showModelFitMatrix = true }
                        .font(.system(size: 9.5, weight: vm.showModelFitMatrix ? .bold : .medium))
                        .foregroundStyle(vm.showModelFitMatrix ? .white : p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(vm.showModelFitMatrix ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(vm.showModelFitMatrix ? p.blue : p.border, lineWidth: p.hairline))
                        .buttonStyle(.plain)
                    Button("Cards") { vm.showModelFitMatrix = false }
                        .font(.system(size: 9.5, weight: !vm.showModelFitMatrix ? .bold : .medium))
                        .foregroundStyle(!vm.showModelFitMatrix ? .white : p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(!vm.showModelFitMatrix ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(!vm.showModelFitMatrix ? p.blue : p.border, lineWidth: p.hairline))
                        .buttonStyle(.plain)
                }
            }

            // Conditional Hard Memory Guardrail Banner tucked inside catalog header only when active
            if !selectedAssess.allowed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(p.red)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(selectedAssess.badgeText)
                                .font(.system(size: 10.5, weight: .bold, design: p.mono))
                                .foregroundStyle(p.red)
                            if let sec = selectedAssess.secondaryBadge {
                                FleetCapsuleBadge(text: sec, tint: p.amber, palette: p, compact: true)
                            }
                        }
                        Text(selectedAssess.reason)
                            .font(.system(size: 9.5, design: p.mono))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    if vm.modelAdvisorScope == .singleMac && activeNodes.count > 1 && pooledBudget >= selectedAssess.totalRequiredGB {
                        Button("Unlock in Swarm") {
                            vm.setModelAdvisorScope(.pooledSwarm)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(p.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.green.opacity(0.45), lineWidth: p.hairline))
                        .buttonStyle(.plain)
                    }
                    Button("Use Recommended") {
                        vm.switchToRecommendedModel()
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: p.radius(8)))
                .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(p.red.opacity(0.55), lineWidth: 1))
            }

            if vm.showModelFitMatrix {
                ModelFitMatrixView(vm: vm, compact: layout.compact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                // Internal ScrollView for the 10-model catalog cards
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: columns, spacing: layout.gap) {
                        ForEach(MLXModelDescriptor.curatedCatalog) { model in
                            let assess = vm.assessment(for: model)
                            let selected = vm.plan.modelID == model.modelID
                            unifiedModelCard(model: model, assess: assess, selected: selected, p: p, layout: layout)
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(layout.cardPadding)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func unifiedModelCard(
        model: MLXModelDescriptor,
        assess: MemoryPreflightAssessment,
        selected: Bool,
        p: HiveDeckPalette,
        layout: SettingsViewportMetrics
    ) -> some View {
        let fitColor: Color = {
            switch assess.status {
            case .recommended, .fits: return p.green
            case .optimalSwarm: return p.blue
            case .tight: return p.amber
            case .blockedExceedsMemory, .requiresSwarm64GB: return p.red
            }
        }()

        return Button {
            vm.selectModel(model)
        } label: {
            VStack(alignment: .leading, spacing: layout.compact ? 4 : 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.displayName)
                        .font(.system(size: layout.compact ? 11.5 : 12.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)

                    if !model.roleTag.isEmpty {
                        FleetCapsuleBadge(
                            text: model.roleTag,
                            tint: model.isRecommended24GB ? p.green : p.blue,
                            palette: p,
                            compact: true
                        )
                    }

                    Spacer(minLength: 4)

                    Text(String(format: "%.2f GB", model.estimatedMemoryGB))
                        .font(.system(size: layout.compact ? 11 : 12, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .layoutPriority(1)
                }

                Text(model.modelID)
                    .font(.system(size: layout.compact ? 9.5 : 10, design: p.mono))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text("Best For:")
                        .fontWeight(.semibold)
                        .foregroundStyle(p.textPrimary)
                    Text(model.bestFor)
                        .foregroundStyle(p.textSecondary)
                }
                .font(.system(size: layout.compact ? 9.5 : 10))
                .lineLimit(1)

                HStack(spacing: 5) {
                    FleetCapsuleBadge(text: assess.badgeText, tint: fitColor, palette: p, compact: true)

                    if let sec = assess.secondaryBadge {
                        FleetCapsuleBadge(
                            text: sec,
                            tint: assess.allowed ? p.purple : p.amber,
                            palette: p,
                            compact: true
                        )
                    }

                    Spacer(minLength: 4)

                    Text(model.isCustomLicense ? "\(model.upstreamLicense) ⚠" : "\(model.upstreamLicense) ✓")
                        .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(model.isCustomLicense ? p.amber : p.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(layout.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? (assess.allowed ? p.green.opacity(0.10) : p.red.opacity(0.10)) : p.surface, in: RoundedRectangle(cornerRadius: p.panelRadius))
            .clipShape(RoundedRectangle(cornerRadius: p.panelRadius))
            .overlay(
                RoundedRectangle(cornerRadius: p.panelRadius)
                    .stroke(selected ? (assess.allowed ? p.green : p.red) : p.border, lineWidth: selected ? 1.4 : p.hairline)
            )
        }
        .buttonStyle(.plain)
    }
}

struct ThemeChoiceCard: View {
    let mode: HiveDeckThemeMode
    let selected: Bool
    let palette: HiveDeckPalette
    var compact: Bool = false
    let action: () -> Void

    private var previewLooks: [HiveDeckLook] {
        mode == .system ? [.dark, .light] : [mode.look(systemIsDark: true)]
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                HStack(spacing: 0) {
                    ForEach(previewLooks, id: \.self) { preview($0) }
                }
                .frame(height: compact ? 26 : 38)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border, lineWidth: palette.hairline))
                HStack(spacing: 3) {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.blue)
                    }
                    Text(mode.title)
                        .font(.system(size: compact ? 10 : 11, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
                Text(mode.detail)
                    .font(.system(size: compact ? 8.5 : 9.5))
                    .foregroundStyle(palette.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(compact ? 5 : 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? palette.blue.opacity(0.18) : palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(8)))
            .overlay(RoundedRectangle(cornerRadius: palette.panelRadius).stroke(selected ? palette.blue : palette.border, lineWidth: selected ? 1.5 : palette.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(_ look: HiveDeckLook) -> some View {
        let q = HiveDeckPalette.forLook(look)
        return VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            Capsule().fill(q.blue).frame(width: compact ? 18 : 26, height: compact ? 3 : 4)
            Capsule().fill(q.textMuted.opacity(0.6)).frame(width: compact ? 22 : 34, height: compact ? 2.5 : 3)
        }
        .padding(compact ? 4 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(q.windowColor)
    }
}
