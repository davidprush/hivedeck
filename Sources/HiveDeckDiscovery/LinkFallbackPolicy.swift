import Foundation
import HiveDeckCore

/// One alternate path (host + port) on which a paired peer was previously seen or advertised.
public struct PeerPathCandidate: Equatable, Sendable, Hashable {
    public var host: String
    public var port: UInt16
    public var linkType: LinkType

    public init(host: String, port: UInt16, linkType: LinkType) {
        self.host = host
        self.port = port
        self.linkType = linkType
    }
}

/// Pure, testable ordering rules for link fallback and preferred-path return (no flapping).
public enum LinkFallbackPolicy {
    /// Lower value = more preferred path.
    public static func priority(_ link: LinkType) -> Int {
        switch link {
        case .thunderbolt: return 0
        case .ethernet: return 1
        case .wifi: return 2
        case .tailscale: return 3
        case .loopback: return 4
        case .unknown: return 5
        }
    }

    /// Consecutive successful probes a more-preferred path must pass before switching back.
    public static let preferredReturnConfirmations = 2

    /// Link to show after switching to a fallback candidate: only what the carrying interface shows.
    /// A candidate's stored link type is an ordering hint and never stands in for an unknown path.
    public static func adoptedLink(measured: LinkType) -> LinkType {
        measured == .loopback ? .unknown : measured
    }

    /// Orders alternate candidates: Ethernet first, then Wi-Fi, then anything else.
    /// The currently failing path and duplicate hosts are excluded. Candidates are never invented:
    /// only hosts the peer advertised, previously used, or that Bonjour discovered are considered.
    public static func orderedFallbackCandidates(
        _ candidates: [PeerPathCandidate],
        excludingHost currentHost: String
    ) -> [PeerPathCandidate] {
        var seen: Set<String> = [currentHost.lowercased()]
        var unique: [PeerPathCandidate] = []
        for c in candidates where !c.host.isEmpty && c.port > 0 {
            let key = c.host.lowercased()
            if seen.contains(key) { continue }
            if key == "localhost" || key == "127.0.0.1" || key == "::1" { continue }
            seen.insert(key)
            unique.append(c)
        }
        func rank(_ c: PeerPathCandidate) -> Int {
            switch c.linkType {
            case .ethernet: return 0
            case .wifi: return 1
            case .tailscale: return 2
            case .unknown: return 3
            case .thunderbolt: return 4
            case .loopback: return 5
            }
        }
        return unique.enumerated()
            .sorted { a, b in
                let ra = rank(a.element), rb = rank(b.element)
                return ra == rb ? a.offset < b.offset : ra < rb
            }
            .map(\.element)
    }

    /// Combines an explicit user-configured ordered address list with discovered/advertised
    /// alternate candidates. Explicit entries are tried FIRST in exact user-specified order
    /// (excluding the currently failing host, loopback, and duplicates), followed by any
    /// remaining discovered candidates ordered by `orderedFallbackCandidates`.
    public static func orderedCandidatesWithExplicitList(
        explicitHosts: [String],
        port: UInt16,
        discoveredCandidates: [PeerPathCandidate],
        excludingHost currentHost: String
    ) -> [PeerPathCandidate] {
        var seen: Set<String> = [currentHost.lowercased()]
        var ordered: [PeerPathCandidate] = []
        for host in PeerAddressConfig.normalizedAddresses(explicitHosts) where port > 0 {
            let key = host.lowercased()
            if seen.contains(key) { continue }
            if key == "localhost" || key == "127.0.0.1" || key == "::1" { continue }
            seen.insert(key)
            let hint: LinkType = InterfaceClassifier.isTailscaleHost(host) ? .tailscale : .unknown
            ordered.append(PeerPathCandidate(host: host, port: port, linkType: hint))
        }
        let discovered = orderedFallbackCandidates(discoveredCandidates, excludingHost: currentHost)
        for candidate in discovered {
            let key = candidate.host.lowercased()
            if seen.insert(key).inserted {
                ordered.append(candidate)
            }
        }
        return ordered
    }

    /// Candidates on a strictly more-preferred link than the one currently in use (for switch-back).
    public static func preferredReturnCandidates(
        _ candidates: [PeerPathCandidate],
        currentHost: String,
        currentLink: LinkType
    ) -> [PeerPathCandidate] {
        let currentPriority = priority(currentLink)
        guard currentPriority > 0, currentLink != .loopback else { return [] }
        var seen: Set<String> = [currentHost.lowercased()]
        var result: [PeerPathCandidate] = []
        for c in candidates where !c.host.isEmpty && c.port > 0 {
            let key = c.host.lowercased()
            if seen.contains(key) { continue }
            guard priority(c.linkType) < currentPriority, c.linkType != .unknown else { continue }
            seen.insert(key)
            result.append(c)
        }
        return result.sorted { priority($0.linkType) < priority($1.linkType) }
    }
}
