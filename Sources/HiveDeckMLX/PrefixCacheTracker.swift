import Foundation

public struct PrefixMatch: Equatable, Sendable {
    public let nodeID: String?
    public let matchedTokens: Int
    public let totalTokens: Int

    public var hitRate: Double {
        guard totalTokens > 0 else { return 0 }
        return min(max(Double(matchedTokens) / Double(totalTokens), 0), 1)
    }

    public init(nodeID: String?, matchedTokens: Int, totalTokens: Int) {
        self.nodeID = nodeID
        self.matchedTokens = matchedTokens
        self.totalTokens = totalTokens
    }
}

public final class PrefixCacheTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var nodePrefixes: [String: [[String]]] = [:]
    private let maxEntriesPerNode: Int

    public init(maxEntriesPerNode: Int = 32) {
        self.maxEntriesPerNode = maxEntriesPerNode
    }

    public func tokenize(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    public func lookupBestMatch(for prompt: String, eligibleNodeIDs: [String]? = nil) -> PrefixMatch {
        let tokens = tokenize(prompt)
        guard !tokens.isEmpty else { return PrefixMatch(nodeID: nil, matchedTokens: 0, totalTokens: 0) }

        return lock.withLock {
            var bestNode: String? = nil
            var bestCount = 0

            for (nodeID, prefixes) in nodePrefixes {
                if let eligible = eligibleNodeIDs, !eligible.contains(nodeID) { continue }
                for cached in prefixes {
                    let count = commonPrefixLength(tokens, cached)
                    if count > bestCount {
                        bestCount = count
                        bestNode = nodeID
                    }
                }
            }
            return PrefixMatch(nodeID: bestNode, matchedTokens: bestCount, totalTokens: tokens.count)
        }
    }

    public func record(prompt: String, onNode nodeID: String) {
        let tokens = tokenize(prompt)
        guard !tokens.isEmpty else { return }
        lock.withLock {
            var list = nodePrefixes[nodeID] ?? []
            list.append(tokens)
            if list.count > maxEntriesPerNode {
                list.removeFirst(list.count - maxEntriesPerNode)
            }
            nodePrefixes[nodeID] = list
        }
    }

    public func clear(nodeID: String? = nil) {
        lock.withLock {
            if let id = nodeID {
                nodePrefixes.removeValue(forKey: id)
            } else {
                nodePrefixes.removeAll()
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
