import Foundation
import MLX
import MLXLMCommon

/// Step-level model abstraction for true in-loop token-by-token speculative decoding.
/// Allows real MLX LanguageModel + [any KVCache] execution in production and deterministic
/// lightweight doubles in unit tests (zero local Hugging Face weights required).
public protocol SpeculativeStepModel: AnyObject {
    /// Evaluates tokens in a SINGLE batched forward pass, updating the internal KV cache
    /// and returning the predicted next-token ID for every position in tokens.
    func forwardStep(tokens: [Int]) -> [Int]

    /// Trims the newest count positions from the internal KV cache, returning actual trimmed count.
    @discardableResult
    func trimCache(_ count: Int) -> Int

    var cacheOffset: Int { get }
    var forwardPassCount: Int { get }
}

public struct InLoopSpeculativeResult: Codable, Equatable, Sendable {
    public let generatedTokens: [Int]
    public let draftDepthUsed: Int
    public let proposedDraftTokens: Int
    public let acceptedDraftTokens: Int
    public let rollbackCount: Int
    public let verifierForwardPasses: Int
    public let drafterForwardPasses: Int
    public let targetTrimmedTokens: Int
    public let drafterTrimmedTokens: Int
    public let cancelled: Bool
    /// Token IDs actually written and retained in the target KV cache during this decode call.
    public let evaluatedTokenIDs: [Int]
    /// Token IDs actually written and retained in the drafter KV cache during this decode call.
    public let drafterEvaluatedTokenIDs: [Int]

    public var acceptanceRate: Double {
        guard proposedDraftTokens > 0 else { return 0 }
        return min(1.0, Double(acceptedDraftTokens) / Double(proposedDraftTokens))
    }

    public init(
        generatedTokens: [Int],
        draftDepthUsed: Int,
        proposedDraftTokens: Int,
        acceptedDraftTokens: Int,
        rollbackCount: Int,
        verifierForwardPasses: Int,
        drafterForwardPasses: Int,
        targetTrimmedTokens: Int,
        drafterTrimmedTokens: Int,
        cancelled: Bool,
        evaluatedTokenIDs: [Int] = [],
        drafterEvaluatedTokenIDs: [Int] = []
    ) {
        self.generatedTokens = generatedTokens
        self.draftDepthUsed = draftDepthUsed
        self.proposedDraftTokens = proposedDraftTokens
        self.acceptedDraftTokens = acceptedDraftTokens
        self.rollbackCount = rollbackCount
        self.verifierForwardPasses = verifierForwardPasses
        self.drafterForwardPasses = drafterForwardPasses
        self.targetTrimmedTokens = targetTrimmedTokens
        self.drafterTrimmedTokens = drafterTrimmedTokens
        self.cancelled = cancelled
        self.evaluatedTokenIDs = evaluatedTokenIDs
        self.drafterEvaluatedTokenIDs = drafterEvaluatedTokenIDs
    }
}

/// Production adapter wrapping a real MLX LanguageModel + live [any KVCache].
public final class MLXLanguageModelStepAdapter: SpeculativeStepModel {
    private let model: any LanguageModel
    private let caches: [any KVCache]
    private var state: LMOutput.State?
    public private(set) var forwardPassCount: Int = 0

    public init(model: any LanguageModel, caches: [any KVCache], state: LMOutput.State? = nil) {
        self.model = model
        self.caches = caches
        self.state = state
    }

    public var cacheOffset: Int {
        caches.first?.offset ?? 0
    }

    public func forwardStep(tokens: [Int]) -> [Int] {
        guard !tokens.isEmpty else { return [] }
        forwardPassCount += 1
        let inputArray = MLXArray(tokens.map(Int32.init)).expandedDimensions(axis: 0)
        let output = model(LMInput.Text(tokens: inputArray), cache: caches, state: state)
        state = output.state
        // output.logits shape: [1, seqLen, vocabSize] -> greedy argMax across vocab for all seqLen positions
        let predicted = output.logits[0].argMax(axis: -1)
        eval(predicted)
        return predicted.asArray(Int32.self).map(Int.init)
    }

    @discardableResult
    public func trimCache(_ count: Int) -> Int {
        guard count > 0, !caches.isEmpty else { return 0 }
        var minTrimmed = Int.max
        for cache in caches {
            let trimmed = cache.trim(count)
            minTrimmed = min(minTrimmed, trimmed)
        }
        return minTrimmed == Int.max ? 0 : minTrimmed
    }
}

/// True in-loop token-by-token speculative decoder with single batched verifier forward pass
/// over [lastAcceptedToken] + draftTokenIds (K + 1 tokens) and exact KV-cache rewind on mismatch.
public enum InLoopSpeculativeDecoder {
    /// Reference standalone single-model decoding (used for bit-exact parity verification).
    public static func decodeStandalone(
        promptTokens: [Int],
        target: any SpeculativeStepModel,
        maxTokens: Int,
        eosTokenIDs: Set<Int> = [],
        isCancelled: () -> Bool = { false },
        onToken: (Int) -> Void = { _ in }
    ) -> [Int] {
        guard !promptTokens.isEmpty, maxTokens > 0 else { return [] }
        var emitted: [Int] = []
        let prefillPreds = target.forwardStep(tokens: promptTokens)
        guard var nextTok = prefillPreds.last else { return [] }

        while emitted.count < maxTokens {
            if isCancelled() || eosTokenIDs.contains(nextTok) { break }
            emitted.append(nextTok)
            onToken(nextTok)
            if emitted.count >= maxTokens { break }
            let stepPreds = target.forwardStep(tokens: [nextTok])
            guard let predicted = stepPreds.last else { break }
            nextTok = predicted
        }
        return emitted
    }

    /// True in-loop speculative decoding:
    /// 1. Prefills promptTokens into both target and drafter KV caches.
    /// 2. Each step drafts K tokens autoregressively, verifies all K + 1 tokens in ONE target forward pass,
    ///    accepts matching prefix + bonus token (or rolls back on first mismatch), and trims both KV caches
    ///    to the exact accepted token count.
    public static func decode(
        promptTokens: [Int],
        target: any SpeculativeStepModel,
        drafter: any SpeculativeStepModel,
        maxTokens: Int,
        draftDepth: Int = 3,
        eosTokenIDs: Set<Int> = [],
        isCancelled: () -> Bool = { false },
        onToken: (Int) -> Void = { _ in }
    ) -> InLoopSpeculativeResult {
        let depth = min(max(draftDepth, 1), 4)
        guard !promptTokens.isEmpty, maxTokens > 0 else {
            return InLoopSpeculativeResult(
                generatedTokens: [],
                draftDepthUsed: depth,
                proposedDraftTokens: 0,
                acceptedDraftTokens: 0,
                rollbackCount: 0,
                verifierForwardPasses: 0,
                drafterForwardPasses: 0,
                targetTrimmedTokens: 0,
                drafterTrimmedTokens: 0,
                cancelled: false,
                evaluatedTokenIDs: [],
                drafterEvaluatedTokenIDs: []
            )
        }

        var emitted: [Int] = []
        var proposed = 0
        var accepted = 0
        var rollbacks = 0
        var targetTrimmed = 0
        var drafterTrimmed = 0
        var cancelled = false
        var targetEvaluated: [Int] = []
        var drafterEvaluated: [Int] = []

        func feedTarget(_ tokens: [Int]) -> [Int] {
            let preds = target.forwardStep(tokens: tokens)
            targetEvaluated.append(contentsOf: tokens)
            return preds
        }
        func feedDrafter(_ tokens: [Int]) -> [Int] {
            let preds = drafter.forwardStep(tokens: tokens)
            drafterEvaluated.append(contentsOf: tokens)
            return preds
        }
        func trimTarget(_ count: Int) -> Int {
            let actual = target.trimCache(count)
            if actual > 0 {
                targetEvaluated.removeLast(min(actual, targetEvaluated.count))
            }
            return actual
        }
        func trimDrafter(_ count: Int) -> Int {
            let actual = drafter.trimCache(count)
            if actual > 0 {
                drafterEvaluated.removeLast(min(actual, drafterEvaluated.count))
            }
            return actual
        }

        // Prefill prompt into both verifier and drafter KV caches.
        let targetPrefill = feedTarget(promptTokens)
        _ = feedDrafter(promptTokens)

        guard var lastAccepted = targetPrefill.last else {
            return InLoopSpeculativeResult(
                generatedTokens: [],
                draftDepthUsed: depth,
                proposedDraftTokens: 0,
                acceptedDraftTokens: 0,
                rollbackCount: 0,
                verifierForwardPasses: target.forwardPassCount,
                drafterForwardPasses: drafter.forwardPassCount,
                targetTrimmedTokens: 0,
                drafterTrimmedTokens: 0,
                cancelled: false,
                evaluatedTokenIDs: targetEvaluated,
                drafterEvaluatedTokenIDs: drafterEvaluated
            )
        }

        if isCancelled() {
            return InLoopSpeculativeResult(
                generatedTokens: [],
                draftDepthUsed: depth,
                proposedDraftTokens: 0,
                acceptedDraftTokens: 0,
                rollbackCount: 0,
                verifierForwardPasses: target.forwardPassCount,
                drafterForwardPasses: drafter.forwardPassCount,
                targetTrimmedTokens: 0,
                drafterTrimmedTokens: 0,
                cancelled: true,
                evaluatedTokenIDs: targetEvaluated,
                drafterEvaluatedTokenIDs: drafterEvaluated
            )
        }

        if eosTokenIDs.contains(lastAccepted) {
            return InLoopSpeculativeResult(
                generatedTokens: [],
                draftDepthUsed: depth,
                proposedDraftTokens: 0,
                acceptedDraftTokens: 0,
                rollbackCount: 0,
                verifierForwardPasses: target.forwardPassCount,
                drafterForwardPasses: drafter.forwardPassCount,
                targetTrimmedTokens: 0,
                drafterTrimmedTokens: 0,
                cancelled: false,
                evaluatedTokenIDs: targetEvaluated,
                drafterEvaluatedTokenIDs: drafterEvaluated
            )
        }

        emitted.append(lastAccepted)
        onToken(lastAccepted)

        while emitted.count < maxTokens {
            if isCancelled() {
                cancelled = true
                break
            }

            let remaining = maxTokens - emitted.count
            let k = min(depth, remaining)

            // 1. Drafter proposes k tokens autoregressively using its own KV cache.
            var draftTokens: [Int] = []
            draftTokens.reserveCapacity(k)
            var draftInput = lastAccepted
            for _ in 0..<k {
                if isCancelled() {
                    cancelled = true
                    break
                }
                let dPreds = feedDrafter([draftInput])
                guard let dTok = dPreds.last else { break }
                draftTokens.append(dTok)
                draftInput = dTok
            }
            if cancelled || draftTokens.isEmpty { break }
            let actualK = draftTokens.count

            // 2. Verifier runs ONE batched forward pass over [lastAccepted] + draftTokens (actualK + 1 tokens).
            let batch = [lastAccepted] + draftTokens
            let verifierPreds = feedTarget(batch)
            guard verifierPreds.count == batch.count else { break }

            // 3. Verify draft tokens sequentially against verifier predictions; rollback on first mismatch.
            var divergedAt: Int? = nil
            var hitStop = false

            for j in 0..<actualK {
                proposed += 1
                let vTok = verifierPreds[j]
                if draftTokens[j] == vTok {
                    accepted += 1
                    if eosTokenIDs.contains(vTok) {
                        // Trim unused tail tokens after EOS
                        let tTrim = actualK - j
                        if tTrim > 0 { targetTrimmed += trimTarget(tTrim) }
                        let dTrim = max(0, actualK - (1 + j))
                        if dTrim > 0 { drafterTrimmed += trimDrafter(dTrim) }
                        hitStop = true
                        break
                    }
                    emitted.append(vTok)
                    onToken(vTok)
                    if emitted.count >= maxTokens {
                        let tTrim = actualK - j
                        if tTrim > 0 { targetTrimmed += trimTarget(tTrim) }
                        let dTrim = max(0, actualK - (1 + j))
                        if dTrim > 0 { drafterTrimmed += trimDrafter(dTrim) }
                        hitStop = true
                        break
                    }
                } else {
                    // Exact single-Mac parity rollback at index j
                    rollbacks += 1
                    divergedAt = j

                    // Target saw [lastAccepted, d_0..d_{actualK-1}] (actualK + 1 tokens);
                    // keep [lastAccepted, d_0..d_{j-1}] (1 + j tokens) -> trim (actualK - j).
                    let tTrim = actualK - j
                    if tTrim > 0 { targetTrimmed += trimTarget(tTrim) }

                    // Drafter saw [lastAccepted, d_0..d_{actualK-2}] (actualK tokens);
                    // keep [lastAccepted, d_0..d_{j-1}] (1 + j tokens) -> trim max(0, actualK - (1 + j)).
                    let dTrim = max(0, actualK - (1 + j))
                    if dTrim > 0 { drafterTrimmed += trimDrafter(dTrim) }

                    if eosTokenIDs.contains(vTok) {
                        hitStop = true
                    } else {
                        emitted.append(vTok)
                        onToken(vTok)
                        lastAccepted = vTok
                        if emitted.count >= maxTokens { hitStop = true }
                    }
                    break
                }
            }

            if hitStop { break }

            // 4. All actualK draft tokens matched! Emit bonus token verifierPreds[actualK].
            if divergedAt == nil {
                let bonusTok = verifierPreds[actualK]
                if eosTokenIDs.contains(bonusTok) || emitted.count >= maxTokens {
                    break
                }
                // Advance drafter cache with d_{actualK - 1} so drafter cache matches target cache exactly.
                _ = feedDrafter([draftTokens[actualK - 1]])
                emitted.append(bonusTok)
                onToken(bonusTok)
                lastAccepted = bonusTok
            }
        }

        return InLoopSpeculativeResult(
            generatedTokens: emitted,
            draftDepthUsed: depth,
            proposedDraftTokens: proposed,
            acceptedDraftTokens: accepted,
            rollbackCount: rollbacks,
            verifierForwardPasses: target.forwardPassCount,
            drafterForwardPasses: drafter.forwardPassCount,
            targetTrimmedTokens: targetTrimmed,
            drafterTrimmedTokens: drafterTrimmed,
            cancelled: cancelled,
            evaluatedTokenIDs: targetEvaluated,
            drafterEvaluatedTokenIDs: drafterEvaluated
        )
    }
}
