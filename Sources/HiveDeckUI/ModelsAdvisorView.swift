import SwiftUI
import HiveDeckCore
import HiveDeckMLX
import HiveDeckModelFit

/// Live System & Swarm MLX Models Advisor (HiveDeck 2.1.0).
/// Single source of truth from MemoryGuardrail (no hardcoded budget drift),
/// unified Single-Mac + Pooled Multi-Mac Swarm scope switcher, curated Dec 2026 MLX catalog,
/// and unclipped bottom prompt/parity controls (>= 28 px clearance).
public struct ModelsAdvisorView: View {
    @Bindable var vm: SwarmViewModel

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

        VStack(alignment: .leading, spacing: 14) {
            // Top 3-Card Live Budget & Scope Row
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    singleMacBudgetCard(p: p, hw: hw, activeWiredGB: localUsedGB, headroomGB: localHeadroomGB)
                        .frame(maxWidth: .infinity)
                    pooledSwarmBudgetCard(p: p, activeCount: activeNodes.count, pooledBudget: pooledBudget, pooledTotalRAM: pooledTotalRAM)
                        .frame(maxWidth: .infinity)
                    scopeAndKVPolicyCard(p: p, activeCount: activeNodes.count, pooledTotalRAM: pooledTotalRAM)
                        .frame(width: 310)
                }
                VStack(alignment: .leading, spacing: 10) {
                    singleMacBudgetCard(p: p, hw: hw, activeWiredGB: localUsedGB, headroomGB: localHeadroomGB)
                    pooledSwarmBudgetCard(p: p, activeCount: activeNodes.count, pooledBudget: pooledBudget, pooledTotalRAM: pooledTotalRAM)
                    scopeAndKVPolicyCard(p: p, activeCount: activeNodes.count, pooledTotalRAM: pooledTotalRAM)
                }
            }

            // Hard Memory Guardrail Banner when selected model is blocked in active scope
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
                    Spacer(minLength: 8)
                    if vm.modelAdvisorScope == .singleMac && activeNodes.count > 1 && pooledBudget >= selectedAssess.totalRequiredGB {
                        Button("Unlock in swarm scope") {
                            vm.setModelAdvisorScope(.pooledSwarm)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(p.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.green.opacity(0.45), lineWidth: p.hairline))
                        .buttonStyle(.plain)
                    }
                    Button("Switch to recommended model") {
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

            // Model-by-Mac Fit Advisor Table (Feature 1)
            ModelFitMatrixView(vm: vm, compact: false)
                .frame(minHeight: 320)

            // Verified MLX Prompt Runner & Parity Gate (Unclipped with >= 28 px bottom clearance)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(p.label("VERIFIED MLX PROMPT · OUT-OF-PROCESS WORKER"))
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Text(String(format: "Decode %.1f t/s · TTFT %.0f ms · %d-bit KV · Prefix %.0f%%", vm.liveTelemetry.decodeTokPerSec, vm.liveTelemetry.ttftMs, vm.activeKVDecision.kvBits, vm.compositor.prefixCacheHitRate * 100))
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                }

                HStack(alignment: .center, spacing: 10) {
                    TextField("Enter prompt for verified Apple Silicon MLX inference", text: $vm.promptInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                    Button {
                        vm.runInferencePrompt()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill").font(.system(size: 10))
                            Text(vm.isRunningInference ? "Running…" : "Run MLX prompt")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background((vm.isRunningInference || !selectedAssess.allowed) ? p.textMuted : p.blue, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunningInference || !selectedAssess.allowed)

                    Button {
                        vm.runParityGate()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            Text("Run parity gate")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.green)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(p.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.green.opacity(0.50), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunningInference || !selectedAssess.allowed)

                    if vm.isRunningInference {
                        Button {
                            vm.cancelInference()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "stop.fill").font(.system(size: 9))
                                Text("Stop (Esc)")
                            }
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(p.red, in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    }
                }

                if let err = vm.inferenceErrorMessage {
                    Text(err)
                        .font(.system(size: 11, design: p.mono))
                        .foregroundStyle(p.red)
                }

                if let res = vm.lastInferenceResult {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            Text(p.label(res.usedRealMLX ? "LIVE MLX WORKER" : "STUB WORKER"))
                                .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                .foregroundStyle(p.green)
                            Text(String(format: "Prefill %.1f tok/s · Decode %.1f tok/s · TTFT %.0f ms · %d-bit KV · Draft d%d", res.prefillTokPerSec, res.decodeTokPerSec, res.ttftMs, res.kvBitsUsed, res.draftDepthUsed))
                                .font(.system(size: 10.5, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                        }
                        Text(res.generatedText)
                            .font(.system(size: 12))
                            .foregroundStyle(p.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.border, lineWidth: p.hairline))
                }

                if let parity = vm.lastParityResult {
                    HStack(spacing: 8) {
                        Text(p.label(parity.passed ? "PARITY PASS" : "PARITY FAIL"))
                            .font(.system(size: 10, weight: .bold, design: p.mono))
                            .foregroundStyle(parity.passed ? p.green : p.red)
                        Text(parity.summary)
                            .font(.system(size: 11, design: p.mono))
                            .foregroundStyle(p.textPrimary)
                    }
                }
            }
            .padding(14)
            .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
            .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
        }
            // Verified Dec 2026 MLX Catalog Header
            HStack {
                Text("Verified Dec 2026 Optimal MLX Models · Explicit Fit & Functionality Guidance")
                    .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                    .tracking(p.tracking(1.1))
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Text("Verified Hugging Face IDs & Licenses · Scope: \(vm.modelAdvisorScope == .pooledSwarm && activeNodes.count > 1 ? "\(activeNodes.count)-Mac Swarm" : "Single Mac")")
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textMuted)
            }

            // 2-Column Catalog Grid
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 420, maximum: 700), spacing: 12)], spacing: 10) {
                ForEach(MLXModelDescriptor.curatedCatalog) { model in
                    let assess = vm.assessment(for: model)
                    let selected = vm.plan.modelID == model.modelID
                    modelCard(model: model, assess: assess, selected: selected, p: p)
                }
            }

        .padding(.bottom, 32)
    }

    // MARK: - Top Budget Cards

    private func singleMacBudgetCard(p: HiveDeckPalette, hw: HardwareMemoryProfile, activeWiredGB: Double, headroomGB: Double) -> some View {
        let isFocused = vm.modelAdvisorScope == .singleMac
        let fraction = min(1.0, activeWiredGB / max(hw.safeSingleMacGPUBudgetGB, 1.0))
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(p.label("SINGLE-MAC LIVE BUDGET (THIS NODE)"))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Text(p.label("UNIFIED TRUTH"))
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(p.blue)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f GB", hw.safeSingleMacGPUBudgetGB))
                    .font(.system(size: 20, weight: .bold, design: p.mono))
                    .foregroundStyle(p.blue)
                Text(String(format: "of %.1f GB Metal Safe Working Set", hw.physicalRAMGB))
                    .font(.system(size: 10.5, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(p.border.opacity(0.45))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(p.blue)
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 5)
            Text(String(format: "Active Wired: %.1f GB · Free Headroom: %.1f GB · Swap: %.1f GB", activeWiredGB, headroomGB, hw.swapUsedGB))
                .font(.system(size: 9.5, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
        }
        .padding(12)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(isFocused ? p.blue : p.border, lineWidth: isFocused ? 1.4 : p.hairline))
    }

    private func pooledSwarmBudgetCard(p: HiveDeckPalette, activeCount: Int, pooledBudget: Double, pooledTotalRAM: Double) -> some View {
        let isFocused = vm.modelAdvisorScope == .pooledSwarm && activeCount > 1
        let selectedGB = vm.selectedModelDescriptor.estimatedMemoryGB
        let fraction = min(1.0, selectedGB / max(pooledBudget, 1.0))
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(p.label("POOLED \(max(1, activeCount))-MAC SWARM BUDGET (ONLINE)"))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Text(p.label(activeCount > 1 ? "UNLOCKED IN 2.1.0" : "SOLO NODE"))
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(activeCount > 1 ? p.green : p.textMuted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f GB", pooledBudget))
                    .font(.system(size: 20, weight: .bold, design: p.mono))
                    .foregroundStyle(activeCount > 1 ? p.blue : p.textSecondary)
                Text(String(format: "of %.1f GB Pooled (%d Macs)", pooledTotalRAM, max(1, activeCount)))
                    .font(.system(size: 10.5, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(p.border.opacity(0.45))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(p.green)
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 5)
            Text(activeCount > 1 ? "\(vm.parallelismSelection.strategy.shortBadge) · Unlocks 35B–70B swarm models" : "Pair 2+ Apple Silicon Macs to pool unified GPU budgets")
                .font(.system(size: 9.5, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
        }
        .padding(12)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(isFocused ? p.green : p.border, lineWidth: isFocused ? 1.4 : p.hairline))
    }

    private func scopeAndKVPolicyCard(p: HiveDeckPalette, activeCount: Int, pooledTotalRAM: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(p.label("ACTIVE SCOPE & KV POLICY"))
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Text(p.label("ADAPTIVE"))
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(p.purple)
            }

            HStack(spacing: 6) {
                scopePill(title: "Single Mac", active: vm.modelAdvisorScope == .singleMac, p: p) {
                    vm.setModelAdvisorScope(.singleMac)
                }
                scopePill(
                    title: activeCount > 1 ? "\(activeCount)-Mac Swarm (\(Int(pooledTotalRAM.rounded())) GB)" : "Swarm (Offline)",
                    active: vm.modelAdvisorScope == .pooledSwarm && activeCount > 1,
                    enabled: activeCount > 1,
                    p: p
                ) {
                    vm.setModelAdvisorScope(.pooledSwarm)
                }
            }

            Text("KV Cache: Auto 8-bit → 4-bit (active: \(vm.activeKVDecision.kvBits)-bit) · Swap Cap: 2.0 GB")
                .font(.system(size: 9.5, design: p.mono))
                .foregroundStyle(p.textSecondary)
                .lineLimit(1)
        }
        .padding(12)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.panelRadius).stroke(p.border, lineWidth: p.hairline))
    }

    private func scopePill(title: String, active: Bool, enabled: Bool = true, p: HiveDeckPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .bold : .medium, design: p.mono))
                .foregroundStyle(active ? Color.white : (enabled ? p.textPrimary : p.textMuted))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? p.blue : p.border, lineWidth: p.hairline))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Model Card

    private func modelCard(
        model: MLXModelDescriptor,
        assess: MemoryPreflightAssessment,
        selected: Bool,
        p: HiveDeckPalette
    ) -> some View {
        let fitColor: Color = {
            switch assess.status {
            case .recommended: return p.green
            case .fits: return p.green
            case .optimalSwarm: return p.blue
            case .tight: return p.amber
            case .blockedExceedsMemory, .requiresSwarm64GB: return p.red
            }
        }()

        let tokText: String = {
            if model.estimatedTokPerSecSingle.contains("(Swarm)") {
                return model.estimatedTokPerSecSingle
            }
            if let swarmTok = model.estimatedTokPerSecSwarm, vm.modelAdvisorScope == .pooledSwarm && vm.plan.activeNodes.count > 1 {
                return "\(model.estimatedTokPerSecSingle) / \(swarmTok) (Swarm)"
            }
            return model.estimatedTokPerSecSingle
        }()

        return Button {
            vm.selectModel(model)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.displayName)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)

                    if !model.roleTag.isEmpty {
                        Text(model.roleTag)
                            .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                            .foregroundStyle(model.isRecommended24GB ? p.green : p.blue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((model.isRecommended24GB ? p.green : p.blue).opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    }

                    Spacer(minLength: 4)

                    Text(String(format: "%.2f GB", model.estimatedMemoryGB))
                        .font(.system(size: 12, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                }

                Text(model.modelID)
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text("Best For:")
                        .fontWeight(.semibold)
                        .foregroundStyle(p.textPrimary)
                    Text("\(model.bestFor) · Est. \(tokText) · \(model.contextCeilingLabel)")
                        .foregroundStyle(p.textSecondary)
                }
                .font(.system(size: 10.5))
                .lineLimit(2)

                HStack(spacing: 6) {
                    Text(assess.badgeText)
                        .font(.system(size: 9.5, weight: .bold, design: p.mono))
                        .foregroundStyle(fitColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(fitColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))

                    if let sec = assess.secondaryBadge {
                        Text(sec)
                            .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                            .foregroundStyle(assess.allowed ? p.purple : p.amber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((assess.allowed ? p.purple : p.amber).opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    }

                    Spacer(minLength: 4)

                    Text(model.isCustomLicense ? "\(model.upstreamLicense) ⚠" : "\(model.upstreamLicense) ✓")
                        .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(model.isCustomLicense ? p.amber : p.textMuted)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? (assess.allowed ? p.green.opacity(0.10) : p.red.opacity(0.10)) : p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
            .overlay(
                RoundedRectangle(cornerRadius: p.radius(10))
                    .stroke(selected ? (assess.allowed ? p.green : p.red) : p.border, lineWidth: selected ? 1.5 : p.hairline)
            )
        }
        .buttonStyle(.plain)
    }
}


/// Model-by-Mac fit and expected speed matrix (Feature 1).
/// Shows every catalog model across the local Mac and each paired Mac before loading,
/// excluding Macs whose local-models capability flag is off (never hostname-based).
/// Scrolls internally (horizontal + vertical) so it stays readable at 780x560 with zero outer window scroll.
public struct ModelFitMatrixView: View {
    @Bindable var vm: SwarmViewModel
    public var compact: Bool

    private let contextOptions: [Int] = [4096, 8192, 16384, 32768]

    public init(vm: SwarmViewModel, compact: Bool = false) {
        self.vm = vm
        self.compact = compact
    }

    public var body: some View {
        let p = vm.palette
        let nodes = vm.plan.visibleNodes
        let localNode = nodes.first(where: { $0.isLocal })
        let modelColWidth: CGFloat = compact ? 164 : 204
        let macColWidth: CGFloat = compact ? 132 : 156

        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            // Controls strip: context picker, local-models capability mini switch, provenance note
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    contextPickerStrip(p: p)
                    Spacer(minLength: 6)
                    if let local = localNode {
                        localModelsCapabilityToggle(local: local, p: p)
                    }
                    provenancePill(p: p)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        contextPickerStrip(p: p)
                        Spacer(minLength: 4)
                        provenancePill(p: p)
                    }
                    if let local = localNode {
                        localModelsCapabilityToggle(local: local, p: p)
                    }
                }
            }

            // Model column stays pinned. Mac columns scroll horizontally when they cannot all fit.
            GeometryReader { geo in
            let fitted = fittedColumnWidths(available: geo.size.width, macCount: nodes.count, modelPreferred: modelColWidth, macPreferred: macColWidth)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Model")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: fitted.model, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(p.surface.opacity(0.85))
                    ForEach(MLXModelDescriptor.curatedCatalog) { model in
                        let isSelected = vm.plan.modelID == model.modelID
                        modelRowHeader(model: model, selected: isSelected, p: p)
                            .frame(width: fitted.model, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, compact ? 5 : 6)
                            .background(isSelected ? p.blue.opacity(0.08) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture { vm.selectModel(model) }
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView([.vertical, .horizontal], showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(nodes) { node in
                                    macColumnHeader(node: node, p: p)
                                        .frame(width: fitted.mac, alignment: .leading)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 5)
                                        .id(node.id)
                                }
                            }
                            .background(p.surface.opacity(0.85))
                            ForEach(MLXModelDescriptor.curatedCatalog) { model in
                                let isSelected = vm.plan.modelID == model.modelID
                                HStack(spacing: 0) {
                                    ForEach(nodes) { node in
                                        let fit = vm.modelFitResult(for: model, node: node)
                                        fitCell(fit: fit, p: p)
                                            .frame(width: fitted.mac, alignment: .leading)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, compact ? 4 : 5)
                                    }
                                }
                                .background(isSelected ? p.blue.opacity(0.08) : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture { vm.selectModel(model) }
                            }
                        }
                    }
                    .onAppear {
                        if ProcessInfo.processInfo.arguments.contains("--fit-scroll-trailing"), let last = nodes.last {
                            proxy.scrollTo(last.id, anchor: .trailing)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(p.surface.opacity(0.45), in: RoundedRectangle(cornerRadius: p.radius(8)))
            .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(p.border, lineWidth: p.hairline))
            }
        }
    }

    private func fittedColumnWidths(available: CGFloat, macCount: Int, modelPreferred: CGFloat, macPreferred: CGFloat) -> (model: CGFloat, mac: CGFloat) {
        let count = max(macCount, 1)
        let modelOuter = min(modelPreferred + 16, max(136, available * 0.24))
        let remaining = max(0, available - modelOuter)
        let macOuter = remaining / CGFloat(count)
        if macOuter >= 108 {
            return (max(120, modelOuter - 16), max(96, macOuter - 12))
        }
        return (modelPreferred, macPreferred)
    }

    private func contextPickerStrip(p: HiveDeckPalette) -> some View {
        HStack(spacing: 4) {
            Text("Context")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(p.textSecondary)
            ForEach(contextOptions, id: \.self) { ctx in
                let active = (vm.advisorContextOverrideTokens ?? vm.selectedModelDescriptor.recommendedContextTokens) == ctx
                Button("\(ctx / 1024)K") {
                    vm.setAdvisorContextTokens(ctx)
                }
                .font(.system(size: 9.5, weight: active ? .bold : .medium, design: p.mono))
                .foregroundStyle(active ? .white : p.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(active ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? p.blue : p.border, lineWidth: p.hairline))
                .buttonStyle(.plain)
            }
        }
    }

    private func localModelsCapabilityToggle(local: SwarmNode, p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text(compact ? "Local models" : "Local models on this Mac")
                .font(.system(size: compact ? 9.5 : 10, weight: .medium))
                .foregroundStyle(p.textSecondary)
                .lineLimit(1)
            Toggle("", isOn: Binding(
                get: { local.localModelsEnabled },
                set: { vm.setLocalModelsEnabled($0, for: local.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityLabel("Allow local models on \(local.displayName)")
        }
    }

    private func provenancePill(p: HiveDeckPalette) -> some View {
        let hasCal = vm.speedCalibrationStore.totalSampleCount >= SpeedCalibrationStore.minSamplesForBlend
        let label = hasCal ? "Based on recent replies" : "Estimated"
        return Text(label)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(hasCal ? p.green : p.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((hasCal ? p.green : p.textMuted).opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke((hasCal ? p.green : p.border).opacity(0.45), lineWidth: p.hairline))
    }

    private func macColumnHeader(node: SwarmNode, p: HiveDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(node.displayName)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(node.localModelsEnabled ? p.textPrimary : p.textMuted)
                    .lineLimit(1)
                if node.isLocal {
                    Text("This Mac")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(p.blue)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(p.blue.opacity(0.14), in: Capsule())
                }
                if !node.localModelsEnabled {
                    Text("Disabled")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(p.border.opacity(0.35), in: Capsule())
                }
                if !node.isLocal {
                    Spacer(minLength: 2)
                    Toggle("", isOn: Binding(
                        get: { node.localModelsEnabled },
                        set: { vm.setLocalModelsEnabled($0, for: node.id) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .accessibilityLabel("Allow models on \(node.displayName)")
                }
            }
            Text("\(node.chipName) · \(Int(node.memoryTotalGB)) GB")
                .font(.system(size: 9, design: p.mono))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
        }
    }

    private func modelRowHeader(model: MLXModelDescriptor, selected: Bool, p: HiveDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(model.displayName)
                    .font(.system(size: compact ? 11 : 12, weight: .bold))
                    .foregroundStyle(selected ? p.blue : p.textPrimary)
                    .lineLimit(1)
                if model.isMoE {
                    Text("MoE")
                        .font(.system(size: 8.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.purple)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(p.purple.opacity(0.14), in: Capsule())
                }
            }
            HStack(spacing: 5) {
                let resolvedWeightsGB = model.toFitCatalogSpec().resolvedWeightsGB
                Text(String(format: resolvedWeightsGB < 1.0 ? "%.2f GB wt" : "%.1f GB wt", resolvedWeightsGB))
                    .font(.system(size: 9, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                Text("·")
                    .foregroundStyle(p.textMuted)
                Text(model.upstreamLicense)
                    .font(.system(size: 9))
                    .foregroundStyle(model.isCustomLicense ? p.amber : p.textMuted)
                    .lineLimit(1)
            }
        }
    }

    private func fitCell(fit: ModelFitResult, p: HiveDeckPalette) -> some View {
        let tint: Color = {
            switch fit.category {
            case .fits: return p.green
            case .tight: return p.amber
            case .doesNotFit: return p.red
            case .unknown, .excludedByPolicy: return p.textMuted
            }
        }()

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(fit.category.displayLabel)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(tint.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: p.hairline))

                if fit.category != .excludedByPolicy && fit.category != .unknown {
                    Text(String(format: "%.1f/%.1f GB", fit.estimatedPeakMemoryGB, fit.usableBudgetGB))
                        .font(.system(size: 8.5, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
            }

            if let speed = fit.speedEstimate, fit.category != .excludedByPolicy && fit.category != .unknown {
                Text("\(speed.formattedRange) · \(speed.sourceLabel)")
                    .font(.system(size: 10, design: p.mono))
                    .foregroundStyle(fit.category == .doesNotFit ? p.textMuted : p.textPrimary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(fit.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(fit.category == .doesNotFit ? p.red.opacity(0.9) : p.textMuted)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(fit.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let firstSuggestion = fit.suggestions.first, fit.category == .tight || fit.category == .doesNotFit {
                Text(firstSuggestion.displayText)
                    .font(.system(size: 8.5))
                    .foregroundStyle(p.amber)
                    .lineLimit(1)
            }
        }
        .help(fit.reason)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(fit.nodeDisplayName): \(fit.category.displayLabel), \(fit.reason)")
    }
}
