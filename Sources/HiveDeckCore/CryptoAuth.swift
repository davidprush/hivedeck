import Foundation
import CryptoKit

public typealias Ed25519Signer = Curve25519.Signing.PrivateKey

public struct NodeIdentity: Sendable {
    public let nodeID: String
    public let signer: Ed25519Signer
    public let publicKeyBase64: String
    public let tlsFingerprint: String

    public init(nodeID: String = UUID().uuidString, signer: Ed25519Signer = Ed25519Signer()) {
        self.nodeID = nodeID
        self.signer = signer
        let pubRaw = signer.publicKey.rawRepresentation
        self.publicKeyBase64 = pubRaw.base64EncodedString()
        let digest = SHA256.hash(data: pubRaw)
        self.tlsFingerprint = digest.map { String(format: "%02x", $0) }.joined()
    }

    public var shortFingerprint: String {
        String(tlsFingerprint.prefix(16))
    }

    public func sign<T: Encodable>(_ payload: T) throws -> SignedStatusEnvelope<T> {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let payloadData = try encoder.encode(payload)
        let timestamp = Date()
        var message = Data()
        message.append(payloadData)
        message.append(Data(ISO8601DateFormatter().string(from: timestamp).utf8))
        let signature = try signer.signature(for: message)
        return SignedStatusEnvelope(
            signerNodeID: nodeID,
            signerPublicKeyBase64: publicKeyBase64,
            tlsFingerprint: tlsFingerprint,
            signedAt: timestamp,
            payload: payload,
            signatureBase64: signature.base64EncodedString()
        )
    }
}

public struct SignedStatusEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public let signerNodeID: String
    public let signerPublicKeyBase64: String
    public let tlsFingerprint: String
    public let signedAt: Date
    public let payload: T
    public let signatureBase64: String

    public init(
        signerNodeID: String,
        signerPublicKeyBase64: String,
        tlsFingerprint: String,
        signedAt: Date,
        payload: T,
        signatureBase64: String
    ) {
        self.signerNodeID = signerNodeID
        self.signerPublicKeyBase64 = signerPublicKeyBase64
        self.tlsFingerprint = tlsFingerprint
        self.signedAt = signedAt
        self.payload = payload
        self.signatureBase64 = signatureBase64
    }

    public func verify(expectedFingerprint: String? = nil, maxClockSkewSeconds: TimeInterval = 60) -> Bool {
        guard abs(Date().timeIntervalSince(signedAt)) <= maxClockSkewSeconds else { return false }
        guard let pubData = Data(base64Encoded: signerPublicKeyBase64),
              let sigData = Data(base64Encoded: signatureBase64),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData) else {
            return false
        }
        let computedFP = SHA256.hash(data: pubData).map { String(format: "%02x", $0) }.joined()
        guard computedFP == tlsFingerprint else { return false }
        if let expected = expectedFingerprint, !expected.isEmpty, expected != computedFP {
            return false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let payloadData = try? encoder.encode(payload) else { return false }
        var message = Data()
        message.append(payloadData)
        message.append(Data(ISO8601DateFormatter().string(from: signedAt).utf8))
        return pubKey.isValidSignature(sigData, for: message)
    }
}

public struct PairingCodeSession: Sendable, Equatable {
    public let code: String
    public let createdAt: Date
    public let expiresAt: Date
    public let hostFingerprint: String

    public init(hostFingerprint: String, ttlSeconds: TimeInterval = 300, fixedCode: String? = nil) {
        if let fixed = fixedCode, fixed.count == 6, fixed.allSatisfy(\.isNumber) {
            self.code = fixed
        } else {
            let value = Int.random(in: 0..<1_000_000)
            self.code = String(format: "%06d", value)
        }
        let now = Date()
        self.createdAt = now
        self.expiresAt = now.addingTimeInterval(ttlSeconds)
        self.hostFingerprint = hostFingerprint
    }

    public var isExpired: Bool {
        Date() >= expiresAt
    }

    public var remainingSeconds: Int {
        max(0, Int(expiresAt.timeIntervalSinceNow.rounded(.down)))
    }

    public var formattedRemaining: String {
        let secs = remainingSeconds
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }

    public static func computeProof(code: String, nonce: String, hostFingerprint: String, joinerFingerprint: String) -> String {
        let key = SymmetricKey(data: Data(code.utf8))
        let material = Data("\(nonce)|\(hostFingerprint)|\(joinerFingerprint)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: material, using: key)
        return Data(mac).base64EncodedString()
    }

    public func verifyProof(_ proof: String, nonce: String, joinerFingerprint: String) -> Bool {
        guard !isExpired else { return false }
        let expected = Self.computeProof(
            code: code,
            nonce: nonce,
            hostFingerprint: hostFingerprint,
            joinerFingerprint: joinerFingerprint
        )
        return constantTimeEqual(proof, expected)
    }

    private func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}
