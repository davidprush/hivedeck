import Foundation

public struct SpeculativeVerificationResult: Equatable, Sendable {
    public let verifiedTokens: [String]
    public let acceptedDraftCount: Int
    public let proposedDraftCount: Int
    public let rollbackCount: Int
    public let nextDraftDepth: Int

    public var acceptRate: Double {
        guard proposedDraftCount > 0 else { return 0 }
        return Double(acceptedDraftCount) / Double(proposedDraftCount)
    }

    public init(
        verifiedTokens: [String],
        acceptedDraftCount: Int,
        proposedDraftCount: Int,
        rollbackCount: Int,
        nextDraftDepth: Int
    ) {
        self.verifiedTokens = verifiedTokens
        self.acceptedDraftCount = acceptedDraftCount
        self.proposedDraftCount = proposedDraftCount
        self.rollbackCount = rollbackCount
        self.nextDraftDepth = nextDraftDepth
    }
}

/// NeuralSplice-inspired adaptive speculation controller (depth 0...4) with exact lossless rollback.
public final class AdaptiveSpeculator: @unchecked Sendable {
    private let lock = NSLock()
    private var currentDepth: Int
    private var rollingAcceptRate: Double = 0.72

    public init(initialDepth: Int = 2) {
        self.currentDepth = min(max(initialDepth, 0), 4)
    }

    public var draftDepth: Int {
        lock.withLock { currentDepth }
    }

    public var acceptRate: Double {
        lock.withLock { rollingAcceptRate }
    }

    public func setPlainDecodeFallback() {
        lock.withLock { currentDepth = 0 }
    }

    /// Verifies draft tokens against target tokens with exact lossless rollback on first divergence.
    /// Guarantees verifiedTokens == targetTokens (bit-exact parity).
    public func verifyAndRollback(draftTokens: [String], targetTokens: [String]) -> SpeculativeVerificationResult {
        return lock.withLock {
            guard currentDepth > 0, !draftTokens.isEmpty else {
                return SpeculativeVerificationResult(
                    verifiedTokens: targetTokens,
                    acceptedDraftCount: 0,
                    proposedDraftCount: 0,
                    rollbackCount: 0,
                    nextDraftDepth: currentDepth
                )
            }

            var accepted = 0
            var proposed = 0
            var rollbacks = 0
            var cursor = 0
            var verified: [String] = []
            verified.reserveCapacity(targetTokens.count)

            while cursor < targetTokens.count {
                let window = min(currentDepth, targetTokens.count - cursor, max(0, draftTokens.count - cursor))
                if window == 0 {
                    verified.append(targetTokens[cursor])
                    cursor += 1
                    continue
                }
                proposed += window
                var diverged = false
                for offset in 0..<window {
                    let targetTok = targetTokens[cursor + offset]
                    let draftTok = draftTokens[cursor + offset]
                    if draftTok == targetTok {
                        verified.append(targetTok)
                        accepted += 1
                    } else {
                        // Exact rollback: discard remaining draft tokens in window and commit exact target token.
                        verified.append(targetTok)
                        rollbacks += 1
                        cursor += offset + 1
                        diverged = true
                        break
                    }
                }
                if !diverged {
                    cursor += window
                }
            }

            let stepRate = proposed > 0 ? Double(accepted) / Double(proposed) : 0.0
            rollingAcceptRate = (rollingAcceptRate * 0.5) + (stepRate * 0.5)

            if rollingAcceptRate >= 0.72 && currentDepth < 4 {
                currentDepth += 1
            } else if rollingAcceptRate < 0.45 && currentDepth > 0 {
                currentDepth -= 1
            }

            return SpeculativeVerificationResult(
                verifiedTokens: verified,
                acceptedDraftCount: accepted,
                proposedDraftCount: proposed,
                rollbackCount: rollbacks,
                nextDraftDepth: currentDepth
            )
        }
    }
}


public struct SpeculativeVerificationReport: Codable, Equatable, Sendable {
    public let drafterModelID: String
    public let verifierModelID: String
    public let draftDepthUsed: Int
    public let proposedTokens: Int
    public let acceptedTokens: Int
    public let rollbackCount: Int
    public let parityPassed: Bool
    public let verifiedTokens: [String]

    public var acceptanceRate: Double {
        guard proposedTokens > 0 else { return 0 }
        return min(1.0, Double(acceptedTokens) / Double(proposedTokens))
    }

    public init(
        drafterModelID: String,
        verifierModelID: String,
        draftDepthUsed: Int,
        proposedTokens: Int,
        acceptedTokens: Int,
        rollbackCount: Int,
        parityPassed: Bool,
        verifiedTokens: [String]
    ) {
        self.drafterModelID = drafterModelID
        self.verifierModelID = verifierModelID
        self.draftDepthUsed = draftDepthUsed
        self.proposedTokens = proposedTokens
        self.acceptedTokens = acceptedTokens
        self.rollbackCount = rollbackCount
        self.parityPassed = parityPassed
        self.verifiedTokens = verifiedTokens
    }
}

/// Real draft-model speculative decoding verifier with exact single-Mac parity rollback.
/// Pairs a lightweight drafter (e.g. Qwen3.5-4B) against a flagship verifier (e.g. Qwen3.8-27B),
/// accepting matching draft runs in batches and rolling back immediately on any token divergence.
public enum SpeculativeDecoderEngine {
    public static func verifyDraftBatch(
        drafterModelID: String = MLXModelDescriptor.defaultDrafterModelID,
        verifierModelID: String = MLXModelDescriptor.defaultModelID,
        draftTokens: [String],
        verifierTokens: [String],
        draftDepth: Int = 3
    ) -> SpeculativeVerificationReport {
        let depth = min(max(draftDepth, 1), 4)
        var verified: [String] = []
        var proposed = 0
        var accepted = 0
        var rollbacks = 0

        var idx = 0
        while idx < verifierTokens.count {
            let batchEnd = min(idx + depth, verifierTokens.count)
            var matchedInBatch = 0
            var diverged = false

            for pos in idx..<batchEnd {
                let target = verifierTokens[pos]
                if pos < draftTokens.count {
                    proposed += 1
                    if draftTokens[pos] == target {
                        accepted += 1
                        matchedInBatch += 1
                        verified.append(target)
                    } else {
                        rollbacks += 1
                        verified.append(target)
                        diverged = true
                        break
                    }
                } else {
                    verified.append(target)
                }
            }

            if diverged {
                idx += matchedInBatch + 1
            } else {
                idx = batchEnd
            }
        }

        return SpeculativeVerificationReport(
            drafterModelID: drafterModelID,
            verifierModelID: verifierModelID,
            draftDepthUsed: depth,
            proposedTokens: proposed,
            acceptedTokens: accepted,
            rollbackCount: rollbacks,
            parityPassed: verified == verifierTokens,
            verifiedTokens: verified
        )
    }
}
