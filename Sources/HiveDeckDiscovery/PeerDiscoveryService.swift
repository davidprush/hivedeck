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
    }

    public var kind: Kind
    public var nodeID: String
    public var displayName: String
    public var chipName: String
    public var memoryTotalGB: Double
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var nonce: String?
    public var proof: String?
    public var reason: String?
    public var signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?

    public init(
        kind: Kind,
        nodeID: String,
        displayName: String = "",
        chipName: String = "",
        memoryTotalGB: Double = 16,
        tlsFingerprint: String = "",
        publicKeyBase64: String = "",
        nonce: String? = nil,
        proof: String? = nil,
        reason: String? = nil,
        signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>? = nil
    ) {
        self.kind = kind
        self.nodeID = nodeID
        self.displayName = displayName
        self.chipName = chipName
        self.memoryTotalGB = memoryTotalGB
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.nonce = nonce
        self.proof = proof
        self.reason = reason
        self.signedStatus = signedStatus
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

    public var errorDescription: String? {
        switch self {
        case .invalidCode: return "Pairing code must be exactly 6 numeric digits."
        case .invalidHostOrPort: return "Invalid host address or port."
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        case .rejected(let msg): return "Pairing rejected: \(msg)"
        case .fingerprintMismatch: return "TLS identity fingerprint mismatch."
        case .invalidSignature: return "Signed /swarm/status verification failed."
        case .timeout: return "Peer handshake timed out."
        }
    }
}

public struct PairedPeerResult: Sendable {
    public let node: SwarmNode
    public let verifiedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?

    public init(node: SwarmNode, verifiedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?) {
        self.node = node
        self.verifiedStatus = verifiedStatus
    }
}

public enum TLSChannelBuilder {
    public static func makePSKParameters(sharedSecret: String) -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()
        let keyDigest = SHA256.hash(data: Data("hivedeck-tls-psk|\(sharedSecret)".utf8))
        let keyData = Data(keyDigest)
        let identityData = Data("hivedeck-v1".utf8)

        let pskDispatch = keyData.withUnsafeBytes { ptr in
            DispatchData(bytes: ptr)
        }
        let idDispatch = identityData.withUnsafeBytes { ptr in
            DispatchData(bytes: ptr)
        }

        sec_protocol_options_add_pre_shared_key(tlsOptions.securityProtocolOptions, pskDispatch as __DispatchData, idDispatch as __DispatchData)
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

    public let identity: NodeIdentity
    public let localInfo: LocalHostInfo

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "hivedeck.discovery.queue", attributes: .concurrent)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var activePairingSession: PairingCodeSession?
    private var pinnedPeers: [String: String] = [:] // nodeID -> tlsFingerprint
    private var telemetryProvider: (@Sendable () -> NodeTelemetrySnapshot)?
    private var onPeerPaired: (@Sendable (SwarmNode) -> Void)?
    private var onDiscoveredPeersChanged: (@Sendable ([DiscoveredPeer]) -> Void)?
    private var discoveredPeers: [DiscoveredPeer] = []
    public private(set) var listeningPort: UInt16 = 0

    public init(identity: NodeIdentity = NodeIdentity(), localInfo: LocalHostInfo = LocalHostDetector.detect()) {
        self.identity = identity
        self.localInfo = localInfo
    }

    public func setTelemetryProvider(_ provider: @escaping @Sendable () -> NodeTelemetrySnapshot) {
        lock.withLock { self.telemetryProvider = provider }
    }

    public func setOnPeerPaired(_ handler: @escaping @Sendable (SwarmNode) -> Void) {
        lock.withLock { self.onPeerPaired = handler }
    }

    public func setOnDiscoveredPeersChanged(_ handler: @escaping @Sendable ([DiscoveredPeer]) -> Void) {
        lock.withLock { self.onDiscoveredPeersChanged = handler }
    }

    public func currentPairingSession() -> PairingCodeSession? {
        lock.withLock { activePairingSession }
    }

    public func pinPeer(nodeID: String, fingerprint: String) {
        lock.withLock { pinnedPeers[nodeID] = fingerprint }
    }

    public func pinnedFingerprint(for nodeID: String) -> String? {
        lock.withLock { pinnedPeers[nodeID] }
    }

    @discardableResult
    public func startHosting(
        port: UInt16 = 0,
        fixedPairingCode: String? = nil,
        advertiseBonjour: Bool = true
    ) async throws -> (port: UInt16, session: PairingCodeSession) {
        stopHosting()
        let session = PairingCodeSession(hostFingerprint: identity.tlsFingerprint, fixedCode: fixedPairingCode)
        lock.withLock { self.activePairingSession = session }

        let params = TLSChannelBuilder.makePSKParameters(sharedSecret: session.code)
        let nwListener: NWListener
        if port > 0, let nwPort = NWEndpoint.Port(rawValue: port) {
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

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            final class Gate: @unchecked Sendable { var done = false }
            let gate = Gate()

            nwListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !gate.done {
                        gate.done = true
                        let actualPort = nwListener.port?.rawValue ?? port
                        continuation.resume(returning: actualPort)
                    }
                case .failed(let err):
                    if !gate.done {
                        gate.done = true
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

    public func startBrowsing() {
        stopBrowsing()
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.bonjourServiceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: .tcp)
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let peers: [DiscoveredPeer] = results.compactMap { result in
                if case let .service(name, _, _, interface) = result.endpoint {
                    if name == self.localInfo.displayName { return nil }
                    let link = interface.map { InterfaceClassifier.classify(interfaceName: $0.name) } ?? InterfaceClassifier.preferredLinkType()
                    return DiscoveredPeer(displayName: name, host: "\(name).local", port: 0, linkType: link)
                }
                return nil
            }
            let cb = self.lock.withLock { () -> (@Sendable ([DiscoveredPeer]) -> Void)? in
                self.discoveredPeers = peers
                return self.onDiscoveredPeersChanged
            }
            cb?(peers)
        }
        nwBrowser.start(queue: queue)
        lock.withLock { self.browser = nwBrowser }
    }

    public func stopBrowsing() {
        lock.withLock {
            browser?.cancel()
            browser = nil
        }
    }

    public func pairWithHost(host: String, port: UInt16, code: String) async throws -> PairedPeerResult {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedCode.count == 6, trimmedCode.allSatisfy(\.isNumber) else {
            throw PairingError.invalidCode
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw PairingError.invalidHostOrPort
        }

        let probe = await LinkProber.probe(host: trimmedHost, port: port, timeoutSeconds: 2.5)
        let params = TLSChannelBuilder.makePSKParameters(sharedSecret: trimmedCode)
        let conn = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(trimmedHost), port: nwPort), using: params)

        try await startConnection(conn, timeout: 5.0)
        defer { conn.cancel() }

        let hello = PeerWireMessage(
            kind: .pairHello,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64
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

        let verifyMsg = PeerWireMessage(
            kind: .pairVerify,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            nonce: nonce,
            proof: proof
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

        pinPeer(nodeID: reply.nodeID, fingerprint: reply.tlsFingerprint)

        let node = SwarmNode(
            id: reply.nodeID,
            displayName: reply.displayName,
            chipName: reply.chipName,
            memoryTotalGB: reply.memoryTotalGB,
            hostAddress: trimmedHost,
            port: port,
            linkType: probe.linkType,
            linkRTTMs: probe.rttMs,
            linkGoodputGbps: probe.goodputGbps > 0 ? probe.goodputGbps : InterfaceClassifier.estimatedBandwidthGbps(for: probe.linkType),
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            tlsFingerprint: reply.tlsFingerprint,
            isLocal: false,
            lastSeen: Date(),
            telemetry: reply.signedStatus?.payload ?? NodeTelemetrySnapshot(memoryTotalGB: reply.memoryTotalGB),
            footnote: "paired · TLS pinned"
        )
        return PairedPeerResult(node: node, verifiedStatus: reply.signedStatus)
    }

    public func fetchSignedStatus(host: String, port: UInt16, code: String, expectedFingerprint: String) async throws -> SignedStatusEnvelope<NodeTelemetrySnapshot> {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw PairingError.invalidHostOrPort }
        let params = TLSChannelBuilder.makePSKParameters(sharedSecret: code)
        let conn = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort), using: params)
        try await startConnection(conn, timeout: 4.0)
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

    private func handleIncomingConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        Task {
            defer { conn.cancel() }
            guard let first = try? await receiveMessage(on: conn) else { return }

            switch first.kind {
            case .statusRequest:
                let snapshot = lock.withLock { telemetryProvider?() } ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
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

                pinPeer(nodeID: verifyMsg.nodeID, fingerprint: verifyMsg.tlsFingerprint)
                let snapshot = lock.withLock { telemetryProvider?() } ?? NodeTelemetrySnapshot(memoryTotalGB: localInfo.memoryTotalGB)
                let signed = try? identity.sign(snapshot)
                let accept = PeerWireMessage(
                    kind: .pairAccepted,
                    nodeID: identity.nodeID,
                    displayName: localInfo.displayName,
                    chipName: localInfo.chipName,
                    memoryTotalGB: localInfo.memoryTotalGB,
                    tlsFingerprint: identity.tlsFingerprint,
                    publicKeyBase64: identity.publicKeyBase64,
                    signedStatus: signed
                )
                try? await sendMessage(accept, on: conn)

                let pairedNode = SwarmNode(
                    id: verifyMsg.nodeID,
                    displayName: verifyMsg.displayName,
                    chipName: verifyMsg.chipName,
                    memoryTotalGB: verifyMsg.memoryTotalGB,
                    hostAddress: "localhost",
                    port: 0,
                    linkType: InterfaceClassifier.preferredLinkType(),
                    linkRTTMs: 0.4,
                    linkGoodputGbps: InterfaceClassifier.estimatedBandwidthGbps(for: InterfaceClassifier.preferredLinkType()),
                    computeRole: .shardedWorker,
                    resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
                    lifecycleState: .active,
                    tlsFingerprint: verifyMsg.tlsFingerprint,
                    isLocal: false,
                    lastSeen: Date(),
                    telemetry: NodeTelemetrySnapshot(memoryTotalGB: verifyMsg.memoryTotalGB),
                    footnote: "paired · TLS pinned"
                )
                let cb = lock.withLock { onPeerPaired }
                cb?(pairedNode)

            default:
                break
            }
        }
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
        payload.append(0x0A) // newline-delimited JSON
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

    private func receiveMessage(on conn: NWConnection) async throws -> PeerWireMessage {
        var buffer = Data()
        while true {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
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
            if buffer.count > 1_048_576 {
                throw PairingError.connectionFailed("Message too large")
            }
        }
    }
}
