import Foundation
import MLX
import MLXLMCommon

/// Plan describing how a live [any KVCache] session will be reused or rebuilt for a turn.
public struct LivePrefixReusePlan: Codable, Equatable, Sendable {
    public let prefixCacheHit: Bool
    public let reusedPrefixTokens: Int
    public let trimmedCacheTokens: Int
    public let suffixTokenIDs: [Int]
    public let totalPromptTokens: Int
    public let cacheRebuilt: Bool

    public var prefixCacheHitRate: Double {
        guard totalPromptTokens > 0 else { return 0 }
        return min(1.0, Double(reusedPrefixTokens) / Double(totalPromptTokens))
    }

    public init(
        prefixCacheHit: Bool,
        reusedPrefixTokens: Int,
        trimmedCacheTokens: Int,
        suffixTokenIDs: [Int],
        totalPromptTokens: Int,
        cacheRebuilt: Bool
    ) {
        self.prefixCacheHit = prefixCacheHit
        self.reusedPrefixTokens = reusedPrefixTokens
        self.trimmedCacheTokens = trimmedCacheTokens
        self.suffixTokenIDs = suffixTokenIDs
        self.totalPromptTokens = totalPromptTokens
        self.cacheRebuilt = cacheRebuilt
    }
}

/// Manages true live MLX KVCache ([any KVCache], preferring RotatingKVCache / QuantizedKVCache)
/// retention, trimming/slicing, and suffix-only prefill reuse across multi-turn sessions.
public final class LiveKVCacheSessionManager: @unchecked Sendable {
    private let lock = NSLock()
    private var activeModelID: String?
    private var activeKVBits: Int?
    private var cachedTokenIDs: [Int] = []
    private var caches: [any KVCache] = []

    public init() {}

    public var currentModelID: String? {
        lock.withLock { activeModelID }
    }

    public var currentCachedTokenCount: Int {
        lock.withLock { cachedTokenIDs.count }
    }

    public var currentCachedTokenIDs: [Int] {
        lock.withLock { cachedTokenIDs }
    }

    /// Live KV offset of the retained session cache, or 0 when nothing is retained.
    public var currentCacheOffset: Int {
        lock.withLock { caches.first?.offset ?? 0 }
    }

    public var currentCaches: [any KVCache] {
        lock.withLock { caches }
    }

    /// Prepares live [any KVCache] for a prompt, reusing the longest common token prefix when possible.
    /// Trims diverging tail tokens from trimmable caches and returns only the uncached suffix tokens to prefill.
    public func prepareCaches(
        modelID: String,
        kvBits: Int,
        promptTokenIDs: [Int],
        allowReuse: Bool = true,
        makeFreshCaches: () throws -> [any KVCache]
    ) rethrows -> (caches: [any KVCache], plan: LivePrefixReusePlan) {
        if !allowReuse {
            // enablePrefixReuse == false: allocate fresh caches and do not retain session KV state.
            let fresh = try makeFreshCaches()
            evict()
            let plan = LivePrefixReusePlan(
                prefixCacheHit: false,
                reusedPrefixTokens: 0,
                trimmedCacheTokens: 0,
                suffixTokenIDs: promptTokenIDs,
                totalPromptTokens: promptTokenIDs.count,
                cacheRebuilt: false
            )
            return (fresh, plan)
        }

        guard !promptTokenIDs.isEmpty else {
            let fresh = try lock.withLock {
                if activeModelID == modelID && activeKVBits == kvBits && !caches.isEmpty {
                    return caches
                }
                let created = try makeFreshCaches()
                activeModelID = modelID
                activeKVBits = kvBits
                cachedTokenIDs = []
                caches = created
                return created
            }
            return (fresh, LivePrefixReusePlan(
                prefixCacheHit: false,
                reusedPrefixTokens: 0,
                trimmedCacheTokens: 0,
                suffixTokenIDs: [],
                totalPromptTokens: 0,
                cacheRebuilt: false
            ))
        }

        return try lock.withLock {
            let sameSession = (activeModelID == modelID && activeKVBits == kvBits && !caches.isEmpty && !cachedTokenIDs.isEmpty)
            if sameSession {
                let rawLCP = Self.longestCommonPrefix(cachedTokenIDs, promptTokenIDs)
                // Keep at least 1 suffix token so the model produces next-token logits cleanly.
                let reusable = min(rawLCP, max(0, promptTokenIDs.count - 1))
                if reusable > 0 {
                    let excess = cachedTokenIDs.count - reusable
                    let ledgerAligned = caches.allSatisfy { $0.offset == cachedTokenIDs.count }
                    let canReuse: Bool = {
                        guard ledgerAligned else { return false }
                        if excess == 0 {
                            // Continuation: a wrapped rotating cache still holds the retained
                            // window plus its pinned keep prefix, and logical offset matches the
                            // ledger, so reusing it does not shift attention positions.
                            return true
                        }
                        // Divergence: rewind only when every cache can exactly drop excess
                        // newest positions. After rotation, isTrimmable is false, but a counted
                        // rewind is exact when excess <= maxTrimCount. If the rewind would cut
                        // into the pinned keep prefix, trim returns fewer tokens and we rebuild.
                        return caches.allSatisfy { $0.maxTrimCount >= excess }
                    }()

                    if canReuse {
                        var trimmedActual = 0
                        if excess > 0 {
                            var minTrimmed = Int.max
                            for cache in caches {
                                let t = cache.trim(excess)
                                minTrimmed = min(minTrimmed, t)
                            }
                            trimmedActual = minTrimmed == Int.max ? 0 : minTrimmed
                            let offsetAfterTrim = caches.map(\.offset).min() ?? -1
                            if trimmedActual != excess || offsetAfterTrim != reusable {
                                caches.removeAll()
                                cachedTokenIDs.removeAll()
                                MLX.Memory.clearCache()
                                let fresh = try makeFreshCaches()
                                activeModelID = modelID
                                activeKVBits = kvBits
                                caches = fresh
                                return (fresh, LivePrefixReusePlan(
                                    prefixCacheHit: false,
                                    reusedPrefixTokens: 0,
                                    trimmedCacheTokens: trimmedActual,
                                    suffixTokenIDs: promptTokenIDs,
                                    totalPromptTokens: promptTokenIDs.count,
                                    cacheRebuilt: true
                                ))
                            }
                            cachedTokenIDs = Array(cachedTokenIDs.prefix(reusable))
                        }
                        let suffix = Array(promptTokenIDs[reusable...])
                        let plan = LivePrefixReusePlan(
                            prefixCacheHit: true,
                            reusedPrefixTokens: reusable,
                            trimmedCacheTokens: trimmedActual,
                            suffixTokenIDs: suffix,
                            totalPromptTokens: promptTokenIDs.count,
                            cacheRebuilt: false
                        )
                        return (caches, plan)
                    }
                }
            }

            // Cold start, model/kvBits switch, or rotated cache cannot rewind safely -> rebuild cleanly.
            let wasExisting = !caches.isEmpty
            caches.removeAll()
            cachedTokenIDs.removeAll()
            if wasExisting {
                MLX.Memory.clearCache()
            }
            let fresh = try makeFreshCaches()
            activeModelID = modelID
            activeKVBits = kvBits
            caches = fresh
            let plan = LivePrefixReusePlan(
                prefixCacheHit: false,
                reusedPrefixTokens: 0,
                trimmedCacheTokens: 0,
                suffixTokenIDs: promptTokenIDs,
                totalPromptTokens: promptTokenIDs.count,
                cacheRebuilt: wasExisting
            )
            return (fresh, plan)
        }
    }

    /// Records the exact tokens that were just evaluated into the live caches (suffix prompt + generated tokens).
    public func commitEvaluatedTokens(_ tokens: [Int]) {
        guard !tokens.isEmpty else { return }
        lock.withLock {
            cachedTokenIDs.append(contentsOf: tokens)
        }
    }

    /// Evicts all live KVCache state and clears MLX buffer cache (used on model switch or memory pressure).
    public func evict() {
        lock.withLock {
            activeModelID = nil
            activeKVBits = nil
            cachedTokenIDs.removeAll()
            caches.removeAll()
        }
        MLX.Memory.clearCache()
    }

    private static func longestCommonPrefix(_ a: [Int], _ b: [Int]) -> Int {
        let limit = min(a.count, b.count)
        var i = 0
        while i < limit && a[i] == b[i] {
            i += 1
        }
        return i
    }
}


public struct SingleModelLedgerCommitResult: Equatable, Sendable {
    public let committedTokenIDs: [Int]
    public let trimmedExcessTokens: Int
    public let evicted: Bool
    public let liveOffsetAfter: Int
    public let ledgerCountAfter: Int

    public init(
        committedTokenIDs: [Int],
        trimmedExcessTokens: Int,
        evicted: Bool,
        liveOffsetAfter: Int,
        ledgerCountAfter: Int
    ) {
        self.committedTokenIDs = committedTokenIDs
        self.trimmedExcessTokens = trimmedExcessTokens
        self.evicted = evicted
        self.liveOffsetAfter = liveOffsetAfter
        self.ledgerCountAfter = ledgerCountAfter
    }
}

extension LiveKVCacheSessionManager {
    /// Aligns a single-model turn's live KV caches with the tokens that belong in the prefix ledger.
    ///
    /// `TokenIterator.next()` feeds the token it returns into the cache. On a `.length` stop the
    /// final yielded token is therefore already in the cache, so every yielded token is committed.
    /// On an EOS stop the stop token is fed but not yielded (`includeStopToken` defaults to false),
    /// so the live cache is ahead of `reusedPrefix + suffix + yielded`. The excess stop token is
    /// trimmed from every live cache when that rewind is exact; otherwise the session is evicted.
    /// Logical `offset` is used for both non-rotated and rotated caches.
    @discardableResult
    public func commitSingleModelTurn(
        liveCaches: [any KVCache],
        reusedPrefixTokens: Int,
        suffixTokenIDs: [Int],
        yieldedTokenIDs: [Int],
        stoppedOnEOS: Bool
    ) -> SingleModelLedgerCommitResult {
        let evaluated = suffixTokenIDs + yieldedTokenIDs
        let expectedCount = reusedPrefixTokens + evaluated.count
        let liveOffset = liveCaches.map(\.offset).min() ?? expectedCount

        if liveOffset < expectedCount {
            evict()
            return SingleModelLedgerCommitResult(
                committedTokenIDs: [],
                trimmedExcessTokens: 0,
                evicted: true,
                liveOffsetAfter: 0,
                ledgerCountAfter: 0
            )
        }

        var trimmed = 0
        if liveOffset > expectedCount {
            let excess = liveOffset - expectedCount
            // RotatingKVCache.isTrimmable is false after the ring wraps, but a counted
            // rewind is still exact when excess <= maxTrimCount (rewindCapacity reserve).
            let canTrim = !liveCaches.isEmpty && liveCaches.allSatisfy {
                $0.maxTrimCount >= excess
            }
            if !canTrim {
                evict()
                return SingleModelLedgerCommitResult(
                    committedTokenIDs: [],
                    trimmedExcessTokens: 0,
                    evicted: true,
                    liveOffsetAfter: 0,
                    ledgerCountAfter: 0
                )
            }
            var minTrimmed = Int.max
            for cache in liveCaches {
                minTrimmed = min(minTrimmed, cache.trim(excess))
            }
            trimmed = minTrimmed == Int.max ? 0 : minTrimmed
            let after = liveCaches.map(\.offset).min() ?? -1
            if trimmed != excess || after != expectedCount {
                evict()
                return SingleModelLedgerCommitResult(
                    committedTokenIDs: [],
                    trimmedExcessTokens: trimmed,
                    evicted: true,
                    liveOffsetAfter: 0,
                    ledgerCountAfter: 0
                )
            }
        }

        _ = stoppedOnEOS
        adoptLiveCaches(liveCaches)
        commitEvaluatedTokens(evaluated)
        let offsetAfter = liveCaches.map(\.offset).min() ?? expectedCount
        return SingleModelLedgerCommitResult(
            committedTokenIDs: evaluated,
            trimmedExcessTokens: trimmed,
            evicted: false,
            liveOffsetAfter: offsetAfter,
            ledgerCountAfter: currentCachedTokenCount
        )
    }
}


extension LiveKVCacheSessionManager {
    /// Replaces the retained session cache array with the live post-generation caches.
    /// Quantized kvBits 4/8 generation replaces cache elements inside the generator's own array,
    /// so the pre-generation objects must not be the ones reused on the next turn.
    public func adoptLiveCaches(_ liveCaches: [any KVCache]) {
        guard !liveCaches.isEmpty else { return }
        lock.withLock {
            caches = liveCaches
        }
    }
}

/// Production KV-cache construction shared by HiveDeckWorker and unit tests.
/// Rotating caches receive a rewind reserve so a post-wrap EOS trim (typically 1 token)
/// can rewind exactly instead of rebuilding the session.
public enum ProductionKVCacheFactory {
    public static let rewindReserveTokens = 8

    /// Folds legacy KV fields into one typed kvCache and clears those legacy fields.
    /// resolvedKVCacheConfiguration() throws conflictingLegacyConfiguration when
    /// kvCache is set together with maxKVSize, kvBits, kvScheme, a non-default
    /// kvGroupSize, or a non-default quantizedKVStart.
    public static func parametersWithRewindReserve(_ parameters: GenerateParameters) -> GenerateParameters {
        var parameters = parameters
        let existing = parameters.kvCache

        let capacity: KVCacheConfiguration.Capacity?
        if let existingCapacity = existing?.capacity {
            capacity = existingCapacity
        } else if let maxKVSize = parameters.maxKVSize, maxKVSize > 0 {
            capacity = try? KVCacheConfiguration.Capacity(
                maxTokens: maxKVSize,
                preservedPrefixTokens: min(4, max(0, maxKVSize - 1))
            )
        } else {
            capacity = nil
        }

        let strategy: KVCacheConfiguration.Strategy
        if let existing {
            strategy = existing.strategy
        } else if let bits = parameters.kvBits,
                  let affine = try? AffineKVCacheConfiguration(
                    bits: bits,
                    groupSize: parameters.kvGroupSize,
                    compressionStart: parameters.quantizedKVStart
                  ) {
            strategy = .affine(affine)
        } else {
            strategy = .fullPrecision
        }

        let rewind = existing?.rewind ?? (try? KVCacheConfiguration.Rewind(maxTokens: rewindReserveTokens))
        parameters.kvCache = KVCacheConfiguration(
            capacity: capacity,
            strategy: strategy,
            compatibility: existing?.compatibility ?? .allowPartial,
            rewind: rewind
        )
        parameters.maxKVSize = nil
        parameters.kvBits = nil
        parameters.kvGroupSize = 64
        parameters.quantizedKVStart = 0
        parameters.kvScheme = nil
        return parameters
    }

    public static func makeCaches(
        model: any LanguageModel,
        parameters: GenerateParameters
    ) throws -> [any KVCache] {
        try model.newCache(parameters: parametersWithRewindReserve(parameters))
    }

    /// Direct rotating-cache construction with the same production rewind reserve.
    public static func makeRotatingCache(maxSize: Int, keep: Int = 4) -> RotatingKVCache {
        RotatingKVCache(
            maxSize: maxSize,
            keep: keep,
            step: 8,
            rewindCapacity: rewindReserveTokens
        )
    }
}

/// Reads the live cache array owned by a TokenIterator, including caches replaced by
/// kvBits 4/8 quantization inside the generator.
public enum LiveKVCacheInspector {
    public static func caches(of iterator: TokenIterator) -> [any KVCache]? {
        let iteratorMirror = Mirror(reflecting: iterator)
        guard let storage = iteratorMirror.children.first(where: { $0.label == "cacheStorage" })?.value else {
            return nil
        }
        let storageMirror = Mirror(reflecting: storage)
        return storageMirror.children.first(where: { $0.label == "cache" })?.value as? [any KVCache]
    }
}


/// Runs single-model token generation while retaining the iterator, so the live
/// post-generation cache array (including kvBits 4/8 quantized replacements) can be committed.
public enum LiveSingleModelGeneration {
    public struct Result: @unchecked Sendable {
        public var yieldedTokenIDs: [Int]
        public var stopReason: GenerateStopReason
        public var liveCaches: [any KVCache]
        public var promptTokensPerSecond: Double
        public var tokensPerSecond: Double
        public var cancelled: Bool
    }

    public static func run(
        input: LMInput,
        cache: [any KVCache],
        parameters: GenerateParameters,
        context: ModelContext,
        isCancelled: () -> Bool
    ) throws -> Result {
        var iterator = try TokenIterator(
            input: input,
            model: context.model,
            cache: cache,
            parameters: parameters
        )
        var stopTokenIDs = context.configuration.eosTokenIds
        if let tokenizerEOS = context.tokenizer.eosTokenId {
            stopTokenIDs.insert(tokenizerEOS)
        }
        for token in context.configuration.extraEOSTokens {
            if let id = context.tokenizer.convertTokenToId(token) {
                stopTokenIDs.insert(id)
            }
        }

        var yielded: [Int] = []
        var stopReason: GenerateStopReason = .length
        var cancelled = false
        let start = CFAbsoluteTimeGetCurrent()
        var firstTokenAt: CFAbsoluteTime?

        while !Task.isCancelled && !isCancelled() {
            guard let token = iterator.next() else { break }
            if firstTokenAt == nil {
                firstTokenAt = CFAbsoluteTimeGetCurrent()
            }
            if token == context.tokenizer.unknownTokenId || stopTokenIDs.contains(token) {
                // Stop token is fed into the cache but not yielded (includeStopToken == false).
                stopReason = .stop
                break
            }
            yielded.append(token)
        }
        if Task.isCancelled || isCancelled() {
            cancelled = true
            stopReason = .cancelled
        } else if stopReason != .stop {
            if let maxTokens = iterator.maxTokens, iterator.tokenCount >= maxTokens {
                stopReason = .length
            }
        }

        let live = LiveKVCacheInspector.caches(of: iterator) ?? cache
        let end = CFAbsoluteTimeGetCurrent()
        let promptElapsed = max(0.001, (firstTokenAt ?? end) - start)
        let decodeElapsed = max(0.001, end - (firstTokenAt ?? start))
        let promptCount = input.text.tokens.size
        return Result(
            yieldedTokenIDs: yielded,
            stopReason: stopReason,
            liveCaches: live,
            promptTokensPerSecond: Double(promptCount) / promptElapsed,
            tokensPerSecond: Double(max(yielded.count, 1)) / decodeElapsed,
            cancelled: cancelled
        )
    }
}


/// Holds a live TokenIterator so the worker can stream tokens and then read the
/// post-generation cache array, including kvBits 4/8 replacements.
public final class LiveSingleModelSession: @unchecked Sendable {
    private var iterator: TokenIterator
    private let stopTokenIDs: Set<Int>
    private let unknownTokenID: Int?
    private let fallbackCaches: [any KVCache]
    private let promptCount: Int
    private let start: CFAbsoluteTime
    private var firstTokenAt: CFAbsoluteTime?
    public private(set) var yieldedTokenIDs: [Int] = []
    public private(set) var stopReason: GenerateStopReason = .length
    public private(set) var finished = false
    public private(set) var cancelled = false

    public init(
        input: LMInput,
        cache: [any KVCache],
        parameters: GenerateParameters,
        context: ModelContext
    ) throws {
        self.iterator = try TokenIterator(
            input: input,
            model: context.model,
            cache: cache,
            parameters: parameters
        )
        var stops = context.configuration.eosTokenIds
        if let tokenizerEOS = context.tokenizer.eosTokenId {
            stops.insert(tokenizerEOS)
        }
        for token in context.configuration.extraEOSTokens {
            if let id = context.tokenizer.convertTokenToId(token) {
                stops.insert(id)
            }
        }
        self.stopTokenIDs = stops
        self.unknownTokenID = context.tokenizer.unknownTokenId
        self.fallbackCaches = cache
        self.promptCount = input.text.tokens.size
        self.start = CFAbsoluteTimeGetCurrent()
    }

    /// Returns the next yielded token, or nil when generation has stopped.
    public func nextYieldedToken(isCancelled: () -> Bool) -> Int? {
        if finished { return nil }
        if Task.isCancelled || isCancelled() {
            cancelled = true
            stopReason = .cancelled
            finished = true
            return nil
        }
        guard let token = iterator.next() else {
            finished = true
            if let maxTokens = iterator.maxTokens, iterator.tokenCount >= maxTokens {
                stopReason = .length
            }
            return nil
        }
        if firstTokenAt == nil {
            firstTokenAt = CFAbsoluteTimeGetCurrent()
        }
        if token == unknownTokenID || stopTokenIDs.contains(token) {
            stopReason = .stop
            finished = true
            return nil
        }
        yieldedTokenIDs.append(token)
        return token
    }

    public func liveCaches() -> [any KVCache] {
        LiveKVCacheInspector.caches(of: iterator) ?? fallbackCaches
    }

    public func promptTokensPerSecond() -> Double {
        let end = firstTokenAt ?? CFAbsoluteTimeGetCurrent()
        return Double(promptCount) / max(0.001, end - start)
    }

    public func tokensPerSecond() -> Double {
        let end = CFAbsoluteTimeGetCurrent()
        let decodeStart = firstTokenAt ?? start
        return Double(max(yieldedTokenIDs.count, 1)) / max(0.001, end - decodeStart)
    }
}
