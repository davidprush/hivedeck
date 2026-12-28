import SwiftUI
import AppKit
import HiveDeckCore
import HiveDeckMLX

public struct ChatTurnMetrics: Equatable, Sendable {
    public let decodeTokPerSec: Double
    public let prefillTokPerSec: Double
    public let tokensGenerated: Int
    public let prefixCacheHitRate: Double
    public let deviceName: String
    public let ttftMs: Double
    public let wiredVRAMPercent: Double
    public let kvCacheMB: Double

    public init(
        decodeTokPerSec: Double,
        prefillTokPerSec: Double,
        tokensGenerated: Int,
        prefixCacheHitRate: Double,
        deviceName: String,
        ttftMs: Double = 0,
        wiredVRAMPercent: Double = 0,
        kvCacheMB: Double = 0
    ) {
        self.decodeTokPerSec = decodeTokPerSec
        self.prefillTokPerSec = prefillTokPerSec
        self.tokensGenerated = tokensGenerated
        self.prefixCacheHitRate = prefixCacheHitRate
        self.deviceName = deviceName
        self.ttftMs = ttftMs
        self.wiredVRAMPercent = wiredVRAMPercent
        self.kvCacheMB = kvCacheMB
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
    @Bindable var vm: SwarmViewModel
    let presentationMode: PresentationMode
    /// Narrow windows in the new Dark and Light looks: the model line gets its own row so it is not cut off.
    let narrow: Bool
    let onCloseDrawer: (() -> Void)?

    @Environment(\.openWindow) private var openWindow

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
                    Text(presentationMode == .drawer ? "LIVE MLX CHAT DRAWER" : "HIVEDECK MLX CHAT")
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
                        openWindow(id: "hivedeck-chat")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10))
                            Text("Pop Out")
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
                metricPill(label: "DECODE", value: String(format: "%.1f tok/s", vm.liveTelemetry.decodeTokPerSec > 0 ? vm.liveTelemetry.decodeTokPerSec : vm.plan.totalDecodeTokPerSec), tint: p.blue, p: p)
                if !narrow {
                    metricPill(label: "TTFT", value: String(format: "%.0f ms", vm.liveTelemetry.ttftMs), tint: p.green, p: p)
                    metricPill(label: "VRAM", value: String(format: "%.0f%%", vm.liveTelemetry.wiredVRAMPercent), tint: vm.liveTelemetry.wiredVRAMPercent > 85 ? p.amber : p.textPrimary, p: p)
                    metricPill(label: "KV 4-BIT", value: String(format: "%.0f MB", vm.liveTelemetry.kvCacheMB), tint: p.purple, p: p)
                } else {
                    metricPill(label: "KV HIT", value: String(format: "%.0f%%", vm.compositor.prefixCacheHitRate * 100), tint: p.purple, p: p)
                }
                metricPill(label: "PARITY", value: vm.compositor.parityStatus.rawValue, tint: vm.compositor.parityStatus == .pass ? p.green : p.amber, p: p)
                Spacer(minLength: 0)
            }

            // Hard Memory Guardrail Banner with one-click Switch to Recommended Model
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
                    Button("Switch to Recommended Model") {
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
                                    Text(msg.role.rawValue)
                                        .font(.system(size: 9, weight: .bold, design: p.mono))
                                        .foregroundStyle(msg.role == .user ? p.blue : p.green)
                                    Spacer()
                                    if let m = msg.metrics {
                                        Text(String(format: "%.1f tok/s · TTFT %.0f ms · %d tok · KV %.0f%%", m.decodeTokPerSec, m.ttftMs, m.tokensGenerated, m.prefixCacheHitRate * 100))
                                            .font(.system(size: 9, design: p.mono))
                                            .foregroundStyle(p.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                                Text(msg.content)
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.textPrimary)
                                    .textSelection(.enabled)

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
        .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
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
