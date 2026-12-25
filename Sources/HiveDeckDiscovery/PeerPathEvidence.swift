import Foundation
import HiveDeckCore

/// The newest evidence of how a peer is reached. It stores addresses, never a link type: the link is worked out
/// again from the current kernel route or interface table each time it is asked for, so an old answer cannot linger.
struct PeerPathEvidence: Sendable {
    enum Source: Sendable, Equatable {
        /// This Mac connected out to target (the numeric address it really used, or the host if that is missing).
        case outgoing(target: String)
        /// The peer's connection was accepted on this local address.
        case incoming(local: String, remote: String?)
    }

    var source: Source
    var at: Date
    /// Set when a later attempt to the outgoing target failed. The route still describes the path, but it no
    /// longer outranks a connection that did arrive.
    var unanswered = false
    /// Whether the connection stayed on this Mac when it was made. An address that becomes this Mac's own later does
    /// not turn an earlier network connection into a local one.
    var viaLoopback = false

    init(source: Source, at: Date, viaLoopback: Bool = false) {
        self.source = source
        self.at = at
        self.viaLoopback = viaLoopback
    }

    /// Evidence for a connection that just succeeded.
    static func connected(
        _ source: Source,
        at: Date = Date(),
        route: (String) -> LinkType = currentRoute,
        arrival: (String, String?) -> LinkType = currentArrival
    ) -> PeerPathEvidence {
        let link: LinkType
        switch source {
        case .outgoing(let target): link = route(target)
        case .incoming(let local, let remote): link = arrival(local, remote)
        }
        return PeerPathEvidence(source: source, at: at, viaLoopback: link == .loopback)
    }

    /// No route can show that a peer is still on this Mac, so an outgoing loopback connection must be repeated. Syncs
    /// run every 3 s, but one round can take about 20 s when another peer is not answering on any of its paths.
    static let outgoingLoopbackLifetime: TimeInterval = 30

    /// Incoming connections close after each exchange, so between two of them (every 3 s) the last one counts for this
    /// long. It never outlives newer evidence: any newer outgoing or incoming result replaces it at once.
    static let incomingLifetime: TimeInterval = 8

    static let currentRoute: @Sendable (String) -> LinkType = {
        InterfaceClassifier.isOnThisMac(host: $0) ? .loopback : InterfaceClassifier.classifyPathInUse(remoteHost: $0, interfaceName: nil)
    }
    static let currentArrival: @Sendable (String, String?) -> LinkType = {
        let link = KernelPathLookup.arrivalLink(localAddress: $0, remoteAddress: $1)
        return link == .thunderbolt && !InterfaceClassifier.isLinkCarrierActive(.thunderbolt) ? .unknown : link
    }

    /// Network link confirmed right now, or .unknown. A path that stays on this Mac uses no link.
    func link(
        now: Date = Date(),
        route: (String) -> LinkType = currentRoute,
        arrival: (String, String?) -> LinkType = currentArrival
    ) -> LinkType {
        let path = path(now: now, route: route, arrival: arrival)
        return path == .loopback ? .unknown : path
    }

    /// Like link, but .loopback when a recent connection to the peer stayed on this Mac.
    func path(
        now: Date = Date(),
        route: (String) -> LinkType = currentRoute,
        arrival: (String, String?) -> LinkType = currentArrival
    ) -> LinkType {
        switch source {
        case .outgoing(let target):
            let link = route(target)
            guard link == .loopback else { return link }
            let current = viaLoopback && !unanswered && now.timeIntervalSince(at) < Self.outgoingLoopbackLifetime
            return current ? .loopback : .unknown
        case .incoming(let local, let remote):
            guard now.timeIntervalSince(at) < Self.incomingLifetime else { return .unknown }
            let link = arrival(local, remote)
            return link == .loopback && !viaLoopback ? .unknown : link
        }
    }
}
