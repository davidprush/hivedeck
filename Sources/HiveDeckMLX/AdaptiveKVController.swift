import Foundation

/// Adaptive KV-cache quantization decision for Apple Silicon MLX inference.
/// Uses 8-bit KV for crisp long-code diffs when memory headroom exceeds 30% and context <= 16,384 tokens,
/// automatically stepping down to 4-bit KV past 16K context or under tighter memory headroom.
public struct KVQuantizationDecision: Codable, Equatable, Sendable {
    public let kvBits: Int
    public let kvGroupSize: Int
    public let steppedDownTo4Bit: Bool
    public let headroomFraction: Double
    public let contextTokens: Int
    public let reason: String

    public init(
        kvBits: Int,
        kvGroupSize: Int = 64,
        steppedDownTo4Bit: Bool,
        headroomFraction: Double,
        contextTokens: Int,
        reason: String
    ) {
        self.kvBits = kvBits
        self.kvGroupSize = kvGroupSize
        self.steppedDownTo4Bit = steppedDownTo4Bit
        self.headroomFraction = headroomFraction
        self.contextTokens = contextTokens
        self.reason = reason
    }

    public var badgeLabel: String {
        steppedDownTo4Bit ? "4-bit KV (Auto-Stepped)" : "\(kvBits)-bit KV"
    }
}

public enum AdaptiveKVController {
    public static let eightBitContextCeiling: Int = 16_384
    public static let eightBitMinHeadroomFraction: Double = 0.30

    /// Selects 8-bit or 4-bit KV quantization from live memory headroom and target context length.
    public static func select(
        headroomFraction: Double,
        contextTokens: Int,
        overrideBits: Int? = nil
    ) -> KVQuantizationDecision {
        let clampedHeadroom = min(max(headroomFraction, 0.0), 1.0)
        if let forced = overrideBits, forced == 4 || forced == 8 {
            return KVQuantizationDecision(
                kvBits: forced,
                kvGroupSize: 64,
                steppedDownTo4Bit: forced == 4,
                headroomFraction: clampedHeadroom,
                contextTokens: contextTokens,
                reason: "Explicit \(forced)-bit KV override"
            )
        }

        if clampedHeadroom > eightBitMinHeadroomFraction && contextTokens <= eightBitContextCeiling {
            return KVQuantizationDecision(
                kvBits: 8,
                kvGroupSize: 64,
                steppedDownTo4Bit: false,
                headroomFraction: clampedHeadroom,
                contextTokens: contextTokens,
                reason: String(format: "8-bit KV active (%.0f%% headroom > 30%%, ctx %d <= 16K)", clampedHeadroom * 100.0, contextTokens)
            )
        }

        let trigger: String
        if contextTokens > eightBitContextCeiling && clampedHeadroom <= eightBitMinHeadroomFraction {
            trigger = String(format: "ctx %d > 16K & headroom %.0f%% <= 30%%", contextTokens, clampedHeadroom * 100.0)
        } else if contextTokens > eightBitContextCeiling {
            trigger = "ctx \(contextTokens) > 16K"
        } else {
            trigger = String(format: "headroom %.0f%% <= 30%%", clampedHeadroom * 100.0)
        }

        return KVQuantizationDecision(
            kvBits: 4,
            kvGroupSize: 64,
            steppedDownTo4Bit: true,
            headroomFraction: clampedHeadroom,
            contextTokens: contextTokens,
            reason: "Auto-stepped to 4-bit KV (\(trigger))"
        )
    }

    public static func select(
        model: MLXModelDescriptor,
        profile: HardwareMemoryProfile,
        scope: ModelAdvisorScope = .singleMac,
        contextTokens: Int? = nil,
        overrideBits: Int? = nil
    ) -> KVQuantizationDecision {
        let ctx = contextTokens ?? model.recommendedContextTokens
        let budget = max(0.1, profile.budgetGB(for: scope))
        let headroomFraction = (budget - model.estimatedMemoryGB) / budget
        return select(headroomFraction: headroomFraction, contextTokens: ctx, overrideBits: overrideBits)
    }
}
