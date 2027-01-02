import Foundation
import AppKit
import HiveDeckCore
import HiveDeckMLX
import HiveDeckModelFit

extension SwarmViewModel {
    // MARK: - Phase 1: Smart Model Advisor, Memory Guardrails & <250 ms Cancel

    public var selectedModelDescriptor: MLXModelDescriptor {
        MLXModelDescriptor.descriptor(for: plan.modelID)
    }

    public var selectedModelAssessment: MemoryPreflightAssessment {
        assessment(for: selectedModelDescriptor)
    }

    public func assessment(for model: MLXModelDescriptor) -> MemoryPreflightAssessment {
        MemoryGuardrail.assess(
            model: model,
            profile: effectiveHardwareProfile,
            scope: modelAdvisorScope,
            contextTokens: model.recommendedContextTokens
        )
    }

    public func selectModel(_ model: MLXModelDescriptor) {
        plan.modelID = model.modelID
        plan.estimatedModelGB = model.estimatedMemoryGB
        let check = assessment(for: model)
        if !check.allowed {
            inferenceErrorMessage = "\(check.badgeText): \(check.reason)"
        } else {
            inferenceErrorMessage = nil
        }
    }

    public func switchToRecommendedModel() {
        let rec = MemoryGuardrail.recommendedModel(for: effectiveHardwareProfile, scope: modelAdvisorScope)
        plan.modelID = rec.modelID
        plan.estimatedModelGB = rec.estimatedMemoryGB
        inferenceErrorMessage = nil
        statusBanner = "Switched to recommended model: \(rec.displayName)"
        appendFeed(kind: .audit, roleTag: "DOCTOR", message: "Memory guardrail switched model to \(rec.displayName) (\(String(format: "%.2f", rec.estimatedMemoryGB)) GB)")
    }

    @discardableResult
    public func cancelInference() -> Double {
        activeInferenceTask?.cancel()
        activeInferenceTask = nil
        let ms = mlxEngine.cancelActiveInference()
        lastCancelLatencyMs = ms
        isRunningInference = false
        isSearchingWeb = false
        inferenceErrorMessage = String(format: "Inference cancelled in %.0f ms.", ms)
        appendFeed(kind: .recovery, roleTag: "DOCTOR", message: String(format: "Stop/Cancel terminated MLX worker in %.0f ms", ms))
        return ms
    }

    // MARK: - Phase 2: Scoped Project Workspace

    public func openWorkspaceFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Attach Scoped Workspace"
        panel.message = "HiveDeck accesses only files inside this folder (.git, .env, keys & .gitignore are always protected)."
        if panel.runModal() == .OK, let url = panel.url {
            openWorkspace(url: url, persistBookmark: true)
        }
    }

    public func openWorkspace(url: URL, persistBookmark: Bool = true) {
        do {
            try workspaceManager.openWorkspace(url: url, persistBookmark: persistBookmark)
            workspaceRootName = url.lastPathComponent
            workspaceAccessMode = workspaceManager.accessMode
            refreshWorkspace()
            workspaceStatusMessage = "Workspace attached (\(workspaceAccessMode.rawValue))"
        } catch {
            workspaceStatusMessage = error.localizedDescription
        }
    }

    public func setWorkspaceAccessMode(_ mode: WorkspaceAccessMode) {
        workspaceManager.accessMode = mode
        workspaceAccessMode = mode
        workspaceStatusMessage = "Mode: \(mode.rawValue)"
    }

    public func refreshWorkspace() {
        workspaceFiles = (try? workspaceManager.listTree(maxDepth: 4, limit: 200)) ?? []
        workspacePatches = workspaceManager.proposedPatches
        workspaceCommands = workspaceManager.pendingCommands
        workspacePrefixDigest = try? workspaceManager.computeProjectPrefixDigest()
    }

    public func selectWorkspaceFile(_ relativePath: String) {
        workspaceSelectedFile = relativePath
        workspaceSelectedFileContent = (try? workspaceManager.readFile(relativePath: relativePath, offset: 0, limit: 150)) ?? ""
    }

    public func searchWorkspace() {
        let q = workspaceSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            workspaceSearchHits = []
            return
        }
        workspaceSearchHits = (try? workspaceManager.searchText(query: q, caseSensitive: false, limit: 40)) ?? []
    }

    public func approveWorkspacePatch(id: String) {
        do {
            let p = try workspaceManager.approvePatch(id: id)
            refreshWorkspace()
            workspaceStatusMessage = "Applied patch to \(p.relativePath) (Undo snapshot saved)"
        } catch {
            workspaceStatusMessage = error.localizedDescription
        }
    }

    public func rejectWorkspacePatch(id: String) {
        _ = try? workspaceManager.rejectPatch(id: id)
        refreshWorkspace()
        workspaceStatusMessage = "Patch rejected"
    }

    public func undoWorkspacePatch(id: String) {
        do {
            let p = try workspaceManager.undoPatch(id: id)
            refreshWorkspace()
            workspaceStatusMessage = "Restored \(p.relativePath) from Undo snapshot"
        } catch {
            workspaceStatusMessage = error.localizedDescription
        }
    }

    public func approveWorkspaceCommand(id: String) {
        do {
            let res = try workspaceManager.approveAndRunCommand(id: id)
            refreshWorkspace()
            workspaceStatusMessage = "Command exited (\(res.exitCode ?? -1))"
        } catch {
            workspaceStatusMessage = error.localizedDescription
        }
    }

    public func rejectWorkspaceCommand(id: String) {
        _ = try? workspaceManager.rejectCommand(id: id)
        refreshWorkspace()
        workspaceStatusMessage = "Command rejected"
    }

    // MARK: - Phase 2: Opt-In Local API Bridge (Loopback-Only 127.0.0.1:11435)

    public func toggleLocalAPIBridge(_ enabled: Bool) {
        apiBridgeConfig.enabled = enabled
        if !enabled {
            localAPIServer?.stop()
            apiBridgeRunning = false
            apiBridgeStatusText = "Off (loopback 127.0.0.1:\(apiBridgeConfig.port)/v1)"
            return
        }
        let server = ensureAPIBridgeServer()
        let port = apiBridgeConfig.port
        let mcpOn = apiBridgeConfig.mcpEnabled
        Task {
            do {
                let bound = try await server.start(port: port, mcpEnabled: mcpOn)
                await MainActor.run {
                    self.apiBridgeRunning = true
                    self.apiBridgeStatusText = "Listening on http://127.0.0.1:\(bound)/v1" + (mcpOn ? " + /mcp" : "")
                }
            } catch {
                await MainActor.run {
                    self.apiBridgeRunning = false
                    self.apiBridgeConfig.enabled = false
                    self.apiBridgeStatusText = "Failed to bind 127.0.0.1:\(port): \(error.localizedDescription)"
                }
            }
        }
    }

    public func toggleMCPServer(_ enabled: Bool) {
        apiBridgeConfig.mcpEnabled = enabled
        localAPIServer?.setMCPEnabled(enabled)
        if apiBridgeRunning {
            apiBridgeStatusText = "Listening on http://127.0.0.1:\(apiBridgeConfig.port)/v1" + (enabled ? " + /mcp" : "")
        }
    }

    private func ensureAPIBridgeServer() -> LocalAPIBridgeServer {
        if let existing = localAPIServer { return existing }
        let engine = mlxEngine
        let ws = workspaceManager
        let webSvc = webResearchService
        let server = LocalAPIBridgeServer(
            modelsProvider: {
                MLXModelDescriptor.curatedCatalog.map { OpenAIModelInfo(id: $0.modelID) }
            },
            completionHandler: { [weak self] input in
                let activePlan = await MainActor.run { self?.plan ?? SwarmPlan(modelID: "mlx-community/Qwen3.8-27B-4bit", estimatedModelGB: 16.07, nodes: []) }
                let req = InferenceRequest(prompt: input.prompt, modelID: input.model, maxTokens: input.maxTokens, deterministic: true)
                let res = try await engine.runInference(request: req, plan: activePlan)
                return LocalChatCompletionOutput(
                    model: res.modelID,
                    content: res.generatedText,
                    promptTokens: res.promptTokens,
                    completionTokens: res.tokensGenerated
                )
            },
            mcpToolHandler: { [weak self] name, args in
                switch name {
                case "list_models":
                    return MLXModelDescriptor.curatedCatalog.map { "\($0.modelID) (\($0.estimatedMemoryGB) GB, \($0.upstreamLicense))" }.joined(separator: "\n")
                case "list_tree":
                    let entries = try ws.listTree(maxDepth: 4, limit: 150)
                    return entries.map(\.relativePath).joined(separator: "\n")
                case "read_file":
                    guard let path = args["path"] as? String else { throw WorkspaceError.fileNotFound("") }
                    return try ws.readFile(relativePath: path)
                case "search_text":
                    guard let q = args["query"] as? String else { return "" }
                    let hits = try ws.searchText(query: q)
                    return hits.map { "\($0.relativePath):\($0.lineNumber): \($0.lineText)" }.joined(separator: "\n")
                case "web_search":
                    guard let q = args["query"] as? String else { return "" }
                    let settings = await MainActor.run { self?.webSearchSettings ?? WebSearchSettings() }
                    let cites = try await webSvc.search(query: q, settings: settings)
                    return cites.map { "[\($0.index)] \($0.title) — \($0.url)" }.joined(separator: "\n")
                default:
                    return "Unknown MCP tool: \(name)"
                }
            }
        )
        localAPIServer = server
        return server
    }

    // MARK: - Deterministic Generic Fixtures for Retina 2560x1600 Renders (Zero Private Names)

    public func applyV2FixtureScenario(_ scenario: String) {
        discoveredPeers = []
        // Rename fixture nodes to clean generic Apple Mac names for v2.0.0 renders
        let genericNames = ["MacBook Pro", "MacBook Air", "Mac Studio", "Mac mini"]
        for i in plan.nodes.indices {
            if i < genericNames.count {
                plan.nodes[i].displayName = genericNames[i]
                plan.nodes[i].hostAddress = "mac-\(i + 1).local"
            }
            plan.nodes[i].memoryTotalGB = 24.0
            var chip = plan.nodes[i].chipName
            if let cut = chip.range(of: " · ") {
                chip = String(chip[..<cut.lowerBound])
            }
            if chip.hasSuffix(" GB") {
                chip = "Apple Silicon"
            }
            plan.nodes[i].chipName = chip + " · 24 GB"
        }
        plan.modelID = "mlx-community/Qwen3.8-27B-4bit"
        plan.estimatedModelGB = 16.07
        hardwareMemoryProfile = HardwareMemoryProfile.simulated(physicalRAMGB: 24.0)
        liveTelemetry = InferenceTelemetrySnapshot(
            decodeTokPerSec: 42.6,
            prefillTokPerSec: 388.0,
            ttftMs: 118.0,
            wiredVRAMPercent: 61.0,
            kvCacheMB: 256.0,
            contextTokensUsed: 1840,
            contextTokensLimit: 8192,
            kvBits: 4,
            prefixCacheHitRate: 0.78
        )

        switch scenario {
        case "advisor", "models-single":
            selectedTab = .settings
            modelAdvisorScope = .singleMac
            if let big = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "nightmedia/Qwen3-Coder-Next-mxfp4-mlx" }) {
                selectModel(big)
            }
        case "models-swarm":
            selectedTab = .settings
            modelAdvisorScope = .pooledSwarm
            if let big = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "nightmedia/Qwen3-Coder-Next-mxfp4-mlx" }) {
                selectModel(big)
            }
            liveTelemetry = InferenceTelemetrySnapshot(
                decodeTokPerSec: 48.4,
                prefillTokPerSec: 612.0,
                ttftMs: 142.0,
                wiredVRAMPercent: 72.0,
                kvCacheMB: 512.0,
                contextTokensUsed: 8192,
                contextTokensLimit: 65536,
                kvBits: 4,
                prefixCacheHitRate: 0.74
            )
            compositor = CompositorMetrics(prefixCacheHitRate: 0.74, speculativeAcceptRate: 0.82, speedupVsSingleMac: 1.8, draftDepth: 3, parityStatus: .pass)
        case "telemetry", "telemetry-topology":
            selectedTab = .telemetry
            modelAdvisorScope = .pooledSwarm
            if let rec = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen3.8-27B-4bit" }) {
                selectModel(rec)
            }
            liveTelemetry = InferenceTelemetrySnapshot(
                decodeTokPerSec: 48.4,
                prefillTokPerSec: 612.0,
                ttftMs: 142.0,
                wiredVRAMPercent: 68.0,
                kvCacheMB: 410.0,
                contextTokensUsed: 6144,
                contextTokensLimit: 32768,
                kvBits: 4,
                prefixCacheHitRate: 0.74
            )
            compositor = CompositorMetrics(prefixCacheHitRate: 0.74, speculativeAcceptRate: 0.84, speedupVsSingleMac: 1.8, draftDepth: 3, parityStatus: .pass)
            telemetryHistory = TelemetryHistoryBuffer.seededFixture(baseDecode: 48.4, baseVRAM: 40.1, tbRTT: 0.18, wifiRTT: 2.40)
        case "workspace":
            selectedTab = .chat
            showWorkspacePanel = true
            if let rec = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen3.8-27B-4bit" }) {
                selectModel(rec)
            }
            workspaceRootName = "swift-mlx-demo"
            workspaceAccessMode = .readWrite
            workspacePrefixDigest = "a4f9c210e8b1"
            workspaceStatusMessage = "Scoped bookmark active · .env & .git blocked"
            workspaceFiles = [
                WorkspaceTreeEntry(relativePath: "Package.swift", isDirectory: false, sizeBytes: 1420),
                WorkspaceTreeEntry(relativePath: "Sources", isDirectory: true, sizeBytes: 0),
                WorkspaceTreeEntry(relativePath: "Sources/MemoryGuard.swift", isDirectory: false, sizeBytes: 3840),
                WorkspaceTreeEntry(relativePath: "Sources/WorkerClient.swift", isDirectory: false, sizeBytes: 5120),
                WorkspaceTreeEntry(relativePath: "Tests/GuardTests.swift", isDirectory: false, sizeBytes: 2690)
            ]
            workspacePatches = [
                ProposedPatch(
                    relativePath: "Sources/MemoryGuard.swift",
                    summary: "Enforce 4-bit quantized KV-cache budget before loading weights",
                    originalContent: "let kvBits: Int? = nil\nlet safeBudgetGB = physicalGB * 0.85",
                    proposedContent: "let kvBits: Int? = 4\nlet safeBudgetGB = min(workingSetGB, physicalGB * 0.72)",
                    unifiedDiff: """
                    --- a/Sources/MemoryGuard.swift
                    +++ b/Sources/MemoryGuard.swift
                    @@ -12,2 +12,2 @@
                    -let kvBits: Int? = nil
                    -let safeBudgetGB = physicalGB * 0.85
                    +let kvBits: Int? = 4
                    +let safeBudgetGB = min(workingSetGB, physicalGB * 0.72)
                    """,
                    status: .pending,
                    hasUndoSnapshot: false
                )
            ]
            workspaceCommands = [
                PendingCommandRequest(
                    executable: "swift",
                    arguments: ["test", "--filter", "GuardTests"],
                    reason: "Verify updated 4-bit KV-cache memory guardrail unit tests inside scoped workspace",
                    status: .pendingApproval
                )
            ]
            chatMessages = [
                HiveDeckChatMessage(role: .user, content: "Review Sources/MemoryGuard.swift and tighten the 24 GB KV-cache guardrail."),
                HiveDeckChatMessage(
                    role: .assistant,
                    content: "I inspected Sources/MemoryGuard.swift and prepared a unified diff enabling 4-bit QuantizedKVCache by default and capping the safe GPU budget to 72% of unified RAM. Review and click Approve (with automatic Undo snapshot) on the right.",
                    metrics: ChatTurnMetrics(decodeTokPerSec: 42.6, prefillTokPerSec: 388.0, tokensGenerated: 44, prefixCacheHitRate: 0.78, deviceName: "Apple M4 Pro", ttftMs: 118, wiredVRAMPercent: 61, kvCacheMB: 256, schemaVersion: 1, queueMs: 0, loadMs: 0, promptTokens: 1820, contextUsedTokens: 1864, contextLimitTokens: 8192, truncatedTokens: 0, status: .completed, isStubWorker: false)
                )
            ]
        case "research":
            selectedTab = .chat
            showWorkspacePanel = false
            researchModeEnabled = true
            if let gemma = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/gemma-4-26b-a4b-it-4bit" }) {
                selectModel(gemma)
            }
            let cites = [
                WebCitation(index: 1, title: "MLX Swift 0.33 Memory Limits & Wired Budget", url: "https://github.com/ml-explore/mlx-swift", domain: "github.com", snippet: "Use Memory.memoryLimit and Memory.cacheLimit to bound Apple Silicon GPU allocation."),
                WebCitation(index: 2, title: "4-Bit Quantized KV Cache in MLX LM", url: "https://github.com/ml-explore/mlx-swift-lm", domain: "github.com", snippet: "Setting kvBits = 4 cuts KV-cache footprint by ~4x on 24 GB Apple Silicon Macs."),
                WebCitation(index: 3, title: "Apple Metal Recommended Working Set Size", url: "https://developer.apple.com/documentation/metal/mtldevice/recommendedmaxworkingsetsize", domain: "developer.apple.com", snippet: "Query recommendedMaxWorkingSetSize before allocating large ML buffers.")
            ]
            chatMessages = [
                HiveDeckChatMessage(role: .user, content: "How does 4-bit quantized KV cache interact with Metal recommendedMaxWorkingSetSize on a 24 GB Apple Silicon Mac?"),
                HiveDeckChatMessage(
                    role: .assistant,
                    content: "On a 24 GB Apple Silicon Mac, Metal typically reports a ~17.3 GB recommendedMaxWorkingSetSize [3]. Setting MLX Memory.memoryLimit and Memory.cacheLimit within that budget prevents WindowServer stalls [1], while enabling 4-bit quantized KV cache (kvBits = 4) reduces KV-cache memory by roughly 4x so 26B–27B 4-bit models stay safely inside the 17.3 GB GPU envelope [2].",
                    metrics: ChatTurnMetrics(decodeTokPerSec: 54.2, prefillTokPerSec: 412.0, tokensGenerated: 68, prefixCacheHitRate: 0.64, deviceName: "Apple M4 Pro", ttftMs: 96, wiredVRAMPercent: 58, kvCacheMB: 224, schemaVersion: 1, queueMs: 0, loadMs: 0, promptTokens: 2140, contextUsedTokens: 2208, contextLimitTokens: 8192, truncatedTokens: 0, status: .completed, isStubWorker: false),
                    citations: cites
                )
            ]
        case "settings":
            selectedTab = .settings
            apiBridgeConfig = LocalAPIBridgeConfig(enabled: false, mcpEnabled: false, port: 11435)
            apiBridgeStatusText = "Off (loopback 127.0.0.1:11435/v1 · opt-in)"
        case "model-fit":
            selectedTab = .settings
            showModelFitMatrix = true
            advisorContextTokens = 8192
            apiBridgeConfig = LocalAPIBridgeConfig(enabled: false, mcpEnabled: false, port: 11435)
            apiBridgeStatusText = "Off (loopback 127.0.0.1:11435/v1 · opt-in)"
            if plan.nodes.count >= 4 {
                plan.nodes[0].chipName = "Apple M4 Max"
                plan.nodes[0].memoryTotalGB = 64
                plan.nodes[0].telemetry.memoryTotalGB = 64
                plan.nodes[0].telemetry.memoryUsedGB = 14.0
                plan.nodes[0].telemetry.recommendedMaxWorkingSetGB = 46.0
                plan.nodes[0].telemetry.availableMemoryGB = 50.0
                plan.nodes[0].localModelsEnabled = true

                plan.nodes[1].chipName = "Apple M4 Pro"
                plan.nodes[1].memoryTotalGB = 24
                plan.nodes[1].telemetry.memoryTotalGB = 24
                plan.nodes[1].telemetry.memoryUsedGB = 6.2
                plan.nodes[1].telemetry.recommendedMaxWorkingSetGB = 17.3
                plan.nodes[1].telemetry.availableMemoryGB = 18.8
                plan.nodes[1].localModelsEnabled = true

                plan.nodes[2].chipName = "Apple M4"
                plan.nodes[2].memoryTotalGB = 16
                plan.nodes[2].telemetry.memoryTotalGB = 16
                plan.nodes[2].telemetry.memoryUsedGB = 5.4
                plan.nodes[2].telemetry.recommendedMaxWorkingSetGB = 11.5
                plan.nodes[2].telemetry.availableMemoryGB = 11.2
                plan.nodes[2].localModelsEnabled = true

                plan.nodes[3].chipName = "Apple M1"
                plan.nodes[3].memoryTotalGB = 16
                plan.nodes[3].telemetry.memoryTotalGB = 16
                plan.nodes[3].telemetry.memoryUsedGB = 4.8
                plan.nodes[3].telemetry.recommendedMaxWorkingSetGB = 11.5
                plan.nodes[3].telemetry.availableMemoryGB = 11.2
                plan.nodes[3].localModelsEnabled = false
                plan.nodes[3].footnote = "local models disabled"
            }
        case "chat-metrics":
            selectedTab = .chat
            chatMessages = [
                HiveDeckChatMessage(role: .user, content: "Compare unified memory fit for Qwen3.8 27B and Gemma 4 26B across our paired Macs at 8K context."),
                HiveDeckChatMessage(
                    role: .assistant,
                    content: "At 8K context with 4-bit KV cache, Qwen3.8 27B needs about 16.9 GB peak and fits comfortably on 64 GB+ Macs while running tight on a 24 GB Mac (17.3 GB budget). Gemma 4 26B-A4B needs about 16.1 GB peak and decodes faster because only 4B parameters are active per token. Any Mac with local models disabled is excluded before loading.",
                    metrics: ChatTurnMetrics(
                        decodeTokPerSec: 42.6,
                        prefillTokPerSec: 388.0,
                        tokensGenerated: 84,
                        prefixCacheHitRate: 0.78,
                        deviceName: "Apple M5 Pro",
                        ttftMs: 420,
                        wiredVRAMPercent: 61,
                        kvCacheMB: 256,
                        schemaVersion: 1,
                        queueMs: 0,
                        loadMs: 0,
                        promptTokens: 2140,
                        contextUsedTokens: 2224,
                        contextLimitTokens: 8192,
                        truncatedTokens: 0,
                        status: .completed,
                        isStubWorker: false
                    )
                ),
                HiveDeckChatMessage(role: .user, content: "Summarize the full module graph and every test target in detail."),
                HiveDeckChatMessage(
                    role: .assistant,
                    content: "HiveDeck splits core types, pure model-fit math, Bonjour/TLS discovery, userland Metal/IOKit telemetry, MLX runtime guardrails, and SwiftUI views into independent modules…",
                    metrics: ChatTurnMetrics(
                        decodeTokPerSec: 39.4,
                        prefillTokPerSec: 310.0,
                        tokensGenerated: 46,
                        prefixCacheHitRate: 0.52,
                        deviceName: "Apple M5 Pro",
                        ttftMs: 510,
                        wiredVRAMPercent: 64,
                        kvCacheMB: 312,
                        schemaVersion: 1,
                        queueMs: 12,
                        loadMs: 0,
                        promptTokens: 6410,
                        contextUsedTokens: 6456,
                        contextLimitTokens: 8192,
                        truncatedTokens: 0,
                        status: .cancelled,
                        isStubWorker: false
                    )
                )
            ]
        default:
            selectedTab = .fleet
        }
    }

    // MARK: - Model-Fit Advisor (Feature 1)

    /// Evaluates fit and expected decode speed for a catalog model on a given Mac.
    public func modelFitResult(for model: MLXModelDescriptor, node: SwarmNode) -> ModelFitResult {
        let catalogSpecs = MLXModelDescriptor.curatedCatalog.map { $0.toFitCatalogSpec() }
        let loadedID = node.isLocal ? lastInferenceResult?.modelID : nil
        let loadedGB = loadedID.map { MLXModelDescriptor.descriptor(for: $0).estimatedMemoryGB }
        let hw = ModelFitHardwareSnapshot.from(
            node: node,
            currentlyLoadedModelID: loadedID,
            currentlyLoadedModelMemoryGB: loadedGB
        )
        return ModelFitCalculator.assess(
            model: model.toFitCatalogSpec(),
            hardware: hw,
            contextTokens: advisorContextOverrideTokens ?? model.recommendedContextTokens,
            kvBits: preferredKVBits ?? 4,
            catalog: catalogSpecs,
            calibrationStore: speedCalibrationStore
        )
    }

    /// Toggles the per-Mac local-models capability flag (never hostname-based).
    public func setLocalModelsEnabled(_ enabled: Bool, for nodeID: String) {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        plan.nodes[idx].localModelsEnabled = enabled
        plan.revision += 1
        plan.updatedAt = Date()
        let name = plan.nodes[idx].displayName
        statusBanner = enabled
            ? "Local models enabled on \(name)"
            : "Local models disabled on \(name) · excluded from model loading"
        persistFleet()
    }

    /// Clears locally stored speed calibration samples (numeric tok/s only).
    public func clearSpeedCalibration() {
        speedCalibrationStore.clear()
        statusBanner = "Cleared local speed calibration samples"
    }
}
