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
