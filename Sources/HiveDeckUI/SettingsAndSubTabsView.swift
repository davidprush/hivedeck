import SwiftUI
import HiveDeckCore
import HiveDeckMLX

public struct PairingCardPanel: View {
    @Bindable var vm: SwarmViewModel

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        PanelDot(palette: p)
                        Text("PAIR A NEW MAC · 6-DIGIT CODE")
                            .font(.system(size: 11, weight: .bold, design: p.mono))
                            .foregroundStyle(p.textPrimary)
                    }
                    Text("TLS pinned · Bonjour discovery · manual IP / host fallback · expires in \(vm.pairingRemainingText)")
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.textMuted)
                }
                Spacer()
                Text(p.label("TLS PINNED"))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(p.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: p.badgeRadius(5)))
                    .overlay(RoundedRectangle(cornerRadius: p.badgeRadius(5)).stroke(p.blue.opacity(0.5), lineWidth: p.hairline))
            }

            // 6 large monospaced digit boxes
            HStack(spacing: 8) {
                ForEach(Array(vm.pairingCode.enumerated()), id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.system(size: 24, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.borderStrong, lineWidth: p.hairline))
                }
            }

            HStack(spacing: 12) {
                Text("Fingerprint: \(vm.localTLSFingerprint)…")
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                if vm.listeningPort > 0 {
                    Text("Port: \(vm.listeningPort)")
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
                Button("Rotate Code") {
                    vm.regeneratePairingCode()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(p.blue)
                .buttonStyle(.plain)
            }

            Divider().overlay(p.border)

            // Bonjour Discovered Peers
            VStack(alignment: .leading, spacing: 6) {
                Text("BONJOUR DISCOVERED PEERS (_hivedeck._tcp)")
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                if vm.discoveredPeers.isEmpty {
                    Text("Listening over Thunderbolt Bridge, Ethernet, and Wi-Fi… Open HiveDeck on another Apple Silicon Mac or use manual host fallback below.")
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.textMuted)
                } else {
                    ForEach(vm.discoveredPeers) { peer in
                        HStack {
                            LinkBadgeView(linkType: peer.linkType, palette: p)
                            Text(peer.displayName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Text(peer.host)
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textMuted)
                            Spacer()
                            Button("Fill Host") {
                                vm.manualHost = peer.host
                                if peer.port > 0 { vm.manualPort = String(peer.port) }
                            }
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.blue)
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            Divider().overlay(p.border)

            // Manual IP / Host Fallback
            VStack(alignment: .leading, spacing: 8) {
                Text("JOIN PEER · MANUAL HOST / IP FALLBACK")
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                HStack(spacing: 8) {
                    TextField("Host or IP (e.g. mac-node.local)", text: $vm.manualHost)
                        .textFieldStyle(.roundedBorder)
                    TextField("Port", text: $vm.manualPort)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 84)
                    TextField("6-digit code", text: $vm.manualCode)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 116)
                    Button {
                        vm.pairManually()
                    } label: {
                        Text(vm.isPairingInFlight ? "Pairing…" : "Pair Now")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isPairingInFlight)
                }

                if let err = vm.pairingErrorMessage {
                    Text(err)
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.red)
                }
                if let ok = vm.pairingSuccessMessage {
                    Text(ok)
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.green)
                }
            }
        }
        .padding(14)
        .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
    }
}

public struct ModelsInferenceTabView: View {
    @Bindable var vm: SwarmViewModel

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 14) {
            MonoSectionHeader("MLX MODEL & LIVE INFERENCE RUNNER", subtitle: "Apple Silicon Metal GPU · pure userland", palette: p)

            // Model picker
            HStack(spacing: 8) {
                ForEach(MLXModelDescriptor.defaultCatalog) { m in
                    let active = vm.plan.modelID == m.modelID
                    Button {
                        vm.plan.modelID = m.modelID
                        vm.plan.estimatedModelGB = m.estimatedMemoryGB
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.displayName)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(active ? .white : p.textPrimary)
                            Text(String(format: "~%.2f GB unified", m.estimatedMemoryGB))
                                .font(.system(size: 9.5, design: p.mono))
                                .foregroundStyle(active ? .white.opacity(0.85) : p.textMuted)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(active ? p.blue : p.card, in: RoundedRectangle(cornerRadius: p.radius(8)))
                        .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(active ? p.blue : p.border, lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Prompt input + Run & Parity Gate buttons
            VStack(alignment: .leading, spacing: 8) {
                Text("VERIFIED MLX PROMPT")
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                TextEditor(text: $vm.promptInput)
                    .font(.system(size: 12, design: p.mono))
                    .frame(height: 68)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: p.hairline))

                HStack(spacing: 10) {
                    Button {
                        vm.runInferencePrompt()
                    } label: {
                        Text(vm.isRunningInference ? "Running MLX…" : "Run MLX Prompt")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunningInference)

                    Button {
                        vm.runParityGate()
                    } label: {
                        Text("Run Parity Gate")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.green)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(p.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.green.opacity(0.5), lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunningInference)
                }

                if let err = vm.inferenceErrorMessage {
                    Text(err)
                        .font(.system(size: 11, design: p.mono))
                        .foregroundStyle(p.red)
                }

                if let res = vm.lastInferenceResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("OUTPUT (\(res.deviceName))")
                                .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                .foregroundStyle(p.green)
                            Spacer()
                            Text(String(format: "decode %.1f tok/s · prefill %.0f tok/s · %d tokens · KV hit %.0f%%", res.decodeTokPerSec, res.prefillTokPerSec, res.tokensGenerated, res.prefixCacheHitRate * 100))
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                        }
                        Text(res.generatedText)
                            .font(.system(size: 12))
                            .foregroundStyle(p.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: p.radius(8)))
                    .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(p.green.opacity(0.4), lineWidth: p.hairline))
                }

                if let parity = vm.lastParityResult {
                    HStack {
                        Text("PARITY GATE: \(parity.passed ? "PASS" : "FAIL")")
                            .font(.system(size: 11, weight: .bold, design: p.mono))
                            .foregroundStyle(parity.passed ? p.green : p.red)
                        Text(parity.summary)
                            .font(.system(size: 10.5, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                        Spacer()
                    }
                    .padding(9)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(12)
            .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
        }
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
                            Text(item.status.rawValue)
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
                .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
                .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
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

public struct SettingsTabView: View {
    @Bindable var vm: SwarmViewModel

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 14) {
            MonoSectionHeader("SETTINGS · PAIRING & APPEARANCE", subtitle: "Zero system password prompts · pure userland", palette: p)

            PairingCardPanel(vm: vm)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    PanelDot(palette: p)
                    Text("APPEARANCE & RUNTIME")
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                }
                Text("Theme")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text("System follows macOS: HiveDeck Dark when macOS is dark, HiveDeck Light when macOS is light. System never resolves to HUDdy or HUDdy Slate.")
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(HiveDeckThemeMode.allCases) { mode in
                        ThemeChoiceCard(mode: mode, selected: vm.themeMode == mode, palette: p) { vm.selectTheme(mode) }
                    }
                }
                HStack {
                    Text("Telemetry Engine")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Text("Pure Userland Metal + IOKit + Mach (0 sudo, 0 LaunchDaemons)")
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.green)
                }
                Divider().overlay(p.border)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Fleet State")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text("Clear saved peers, rotate cluster key, and return this Mac to solo mode")
                            .font(.system(size: 10, design: p.mono))
                            .foregroundStyle(p.textMuted)
                    }
                    Spacer()
                    Button {
                        vm.resetLocalFleet()
                    } label: {
                        Text("Reset Local Fleet")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.red.opacity(0.55), lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
        }
    }
}

struct ThemeChoiceCard: View {
    let mode: HiveDeckThemeMode
    let selected: Bool
    let palette: HiveDeckPalette
    let action: () -> Void

    private var previewLooks: [HiveDeckLook] {
        mode == .system ? [.dark, .light] : [mode.look(systemIsDark: true)]
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 0) {
                    ForEach(previewLooks, id: \.self) { preview($0) }
                }
                .frame(height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: palette.hairline))
                HStack(spacing: 4) {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.blue)
                    }
                    Text(mode.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
                Text(mode.detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(7)
            .frame(maxWidth: 142, alignment: .leading)
            .background(selected ? palette.blue.opacity(0.18) : palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(8)))
            .overlay(RoundedRectangle(cornerRadius: palette.radius(8)).stroke(selected ? palette.blue : palette.border, lineWidth: selected ? 1.5 : palette.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(_ look: HiveDeckLook) -> some View {
        let q = HiveDeckPalette.forLook(look)
        return VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(q.blue).frame(width: 26, height: 4)
            Capsule().fill(q.textMuted.opacity(0.6)).frame(width: 34, height: 3)
        }
        .padding(7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(q.windowColor)
    }
}
