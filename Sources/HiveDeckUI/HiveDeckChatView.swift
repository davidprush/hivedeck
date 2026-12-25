import SwiftUI
import HiveDeckCore
import HiveDeckMLX

public struct ChatTurnMetrics: Equatable, Sendable {
    public let decodeTokPerSec: Double
    public let prefillTokPerSec: Double
    public let tokensGenerated: Int
    public let prefixCacheHitRate: Double
    public let deviceName: String

    public init(decodeTokPerSec: Double, prefillTokPerSec: Double, tokensGenerated: Int, prefixCacheHitRate: Double, deviceName: String) {
        self.decodeTokPerSec = decodeTokPerSec
        self.prefillTokPerSec = prefillTokPerSec
        self.tokensGenerated = tokensGenerated
        self.prefixCacheHitRate = prefixCacheHitRate
        self.deviceName = deviceName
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

    public init(id: String = UUID().uuidString, role: Role, content: String, timestamp: Date = Date(), metrics: ChatTurnMetrics? = nil) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.metrics = metrics
    }
}

/// Shared SwiftUI chat view used in:
/// 1) Dedicated CHAT tab, 2) Collapsible Fleet slide-over drawer, 3) Pop-out native macOS Window("HiveDeck Chat").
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
        let p = vm.palette
        VStack(alignment: .leading, spacing: 10) {
            // Header with live metrics & Pop-Out Window button
            HStack(spacing: 8) {
                Circle().fill(vm.isRunningInference ? p.amber : p.green).frame(width: 7, height: 7)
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

            // Live compositor strip
            HStack(spacing: 10) {
                metricPill(label: "DECODE", value: String(format: "%.1f tok/s", vm.plan.totalDecodeTokPerSec), tint: p.blue, p: p)
                metricPill(label: "KV HIT", value: String(format: "%.0f%%", vm.compositor.prefixCacheHitRate * 100), tint: p.purple, p: p)
                metricPill(label: "PARITY", value: vm.compositor.parityStatus.rawValue, tint: vm.compositor.parityStatus == .pass ? p.green : p.amber, p: p)
                Spacer(minLength: 0)
            }

            Divider().overlay(p.border)

            // Message transcript
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if vm.chatMessages.isEmpty {
                        Text("Send a prompt below to run verified Apple Silicon MLX inference while watching live GPU HUDs and KV-cache reuse.")
                            .font(.system(size: 11, design: p.mono))
                            .foregroundStyle(p.textMuted)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(vm.chatMessages) { msg in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(msg.role.rawValue)
                                        .font(.system(size: 9, weight: .bold, design: p.mono))
                                        .foregroundStyle(msg.role == .user ? p.blue : p.green)
                                    Spacer()
                                    if let m = msg.metrics {
                                        Text(String(format: "%.1f tok/s · prefill %.0f · %d tok · KV %.0f%%", m.decodeTokPerSec, m.prefillTokPerSec, m.tokensGenerated, m.prefixCacheHitRate * 100))
                                            .font(.system(size: 9, design: p.mono))
                                            .foregroundStyle(p.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                                Text(msg.content)
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.textPrimary)
                                    .textSelection(.enabled)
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

            // Composer input bar
            HStack(spacing: 8) {
                TextField("Prompt MLX swarm…", text: $vm.chatDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { vm.sendChatMessage() }

                Button {
                    vm.sendChatMessage()
                } label: {
                    Text(vm.isRunningInference ? "Running…" : "Send")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(p.blue, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(vm.isRunningInference)
            }
        }
        .padding(12)
        .background(p.card, in: RoundedRectangle(cornerRadius: p.radius(10)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
    }

    private func modelLine(_ p: HiveDeckPalette) -> some View {
        Text("\(vm.plan.modelID.split(separator: "/").last.map(String.init) ?? vm.plan.modelID) · KV hit \(Int(vm.compositor.prefixCacheHitRate * 100))% · depth \(vm.compositor.draftDepth)")
            .font(.system(size: 9.5, design: p.mono))
            .foregroundStyle(p.textMuted)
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
