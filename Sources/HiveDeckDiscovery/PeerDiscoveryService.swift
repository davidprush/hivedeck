import Foundation
import Network
import Security
import CryptoKit
import HiveDeckCore

public struct DiscoveredPeer: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let host: String
    public let port: UInt16
    public let linkType: LinkType
    public let discoveredAt: Date

    public init(id: String = UUID().uuidString, displayName: String, host: String, port: UInt16, linkType: LinkType, discoveredAt: Date = Date()) {
        self.id = id
        self.displayName = displayName
        self.host = host
        self.port = port
        self.linkType = linkType
        self.discoveredAt = discoveredAt
    }
}

public struct PeerWireMessage: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case pairHello
        case pairChallenge
        case pairVerify
        case pairAccepted
        case pairRejected
        case statusRequest
        case statusResponse
        case rosterSync
        case rosterAck
    }

    public var kind: Kind
    public var nodeID: String
    public var displayName: String
    public var chipName: String
    public var memoryTotalGB: Double
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var listeningPort: UInt16?
    public var hostAddress: String?
    public var nonce: String?
    public var proof: String?
    public var reason: String?
    public var signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?
    public var signedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>?
    public var clusterPSK: String?
    public var alternateHosts: [String]?

    public init(
        kind: Kind,
        nodeID: String,
        displayName: String = "",
        chipName: String = "",
        memoryTotalGB: Double = 16,
        tlsFingerprint: String = "",
        publicKeyBase64: String = "",
        listeningPort: UInt16? = nil,
        hostAddress: String? = nil,
        nonce: String? = nil,
        proof: String? = nil,
        reason: String? = nil,
        signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>? = nil,
        signedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>? = nil,
        clusterPSK: String? = nil,
        alternateHosts: [String]? = nil
    ) {
        self.kind = kind
        self.nodeID = nodeID
        self.displayName = displayName
        self.chipName = chipName
        self.memoryTotalGB = memoryTotalGB
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.listeningPort = listeningPort
        self.hostAddress = hostAddress
        self.nonce = nonce
        self.proof = proof
        self.reason = reason
        self.signedStatus = signedStatus
        self.signedRoster = signedRoster
        self.clusterPSK = clusterPSK
        self.alternateHosts = alternateHosts
    }
}

public enum PairingError: Error, LocalizedError, Sendable {
    case invalidCode
    case invalidHostOrPort
    case connectionFailed(String)
    case rejected(String)
    case fingerprintMismatch
    case invalidSignature
    case timeout
    case allAddressesFailed([AddressAttemptOutcome])

    public var errorDescription: String? {
        switch self {
        case .invalidCode: return "Pairing code must be exactly 6 numeric digits."
        case .invalidHostOrPort: return "Invalid host address or port."
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        case .rejected(let msg): return "Pairing rejected: \(msg)"
        case .fingerprintMismatch: return "TLS identity fingerprint mismatch."
        case .invalidSignature: return "Signed /swarm/status or roster verification failed."
        case .timeout: return "Peer handshake timed out."
        case .allAddressesFailed(let attempts):
            return AddressFallbackError.allFailed(attempts: attempts).localizedDescription
        }
    }
}

public struct PairedPeerResult: Sendable {
    public let node: SwarmNode
    public let verifiedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?
    public let verifiedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>?
    public let clusterPSK: String

    public init(
        node: SwarmNode,
        verifiedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?,
        verifiedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>? = nil,
        clusterPSK: String = ""
    ) {
        self.node = node
        self.verifiedStatus = verifiedStatus
        self.verifiedRoster = verifiedRoster
        self.clusterPSK = clusterPSK
    }
}

public struct KnownPeerEndpoint: Sendable, Equatable {
    public let nodeID: String
    public let host: String
    public let port: UInt16
    public let psk: String
    public let tlsFingerprint: String

    public init(nodeID: String, host: String, port: UInt16, psk: String, tlsFingerprint: String) {
        self.nodeID = nodeID
        self.host = host
        self.port = port
        self.psk = psk
        self.tlsFingerprint = tlsFingerprint
    }
}

public enum TLSChannelBuilder {
    public static let pairingPSKIdentity = "hivedeck-v1"
    public static let meshPSKIdentity = "hivedeck-mesh-v1"

    public static func makePSKParameters(
        sharedSecret: String,
        identity: String = TLSChannelBuilder.pairingPSKIdentity,
        additionalMeshSecret: String? = nil
    ) -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()

        func addPSK(secret: String, id: String) {
            let keyDigest = SHA256.hash(data: Data("hivedeck-tls-psk|\(secret)".utf8))
            let keyData = Data(keyDigest)
            let identityData = Data(id.utf8)
            let pskDispatch = keyData.withUnsafeBytes { DispatchData(bytes: $0) }
            let idDispatch = identityData.withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(
                tlsOptions.securityProtocolOptions,
                pskDispatch as __DispatchData,
                idDispatch as __DispatchData
            )
        }

        addPSK(secret: sharedSecret, id: identity)
        if let mesh = additionalMeshSecret, !mesh.isEmpty {
            addPSK(secret: mesh, id: meshPSKIdentity)
        }

        sec_protocol_options_append_tls_ciphersuite(
            tlsOptions.securityProtocolOptions,
            tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
        )

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        return NWParameters(tls: tlsOptions, tcp: tcpOptions)
    }
}

public final class PeerDiscoveryService: @unchecked Sendable {
    public static let bonjourServiceType = "_hivedeck._tcp"
    public static let defaultPeerPort: UInt16 = 47821

    public let identity: NodeIdentity
    public let localInfo: LocalHostInfo

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "hivedeck.discovery.queue", attributes: .concurrent)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var activePairingSession: PairingCodeSession?
    private var clusterPSK: String = ""
    private var pinnedPeers: [String: String] = [:] // nodeID -> tlsFingerprint
    private var peerPublicKeys: [String: String] = [:] // nodeID -> publicKeyBase64
    private var peerEndpoints: [String: KnownPeerEndpoint] = [:] // nodeID -> endpoint
    /// Alternate paths per peer (previously used endpoints, gossiped/advertised hosts, Bonjour names).
    private var peerCandidates: [String: [PeerPathCandidate]] = [:]
    /// Explicit user-configured ordered fallback addresses per peer (from private peer-addresses.json).
    private var peerOrderedAddresses: [String: [String]] = [:]
    /// Optional local endpoints (e.g. Tailscale MagicDNS name or 100.x IP) advertised to peers during pairing/sync.
    private var advertisedAlternates: [String] = []
    /// Link type of the path currently in use per peer.
    private var peerActiveLink: [String: LinkType] = [:]
    /// Consecutive confirmations that a more-preferred path is reachable again (anti-flap).
    private var preferredReturnStreak: [String: Int] = [:]
    private var telemetryProvider: (@Sendable () -> NodeTelemetrySnapshot)?
    private var clusterRosterProvider: (@Sendable () -> ClusterRosterSnapshot)?
    private var onPeerPaired: (@Sendable (SwarmNode) -> ClusterRosterSnapshot?)?
    private var onRosterReceived: (@Sendable (ClusterRosterSnapshot, Bool) -> Void)?
    private var onPeerTelemetryReceived: (@Sendable (String, NodeTelemetrySnapshot) -> Void)?
    private var onPeerReachabilityChanged: (@Sendable (String, Bool) -> Void)?
    private var onPeerEndpointUpdated: (@Sendable (String, String, UInt16) -> Void)?
    private var onPeerLinkChanged: (@Sendable (String, String, UInt16, LinkType) -> Void)?
    /// Last link type reported to listeners per peer (so the very first observation is reported too).
    private var peerReportedLink: [String: LinkType] = [:]
    /// Newest evidence of the path to each peer. Holds addresses, not labels.
    private var pathEvidence: [String: PeerPathEvidence] = [:]
    private var onDiscoveredPeersChanged: (@Sendable ([DiscoveredPeer]) -> Void)?
    private var discoveredPeers: [DiscoveredPeer] = []
    public private(set) var listeningPort: UInt16 = 0

    public init(identity: NodeIdentity = NodeIdentity(), localInfo: LocalHostInfo = LocalHostDetector.detect()) {
        self.identity = identity
        self.localInfo = localInfo
        self.peerPublicKeys[identity.nodeID] = identity.publicKeyBase64
    }

    public func setTelemetryProvider(_ provider: @escaping @Sendable () -> NodeTelemetrySnapshot) {
        lock.withLock { self.telemetryProvider = provider }
    }

    public func setClusterRosterProvider(_ provider: @escaping @Sendable () -> ClusterRosterSnapshot) {
        lock.withLock { self.clusterRosterProvider = provider }
    }

    /// Invoked on the host when a new peer completes 6-digit pairing; returns the updated ClusterRosterSnapshot to send back & gossip.
    public func setOnPeerPaired(_ handler: @escaping @Sendable (SwarmNode) -> ClusterRosterSnapshot?) {
        lock.withLock { self.onPeerPaired = handler }
    }

    /// Invoked when a verified signed ClusterRosterSnapshot arrives (bool = forceAdopt, true on initial join).
    public func setOnRosterReceived(_ handler: @escaping @Sendable (ClusterRosterSnapshot, Bool) -> Void) {
        lock.withLock { self.onRosterReceived = handler }
    }

    public func setOnPeerTelemetryReceived(_ handler: @escaping @Sendable (String, NodeTelemetrySnapshot) -> Void) {
        lock.withLock { self.onPeerTelemetryReceived = handler }
    }

    public func setOnPeerReachabilityChanged(_ handler: @escaping @Sendable (String, Bool) -> Void) {
        lock.withLock { self.onPeerReachabilityChanged = handler }
    }

    public func setOnPeerEndpointUpdated(_ handler: @escaping @Sendable (String, String, UInt16) -> Void) {
        lock.withLock { self.onPeerEndpointUpdated = handler }
    }

    /// Invoked when the path in use to reach a peer changes (fallback or preferred-path return): nodeID, host, port, linkType.
    public func setOnPeerLinkChanged(_ handler: @escaping @Sendable (String, String, UInt16, LinkType) -> Void) {
        lock.withLock { self.onPeerLinkChanged = handler }
    }

    /// Reports the link actually carrying traffic to a peer whenever it differs from the last reported value.
    private func reportLinkInUse(nodeID: String, host: String, port: UInt16, link: LinkType) {
        guard link != .loopback, link != .unknown else { return }
        let (changed, cb) = lock.withLock { () -> (Bool, (@Sendable (String, String, UInt16, LinkType) -> Void)?) in
            let prev = self.peerReportedLink[nodeID]
            self.peerReportedLink[nodeID] = link
            return (prev != link, self.onPeerLinkChanged)
        }
        if changed { cb?(nodeID, host, port, link) }
    }

    /// Records an alternate path for a peer. Never invents addresses: callers pass hosts observed on the wire,
    /// advertised in signed rosters, persisted from earlier sessions, or discovered via Bonjour.
    public func noteAlternatePath(nodeID: String, host: String, port: UInt16, linkType: LinkType? = nil) {
        guard nodeID != identity.nodeID, !host.isEmpty, port > 0 else { return }
        let lower = host.lowercased()
        guard lower != "localhost" && lower != "127.0.0.1" && lower != "::1" else { return }
        let kind = linkType ?? InterfaceClassifier.classifyCandidate(host: host)
        lock.withLock {
            var list = self.peerCandidates[nodeID] ?? []
            if let idx = list.firstIndex(where: { $0.host.lowercased() == lower }) {
                if kind != .unknown { list[idx].linkType = kind }
                list[idx].port = port
            } else {
                list.append(PeerPathCandidate(host: host, port: port, linkType: kind))
                if list.count > 8 { list.removeFirst(list.count - 8) }
            }
            self.peerCandidates[nodeID] = list
        }
    }

    public func alternatePaths(for nodeID: String) -> [PeerPathCandidate] {
        lock.withLock { peerCandidates[nodeID] ?? [] }
    }

    public func setOrderedAddresses(nodeID: String, hosts: [String], port: UInt16) {
        let normalized = PeerAddressConfig.normalizedAddresses(hosts)
        lock.withLock {
            if normalized.isEmpty {
                self.peerOrderedAddresses.removeValue(forKey: nodeID)
            } else {
                self.peerOrderedAddresses[nodeID] = normalized
            }
        }
        if port > 0 {
            for host in normalized {
                noteAlternatePath(nodeID: nodeID, host: host, port: port)
            }
        }
    }

    public func orderedAddresses(for nodeID: String) -> [String] {
        lock.withLock { peerOrderedAddresses[nodeID] ?? [] }
    }

    public func setAdvertisedAlternateHosts(_ hosts: [String]) {
        let normalized = PeerAddressConfig.normalizedAddresses(hosts)
        lock.withLock { self.advertisedAlternates = normalized }
    }

    public func advertisedAlternateHosts() -> [String] {
        lock.withLock { self.advertisedAlternates }
    }

    private func advertisedAlternateHostsOrNil() -> [String]? {
        let list = advertisedAlternateHosts()
        return list.isEmpty ? nil : list
    }

    public func activeLink(for nodeID: String) -> LinkType? {
        lock.withLock { peerActiveLink[nodeID] }
    }

    /// Link the newest evidence confirms right now; .unknown when there is evidence but it does not identify an
    /// interface any more; nil when there is no evidence yet.
    public func currentPathLink(for nodeID: String) -> LinkType? {
        lock.withLock { pathEvidence[nodeID] }?.link()
    }

    /// Like currentPathLink, but .loopback when a recent connection to the peer stayed on this Mac.
    public func currentPath(for nodeID: String) -> LinkType? {
        lock.withLock { pathEvidence[nodeID] }?.path()
    }

    /// Like currentPathLink, but nil unless a real link is confirmed.
    public func liveObservedLink(for nodeID: String) -> LinkType? {
        currentPathLink(for: nodeID).flatMap { $0 == .unknown ? nil : $0 }
    }

    /// A successful outgoing connection always replaces earlier evidence, including when its interface is unknown.
    func noteOutgoingPath(nodeID: String, target: String) {
        let evidence = PeerPathEvidence.connected(.outgoing(target: target))
        lock.withLock { pathEvidence[nodeID] = evidence }
    }

    /// Records the interface a peer's authenticated connection arrived on and returns the link to show, or nil to
    /// leave the label alone. A disagreeing arrival replaces what was shown before, with one exception: if this Mac's
    /// last outgoing connection worked and the kernel route to that address, looked up again now, identifies a link,
    /// that current route is the path in use.
    func noteIncomingPath(
        nodeID: String,
        local: String,
        remote: String?,
        route: (String) -> LinkType = PeerPathEvidence.currentRoute,
        arrival: (String, String?) -> LinkType = PeerPathEvidence.currentArrival
    ) -> LinkType? {
        let incoming = PeerPathEvidence.connected(.incoming(local: local, remote: remote), route: route, arrival: arrival)
        let link = incoming.link(route: route, arrival: arrival)
        guard link != .unknown else {
            // A newer arrival on an unidentified interface ends an older arrival's label. One that stayed on this Mac
            // is evidence of its own, unless a working outgoing path is confirmed.
            let current = lock.withLock { pathEvidence[nodeID] }
            var replaces = false
            if case .incoming? = current?.source {
                replaces = true
            } else if incoming.path(route: route, arrival: arrival) == .loopback {
                replaces = current.map { $0.unanswered || $0.path(route: route, arrival: arrival) == .unknown } ?? true
            }
            if replaces { lock.withLock { pathEvidence[nodeID] = incoming } }
            return nil
        }
        if let current = lock.withLock({ pathEvidence[nodeID] }), case .outgoing = current.source,
           !current.unanswered, current.link(route: route, arrival: arrival) != .unknown {
            return nil
        }
        lock.withLock { pathEvidence[nodeID] = incoming }
        return link
    }

    /// The outgoing target stopped answering: arrivals may take over from it.
    func noteOutgoingFailure(nodeID: String) {
        lock.withLock {
            guard case .outgoing? = pathEvidence[nodeID]?.source else { return }
            pathEvidence[nodeID]?.unanswered = true
        }
    }

    /// Tells listeners that the path in use to a peer cannot be tied to an interface, so an earlier label is dropped.
    private func reportLinkUndetermined(nodeID: String, host: String, port: UInt16) {
        let cb = lock.withLock { () -> (@Sendable (String, String, UInt16, LinkType) -> Void)? in
            self.peerActiveLink[nodeID] = .unknown
            guard self.peerReportedLink[nodeID] != .unknown else { return nil }
            self.peerReportedLink[nodeID] = .unknown
            return self.onPeerLinkChanged
        }
        cb?(nodeID, host, port, .unknown)
    }

    /// Decides the label for a successful outgoing exchange and whether it counts as a live observation.
    /// A Thunderbolt route on a Mac whose Thunderbolt link has no carrier is stale: the path is unknown and is not
    /// live. No other link is inferred from what still has carrier.
    static func outboundPathDecision(routed: LinkType?, thunderboltHasCarrier: Bool) -> (link: LinkType, isLive: Bool) {
        let link = InterfaceClassifier.choosePathLink(route: routed, thunderboltHasCarrier: thunderboltHasCarrier)
        return (link, link != .loopback && link != .unknown)
    }

    /// Forgets every earlier link observation for a peer, so nothing from before (re-)pairing can label it.
    private func resetLinkObservations(nodeID: String) {
        lock.withLock {
            peerReportedLink.removeValue(forKey: nodeID)
            peerActiveLink.removeValue(forKey: nodeID)
            pathEvidence.removeValue(forKey: nodeID)
        }
    }

    /// Restores previously persisted alternate paths for a peer (after relaunch).
    public func restoreAlternatePaths(nodeID: String, hosts: [String], port: UInt16) {
        for h in hosts { noteAlternatePath(nodeID: nodeID, host: h, port: port) }
    }

    public func currentClusterPSK() -> String {
        lock.withLock { clusterPSK }
    }

    public func setClusterPSK(_ psk: String) {
        guard !psk.isEmpty else { return }
        lock.withLock { clusterPSK = psk }
    }

    public func setOnDiscoveredPeersChanged(_ handler: @escaping @Sendable ([DiscoveredPeer]) -> Void) {
        lock.withLock { self.onDiscoveredPeersChanged = handler }
    }

    public func currentPairingSession() -> PairingCodeSession? {
        lock.withLock { activePairingSession }
    }

    public func pinPeer(nodeID: String, fingerprint: String, publicKeyBase64: String? = nil) {
        guard !nodeID.isEmpty, !fingerprint.isEmpty else { return }
        lock.withLock {
            pinnedPeers[nodeID] = fingerprint
            if let pub = publicKeyBase64, !pub.isEmpty {
                peerPublicKeys[nodeID] = pub
            }
        }
    }

    public func registerPeerEndpoint(_ endpoint: KnownPeerEndpoint) {
        guard endpoint.nodeID != identity.nodeID, !endpoint.host.isEmpty, endpoint.port > 0 else { return }
        lock.withLock {
            peerEndpoints[endpoint.nodeID] = endpoint
            if !endpoint.tlsFingerprint.isEmpty {
                pinnedPeers[endpoint.nodeID] = endpoint.tlsFingerprint
            }
        }
        noteAlternatePath(nodeID: endpoint.nodeID, host: endpoint.host, port: endpoint.port)
    }

    public func allKnownEndpoints() -> [KnownPeerEndpoint] {
        lock.withLock { Array(peerEndpoints.values) }
    }

    public func endpoint(for nodeID: String) -> KnownPeerEndpoint? {
        lock.withLock { peerEndpoints[nodeID] }
    }

    public func removePeer(nodeID: String) {
        lock.withLock {
            peerEndpoints.removeValue(forKey: nodeID)
            pinnedPeers.removeValue(forKey: nodeID)
            peerPublicKeys.removeValue(forKey: nodeID)
            peerCandidates.removeValue(forKey: nodeID)
            peerActiveLink.removeValue(forKey: nodeID)
            peerReportedLink.removeValue(forKey: nodeID)
            pathEvidence.removeValue(forKey: nodeID)
            preferredReturnStreak.removeValue(forKey: nodeID)
        }
    }

    public func removeAllPeers() {
        lock.withLock {
            peerEndpoints.removeAll()
            pinnedPeers.removeAll()
            peerPublicKeys.removeAll()
            peerCandidates.removeAll()
            peerActiveLink.removeAll()
            peerReportedLink.removeAll()
            pathEvidence.removeAll()
            preferredReturnStreak.removeAll()
        }
    }

    /// Rotates the local mesh clusterPSK and updates the active TLS listener so previous cluster peers cannot push stale rosters.
    public func rotateClusterPSK() async {
        let fresh = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let (isHosting, port, code) = lock.withLock { () -> (Bool, UInt16, String?) in
            self.clusterPSK = fresh
            return (self.listener != nil || self.listeningPort > 0, self.listeningPort, self.activePairingSession?.code)
        }
        if isHosting {
            _ = try? await startHosting(port: port, fixedPairingCode: code, advertiseBonjour: false)
        }
    }

    /// Sends one final signed roster snapshot (e.g. unenroll notice after Remove) to a removed peer without re-importing its reply.
    public func sendFinalRoster(_ roster: ClusterRosterSnapshot, to endpoint: KnownPeerEndpoint) async {
        guard let nwPort = NWEndpoint.Port(rawValue: endpoint.port) else { return }
        let localSnap = lock.withLock { self.telemetryProvider }?() ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
        guard let signedRoster = try? identity.sign(roster),
              let signedStatus = try? identity.sign(localSnap) else { return }
        let myPort = lock.withLock { self.listeningPort }
        let params = TLSChannelBuilder.makePSKParameters(
            sharedSecret: endpoint.psk,
            identity: TLSChannelBuilder.meshPSKIdentity
        )
        let conn = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(endpoint.host), port: nwPort), using: params)
        do {
            try await startConnection(conn, timeout: 3.0)
            defer { conn.cancel() }
            let msg = PeerWireMessage(
                kind: .rosterSync,
                nodeID: identity.nodeID,
                displayName: localInfo.displayName,
                chipName: localInfo.chipName,
                memoryTotalGB: localInfo.memoryTotalGB,
                tlsFingerprint: identity.tlsFingerprint,
                publicKeyBase64: identity.publicKeyBase64,
                listeningPort: myPort,
                signedStatus: signedStatus,
                signedRoster: signedRoster,
                clusterPSK: endpoint.psk
            )
            try await sendMessage(msg, on: conn)
            _ = try? await receiveMessage(on: conn, timeout: 2.0)
        } catch {
            // Peer already offline; local removal is already complete
        }
    }

    public func restorePersistedPeer(
        nodeID: String,
        host: String,
        port: UInt16,
        psk: String,
        tlsFingerprint: String,
        publicKeyBase64: String
    ) {
        guard nodeID != identity.nodeID else { return }
        pinPeer(nodeID: nodeID, fingerprint: tlsFingerprint, publicKeyBase64: publicKeyBase64.isEmpty ? nil : publicKeyBase64)
        if !host.isEmpty && port > 0 && !psk.isEmpty {
            registerPeerEndpoint(KnownPeerEndpoint(
                nodeID: nodeID,
                host: host,
                port: port,
                psk: psk,
                tlsFingerprint: tlsFingerprint
            ))
        }
    }

    public func allPublicKeys() -> [String: String] {
        lock.withLock { peerPublicKeys }
    }

    public func pinnedFingerprint(for nodeID: String) -> String? {
        lock.withLock { pinnedPeers[nodeID] }
    }

    @discardableResult
    public func startHosting(
        port: UInt16 = 0,
        fixedPairingCode: String? = nil,
        advertiseBonjour: Bool = true,
        preferDefaultPort: Bool = false
    ) async throws -> (port: UInt16, session: PairingCodeSession) {
        let hadListener = lock.withLock { self.listener != nil }
        stopHosting()
        if hadListener { try? await Task.sleep(for: .milliseconds(60)) }
        let session = PairingCodeSession(hostFingerprint: identity.tlsFingerprint, fixedCode: fixedPairingCode)
        let effectiveMeshPSK: String = lock.withLock {
            self.activePairingSession = session
            if self.clusterPSK.isEmpty {
                self.clusterPSK = session.code
            }
            return self.clusterPSK
        }

        let params = TLSChannelBuilder.makePSKParameters(
            sharedSecret: session.code,
            identity: TLSChannelBuilder.pairingPSKIdentity,
            additionalMeshSecret: effectiveMeshPSK
        )

        func bind(requestedPort: UInt16) async throws -> (NWListener, UInt16) {
            let nwListener: NWListener
            if requestedPort > 0, let nwPort = NWEndpoint.Port(rawValue: requestedPort) {
                nwListener = try NWListener(using: params, on: nwPort)
            } else {
                nwListener = try NWListener(using: params)
            }
            if advertiseBonjour {
                nwListener.service = NWListener.Service(name: localInfo.displayName, type: Self.bonjourServiceType)
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.handleIncomingConnection(conn)
            }
            let actualPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
                final class Gate: @unchecked Sendable { var done = false }
                let gate = Gate()
                nwListener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if !gate.done {
                            gate.done = true
                            continuation.resume(returning: nwListener.port?.rawValue ?? requestedPort)
                        }
                    case .failed(let err):
                        if !gate.done {
                            gate.done = true
                            nwListener.cancel()
                            continuation.resume(throwing: PairingError.connectionFailed(err.localizedDescription))
                        }
                    case .cancelled:
                        if !gate.done {
                            gate.done = true
                            continuation.resume(throwing: PairingError.connectionFailed("Listener cancelled"))
                        }
                    default:
                        break
                    }
                }
                nwListener.start(queue: queue)
            }
            return (nwListener, actualPort)
        }

        let (nwListener, boundPort): (NWListener, UInt16)
        if port == 0 && preferDefaultPort {
            do {
                (nwListener, boundPort) = try await bind(requestedPort: Self.defaultPeerPort)
            } catch {
                // Deterministic port 47821 already occupied (e.g. multi-process tests on one Mac): clean ephemeral fallback
                (nwListener, boundPort) = try await bind(requestedPort: 0)
            }
        } else {
            (nwListener, boundPort) = try await bind(requestedPort: port)
        }

        lock.withLock {
            self.listener = nwListener
            self.listeningPort = boundPort
        }
        return (boundPort, session)
    }

    public func stopHosting() {
        lock.withLock {
            listener?.cancel()
            listener = nil
            listeningPort = 0
        }
    }

    /// Stops accepting connections while a cluster-key rotation rebinds the same port.
    /// Keeps the published port so a peer that reads it during the brief gap still dials the right port.
    public func suspendHostingKeepingPort() {
        lock.withLock {
            listener?.cancel()
            listener = nil
        }
    }

    public func startBrowsing() {
        stopBrowsing()
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.bonjourServiceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: .tcp)
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            // The interface Bonjour answered on is not necessarily the one that will carry traffic, so it is not used.
            let peers: [DiscoveredPeer] = results.compactMap { result in
                if case let .service(name, _, _, _) = result.endpoint {
                    if name == self.localInfo.displayName { return nil }
                    let host = "\(name).local"
                    return DiscoveredPeer(
                        displayName: name,
                        host: host,
                        port: 0,
                        linkType: InterfaceClassifier.classifyPathInUse(remoteHost: host, interfaceName: nil)
                    )
                }
                return nil
            }
            let cb = self.lock.withLock { () -> (@Sendable ([DiscoveredPeer]) -> Void)? in
                self.discoveredPeers = peers
                return self.onDiscoveredPeersChanged
            }
            cb?(peers)
            guard peers.contains(where: { $0.linkType == .unknown }) else { return }
            Task { await self.refineDiscoveredPeerLinks(peers) }
        }
        nwBrowser.start(queue: queue)
        lock.withLock { self.browser = nwBrowser }
    }

    /// Resolves names that were not cached when Bonjour reported them, then republishes the list once if a label
    /// became known. Dropped if Bonjour has reported a newer list meanwhile.
    private func refineDiscoveredPeerLinks(_ peers: [DiscoveredPeer]) async {
        var refined: [DiscoveredPeer] = []
        for peer in peers {
            let link = await InterfaceClassifier.classifyPathResolving(remoteHost: peer.host)
            refined.append(DiscoveredPeer(
                id: peer.id, displayName: peer.displayName, host: peer.host, port: peer.port,
                linkType: link, discoveredAt: peer.discoveredAt
            ))
        }
        guard refined != peers else { return }
        let cb = lock.withLock { () -> (@Sendable ([DiscoveredPeer]) -> Void)? in
            guard self.discoveredPeers == peers else { return nil }
            self.discoveredPeers = refined
            return self.onDiscoveredPeersChanged
        }
        cb?(refined)
    }

    public func stopBrowsing() {
        lock.withLock {
            browser?.cancel()
            browser = nil
        }
    }

    /// Pairs with a remote peer by trying an ordered list of addresses (e.g. Thunderbolt, LAN, .local, Tailscale).
    /// First reachable address wins; TLS identity pin verification is independent of which address succeeded.
    /// All provided addresses are retained as ordered fallback paths for subsequent monitoring/sync.
    public func pairWithAddresses(
        hosts: [String],
        port: UInt16,
        code: String,
        perAttemptTimeout: TimeInterval = 3.0
    ) async throws -> PairedPeerResult {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedCode.count == 6, trimmedCode.allSatisfy(\.isNumber) else {
            throw PairingError.invalidCode
        }
        let normalized = PeerAddressConfig.normalizedAddresses(hosts)
        guard !normalized.isEmpty, port > 0 else {
            throw PairingError.invalidHostOrPort
        }
        do {
            let outcome = try await AddressFallbackRunner.run(
                addresses: normalized,
                port: port,
                perAttemptTimeout: perAttemptTimeout
            ) { [self] candidateHost, candidatePort, timeout in
                try await self.pairWithHost(
                    host: candidateHost,
                    port: candidatePort,
                    code: trimmedCode,
                    timeout: timeout
                )
            }
            setOrderedAddresses(nodeID: outcome.value.node.id, hosts: normalized, port: port)
            return outcome.value
        } catch let err as AddressFallbackError {
            switch err {
            case .emptyAddressList:
                throw PairingError.invalidHostOrPort
            case .attemptTimedOut:
                throw PairingError.timeout
            case .allFailed(let attempts):
                throw PairingError.allAddressesFailed(attempts)
            }
        }
    }

    public func pairWithHost(
        host: String,
        port: UInt16,
        code: String,
        timeout: TimeInterval = 5.0
    ) async throws -> PairedPeerResult {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedCode.count == 6, trimmedCode.allSatisfy(\.isNumber) else {
            throw PairingError.invalidCode
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw PairingError.invalidHostOrPort
        }

        let probeTimeout = min(2.5, max(0.5, timeout * 0.5))
        let probe = await LinkProber.probe(host: trimmedHost, port: port, timeoutSeconds: probeTimeout)
        let params = TLSChannelBuilder.makePSKParameters(sharedSecret: trimmedCode)
        let conn = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(trimmedHost), port: nwPort), using: params)

        try await startConnection(conn, timeout: timeout)
        defer { conn.cancel() }

        let connectedAddress = NumericAddress.text(of: conn.currentPath?.remoteEndpoint)
        let myListenPort = lock.withLock { self.listeningPort }
        let localSnapshot = lock.withLock { self.telemetryProvider }?() ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
        let mySignedStatus = try? identity.sign(localSnapshot)

        let hello = PeerWireMessage(
            kind: .pairHello,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            listeningPort: myListenPort,
            hostAddress: (trimmedHost.lowercased() == "localhost" || trimmedHost == "127.0.0.1" || trimmedHost == "::1") ? trimmedHost : nil
        )
        try await sendMessage(hello, on: conn)

        let challenge = try await receiveMessage(on: conn)
        guard challenge.kind == .pairChallenge, let nonce = challenge.nonce else {
            throw PairingError.rejected(challenge.reason ?? "Unexpected handshake response")
        }

        let proof = PairingCodeSession.computeProof(
            code: trimmedCode,
            nonce: nonce,
            hostFingerprint: challenge.tlsFingerprint,
            joinerFingerprint: identity.tlsFingerprint
        )

        let myMeshPSK = lock.withLock { self.clusterPSK }
        let verifyMsg = PeerWireMessage(
            kind: .pairVerify,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            listeningPort: myListenPort,
            hostAddress: (trimmedHost.lowercased() == "localhost" || trimmedHost == "127.0.0.1" || trimmedHost == "::1") ? trimmedHost : nil,
            nonce: nonce,
            proof: proof,
            signedStatus: mySignedStatus,
            clusterPSK: myMeshPSK.isEmpty ? nil : myMeshPSK,
            alternateHosts: advertisedAlternateHostsOrNil()
        )
        try await sendMessage(verifyMsg, on: conn)

        let reply = try await receiveMessage(on: conn)
        guard reply.kind == .pairAccepted else {
            throw PairingError.rejected(reply.reason ?? "Invalid 6-digit pairing code")
        }

        guard reply.tlsFingerprint == challenge.tlsFingerprint, !reply.tlsFingerprint.isEmpty else {
            throw PairingError.fingerprintMismatch
        }

        if let signed = reply.signedStatus {
            guard signed.verify(expectedFingerprint: reply.tlsFingerprint) else {
                throw PairingError.invalidSignature
            }
        }

        let effectivePSK = reply.clusterPSK ?? trimmedCode
        let prevMeshPSK = lock.withLock { () -> String in
            let old = self.clusterPSK
            self.clusterPSK = effectivePSK
            return old
        }
        if prevMeshPSK != effectivePSK, lock.withLock({ self.listener != nil }) {
            let currentPort = lock.withLock { self.listeningPort }
            let currentCode = currentPairingSession()?.code
            _ = try? await startHosting(port: currentPort, fixedPairingCode: currentCode, advertiseBonjour: false)
        }
        pinPeer(nodeID: reply.nodeID, fingerprint: reply.tlsFingerprint, publicKeyBase64: reply.publicKeyBase64)
        registerPeerEndpoint(KnownPeerEndpoint(
            nodeID: reply.nodeID,
            host: trimmedHost,
            port: port,
            psk: effectivePSK,
            tlsFingerprint: reply.tlsFingerprint
        ))
        if let peerAlternates = reply.alternateHosts {
            let replyPort = reply.listeningPort ?? port
            for altHost in peerAlternates {
                noteAlternatePath(nodeID: reply.nodeID, host: altHost, port: replyPort)
            }
        }

        // Verify & import transitive cluster roster if host provided one
        if let signedRoster = reply.signedRoster {
            guard signedRoster.verify(expectedFingerprint: reply.tlsFingerprint) else {
                throw PairingError.invalidSignature
            }
            importTransitivePins(from: signedRoster.payload, clusterPSK: effectivePSK)
            let rosterCB = lock.withLock { self.onRosterReceived }
            rosterCB?(signedRoster.payload, true)
        }

        // Labeled from the pairing connection itself; the separate probe only supplies round-trip time.
        let pairedLink = await InterfaceClassifier.classifyConnectedPath(
            remoteHost: trimmedHost, connectedAddress: connectedAddress
        )
        resetLinkObservations(nodeID: reply.nodeID)
        noteOutgoingPath(nodeID: reply.nodeID, target: connectedAddress ?? trimmedHost)

        let node = SwarmNode(
            id: reply.nodeID,
            displayName: reply.displayName,
            chipName: reply.chipName,
            memoryTotalGB: reply.memoryTotalGB,
            hostAddress: trimmedHost,
            port: port,
            linkType: pairedLink,
            linkRTTMs: probe.rttMs,
            linkGoodputGbps: InterfaceClassifier.estimatedBandwidthGbps(for: pairedLink),
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: false, witness: false),
            lifecycleState: .active,
            tlsFingerprint: reply.tlsFingerprint,
            isLocal: false,
            lastSeen: Date(),
            telemetry: reply.signedStatus?.payload ?? NodeTelemetrySnapshot(memoryTotalGB: reply.memoryTotalGB),
            footnote: "paired · TLS pinned"
        )

        // Ensure our own listener accepts the shared cluster PSK so host & transitive peers can push back to us!
        if myListenPort > 0 && currentPairingSession()?.code != effectivePSK {
            _ = try? await startHosting(port: myListenPort, fixedPairingCode: effectivePSK, advertiseBonjour: false)
        }

        return PairedPeerResult(
            node: node,
            verifiedStatus: reply.signedStatus,
            verifiedRoster: reply.signedRoster,
            clusterPSK: effectivePSK
        )
    }

    public func fetchSignedStatus(
        hosts: [String],
        port: UInt16,
        code: String,
        expectedFingerprint: String,
        perAttemptTimeout: TimeInterval = 2.5
    ) async throws -> (host: String, envelope: SignedStatusEnvelope<NodeTelemetrySnapshot>) {
        let outcome = try await AddressFallbackRunner.run(
            addresses: hosts,
            port: port,
            perAttemptTimeout: perAttemptTimeout
        ) { [self] candidateHost, candidatePort, timeout in
            try await self.fetchSignedStatus(
                host: candidateHost,
                port: candidatePort,
                code: code,
                expectedFingerprint: expectedFingerprint,
                timeout: timeout
            )
        }
        return (host: outcome.host, envelope: outcome.value)
    }

    public func fetchSignedStatus(
        host: String,
        port: UInt16,
        code: String,
        expectedFingerprint: String,
        timeout: TimeInterval = 4.0
    ) async throws -> SignedStatusEnvelope<NodeTelemetrySnapshot> {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw PairingError.invalidHostOrPort }
        let params = TLSChannelBuilder.makePSKParameters(sharedSecret: code)
        let conn = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort), using: params)
        try await startConnection(conn, timeout: timeout)
        defer { conn.cancel() }

        let req = PeerWireMessage(kind: .statusRequest, nodeID: identity.nodeID, tlsFingerprint: identity.tlsFingerprint)
        try await sendMessage(req, on: conn)
        let resp = try await receiveMessage(on: conn)
        guard resp.kind == .statusResponse, let envelope = resp.signedStatus else {
            throw PairingError.rejected(resp.reason ?? "No status payload returned")
        }
        guard envelope.verify(expectedFingerprint: expectedFingerprint) else {
            throw PairingError.invalidSignature
        }
        return envelope
    }

    /// Sends our signed live telemetry & signed ClusterRosterSnapshot to every known peer and merges their reply.
    public func broadcastRosterAndTelemetry(_ roster: ClusterRosterSnapshot) async {
        let endpoints = allKnownEndpoints()
        guard !endpoints.isEmpty else { return }
        let localSnap = lock.withLock { self.telemetryProvider }?() ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
        guard let signedRoster = try? identity.sign(roster),
              let signedStatus = try? identity.sign(localSnap) else { return }
        let myPort = lock.withLock { self.listeningPort }

        await withTaskGroup(of: Void.self) { group in
            for ep in endpoints {
                group.addTask { [weak self] in
                    guard let self else { return }
                    await self.syncWithSinglePeer(
                        endpoint: ep,
                        signedRoster: signedRoster,
                        signedStatus: signedStatus,
                        listeningPort: myPort
                    )
                }
            }
        }
    }

    private func isLoopbackAddress(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "localhost" || lower == "127.0.0.1" || lower == "::1"
    }

    private func updateEndpointIfValid(nodeID: String, host: String, port: UInt16, psk: String, tlsFingerprint: String) {
        guard nodeID != identity.nodeID, !host.isEmpty, port > 0 else { return }
        let existing = lock.withLock { peerEndpoints[nodeID] }
        let effectivePSK = psk.isEmpty ? (existing?.psk ?? lock.withLock { self.clusterPSK }) : psk
        guard !effectivePSK.isEmpty else { return }

        // Never overwrite a valid non-loopback peer IP with "localhost"
        var resolvedHost = host
        if let existing, !isLoopbackAddress(existing.host), isLoopbackAddress(host) {
            resolvedHost = existing.host
        }
        if resolvedHost.lowercased() == "localhost", existing != nil {
            return
        }

        // A different host learned via gossip/roster/inbound is remembered as an alternate path, but must not
        // clobber the endpoint currently in use (which may be a working fallback path).
        if let existing, existing.host.lowercased() != resolvedHost.lowercased(), !isLoopbackAddress(existing.host) {
            noteAlternatePath(nodeID: nodeID, host: resolvedHost, port: port)
            if port != existing.port {
                registerPeerEndpoint(KnownPeerEndpoint(
                    nodeID: nodeID,
                    host: existing.host,
                    port: port,
                    psk: effectivePSK,
                    tlsFingerprint: tlsFingerprint.isEmpty ? existing.tlsFingerprint : tlsFingerprint
                ))
                let cb = lock.withLock { self.onPeerEndpointUpdated }
                cb?(nodeID, existing.host, port)
            }
            return
        }

        let updated = KnownPeerEndpoint(
            nodeID: nodeID,
            host: resolvedHost,
            port: port,
            psk: effectivePSK,
            tlsFingerprint: tlsFingerprint.isEmpty ? (existing?.tlsFingerprint ?? "") : tlsFingerprint
        )
        let changed = (existing == nil || existing!.host != updated.host || existing!.port != updated.port || existing!.psk != updated.psk)
        registerPeerEndpoint(updated)
        if changed {
            let cb = lock.withLock { self.onPeerEndpointUpdated }
            cb?(nodeID, updated.host, updated.port)
        }
    }

    /// Switches the endpoint in use for a peer to a verified working path and notifies listeners.
    private func adoptPath(
        nodeID: String, host: String, port: UInt16, linkType: LinkType, connectedAddress: String?, base: KnownPeerEndpoint
    ) {
        let previous = lock.withLock { peerEndpoints[nodeID] } ?? base
        if !isLoopbackAddress(previous.host) && previous.host.lowercased() != host.lowercased() {
            noteAlternatePath(nodeID: nodeID, host: previous.host, port: previous.port, linkType: lock.withLock { peerActiveLink[nodeID] })
        }
        registerPeerEndpoint(KnownPeerEndpoint(
            nodeID: nodeID,
            host: host,
            port: port,
            psk: previous.psk,
            tlsFingerprint: previous.tlsFingerprint
        ))
        lock.withLock {
            if linkType != .loopback {
                self.peerActiveLink[nodeID] = linkType
                self.peerReportedLink[nodeID] = linkType
            }
        }
        noteOutgoingPath(nodeID: nodeID, target: connectedAddress ?? host)
        noteAlternatePath(nodeID: nodeID, host: host, port: port, linkType: linkType == .loopback ? nil : linkType)
        let cb = lock.withLock { self.onPeerLinkChanged }
        cb?(nodeID, host, port, linkType)
    }

    private struct PeerExchangeResult {
        var ok: Bool
        /// Numeric address the connection really used, for the route lookup.
        var connectedAddress: String?
    }

    /// Performs one authenticated mesh roster/telemetry exchange with a peer over a specific path.
    private func exchangeWithPeer(
        host: String,
        port: UInt16,
        endpoint: KnownPeerEndpoint,
        signedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>,
        signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>,
        listeningPort: UInt16,
        timeout: TimeInterval
    ) async -> PeerExchangeResult {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return PeerExchangeResult(ok: false, connectedAddress: nil) }
        let meshSecret = lock.withLock { self.clusterPSK.isEmpty ? endpoint.psk : self.clusterPSK }
        let params = TLSChannelBuilder.makePSKParameters(
            sharedSecret: endpoint.psk,
            identity: TLSChannelBuilder.meshPSKIdentity
        )
        let conn = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort), using: params)
        do {
            try await startConnection(conn, timeout: timeout)
            defer { conn.cancel() }

            let msg = PeerWireMessage(
                kind: .rosterSync,
                nodeID: identity.nodeID,
                displayName: localInfo.displayName,
                chipName: localInfo.chipName,
                memoryTotalGB: localInfo.memoryTotalGB,
                tlsFingerprint: identity.tlsFingerprint,
                publicKeyBase64: identity.publicKeyBase64,
                listeningPort: listeningPort,
                signedStatus: signedStatus,
                signedRoster: signedRoster,
                clusterPSK: meshSecret
            )
            try await sendMessage(msg, on: conn)
            let ack = try await receiveMessage(on: conn, timeout: timeout)
            guard ack.kind == .rosterAck else { return PeerExchangeResult(ok: false, connectedAddress: nil) }
            // The TLS-PSK handshake authenticates cluster membership; if the reply identifies its node,
            // it must be the pinned peer we intended to reach.
            if !ack.nodeID.isEmpty && ack.nodeID != endpoint.nodeID {
                return PeerExchangeResult(ok: false, connectedAddress: nil)
            }
            let connectedAddress = NumericAddress.text(of: conn.currentPath?.remoteEndpoint)

            let expectedFP = pinnedFingerprint(for: ack.nodeID) ?? endpoint.tlsFingerprint
            if let peerStatus = ack.signedStatus, peerStatus.verify(expectedFingerprint: expectedFP) {
                let cb = lock.withLock { self.onPeerTelemetryReceived }
                cb?(endpoint.nodeID, peerStatus.payload)
            }
            if let peerRoster = ack.signedRoster, peerRoster.verify(expectedFingerprint: expectedFP) {
                importTransitivePins(from: peerRoster.payload, clusterPSK: ack.clusterPSK ?? meshSecret)
                let cb = lock.withLock { self.onRosterReceived }
                cb?(peerRoster.payload, false)
            }
            return PeerExchangeResult(ok: true, connectedAddress: connectedAddress)
        } catch {
            return PeerExchangeResult(ok: false, connectedAddress: nil)
        }
    }

    private func candidateList(for endpoint: KnownPeerEndpoint) -> [PeerPathCandidate] {
        lock.withLock { self.peerCandidates[endpoint.nodeID] ?? [] }
    }

    private func syncWithSinglePeer(
        endpoint: KnownPeerEndpoint,
        signedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>,
        signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>,
        listeningPort: UInt16
    ) async {
        guard NWEndpoint.Port(rawValue: endpoint.port) != nil else { return }
        let reachCB = lock.withLock { self.onPeerReachabilityChanged }

        let primary = await exchangeWithPeer(
            host: endpoint.host,
            port: endpoint.port,
            endpoint: endpoint,
            signedRoster: signedRoster,
            signedStatus: signedStatus,
            listeningPort: listeningPort,
            timeout: 4.5
        )

        if primary.ok {
            // Newest evidence wins: an unknown outgoing path is shown as unknown, whatever arrived earlier.
            let outbound = Self.outboundPathDecision(
                routed: await InterfaceClassifier.classifyConnectedPath(
                    remoteHost: endpoint.host, connectedAddress: primary.connectedAddress
                ),
                thunderboltHasCarrier: InterfaceClassifier.isLinkCarrierActive(.thunderbolt)
            )
            let link = outbound.link
            noteOutgoingPath(nodeID: endpoint.nodeID, target: primary.connectedAddress ?? endpoint.host)
            if link == .unknown {
                reportLinkUndetermined(nodeID: endpoint.nodeID, host: endpoint.host, port: endpoint.port)
            } else if link != .loopback {
                lock.withLock { self.peerActiveLink[endpoint.nodeID] = link }
                reportLinkInUse(nodeID: endpoint.nodeID, host: endpoint.host, port: endpoint.port, link: link)
            }
            noteAlternatePath(nodeID: endpoint.nodeID, host: endpoint.host, port: endpoint.port, linkType: outbound.link == .loopback ? nil : outbound.link)
            reachCB?(endpoint.nodeID, true)
            await maybeReturnToPreferredPath(
                endpoint: endpoint,
                signedRoster: signedRoster,
                signedStatus: signedStatus,
                listeningPort: listeningPort
            )
            return
        }

        noteOutgoingFailure(nodeID: endpoint.nodeID)
        // Current path failed: probe explicit user-ordered addresses first, then discovered alternates (Ethernet -> Wi-Fi -> Tailscale).
        let fallbacks = LinkFallbackPolicy.orderedCandidatesWithExplicitList(
            explicitHosts: orderedAddresses(for: endpoint.nodeID),
            port: endpoint.port,
            discoveredCandidates: candidateList(for: endpoint),
            excludingHost: endpoint.host
        )
        for candidate in fallbacks {
            let attempt = await exchangeWithPeer(
                host: candidate.host,
                port: candidate.port,
                endpoint: endpoint,
                signedRoster: signedRoster,
                signedStatus: signedStatus,
                listeningPort: listeningPort,
                timeout: 2.0
            )
            guard attempt.ok else { continue }
            // The candidate's stored link type only orders attempts; it never labels the path.
            let link = LinkFallbackPolicy.adoptedLink(
                measured: await InterfaceClassifier.classifyConnectedPath(
                    remoteHost: candidate.host, connectedAddress: attempt.connectedAddress
                )
            )
            lock.withLock { self.preferredReturnStreak[endpoint.nodeID] = 0 }
            adoptPath(nodeID: endpoint.nodeID, host: candidate.host, port: candidate.port, linkType: link, connectedAddress: attempt.connectedAddress, base: endpoint)
            reachCB?(endpoint.nodeID, true)
            return
        }

        // Every known path failed for this probe; the view model applies the 3-miss hysteresis before OFFLINE.
        reachCB?(endpoint.nodeID, false)
    }

    /// When running on a fallback path, switch back to a more-preferred path only after it has been
    /// confirmed reachable on consecutive probes (prevents flapping).
    private func maybeReturnToPreferredPath(
        endpoint: KnownPeerEndpoint,
        signedRoster: SignedStatusEnvelope<ClusterRosterSnapshot>,
        signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>,
        listeningPort: UInt16
    ) async {
        guard let currentLink = lock.withLock({ self.peerActiveLink[endpoint.nodeID] }) else { return }
        let preferred = LinkFallbackPolicy.preferredReturnCandidates(
            candidateList(for: endpoint),
            currentHost: endpoint.host,
            currentLink: currentLink
        )
        guard !preferred.isEmpty else { return }
        for candidate in preferred {
            let attempt = await exchangeWithPeer(
                host: candidate.host,
                port: candidate.port,
                endpoint: endpoint,
                signedRoster: signedRoster,
                signedStatus: signedStatus,
                listeningPort: listeningPort,
                timeout: 1.5
            )
            guard attempt.ok else { continue }
            // An unknown path ranks last, so it never counts as a confirmed return to a preferred link.
            let confirmedLink = LinkFallbackPolicy.adoptedLink(
                measured: await InterfaceClassifier.classifyConnectedPath(
                    remoteHost: candidate.host, connectedAddress: attempt.connectedAddress
                )
            )
            guard LinkFallbackPolicy.priority(confirmedLink) < LinkFallbackPolicy.priority(currentLink) else { continue }
            let streak = lock.withLock { () -> Int in
                let n = (self.preferredReturnStreak[endpoint.nodeID] ?? 0) + 1
                self.preferredReturnStreak[endpoint.nodeID] = n
                return n
            }
            if streak >= LinkFallbackPolicy.preferredReturnConfirmations {
                lock.withLock { self.preferredReturnStreak[endpoint.nodeID] = 0 }
                adoptPath(nodeID: endpoint.nodeID, host: candidate.host, port: candidate.port, linkType: confirmedLink, connectedAddress: attempt.connectedAddress, base: endpoint)
            }
            return
        }
        lock.withLock { self.preferredReturnStreak[endpoint.nodeID] = 0 }
    }

    private func importTransitivePins(from roster: ClusterRosterSnapshot, clusterPSK: String) {
        for member in roster.members where member.nodeID != identity.nodeID {
            pinPeer(nodeID: member.nodeID, fingerprint: member.tlsFingerprint, publicKeyBase64: member.publicKeyBase64)
            if !member.hostAddress.isEmpty, member.hostAddress.lowercased() != "localhost", member.port > 0, !clusterPSK.isEmpty {
                updateEndpointIfValid(
                    nodeID: member.nodeID,
                    host: member.hostAddress,
                    port: member.port,
                    psk: clusterPSK,
                    tlsFingerprint: member.tlsFingerprint
                )
            }
        }
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        Task {
            defer { conn.cancel() }
            guard let first = try? await receiveMessage(on: conn) else { return }

            switch first.kind {
            case .statusRequest:
                let snapshot = lock.withLock { self.telemetryProvider }?() ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
                let signed = try? identity.sign(snapshot)
                let resp = PeerWireMessage(
                    kind: .statusResponse,
                    nodeID: identity.nodeID,
                    displayName: localInfo.displayName,
                    chipName: localInfo.chipName,
                    memoryTotalGB: localInfo.memoryTotalGB,
                    tlsFingerprint: identity.tlsFingerprint,
                    publicKeyBase64: identity.publicKeyBase64,
                    signedStatus: signed
                )
                try? await sendMessage(resp, on: conn)

            case .rosterSync:
                let expectedFP = pinnedFingerprint(for: first.nodeID)
                let effectivePSK = lock.withLock { self.clusterPSK.isEmpty ? (first.clusterPSK ?? self.activePairingSession?.code ?? "") : self.clusterPSK }

                if let peerStatus = first.signedStatus, peerStatus.verify(expectedFingerprint: expectedFP) {
                    pinPeer(nodeID: first.nodeID, fingerprint: peerStatus.tlsFingerprint, publicKeyBase64: peerStatus.signerPublicKeyBase64)
                    let inboundHost = (first.hostAddress.flatMap { isLoopbackAddress($0) ? nil : $0 }) ?? remoteHostString(from: conn) ?? first.hostAddress ?? ""
                    if let peerPort = first.listeningPort, peerPort > 0, !inboundHost.isEmpty {
                        updateEndpointIfValid(
                            nodeID: first.nodeID,
                            host: inboundHost,
                            port: peerPort,
                            psk: effectivePSK,
                            tlsFingerprint: peerStatus.tlsFingerprint
                        )
                    }
                    let reachCB = lock.withLock { self.onPeerReachabilityChanged }
                    reachCB?(first.nodeID, true)
                    let cb = lock.withLock { self.onPeerTelemetryReceived }
                    cb?(first.nodeID, peerStatus.payload)

                    // Observe the local interface that accepted this authenticated inbound connection.
                    // The route back to the sender is not used: replies can leave through a different interface.
                    let addresses = KernelPathLookup.arrivalAddresses(of: conn)
                    let inboundLink = KernelPathLookup.arrivalLink(localAddress: addresses.local, remoteAddress: addresses.remote)
                    var inboundConfirmed = true
                    if first.nodeID.isEmpty || first.nodeID == identity.nodeID {
                        inboundConfirmed = false
                    }
                    if inboundConfirmed {
                        inboundConfirmed = noteIncomingPath(
                            nodeID: first.nodeID, local: addresses.local ?? "", remote: addresses.remote
                        ) != nil
                    }
                    if inboundConfirmed {
                        let ep = lock.withLock { self.peerEndpoints[first.nodeID] }
                        reportLinkInUse(
                            nodeID: first.nodeID,
                            host: ep?.host ?? inboundHost,
                            port: ep?.port ?? (first.listeningPort ?? 0),
                            link: inboundLink
                        )
                    }
                }
                if let incomingRoster = first.signedRoster, incomingRoster.verify(expectedFingerprint: expectedFP) {
                    importTransitivePins(from: incomingRoster.payload, clusterPSK: effectivePSK)
                    let cb = lock.withLock { self.onRosterReceived }
                    cb?(incomingRoster.payload, false)
                }

                let mySnap = lock.withLock { self.telemetryProvider }?() ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
                let mySignedSnap = try? identity.sign(mySnap)
                let myRoster = lock.withLock { self.clusterRosterProvider }?()
                let mySignedRoster = myRoster.flatMap { try? identity.sign($0) }

                let ack = PeerWireMessage(
                    kind: .rosterAck,
                    nodeID: identity.nodeID,
                    displayName: localInfo.displayName,
                    chipName: localInfo.chipName,
                    memoryTotalGB: localInfo.memoryTotalGB,
                    tlsFingerprint: identity.tlsFingerprint,
                    publicKeyBase64: identity.publicKeyBase64,
                    listeningPort: lock.withLock { self.listeningPort },
                    signedStatus: mySignedSnap,
                    signedRoster: mySignedRoster,
                    clusterPSK: effectivePSK
                )
                try? await sendMessage(ack, on: conn)
                try? await Task.sleep(for: .milliseconds(25))

            case .pairHello:
                guard let session = currentPairingSession(), !session.isExpired else {
                    let reject = PeerWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "No active pairing session or code expired.")
                    try? await sendMessage(reject, on: conn)
                    return
                }
                let nonce = UUID().uuidString
                let challenge = PeerWireMessage(
                    kind: .pairChallenge,
                    nodeID: identity.nodeID,
                    displayName: localInfo.displayName,
                    chipName: localInfo.chipName,
                    memoryTotalGB: localInfo.memoryTotalGB,
                    tlsFingerprint: identity.tlsFingerprint,
                    publicKeyBase64: identity.publicKeyBase64,
                    listeningPort: lock.withLock { self.listeningPort },
                    nonce: nonce
                )
                try? await sendMessage(challenge, on: conn)

                guard let verifyMsg = try? await receiveMessage(on: conn),
                      verifyMsg.kind == .pairVerify,
                      let proof = verifyMsg.proof,
                      session.verifyProof(proof, nonce: nonce, joinerFingerprint: verifyMsg.tlsFingerprint) else {
                    let reject = PeerWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "6-digit pairing proof failed.")
                    try? await sendMessage(reject, on: conn)
                    return
                }

                // Verify joiner's live signed telemetry if present
                var joinerTelemetry = NodeTelemetrySnapshot(memoryTotalGB: verifyMsg.memoryTotalGB)
                if let jSigned = verifyMsg.signedStatus, jSigned.verify(expectedFingerprint: verifyMsg.tlsFingerprint) {
                    joinerTelemetry = jSigned.payload
                }

                let joinerHost = verifyMsg.hostAddress ?? remoteHostString(from: conn) ?? "127.0.0.1"
                let joinerPort = verifyMsg.listeningPort ?? 0

                // If joiner brings a shared clusterPSK (e.g. coordinator pairing additional Macs), adopt it on our mesh listener
                let effectiveMeshPSK: String = lock.withLock {
                    if let incomingPSK = verifyMsg.clusterPSK, !incomingPSK.isEmpty, self.peerEndpoints.isEmpty {
                        self.clusterPSK = incomingPSK
                    } else if self.clusterPSK.isEmpty {
                        self.clusterPSK = session.code
                    }
                    return self.clusterPSK
                }
                pinPeer(nodeID: verifyMsg.nodeID, fingerprint: verifyMsg.tlsFingerprint, publicKeyBase64: verifyMsg.publicKeyBase64)
                if joinerPort > 0 {
                    updateEndpointIfValid(
                        nodeID: verifyMsg.nodeID,
                        host: joinerHost,
                        port: joinerPort,
                        psk: effectiveMeshPSK,
                        tlsFingerprint: verifyMsg.tlsFingerprint
                    )
                    if let joinerAlternates = verifyMsg.alternateHosts {
                        for altHost in joinerAlternates {
                            noteAlternatePath(nodeID: verifyMsg.nodeID, host: altHost, port: joinerPort)
                        }
                    }
                }

                // The interface the joiner's connection arrived on, not the route back to it.
                let arrival = KernelPathLookup.arrivalAddresses(of: conn)
                let joinerLink = KernelPathLookup.arrivalLink(localAddress: arrival.local, remoteAddress: arrival.remote)
                resetLinkObservations(nodeID: verifyMsg.nodeID)
                if let local = arrival.local {
                    _ = noteIncomingPath(nodeID: verifyMsg.nodeID, local: local, remote: arrival.remote)
                }

                let pairedNode = SwarmNode(
                    id: verifyMsg.nodeID,
                    displayName: verifyMsg.displayName,
                    chipName: verifyMsg.chipName,
                    memoryTotalGB: verifyMsg.memoryTotalGB,
                    hostAddress: joinerHost,
                    port: joinerPort,
                    linkType: joinerLink,
                    linkRTTMs: 0.4,
                    linkGoodputGbps: InterfaceClassifier.estimatedBandwidthGbps(for: joinerLink),
                    computeRole: .shardedWorker,
                    resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
                    lifecycleState: .active,
                    tlsFingerprint: verifyMsg.tlsFingerprint,
                    isLocal: false,
                    lastSeen: Date(),
                    telemetry: joinerTelemetry,
                    footnote: "paired · TLS pinned"
                )

                let onPaired = lock.withLock { self.onPeerPaired }
                let updatedRoster = onPaired?(pairedNode) ?? lock.withLock { self.clusterRosterProvider }?()
                let signedRoster = updatedRoster.flatMap { try? identity.sign($0) }

                let snapshot = lock.withLock { self.telemetryProvider }?() ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
                let signed = try? identity.sign(snapshot)
                let accept = PeerWireMessage(
                    kind: .pairAccepted,
                    nodeID: identity.nodeID,
                    displayName: localInfo.displayName,
                    chipName: localInfo.chipName,
                    memoryTotalGB: localInfo.memoryTotalGB,
                    tlsFingerprint: identity.tlsFingerprint,
                    publicKeyBase64: identity.publicKeyBase64,
                    listeningPort: lock.withLock { self.listeningPort },
                    signedStatus: signed,
                    signedRoster: signedRoster,
                    clusterPSK: effectiveMeshPSK,
                    alternateHosts: advertisedAlternateHostsOrNil()
                )
                try? await sendMessage(accept, on: conn)
                try? await Task.sleep(for: .milliseconds(40))

                // Ensure our listener advertises the adopted mesh PSK if it changed
                if effectiveMeshPSK != session.code {
                    let currentPort = lock.withLock { self.listeningPort }
                    _ = try? await startHosting(port: currentPort, fixedPairingCode: session.code, advertiseBonjour: false)
                }

                // Immediately gossip updated signed roster to all previously paired peers (transitive mesh!)
                if let rosterToGossip = updatedRoster {
                    Task {
                        await self.broadcastRosterAndTelemetry(rosterToGossip)
                    }
                }

            default:
                break
            }
        }
    }

    private func remoteHostString(from conn: NWConnection) -> String? {
        if case let .hostPort(host, _) = conn.endpoint {
            switch host {
            case .name(let name, _): return name
            case .ipv4(let addr): return "\(addr)"
            case .ipv6(let addr): return "\(addr)"
            @unknown default: return nil
            }
        }
        return nil
    }

    private func startConnection(_ conn: NWConnection, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            final class Gate: @unchecked Sendable { var done = false }
            let gate = Gate()

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !gate.done {
                        gate.done = true
                        continuation.resume(returning: ())
                    }
                case .failed(let err):
                    if !gate.done {
                        gate.done = true
                        continuation.resume(throwing: PairingError.connectionFailed(err.localizedDescription))
                    }
                case .cancelled:
                    if !gate.done {
                        gate.done = true
                        continuation.resume(throwing: PairingError.connectionFailed("Connection cancelled"))
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if !gate.done {
                    gate.done = true
                    conn.cancel()
                    continuation.resume(throwing: PairingError.timeout)
                }
            }
        }
    }

    private func sendMessage(_ msg: PeerWireMessage, on conn: NWConnection) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var payload = try encoder.encode(msg)
        payload.append(0x0A)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: payload, completion: .contentProcessed { err in
                if let err {
                    continuation.resume(throwing: PairingError.connectionFailed(err.localizedDescription))
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    private func receiveMessage(on conn: NWConnection, timeout: TimeInterval = 3.0) async throws -> PeerWireMessage {
        let timer = DispatchWorkItem { conn.cancel() }
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
        defer { timer.cancel() }
        var buffer = Data()
        while true {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: PairingError.connectionFailed(error.localizedDescription))
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: PairingError.connectionFailed("Peer closed connection"))
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            buffer.append(chunk)
            if let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer.prefix(upTo: nl)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try decoder.decode(PeerWireMessage.self, from: line)
            }
            if buffer.count > 4_194_304 {
                throw PairingError.connectionFailed("Message too large")
            }
        }
    }
}
