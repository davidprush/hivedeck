import Foundation
import HiveDeckCore

/// Transport-aware distributed parallelism strategy for Apple Silicon MLX swarms.
/// Never selects naive Tensor Parallelism over Wi-Fi.
public enum DistributedParallelismStrategy: String, Codable, Equatable, Sendable {
    case singleNode = "Single-Node Local"
    case ringPipelineOrTP = "JACCL RDMA Ring Pipeline / TP"
    case ringPipeline = "Layer-Sharded Ring Pipeline"
    case adaptivePipelineWithRemoteDraft = "Adaptive Pipeline + Remote Draft/Verify"

    public var shortBadge: String {
        switch self {
        case .singleNode: return "Single-Node"
        case .ringPipelineOrTP: return "TB5 RDMA JACCL"
        case .ringPipeline: return "Ring Pipeline"
        case .adaptivePipelineWithRemoteDraft: return "Adaptive + Remote Draft"
        }
    }

    public var allowsTensorParallelism: Bool {
        self == .ringPipelineOrTP
    }

    public var usesRemoteDraftVerify: Bool {
        self == .adaptivePipelineWithRemoteDraft
    }
}

public struct TransportParallelismSelection: Codable, Equatable, Sendable {
    public let strategy: DistributedParallelismStrategy
    public let tierLabel: String
    public let bottleneckLink: LinkType
    public let rttMs: Double
    public let goodputGbps: Double
    public let summary: String
    public let recommendedModelHint: String

    public init(
        strategy: DistributedParallelismStrategy,
        tierLabel: String,
        bottleneckLink: LinkType,
        rttMs: Double,
        goodputGbps: Double,
        summary: String,
        recommendedModelHint: String
    ) {
        self.strategy = strategy
        self.tierLabel = tierLabel
        self.bottleneckLink = bottleneckLink
        self.rttMs = rttMs
        self.goodputGbps = goodputGbps
        self.summary = summary
        self.recommendedModelHint = recommendedModelHint
    }
}

public enum TransportParallelismSelector {
    /// Selects the optimal distributed parallelism mode for a single inter-Mac link profile.
    public static func select(
        linkType: LinkType,
        rttMs: Double,
        goodputGbps: Double,
        activeNodeCount: Int
    ) -> TransportParallelismSelection {
        guard activeNodeCount > 1 else {
            return TransportParallelismSelection(
                strategy: .singleNode,
                tierLabel: "Local Metal",
                bottleneckLink: .loopback,
                rttMs: 0.0,
                goodputGbps: 0.0,
                summary: "Single Apple Silicon node executing locally in isolated HiveDeckWorker.",
                recommendedModelHint: "Qwen3.8-27B-4bit"
            )
        }

        switch linkType {
        case .thunderbolt where goodputGbps >= 36.0 && rttMs <= 0.30:
            return TransportParallelismSelection(
                strategy: .ringPipelineOrTP,
                tierLabel: "Tier 1 · Thunderbolt 5 RDMA",
                bottleneckLink: .thunderbolt,
                rttMs: rttMs,
                goodputGbps: goodputGbps,
                summary: "Zero-copy GPU-to-GPU JACCL RDMA ring pipeline or tensor parallelism for 45B–70B swarm models.",
                recommendedModelHint: "Qwen3-Coder-Next"
            )
        case .thunderbolt, .ethernet:
            return TransportParallelismSelection(
                strategy: .ringPipeline,
                tierLabel: linkType == .thunderbolt ? "Tier 2 · Thunderbolt 4" : "Tier 2 · Wired Ethernet",
                bottleneckLink: linkType,
                rttMs: rttMs,
                goodputGbps: goodputGbps,
                summary: "Layer-sharded ring pipeline — only compact hidden-state activations cross each hop.",
                recommendedModelHint: "Qwen4-35B-A3B"
            )
        case .tailscale:
            return TransportParallelismSelection(
                strategy: .adaptivePipelineWithRemoteDraft,
                tierLabel: "Tier 3 · Tailscale TLS Pinned",
                bottleneckLink: .tailscale,
                rttMs: rttMs,
                goodputGbps: goodputGbps,
                summary: "Adaptive pipeline + remote draft/verify over encrypted Tailscale mesh — tolerates cross-subnet RTT.",
                recommendedModelHint: "Qwen3.8-27B + Qwen3.5-4B"
            )
        case .wifi, .unknown, .loopback:
            return TransportParallelismSelection(
                strategy: .adaptivePipelineWithRemoteDraft,
                tierLabel: "Tier 3 · Wi-Fi TLS Pinned",
                bottleneckLink: linkType == .loopback ? .wifi : linkType,
                rttMs: rttMs,
                goodputGbps: goodputGbps,
                summary: "Adaptive pipeline + remote draft/verify — minimizes round-trips and avoids naive TP over Wi-Fi.",
                recommendedModelHint: "Qwen3.8-27B + Qwen3.5-4B"
            )
        }
    }

    /// Evaluates the active online swarm roster and picks a strategy bounded by the slowest active remote link.
    public static func select(nodes: [SwarmNode]) -> TransportParallelismSelection {
        let active = nodes.filter { $0.lifecycleState == .active && $0.computeRole.isActiveCompute }
        guard active.count > 1 else {
            return select(linkType: .loopback, rttMs: 0, goodputGbps: 0, activeNodeCount: active.count)
        }

        let remoteLinks = active.filter { !$0.isLocal && $0.linkType != .loopback }
        guard !remoteLinks.isEmpty else {
            return select(linkType: .thunderbolt, rttMs: 0.18, goodputGbps: 40.0, activeNodeCount: active.count)
        }

        // Rank links from slowest (highest bottleneck risk) to fastest: Wi-Fi < Ethernet < TB4 < TB5
        func linkRank(_ n: SwarmNode) -> Int {
            switch n.linkType {
            case .tailscale: return 0
            case .wifi, .unknown: return 1
            case .ethernet: return 2
            case .thunderbolt: return (n.linkGoodputGbps >= 36.0 && n.linkRTTMs <= 0.30) ? 3 : 2
            case .loopback: return 4
            }
        }

        let bottleneck = remoteLinks.min { a, b in
            let ra = linkRank(a)
            let rb = linkRank(b)
            if ra != rb { return ra < rb }
            return a.linkGoodputGbps < b.linkGoodputGbps
        } ?? remoteLinks[0]

        return select(
            linkType: bottleneck.linkType,
            rttMs: bottleneck.linkRTTMs,
            goodputGbps: bottleneck.linkGoodputGbps,
            activeNodeCount: active.count
        )
    }
}
