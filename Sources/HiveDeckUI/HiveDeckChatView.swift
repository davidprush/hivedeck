import SwiftUI
import AppKit
import HiveDeckCore
import HiveDeckMLX

public enum ChatTurnStatus: String, Codable, Equatable, Sendable {
    case completed
    case cancelled
    case stub
}

public struct ChatTurnMetrics: Codable, Equatable, Sendable {
    public let schemaVersion: Int?
    public let decodeTokPerSec: Double
    public let prefillTokPerSec: Double
    public let tokensGenerated: Int
    public let prefixCacheHitRate: Double
    public let deviceName: String
    public let ttftMs: Double
    public let wiredVRAMPercent: Double
    public let kvCacheMB: Double
    // Optional Feature 1 fields so old saved replies still decode cleanly.
    public let queueMs: Double?
    public let loadMs: Double?
    public let promptTokens: Int?
    public let contextUsedTokens: Int?
    public let contextLimitTokens: Int?
    public let truncatedTokens: Int?
    public let status: ChatTurnStatus?
    public let isStubWorker: Bool?

    public init(
        decodeTokPerSec: Double,
        prefillTokPerSec: Double,
        tokensGenerated: Int,
        prefixCacheHitRate: Double,
        deviceName: String,
        ttftMs: Double = 0,
        wiredVRAMPercent: Double = 0,
        kvCacheMB: Double = 0,
        schemaVersion: Int? = 1,
        queueMs: Double? = nil,
        loadMs: Double? = nil,
        promptTokens: Int? = nil,
        contextUsedTokens: Int? = nil,
        contextLimitTokens: Int? = nil,
        truncatedTokens: Int? = nil,
        status: ChatTurnStatus? = nil,
        isStubWorker: Bool? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.decodeTokPerSec = decodeTokPerSec
        self.prefillTokPerSec = prefillTokPerSec
        self.tokensGenerated = tokensGenerated
        self.prefixCacheHitRate = prefixCacheHitRate
        self.deviceName = deviceName
        self.ttftMs = ttftMs
        self.wiredVRAMPercent = wiredVRAMPercent
        self.kvCacheMB = kvCacheMB
        self.queueMs = queueMs
        self.loadMs = loadMs
        self.promptTokens = promptTokens
        self.contextUsedTokens = contextUsedTokens
        self.contextLimitTokens = contextLimitTokens
        self.truncatedTokens = truncatedTokens
        self.status = status
        self.isStubWorker = isStubWorker
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case decodeTokPerSec
        case decodeTokensPerSecond
        case prefillTokPerSec
        case prefillTokensPerSecond
        case tokensGenerated
        case generatedTokens
        case prefixCacheHitRate
        case deviceName
        case ttftMs
        case timeToFirstTokenMs
        case wiredVRAMPercent
        case kvCacheMB
        case queueMs
        case loadMs
        case promptTokens
        case contextUsedTokens
        case contextLimitTokens
        case truncatedTokens
        case status
        case isStubWorker
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
        self.decodeTokPerSec = try c.decodeIfPresent(Double.self, forKey: .decodeTokPerSec)
            ?? (try c.decodeIfPresent(Double.self, forKey: .decodeTokensPerSecond)) ?? 0
        self.prefillTokPerSec = try c.decodeIfPresent(Double.self, forKey: .prefillTokPerSec)
            ?? (try c.decodeIfPresent(Double.self, forKey: .prefillTokensPerSecond)) ?? 0
        self.tokensGenerated = try c.decodeIfPresent(Int.self, forKey: .tokensGenerated)
            ?? (try c.decodeIfPresent(Int.self, forKey: .generatedTokens)) ?? 0
        self.prefixCacheHitRate = try c.decodeIfPresent(Double.self, forKey: .prefixCacheHitRate) ?? 0
        self.deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "Apple Silicon GPU"
        self.ttftMs = try c.decodeIfPresent(Double.self, forKey: .ttftMs)
            ?? (try c.decodeIfPresent(Double.self, forKey: .timeToFirstTokenMs)) ?? 0
        self.wiredVRAMPercent = try c.decodeIfPresent(Double.self, forKey: .wiredVRAMPercent) ?? 0
        self.kvCacheMB = try c.decodeIfPresent(Double.self, forKey: .kvCacheMB) ?? 0
        self.queueMs = try c.decodeIfPresent(Double.self, forKey: .queueMs)
        self.loadMs = try c.decodeIfPresent(Double.self, forKey: .loadMs)
        self.promptTokens = try c.decodeIfPresent(Int.self, forKey: .promptTokens)
        self.contextUsedTokens = try c.decodeIfPresent(Int.self, forKey: .contextUsedTokens)
        self.contextLimitTokens = try c.decodeIfPresent(Int.self, forKey: .contextLimitTokens)
        self.truncatedTokens = try c.decodeIfPresent(Int.self, forKey: .truncatedTokens)
        self.status = try c.decodeIfPresent(ChatTurnStatus.self, forKey: .status)
        self.isStubWorker = try c.decodeIfPresent(Bool.self, forKey: .isStubWorker)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(schemaVersion, forKey: .schemaVersion)
        try c.encode(decodeTokPerSec, forKey: .decodeTokPerSec)
        try c.encode(prefillTokPerSec, forKey: .prefillTokPerSec)
        try c.encode(tokensGenerated, forKey: .tokensGenerated)
        try c.encode(prefixCacheHitRate, forKey: .prefixCacheHitRate)
        try c.encode(deviceName, forKey: .deviceName)
        try c.encode(ttftMs, forKey: .ttftMs)
        try c.encode(wiredVRAMPercent, forKey: .wiredVRAMPercent)
        try c.encode(kvCacheMB, forKey: .kvCacheMB)
        try c.encodeIfPresent(queueMs, forKey: .queueMs)
        try c.encodeIfPresent(loadMs, forKey: .loadMs)
        try c.encodeIfPresent(promptTokens, forKey: .promptTokens)
        try c.encodeIfPresent(contextUsedTokens, forKey: .contextUsedTokens)
        try c.encodeIfPresent(contextLimitTokens, forKey: .contextLimitTokens)
        try c.encodeIfPresent(truncatedTokens, forKey: .truncatedTokens)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(isStubWorker, forKey: .isStubWorker)
    }

    /// Tokens per second; returns "—" if fewer than two tokens were generated.
    public var formattedTokPerSec: String {
        guard tokensGenerated >= 2, decodeTokPerSec > 0 else { return "—" }
        return String(format: "%.1f tok/s", decodeTokPerSec)
    }

    /// Time to first token formatted cleanly.
    public var formattedTTFT: String {
        guard ttftMs > 0 else { return "—" }
        if ttftMs >= 1000 {
            return String(format: "%.2f s TTFT", ttftMs / 1000.0)
        }
        return String(format: "%.0f ms TTFT", ttftMs)
    }

    /// Context fraction used (0...1+) when both used and limit are available.
    public var contextUsageFraction: Double? {
        guard let used = contextUsedTokens, let limit = contextLimitTokens, limit > 0 else { return nil }
        return Double(max(0, used)) / Double(limit)
    }

    /// Context used / limit label, or "—" for older replies without context data.
    public var formattedContextUsage: String {
        guard let used = contextUsedTokens, let limit = contextLimitTokens, limit > 0 else { return "—" }
        let pct = Int(((Double(used) / Double(limit)) * 100.0).rounded())
        return "\(Self.formatInt(used)) / \(Self.formatInt(limit)) ctx (\(pct)%)"
    }

    public var voiceOverSummary: String {
        var parts = [
            "Speed: \(formattedTokPerSec)",
            "Time to first token: \(formattedTTFT)",
            "Context: \(formattedContextUsage)"
        ]
        if status == .cancelled { parts.append("Cancelled reply") }
        if isStubWorker == true || status == .stub { parts.append("Stub worker") }
        if let dropped = truncatedTokens, dropped > 0 { parts.append("\(dropped) earlier tokens dropped") }
        return parts.joined(separator: ", ")
    }

    private static func formatInt(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

public struct HiveDeckChatMessage: Identifiable, Equatable, Sendable {
    public enum Role: String, Sendable {
        case user = "USER"
        case assistant = "MLX SWARM"
    }

    public let id: String
    public let role: Role
    public let content: String
    public let timestamp: Date
    public let metrics: ChatTurnMetrics?
    public let citations: [WebCitation]

    public init(
        id: String = UUID().uuidString,
        role: Role,
        content: String,
        timestamp: Date = Date(),
        metrics: ChatTurnMetrics? = nil,
        citations: [WebCitation] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.metrics = metrics
        self.citations = citations
    }
}

/// Shared SwiftUI chat view used in:
/// 1) Dedicated CHAT tab (with optional Scoped Project Workspace split),
/// 2) Collapsible Fleet slide-over drawer,
/// 3) Pop-out native macOS Window("HiveDeck Chat").
public struct HiveDeckChatView: View {
    static func pillTTFT(_ metrics: ChatTurnMetrics) -> String {
        guard metrics.ttftMs > 0 else { return "—" }
        if metrics.ttftMs >= 1000 {
            return String(format: "%.2f s", metrics.ttftMs / 1000.0)
        }
        return String(format: "%.0f ms", metrics.ttftMs)
    }

    private var latestReplyMetrics: ChatTurnMetrics? {
        vm.chatMessages.last(where: { $0.role == .assistant })?.metrics
    }

    @Bindable var vm: SwarmViewModel
    let presentationMode: PresentationMode
    /// Narrow windows in the new Dark and Light looks: the model line gets its own row so it is not cut off.
    let narrow: Bool
    let onCloseDrawer: (() -> Void)?


    public enum PresentationMode: Sendable {
        case tab
        case drawer
        case popoutWindow
    }

    public init(vm: SwarmViewModel, presentationMode: PresentationMode, narrow: Bool = false, onCloseDrawer: (() -> Void)? = nil) {
        self.vm = vm
        self.presentationMode = presentationMode
        self.narrow = narrow
        self.onCloseDrawer = onCloseDrawer
    }

    public var body: some View {
        if presentationMode == .tab && vm.showWorkspacePanel {
            HStack(alignment: .top, spacing: 12) {
                chatCoreBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ProjectWorkspaceView(vm: vm)
                    .frame(minWidth: 440, idealWidth: 520, maxWidth: 620, maxHeight: .infinity)
            }
        } else {
            chatCoreBody
        }
    }

    private var chatCoreBody: some View {
        let p = vm.palette
        let assessment = vm.selectedModelAssessment
        return VStack(alignment: .leading, spacing: 10) {
            // Header with live metrics, Research toggle, Workspace toggle, Pop-Out Window
            HStack(spacing: 8) {
                Circle().fill(vm.isRunningInference ? p.amber : (assessment.allowed ? p.green : p.red)).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.label(presentationMode == .drawer ? "LIVE MLX CHAT DRAWER" : "HIVEDECK MLX CHAT"))
                        .font(.system(size: 10.5, weight: .bold, design: p.mono))
                        .tracking(p.tracking(0.9))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(narrow ? 1 : nil)
                        .minimumScaleFactor(narrow ? 0.75 : 1)
                    if !narrow { modelLine(p) }
                }

                Spacer(minLength: 4)

                if presentationMode == .tab {
                    // Research Mode toggle
                    Button {
                        vm.researchModeEnabled.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                                .font(.system(size: 10))
                            Text(vm.researchModeEnabled ? "Research ON" : "Research")
                                .font(.system(size: 10, weight: .semibold, design: p.mono))
                        }
                        .foregroundStyle(vm.researchModeEnabled ? .white : p.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(vm.researchModeEnabled ? p.purple : p.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(vm.researchModeEnabled ? p.purple : p.border, lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)

                    // Workspace split toggle
                    Button {
                        vm.showWorkspacePanel.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder.badge.gearshape")
                                .font(.system(size: 10))
                            Text(vm.showWorkspacePanel ? "Workspace ON" : "Workspace")
                                .font(.system(size: 10, weight: .semibold, design: p.mono))
                        }
                        .foregroundStyle(vm.showWorkspacePanel ? .white : p.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(vm.showWorkspacePanel ? p.blue : p.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(vm.showWorkspacePanel ? p.blue : p.border, lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)
                }

                if presentationMode != .popoutWindow {
                    Button {
                        vm.onOpenChatPopout?()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10))
                            Text("Pop out")
                                .font(.system(size: 10, weight: .semibold, design: p.mono))
                        }
                        .foregroundStyle(p.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(p.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.blue.opacity(0.45), lineWidth: p.hairline))
                    }
                    .buttonStyle(.plain)
                }

                Button("Clear") {
                    vm.clearChat()
                }
                .font(.system(size: 10, weight: .semibold, design: p.mono))
                .foregroundStyle(p.textSecondary)
                .buttonStyle(.plain)

                if let onCloseDrawer {
                    Button {
                        onCloseDrawer()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }

            if narrow { modelLine(p).minimumScaleFactor(0.8) }

            // Live Context & Telemetry bar (tok/s, TTFT, wired VRAM %, KV-cache size)
            HStack(spacing: narrow ? 6 : 8) {
                metricPill(label: "DECODE", value: latestReplyMetrics?.formattedTokPerSec ?? "—", tint: p.blue, p: p)
                if !narrow {
                    metricPill(label: "TTFT", value: latestReplyMetrics.map(Self.pillTTFT) ?? "—", tint: p.green, p: p)
                    metricPill(label: "VRAM", value: String(format: "%.0f%%", vm.liveTelemetry.wiredVRAMPercent), tint: vm.liveTelemetry.wiredVRAMPercent > 85 ? p.amber : p.textPrimary, p: p)
                    metricPill(label: "KV 4-BIT", value: String(format: "%.0f MB", vm.liveTelemetry.kvCacheMB), tint: p.purple, p: p)
                } else {
                    metricPill(label: "KV HIT", value: String(format: "%.0f%%", vm.compositor.prefixCacheHitRate * 100), tint: p.purple, p: p)
                }
                metricPill(label: "PARITY", value: p.displayLabel(vm.compositor.parityStatus.rawValue), tint: vm.compositor.parityStatus == .pass ? p.green : p.amber, p: p)
                Spacer(minLength: 0)
            }

            // Hard Memory Guardrail Banner with one-click Switch to recommended model
            if !assessment.allowed {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(p.red)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(assessment.badgeText)
                                .font(.system(size: 10.5, weight: .bold, design: p.mono))
                                .foregroundStyle(p.red)
                            if let sec = assessment.secondaryBadge {
                                Text(sec)
                                    .font(.system(size: 9, weight: .bold, design: p.mono))
                                    .foregroundStyle(p.amber)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(p.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        Text(assessment.reason)
                            .font(.system(size: 9.5, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button("Switch to recommended model") {
                        vm.switchToRecommendedModel()
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(p.blue, in: RoundedRectangle(cornerRadius: 5))
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(p.red.opacity(0.10), in: RoundedRectangle(cornerRadius: p.radius(8)))
                .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(p.red.opacity(0.45), lineWidth: p.hairline))
            }

            if vm.researchModeEnabled && presentationMode == .tab {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5))
                        .foregroundStyle(p.purple)
                    Text("Research Mode active · \(vm.webSearchSettings.provider.rawValue) · untrusted web-content fencing enabled")
                        .font(.system(size: 9.5, design: p.mono))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(p.purple.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
            }

            Divider().overlay(p.border)

            // Message transcript
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if vm.chatMessages.isEmpty {
                        Text("Send a prompt below to run verified Apple Silicon MLX inference with 4-bit KV cache, live GPU telemetry, and <250 ms Stop/Cancel.")
                            .font(.system(size: 11, design: p.mono))
                            .foregroundStyle(p.textMuted)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(vm.chatMessages) { msg in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(p.displayLabel(msg.role.rawValue))
                                        .font(.system(size: 9, weight: .bold, design: p.mono))
                                        .foregroundStyle(msg.role == .user ? p.blue : p.green)
                                    Spacer()
                                    if let m = msg.metrics {
                                        if m.status == .cancelled {
                                            Text("Cancelled")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(p.amber)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(p.amber.opacity(0.14), in: Capsule())
                                        }
                                        if m.isStubWorker == true || m.status == .stub {
                                            Text("Stub")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(p.textMuted)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(p.surface, in: Capsule())
                                                .overlay(Capsule().stroke(p.border, lineWidth: p.hairline))
                                        }
                                    }
                                }
                                Text(msg.content)
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.textPrimary)
                                    .textSelection(.enabled)

                                if let m = msg.metrics {
                                    ChatReplyMetricsFooter(metrics: m, palette: p, narrow: narrow)
                                }

                                // Clickable source citation chips for Web Research Mode
                                if !msg.citations.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(msg.citations) { cite in
                                                Button {
                                                    if let url = URL(string: cite.url) {
                                                        NSWorkspace.shared.open(url)
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Text("[\(cite.index)]")
                                                            .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                                            .foregroundStyle(p.purple)
                                                        Text("\(cite.title) — \(cite.domain)")
                                                            .font(.system(size: 9.5, weight: .medium))
                                                            .foregroundStyle(p.textPrimary)
                                                            .lineLimit(1)
                                                        Image(systemName: "arrow.up.right")
                                                            .font(.system(size: 8))
                                                            .foregroundStyle(p.textMuted)
                                                    }
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(p.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: p.badgeRadius(5)))
                                                    .overlay(RoundedRectangle(cornerRadius: p.badgeRadius(5)).stroke(p.purple.opacity(0.45), lineWidth: p.hairline))
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(msg.role == .user ? p.surface : p.cardHover, in: RoundedRectangle(cornerRadius: p.radius(8)))
                            .overlay(
                                RoundedRectangle(cornerRadius: p.radius(8))
                                    .stroke(msg.role == .user ? p.border : p.green.opacity(0.35), lineWidth: p.hairline)
                            )
                        }
                    }
                }
            }
            .frame(minHeight: p.isNative && presentationMode == .drawer ? 80 : (presentationMode == .drawer ? 340 : 320), maxHeight: .infinity)

            if let err = vm.inferenceErrorMessage {
                Text(err)
                    .font(.system(size: 10.5, design: p.mono))
                    .foregroundStyle(p.red)
            }

            // Composer input bar with always-active Stop / Cancel (Esc / Cmd+.)
            HStack(spacing: 8) {
                TextField(vm.researchModeEnabled ? "Ask with cited web research…" : "Prompt MLX swarm…", text: $vm.chatDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if !vm.isRunningInference && assessment.allowed {
                            vm.sendChatMessage()
                        }
                    }

                if vm.isRunningInference {
                    Button {
                        vm.cancelInference()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9))
                            Text("Stop")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(p.red, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Stop / Cancel inference (Esc or ⌘.)")
                } else {
                    Button {
                        vm.sendChatMessage()
                    } label: {
                        Text("Send")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(assessment.allowed ? p.blue : p.textMuted, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(!assessment.allowed)
                }
            }
        }
        .padding(12)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
        // Hidden Cmd+. shortcut for always-active Stop/Cancel
        .background {
            if vm.isRunningInference {
                Button("") { vm.cancelInference() }
                    .keyboardShortcut(".", modifiers: .command)
                    .opacity(0)
            }
        }
    }

    private func modelLine(_ p: HiveDeckPalette) -> some View {
        let a = vm.selectedModelAssessment
        return Text("\(vm.plan.modelID.split(separator: "/").last.map(String.init) ?? vm.plan.modelID) · \(a.badgeText) · KV 4-bit")
            .font(.system(size: 9.5, design: p.mono))
            .foregroundStyle(a.allowed ? p.textMuted : p.red)
            .lineLimit(1)
    }

    private func metricPill(label: String, value: String, tint: Color, p: HiveDeckPalette) -> some View {
        HStack(spacing: 4) {
            Text(p.label(label))
                .font(.system(size: 8.5, weight: .semibold, design: p.mono))
                .foregroundStyle(p.textMuted)
            Text(value)
                .font(.system(size: 9.5, weight: .bold, design: p.mono))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(p.border, lineWidth: p.hairline))
    }
}


/// Per-reply metrics bar under every completed or cancelled assistant reply.
/// Shows tokens/s, time to first token, and context used / context limit with an inline bar,
/// wrapping cleanly at narrow window widths without clipping, plus a detail popover.
struct ChatReplyMetricsFooter: View {
    let metrics: ChatTurnMetrics
    let palette: HiveDeckPalette
    let narrow: Bool
    @State private var showDetail = false

    private var contextColor: Color {
        guard let frac = metrics.contextUsageFraction else { return palette.textMuted }
        if frac >= 0.90 { return palette.red }
        if frac >= 0.75 { return palette.amber }
        return palette.textMuted
    }

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    tokPerSecItem(p: p)
                    separator(p: p)
                    ttftItem(p: p)
                    separator(p: p)
                    contextItem(p: p)
                    Spacer(minLength: 4)
                    detailButton(p: p)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        tokPerSecItem(p: p)
                        separator(p: p)
                        ttftItem(p: p)
                        Spacer(minLength: 4)
                        detailButton(p: p)
                    }
                    contextItem(p: p)
                }
            }

            if let dropped = metrics.truncatedTokens, dropped > 0 {
                Text("Earlier conversation trimmed: \(dropped) tokens dropped")
                    .font(.system(size: 9.5))
                    .foregroundStyle(p.amber)
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(metrics.voiceOverSummary)
    }

    private func tokPerSecItem(p: HiveDeckPalette) -> some View {
        Text(metrics.formattedTokPerSec)
            .font(.system(size: 10, weight: .medium, design: p.mono))
            .foregroundStyle(p.textMuted)
            .fixedSize()
    }

    private func ttftItem(p: HiveDeckPalette) -> some View {
        Text(metrics.formattedTTFT)
            .font(.system(size: 10, design: p.mono))
            .foregroundStyle(p.textMuted)
            .fixedSize()
    }

    private func contextItem(p: HiveDeckPalette) -> some View {
        HStack(spacing: 5) {
            Text(metrics.formattedContextUsage)
                .font(.system(size: 10, design: p.mono))
                .foregroundStyle(contextColor)
                .fixedSize()
            if let frac = metrics.contextUsageFraction {
                ZStack(alignment: .leading) {
                    Capsule().fill(p.border.opacity(0.6))
                    Capsule()
                        .fill(frac >= 0.90 ? p.red : (frac >= 0.75 ? p.amber : p.blue.opacity(0.75)))
                        .frame(width: max(3, 44 * min(1.0, frac)))
                }
                .frame(width: 44, height: 4)
            }
        }
    }

    private func separator(p: HiveDeckPalette) -> some View {
        Text("·")
            .font(.system(size: 10))
            .foregroundStyle(p.textMuted.opacity(0.6))
    }

    private func detailButton(p: HiveDeckPalette) -> some View {
        Button {
            showDetail.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
                .foregroundStyle(p.textMuted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reply metrics details")
        .popover(isPresented: $showDetail, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Reply metrics")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                detailRow("Decode speed", metrics.formattedTokPerSec, p: p)
                detailRow("Time to first token", metrics.formattedTTFT, p: p)
                detailRow("Queue time", metrics.queueMs.map { String(format: "%.0f ms", $0) } ?? "—", p: p)
                detailRow("Model load time", metrics.loadMs.map { String(format: "%.0f ms", $0) } ?? "—", p: p)
                detailRow("Dropped tokens", metrics.truncatedTokens.map { "\($0)" } ?? "—", p: p)
                detailRow("Prefill speed", metrics.prefillTokPerSec > 0 ? String(format: "%.0f tok/s", metrics.prefillTokPerSec) : "—", p: p)
                detailRow("Generated tokens", "\(metrics.tokensGenerated)", p: p)
                if let pt = metrics.promptTokens {
                    detailRow("Prompt tokens", "\(pt)", p: p)
                }
                detailRow("Context used", metrics.formattedContextUsage, p: p)
                detailRow("Prefix cache hit", String(format: "%.0f%%", metrics.prefixCacheHitRate * 100), p: p)
                detailRow("Device", metrics.deviceName, p: p)
            }
            .padding(10)
            .frame(minWidth: 230)
        }
    }

    private func detailRow(_ label: String, _ value: String, p: HiveDeckPalette) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(p.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 10.5, design: p.mono))
                .foregroundStyle(p.textPrimary)
        }
    }
}
