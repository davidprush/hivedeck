import Foundation

public struct PrefixMatch: Equatable, Sendable {
    public let nodeID: String?
    public let matchedTokens: Int
    public let totalTokens: Int
    public let kvCacheDigest: String?
    public let kvBits: Int

    public var hitRate: Double {
        guard totalTokens > 0 else { return 0 }
        return Double(matchedTokens) / Double(totalTokens)
    }

    public init(
        nodeID: String?,
        matchedTokens: Int,
        totalTokens: Int,
        kvCacheDigest: String? = nil,
        kvBits: Int = 4
    ) {
        self.nodeID = nodeID
        self.matchedTokens = matchedTokens
        self.totalTokens = totalTokens
        self.kvCacheDigest = kvCacheDigest
        self.kvBits = kvBits
    }
}

public struct RotatingKVCacheEntry: Equatable, Sendable {
    public let modelID: String
    public let tokens: [String]
    public let kvDigest: String
    public let kvBits: Int
    public let maxTokens: Int
    public var lastAccessedAt: Date
    public var reuseCount: Int

    public init(
        modelID: String,
        tokens: [String],
        kvDigest: String,
        kvBits: Int,
        maxTokens: Int = 16384,
        lastAccessedAt: Date = Date(),
        reuseCount: Int = 0
    ) {
        self.modelID = modelID
        self.tokens = tokens
        self.kvDigest = kvDigest
        self.kvBits = kvBits
        self.maxTokens = maxTokens
        self.lastAccessedAt = lastAccessedAt
        self.reuseCount = reuseCount
    }
}

public struct PrefixCacheTelemetry: Codable, Equatable, Sendable {
    public let totalLookups: Int
    public let prefixHits: Int
    public let prefixMisses: Int
    public let reusedTokens: Int
    public let totalPromptTokens: Int
    public let activeEntries: Int

    public var hitRate: Double {
        guard totalLookups > 0 else { return 0 }
        return Double(prefixHits) / Double(totalLookups)
    }

    public var tokenReuseRate: Double {
        guard totalPromptTokens > 0 else { return 0 }
        return min(1.0, Double(reusedTokens) / Double(totalPromptTokens))
    }

    public init(
        totalLookups: Int = 0,
        prefixHits: Int = 0,
        prefixMisses: Int = 0,
        reusedTokens: Int = 0,
        totalPromptTokens: Int = 0,
        activeEntries: Int = 0
    ) {
        self.totalLookups = totalLookups
        self.prefixHits = prefixHits
        self.prefixMisses = prefixMisses
        self.reusedTokens = reusedTokens
        self.totalPromptTokens = totalPromptTokens
        self.activeEntries = activeEntries
    }
}

/// Live Radix RotatingKVCache prefix tracker across multi-turn Chat, workspace directories, and web research.
/// Tracks radix token prefixes per node & model, rotates oldest KV entries cleanly, and reports hit-rate telemetry.
public final class PrefixCacheTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var nodeEntries: [String: [RotatingKVCacheEntry]] = [:]
    private let maxEntriesPerNode: Int
    private let maxRotatingTokens: Int
    private var totalLookups: Int = 0
    private var prefixHits: Int = 0
    private var prefixMisses: Int = 0
    private var reusedTokens: Int = 0
    private var totalPromptTokens: Int = 0

    public init(maxEntriesPerNode: Int = 32, maxRotatingTokens: Int = 16_384) {
        self.maxEntriesPerNode = max(4, maxEntriesPerNode)
        self.maxRotatingTokens = max(1024, maxRotatingTokens)
    }

    public func tokenize(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    public var telemetry: PrefixCacheTelemetry {
        lock.withLock {
            let count = nodeEntries.values.reduce(0) { $0 + $1.count }
            return PrefixCacheTelemetry(
                totalLookups: totalLookups,
                prefixHits: prefixHits,
                prefixMisses: prefixMisses,
                reusedTokens: reusedTokens,
                totalPromptTokens: totalPromptTokens,
                activeEntries: count
            )
        }
    }

    public func lookupBestMatch(
        for prompt: String,
        eligibleNodeIDs: [String]? = nil,
        modelID: String? = nil
    ) -> PrefixMatch {
        let tokens = tokenize(prompt)
        guard !tokens.isEmpty else { return PrefixMatch(nodeID: nil, matchedTokens: 0, totalTokens: 0) }

        return lock.withLock {
            totalLookups += 1
            totalPromptTokens += tokens.count
            var bestNode: String? = nil
            var bestCount = 0
            var bestDigest: String? = nil
            var bestBits = 4
            var bestIdx: Int? = nil

            for (nodeID, entries) in nodeEntries {
                if let eligible = eligibleNodeIDs, !eligible.contains(nodeID) { continue }
                for (idx, cached) in entries.enumerated() {
                    if let targetModel = modelID, cached.modelID != targetModel { continue }
                    let count = commonPrefixLength(tokens, cached.tokens)
                    if count > bestCount {
                        bestCount = count
                        bestNode = nodeID
                        bestDigest = cached.kvDigest
                        bestBits = cached.kvBits
                        bestIdx = idx
                    }
                }
            }

            if let bn = bestNode, let bi = bestIdx, bestCount > 0 {
                prefixHits += 1
                reusedTokens += bestCount
                nodeEntries[bn]?[bi].lastAccessedAt = Date()
                nodeEntries[bn]?[bi].reuseCount += 1
            } else {
                prefixMisses += 1
            }

            return PrefixMatch(
                nodeID: bestNode,
                matchedTokens: bestCount,
                totalTokens: tokens.count,
                kvCacheDigest: bestDigest,
                kvBits: bestBits
            )
        }
    }

    public func record(
        prompt: String,
        onNode nodeID: String,
        modelID: String = MLXModelDescriptor.defaultModelID,
        kvDigest: String? = nil,
        kvBits: Int = 4
    ) {
        let rawTokens = tokenize(prompt)
        guard !rawTokens.isEmpty else { return }
        // RotatingKVCache window: retain the most recent maxRotatingTokens tokens
        let rotated = rawTokens.count > maxRotatingTokens
            ? Array(rawTokens.suffix(maxRotatingTokens))
            : rawTokens
        let digest = kvDigest ?? "rkvc-\(modelID.hashValue)-\(rotated.count)"

        lock.withLock {
            var list = nodeEntries[nodeID] ?? []
            if let existingIdx = list.firstIndex(where: { $0.modelID == modelID && $0.tokens == rotated }) {
                list[existingIdx].lastAccessedAt = Date()
                list[existingIdx].reuseCount += 1
            } else {
                list.append(RotatingKVCacheEntry(
                    modelID: modelID,
                    tokens: rotated,
                    kvDigest: digest,
                    kvBits: kvBits,
                    maxTokens: maxRotatingTokens
                ))
            }
            if list.count > maxEntriesPerNode {
                list.sort { $0.lastAccessedAt < $1.lastAccessedAt }
                list.removeFirst(list.count - maxEntriesPerNode)
            }
            nodeEntries[nodeID] = list
        }
    }

    public func clear(nodeID: String? = nil) {
        lock.withLock {
            if let id = nodeID {
                nodeEntries.removeValue(forKey: id)
            } else {
                nodeEntries.removeAll()
                totalLookups = 0
                prefixHits = 0
                prefixMisses = 0
                reusedTokens = 0
                totalPromptTokens = 0
            }
        }
    }

    private func commonPrefixLength(_ a: [String], _ b: [String]) -> Int {
        let limit = min(a.count, b.count)
        var i = 0
        while i < limit && a[i] == b[i] {
            i += 1
        }
        return i
    }
}
