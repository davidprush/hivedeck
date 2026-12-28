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
        let hw = vm.hardwareMemoryProfile
        let selectedAssess = vm.selectedModelAssessment

        VStack(alignment: .leading, spacing: 14) {
            MonoSectionHeader(
                "SMART MLX MODEL ADVISOR · MEMORY GUARDRAILS",
                subtitle: String(format: "%.0f GB unified RAM · %.1f GB safe GPU budget · 4-bit KV cache default", hw.physicalRAMGB, hw.safeSingleMacGPUBudgetGB),
                palette: p
            )

            // Hardware & Live Context Telemetry Bar
            HStack(spacing: 8) {
                telemetryBadge(label: "SAFE GPU BUDGET", value: String(format: "%.1f GB", hw.effectiveBudgetGB), tint: p.blue, p: p)
                telemetryBadge(label: "SWAP", value: String(format: "%.1f GB", hw.swapUsedGB), tint: hw.swapUsedGB > 3.5 ? p.amber : p.green, p: p)
                telemetryBadge(label: "DECODE", value: String(format: "%.1f tok/s", vm.liveTelemetry.decodeTokPerSec), tint: p.blue, p: p)
                telemetryBadge(label: "TTFT", value: String(format: "%.0f ms", vm.liveTelemetry.ttftMs), tint: p.green, p: p)
                telemetryBadge(label: "WIRED VRAM", value: String(format: "%.0f%%", vm.liveTelemetry.wiredVRAMPercent), tint: p.textPrimary, p: p)
                telemetryBadge(label: "KV CACHE (4-BIT)", value: String(format: "%.0f MB", vm.liveTelemetry.kvCacheMB), tint: p.purple, p: p)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))

            // Hard Memory Guardrail Banner when selected model is blocked
            if !selectedAssess.allowed {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(p.red)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(selectedAssess.badgeText)
                                .font(.system(size: 12, weight: .bold, design: p.mono))
                                .foregroundStyle(p.red)
                            if let sec = selectedAssess.secondaryBadge {
                                Text(sec)
                                    .font(.system(size: 10, weight: .bold, design: p.mono))
                                    .foregroundStyle(p.amber)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(p.amber.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        Text(selectedAssess.reason)
                            .font(.system(size: 10.5, design: p.mono))
                            .foregroundStyle(p.textPrimary)
                    }
                    Spacer()
                    Button("Switch to Recommended Model") {
                        vm.switchToRecommendedModel()
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: p.radius(10)))
                .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.red.opacity(0.55), lineWidth: 1))
            }

            // Grouped Curated Late-2026 MLX Model Catalog
            ForEach(ModelHardwareTier.allCases, id: \.self) { tier in
                let models = MLXModelDescriptor.curatedCatalog.filter { $0.tier == tier }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(tier.rawValue.uppercased())
                            .font(.system(size: 10, weight: .bold, design: p.mono))
                            .foregroundStyle(p.textPrimary)
                        Text(tier.subtitle)
                            .font(.system(size: 9.5, design: p.mono))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(models) { m in
                            modelAdvisorCard(m, p: p)
                        }
                    }
                }
            }

            // Prompt input + Run / Stop-Cancel & Parity Gate buttons
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("VERIFIED MLX PROMPT · OUT-OF-PROCESS WORKER")
                        .font(.system(size: 9.5, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Text("Upstream license: \(vm.selectedModelDescriptor.upstreamLicense)")
                        .font(.system(size: 9.5, design: p.mono))
                        .foregroundStyle(p.textMuted)
                }
                TextEditor(text: $vm.promptInput)
                    .font(.system(size: 12, design: p.mono))
                    .frame(height: 60)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: p.hairline))

                HStack(spacing: 10) {
                    if vm.isRunningInference {
                        Button {
                            vm.cancelInference()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "stop.fill").font(.system(size: 10))
                                Text("Stop / Cancel (<250 ms)")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(p.red, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button {
                            vm.runInferencePrompt()
                        } label: {
                            Text(selectedAssess.allowed ? "Run MLX Prompt" : "Blocked by Memory Guardrail")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(selectedAssess.allowed ? p.blue : p.textMuted, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .disabled(!selectedAssess.allowed)
                    }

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
                    .disabled(vm.isRunningInference || !selectedAssess.allowed)
                }

                if let err = vm.inferenceErrorMessage {
                    Text(err)
                        .font(.system(size: 10.5, design: p.mono))
                        .foregroundStyle(p.red)
                }

                if let res = vm.lastInferenceResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Text(String(format: "DECODE %.1f tok/s", res.decodeTokPerSec)).foregroundStyle(p.blue)
                            Text(String(format: "TTFT %.0f ms", res.ttftMs)).foregroundStyle(p.green)
                            Text(String(format: "KV HIT %.0f%%", res.prefixCacheHitRate * 100)).foregroundStyle(p.purple)
                            Text("\(res.tokensGenerated) tokens · \(res.deviceName)").foregroundStyle(p.textSecondary)
                        }
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        Text(res.generatedText)
                            .font(.system(size: 12))
                            .foregroundStyle(p.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                }

                if let parity = vm.lastParityResult {
                    HStack(spacing: 8) {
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

    private func modelAdvisorCard(_ m: MLXModelDescriptor, p: HiveDeckPalette) -> some View {
        let active = vm.plan.modelID == m.modelID
        let check = vm.assessment(for: m)
        let badgeColor: Color = switch check.status {
        case .recommended: p.green
        case .fits: p.blue
        case .tight: p.amber
        case .blockedExceedsMemory, .requiresSwarm64GB: p.red
        }
        return Button {
            vm.selectModel(m)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(m.displayName)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(String(format: "%.2f GB", m.estimatedMemoryGB))
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                }
                Text(m.tagline)
                    .font(.system(size: 10))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(check.badgeText)
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    if let sec = check.secondaryBadge {
                        Text(sec)
                            .font(.system(size: 8.5, weight: .semibold, design: p.mono))
                            .foregroundStyle(check.allowed ? p.textSecondary : p.amber)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 4))
                    }
                    Spacer(minLength: 2)
                    Text("License: \(m.upstreamLicense)")
                        .font(.system(size: 8.5, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? badgeColor.opacity(0.12) : p.card, in: RoundedRectangle(cornerRadius: p.radius(8)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(active ? badgeColor : p.border, lineWidth: active ? 1.5 : p.hairline))
        }
        .buttonStyle(.plain)
    }

    private func telemetryBadge(label: String, value: String, tint: Color, p: HiveDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold, design: p.mono))
                .foregroundStyle(p.textMuted)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: p.mono))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: p.hairline))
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
            MonoSectionHeader("SETTINGS · PAIRING, WEB RESEARCH, API BRIDGE & APPEARANCE", subtitle: "Zero system password prompts · pure userland · 100% MIT Swift", palette: p)

            // Phase 2: Web Search & Research Provider Settings
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    PanelDot(palette: p)
                    Text("WEB SEARCH & RESEARCH MODE")
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Text("Untrusted web-content fencing: ALWAYS ON")
                        .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.green)
                }

                HStack(spacing: 8) {
                    ForEach(WebSearchProvider.allCases) { prov in
                        let selected = vm.webSearchSettings.provider == prov
                        Button {
                            vm.webSearchSettings.provider = prov
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(prov.rawValue)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(p.textPrimary)
                                Text(prov.subtitle)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(2)
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? p.purple.opacity(0.16) : p.surface, in: RoundedRectangle(cornerRadius: p.radius(8)))
                            .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(selected ? p.purple : p.border, lineWidth: selected ? 1.5 : p.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if vm.webSearchSettings.provider == .brave {
                    HStack(spacing: 8) {
                        Text("Brave Search API Key")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        SecureField("Optional X-Subscription-Token…", text: $vm.webSearchSettings.braveAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: p.mono))
                    }
                } else if vm.webSearchSettings.provider == .searxng {
                    HStack(spacing: 8) {
                        Text("SearXNG Base URL")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        TextField("http://127.0.0.1:8080", text: $vm.webSearchSettings.searxngBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: p.mono))
                    }
                }
            }
            .padding(14)
            .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))

            // Phase 2: Opt-In Loopback-Only Local API Bridge (OpenAI-compatible + MCP)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    PanelDot(palette: p)
                    Text("LOCAL API BRIDGE · LOOPBACK ONLY (127.0.0.1:11435)")
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Text(vm.apiBridgeRunning ? "RUNNING" : "OFF (DEFAULT)")
                        .font(.system(size: 9.5, weight: .bold, design: p.mono))
                        .foregroundStyle(vm.apiBridgeRunning ? p.green : p.textMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((vm.apiBridgeRunning ? p.green : p.textMuted).opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                }

                Toggle(isOn: Binding(
                    get: { vm.apiBridgeConfig.enabled },
                    set: { vm.toggleLocalAPIBridge($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable OpenAI-Compatible Local API (127.0.0.1:11435/v1)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text("Exposes GET /v1/models and POST /v1/chat/completions strictly on loopback 127.0.0.1 (never 0.0.0.0).")
                            .font(.system(size: 10, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                    }
                }
                .toggleStyle(.switch)

                Toggle(isOn: Binding(
                    get: { vm.apiBridgeConfig.mcpEnabled },
                    set: { vm.toggleMCPServer($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable MCP Server Endpoint (POST /mcp)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text("JSON-RPC 2.0 MCP tools (list_models, list_tree, read_file, search_text, web_search) honoring workspace & memory guardrails.")
                            .font(.system(size: 10, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!vm.apiBridgeConfig.enabled)

                Text(vm.apiBridgeStatusText)
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(vm.apiBridgeRunning ? p.green : p.textMuted)
            }
            .padding(14)
            .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))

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
