import Foundation

public enum ComputeRole: String, Codable, CaseIterable, Sendable, Identifiable {
    case coordinator = "Coordinator"
    case shardedWorker = "Sharded Worker"
    case draftSpeculator = "Draft"
    case standby = "Standby"

    public var id: String { rawValue }

    public var fullLabel: String {
        switch self {
        case .coordinator: return "Coordinator"
        case .shardedWorker: return "MLX Sharded Worker"
        case .draftSpeculator: return "Draft / Speculator"
        case .standby: return "Standby"
        }
    }

    public var isActiveCompute: Bool {
        self != .standby
    }
}

public enum ResilienceRole: String, Codable, CaseIterable, Sendable, Identifiable {
    case owner = "Owner"
    case doctor = "Doctor"
    case witness = "Witness"

    public var id: String { rawValue }
}

public struct ResilienceFlags: Codable, Equatable, Hashable, Sendable {
    public var owner: Bool
    public var doctor: Bool
    public var witness: Bool

    public init(owner: Bool = false, doctor: Bool = false, witness: Bool = false) {
        self.owner = owner
        self.doctor = doctor
        self.witness = witness
    }

    public var activeRoles: [ResilienceRole] {
        var result: [ResilienceRole] = []
        if owner { result.append(.owner) }
        if doctor { result.append(.doctor) }
        if witness { result.append(.witness) }
        return result
    }

    public mutating func toggle(_ role: ResilienceRole) {
        switch role {
        case .owner: owner.toggle()
        case .doctor: doctor.toggle()
        case .witness: witness.toggle()
        }
    }

    public func isEnabled(_ role: ResilienceRole) -> Bool {
        switch role {
        case .owner: return owner
        case .doctor: return doctor
        case .witness: return witness
        }
    }
}

public enum NodeLifecycleState: String, Codable, CaseIterable, Sendable {
    case discovered = "DISCOVERED"
    case paired = "PAIRED"
    case standby = "STANDBY"
    case active = "ACTIVE"
    case draining = "DRAINING"
    case offline = "OFFLINE"
    case removed = "REMOVED"
}

public enum LinkType: String, Codable, CaseIterable, Sendable {
    case thunderbolt = "THUNDERBOLT"
    case ethernet = "ETHERNET"
    case wifi = "WI-FI"
    case tailscale = "TAILSCALE"
    case loopback = "LOCAL"
    case unknown = "UNKNOWN"

    public var shortBadge: String {
        switch self {
        case .thunderbolt: return "TB"
        case .ethernet: return "ETH"
        case .wifi: return "WI-FI"
        case .tailscale: return "TS"
        case .loopback: return "LOCAL"
        case .unknown: return "LINK"
        }
    }
}

public enum ThermalLevel: String, Codable, CaseIterable, Sendable {
    case nominal = "Nominal"
    case fair = "Fair"
    case serious = "Serious"
    case critical = "Critical"

    public init(processThermalState: ProcessInfo.ThermalState) {
        switch processThermalState {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }
}

public enum SwarmState: String, Codable, Sendable {
    case serving = "SERVING"
    case draining = "DRAINING"
    case degraded = "DEGRADED"
    case idle = "IDLE"
}

public enum MLXDistributionMode: String, Codable, CaseIterable, Sendable {
    case pipeline = "pipeline"
    case tensor = "tensor"
    case singleNode = "single-node"
}

public struct NodeTelemetrySnapshot: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var gpuUtilizationPercent: Double
    public var rendererUtilizationPercent: Double
    public var tilerUtilizationPercent: Double
    public var memoryUsedGB: Double
    public var memoryTotalGB: Double
    public var gpuAllocatedMB: Double
    public var swapUsedMB: Double
    public var swapTotalMB: Double
    public var kvCacheHitRate: Double?
    public var kvPressurePercent: Double
    public var decodeTokPerSec: Double
    public var prefillTokPerSec: Double
    public var thermal: ThermalLevel
    public var powerSource: String
    public var batteryPercent: Int?
    public var decodeHistory: [Double]
    public var prefillHistory: [Double]
    public var gpuHistory: [Double]
    public var metalDeviceName: String?
    public var recommendedMaxWorkingSetGB: Double?
    public var availableMemoryGB: Double?
    public var freeDiskGB: Double?
    public var memoryPressure: String?

    public init(
        timestamp: Date = Date(),
        gpuUtilizationPercent: Double = 0,
        rendererUtilizationPercent: Double = 0,
        tilerUtilizationPercent: Double = 0,
        memoryUsedGB: Double = 0,
        memoryTotalGB: Double = 16,
        gpuAllocatedMB: Double = 0,
        swapUsedMB: Double = 0,
        swapTotalMB: Double = 2048,
        kvCacheHitRate: Double? = nil,
        kvPressurePercent: Double = 0,
        decodeTokPerSec: Double = 0,
        prefillTokPerSec: Double = 0,
        thermal: ThermalLevel = .nominal,
        powerSource: String = "AC Power",
        batteryPercent: Int? = nil,
        decodeHistory: [Double] = [],
        prefillHistory: [Double] = [],
        gpuHistory: [Double] = [],
        metalDeviceName: String? = nil,
        recommendedMaxWorkingSetGB: Double? = nil,
        availableMemoryGB: Double? = nil,
        freeDiskGB: Double? = nil,
        memoryPressure: String? = nil
    ) {
        self.timestamp = timestamp
        self.gpuUtilizationPercent = gpuUtilizationPercent
        self.rendererUtilizationPercent = rendererUtilizationPercent
        self.tilerUtilizationPercent = tilerUtilizationPercent
        self.memoryUsedGB = memoryUsedGB
        self.memoryTotalGB = memoryTotalGB
        self.gpuAllocatedMB = gpuAllocatedMB
        self.swapUsedMB = swapUsedMB
        self.swapTotalMB = swapTotalMB
        self.kvCacheHitRate = kvCacheHitRate
        self.kvPressurePercent = kvPressurePercent
        self.decodeTokPerSec = decodeTokPerSec
        self.prefillTokPerSec = prefillTokPerSec
        self.thermal = thermal
        self.powerSource = powerSource
        self.batteryPercent = batteryPercent
        self.decodeHistory = decodeHistory
        self.prefillHistory = prefillHistory
        self.gpuHistory = gpuHistory
        self.metalDeviceName = metalDeviceName
        self.recommendedMaxWorkingSetGB = recommendedMaxWorkingSetGB
        self.availableMemoryGB = availableMemoryGB
        self.freeDiskGB = freeDiskGB
        self.memoryPressure = memoryPressure
    }

    public var memoryFraction: Double {
        guard memoryTotalGB > 0 else { return 0 }
        return min(max(memoryUsedGB / memoryTotalGB, 0), 1)
    }
}

public struct SwarmNode: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var chipName: String
    public var memoryTotalGB: Double
    public var hostAddress: String
    public var port: UInt16
    public var linkType: LinkType
    public var linkRTTMs: Double
    public var linkGoodputGbps: Double
    public var computeRole: ComputeRole
    public var resilience: ResilienceFlags
    public var lifecycleState: NodeLifecycleState
    public var tlsFingerprint: String
    public var isLocal: Bool
    public var lastSeen: Date
    public var telemetry: NodeTelemetrySnapshot
    public var footnote: String
    /// Capability flag controlling whether this Mac may load or run local MLX models.
    /// Exclusion is always driven by this capability flag, never by hostnames.
    public var localModelsEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        chipName: String,
        memoryTotalGB: Double,
        hostAddress: String,
        port: UInt16 = 0,
        linkType: LinkType = .unknown,
        linkRTTMs: Double = 0.2,
        linkGoodputGbps: Double = 10.0,
        computeRole: ComputeRole = .standby,
        resilience: ResilienceFlags = ResilienceFlags(),
        lifecycleState: NodeLifecycleState = .standby,
        tlsFingerprint: String = "",
        isLocal: Bool = false,
        lastSeen: Date = Date(),
        telemetry: NodeTelemetrySnapshot = NodeTelemetrySnapshot(),
        footnote: String = "",
        localModelsEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.chipName = chipName
        self.memoryTotalGB = memoryTotalGB
        self.hostAddress = hostAddress
        self.port = port
        self.linkType = linkType
        self.linkRTTMs = linkRTTMs
        self.linkGoodputGbps = linkGoodputGbps
        self.computeRole = computeRole
        self.resilience = resilience
        self.lifecycleState = lifecycleState
        self.tlsFingerprint = tlsFingerprint
        self.isLocal = isLocal
        self.lastSeen = lastSeen
        self.telemetry = telemetry
        self.footnote = footnote
        self.localModelsEnabled = localModelsEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, chipName, memoryTotalGB, hostAddress, port
        case linkType, linkRTTMs, linkGoodputGbps, computeRole, resilience
        case lifecycleState, tlsFingerprint, isLocal, lastSeen, telemetry
        case footnote, localModelsEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.chipName = try c.decode(String.self, forKey: .chipName)
        self.memoryTotalGB = try c.decode(Double.self, forKey: .memoryTotalGB)
        self.hostAddress = try c.decode(String.self, forKey: .hostAddress)
        self.port = try c.decode(UInt16.self, forKey: .port)
        self.linkType = try c.decode(LinkType.self, forKey: .linkType)
        self.linkRTTMs = try c.decode(Double.self, forKey: .linkRTTMs)
        self.linkGoodputGbps = try c.decode(Double.self, forKey: .linkGoodputGbps)
        self.computeRole = try c.decode(ComputeRole.self, forKey: .computeRole)
        self.resilience = try c.decode(ResilienceFlags.self, forKey: .resilience)
        self.lifecycleState = try c.decode(NodeLifecycleState.self, forKey: .lifecycleState)
        self.tlsFingerprint = try c.decode(String.self, forKey: .tlsFingerprint)
        self.isLocal = try c.decode(Bool.self, forKey: .isLocal)
        self.lastSeen = try c.decode(Date.self, forKey: .lastSeen)
        self.telemetry = try c.decode(NodeTelemetrySnapshot.self, forKey: .telemetry)
        self.footnote = try c.decode(String.self, forKey: .footnote)
        self.localModelsEnabled = try c.decodeIfPresent(Bool.self, forKey: .localModelsEnabled) ?? true
    }

    public var monogram: String {
        let parts = displayName.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(displayName.prefix(2)).uppercased()
    }

    public var isOffline: Bool {
        lifecycleState == .offline
    }

    public var lastSeenSummary: String {
        let elapsed = max(0, Int(Date().timeIntervalSince(lastSeen)))
        if elapsed < 10 { return "just now" }
        if elapsed < 60 { return "\(elapsed)s ago" }
        let mins = elapsed / 60
        if mins < 60 { return "\(mins)m ago" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h ago" }
        return "\(hrs / 24)d ago"
    }

    public var statusBadgeLabel: String {
        switch lifecycleState {
        case .draining: return "DRAINING"
        case .offline: return "OFFLINE"
        case .removed: return "REMOVED"
        case .discovered: return "DISCOVERED"
        case .paired, .standby: return "STANDBY"
        case .active:
            switch computeRole {
            case .draftSpeculator: return "DRAFTING"
            case .standby: return "STANDBY"
            case .coordinator, .shardedWorker: return "SERVING"
            }
        }
    }

    public var formattedLinkMetrics: String {
        let rttStr = String(format: "%.1f ms", linkRTTMs)
        let speedStr: String
        if linkGoodputGbps >= 1.0 {
            speedStr = String(format: "%.1f Gb/s", linkGoodputGbps)
        } else {
            speedStr = String(format: "%.0f Mb/s", linkGoodputGbps * 1000.0)
        }
        return "\(rttStr) · \(speedStr)"
    }
}

public struct SwarmPlan: Codable, Equatable, Sendable {
    public var modelID: String
    public var estimatedModelGB: Double
    public var distributionMode: MLXDistributionMode
    public var nodes: [SwarmNode]
    public var revision: Int
    public var updatedAt: Date

    public init(
        modelID: String = "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
        estimatedModelGB: Double = 0.25,
        distributionMode: MLXDistributionMode = .pipeline,
        nodes: [SwarmNode] = [],
        revision: Int = 1,
        updatedAt: Date = Date()
    ) {
        self.modelID = modelID
        self.estimatedModelGB = estimatedModelGB
        self.distributionMode = distributionMode
        self.nodes = nodes
        self.revision = revision
        self.updatedAt = updatedAt
    }

    public var visibleNodes: [SwarmNode] {
        nodes.filter { $0.lifecycleState != .removed }
    }

    public var onlineNodes: [SwarmNode] {
        visibleNodes.filter { $0.lifecycleState != .offline }
    }

    public var offlineNodes: [SwarmNode] {
        visibleNodes.filter { $0.lifecycleState == .offline }
    }

    public var activeNodes: [SwarmNode] {
        visibleNodes.filter { $0.lifecycleState == .active && $0.computeRole != .standby }
    }

    /// Active nodes whose per-Mac `localModelsEnabled` capability flag is enabled.
    /// Sharding, speculative drafting, and remote assignment must skip disabled Macs.
    public var modelEligibleNodes: [SwarmNode] {
        activeNodes.filter { $0.localModelsEnabled }
    }

    public var standbyNodes: [SwarmNode] {
        visibleNodes.filter { $0.lifecycleState == .standby || $0.lifecycleState == .paired || ($0.lifecycleState != .offline && $0.computeRole == .standby) }
    }

    public var shardCount: Int {
        max(1, visibleNodes.filter { $0.lifecycleState == .active && $0.localModelsEnabled && ($0.computeRole == .coordinator || $0.computeRole == .shardedWorker) }.count)
    }

    public var totalDecodeTokPerSec: Double {
        activeNodes.reduce(0.0) { $0 + $1.telemetry.decodeTokPerSec }
    }

    public var averageGPUPercent: Double {
        let list = onlineNodes
        guard !list.isEmpty else { return 0 }
        return list.reduce(0.0) { $0 + $1.telemetry.gpuUtilizationPercent } / Double(list.count)
    }

    public var swarmState: SwarmState {
        let online = onlineNodes
        if online.isEmpty { return .idle }
        if online.contains(where: { $0.lifecycleState == .draining }) { return .draining }
        let coordinators = activeNodes.filter { $0.computeRole == .coordinator }
        if coordinators.isEmpty { return .degraded }
        if online.contains(where: { $0.telemetry.thermal == .critical || $0.telemetry.swapUsedMB >= 2048 }) {
            return .degraded
        }
        return .serving
    }
}
