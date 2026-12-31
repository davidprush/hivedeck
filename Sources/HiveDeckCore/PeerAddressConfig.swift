import Foundation

/// Ordered address list for one remote Mac, persisted in private user-local config.
/// Addresses are tried strictly in order so mixed-transport fleets (Thunderbolt, LAN, .local,
/// and Tailscale) fall back cleanly without hardcoding hostnames or IPs in source code.
public struct PeerAddressProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var addresses: [String]
    public var defaultPort: UInt16

    public init(
        id: String,
        displayName: String = "",
        addresses: [String],
        defaultPort: UInt16 = 47821
    ) {
        self.id = id
        self.displayName = displayName
        self.addresses = PeerAddressConfig.normalizedAddresses(addresses)
        self.defaultPort = defaultPort
    }
}

/// Private user-local peer addressing configuration stored outside the repository
/// (default: ~/Library/Application Support/HiveDeck/peer-addresses.json).
public struct PeerAddressConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    /// Optional Tailscale hostname or IP (e.g. "mac-node.example.ts.net" or "100.64.0.10")
    /// that this Mac advertises to paired peers as an alternate endpoint.
    public var localTailscaleEndpoint: String?
    public var profiles: [PeerAddressProfile]
    public var updatedAt: Date

    public static let empty = PeerAddressConfig(
        schemaVersion: 1,
        localTailscaleEndpoint: nil,
        profiles: [],
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    public init(
        schemaVersion: Int = 1,
        localTailscaleEndpoint: String? = nil,
        profiles: [PeerAddressProfile] = [],
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        let trimmedTS = localTailscaleEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.localTailscaleEndpoint = (trimmedTS?.isEmpty == false) ? trimmedTS : nil
        self.profiles = profiles
        self.updatedAt = updatedAt
    }

    /// Parses a comma-, semicolon-, or newline-separated address string into an ordered,
    /// deduplicated list of non-empty hostnames/IPs.
    public static func parseAddressList(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",;\n\r")
        let parts = raw.components(separatedBy: separators)
        return normalizedAddresses(parts)
    }

    /// Trims, splits any delimiter-packed entries, drops empties, and deduplicates
    /// case-insensitively while preserving the exact user-specified fallback order.
    public static func normalizedAddresses(_ raw: [String]) -> [String] {
        let separators = CharacterSet(charactersIn: ",;\n\r")
        var seen: Set<String> = []
        var result: [String] = []
        for item in raw {
            for piece in item.components(separatedBy: separators) {
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let key = trimmed.lowercased()
                if seen.insert(key).inserted {
                    result.append(trimmed)
                }
            }
        }
        return result
    }

    public func addresses(for id: String) -> [String] {
        profiles.first(where: { $0.id == id })?.addresses ?? []
    }

    public mutating func upsertProfile(
        id: String,
        displayName: String = "",
        addresses: [String],
        defaultPort: UInt16 = 47821
    ) {
        let normalized = Self.normalizedAddresses(addresses)
        if normalized.isEmpty {
            profiles.removeAll { $0.id == id }
        } else if let idx = profiles.firstIndex(where: { $0.id == id }) {
            profiles[idx].displayName = displayName.isEmpty ? profiles[idx].displayName : displayName
            profiles[idx].addresses = normalized
            if defaultPort > 0 { profiles[idx].defaultPort = defaultPort }
        } else {
            profiles.append(PeerAddressProfile(
                id: id,
                displayName: displayName,
                addresses: normalized,
                defaultPort: defaultPort
            ))
        }
        updatedAt = Date()
    }
}

/// Pure userland persistence store for private peer address lists and local Tailscale endpoint.
/// Saved with 0600 permissions under ~/Library/Application Support/HiveDeck/peer-addresses.json
/// (or HIVEDECK_PEER_ADDRESSES_PATH when overridden).
public final class PeerAddressConfigStore: @unchecked Sendable {
    public let configURL: URL
    private let fm = FileManager.default

    public init(configURL: URL? = nil) {
        if let configURL {
            self.configURL = configURL
        } else if let envPath = ProcessInfo.processInfo.environment["HIVEDECK_PEER_ADDRESSES_PATH"],
                  !envPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.configURL = URL(fileURLWithPath: envPath)
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.configURL = appSupport
                .appendingPathComponent("HiveDeck", isDirectory: true)
                .appendingPathComponent("peer-addresses.json")
        }
    }

    public func load() -> PeerAddressConfig {
        guard fm.fileExists(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL) else {
            return .empty
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var decoded = try? decoder.decode(PeerAddressConfig.self, from: data) else {
            return .empty
        }
        decoded.profiles = decoded.profiles.map { profile in
            PeerAddressProfile(
                id: profile.id,
                displayName: profile.displayName,
                addresses: profile.addresses,
                defaultPort: profile.defaultPort
            )
        }
        return decoded
    }

    public func save(_ config: PeerAddressConfig) throws {
        let dir = configURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        try data.write(to: configURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
    }
}

/// Outcome of trying one host/IP in an ordered fallback list.
public struct AddressAttemptOutcome: Equatable, Sendable {
    public var host: String
    public var port: UInt16
    public var succeeded: Bool
    public var errorDescription: String?

    public init(host: String, port: UInt16, succeeded: Bool, errorDescription: String? = nil) {
        self.host = host
        self.port = port
        self.succeeded = succeeded
        self.errorDescription = errorDescription
    }
}

public enum AddressFallbackError: Error, LocalizedError, Equatable, Sendable {
    case emptyAddressList
    case attemptTimedOut(host: String, timeoutSeconds: TimeInterval)
    case allFailed(attempts: [AddressAttemptOutcome])

    public var errorDescription: String? {
        switch self {
        case .emptyAddressList:
            return "No reachable peer addresses were provided."
        case .attemptTimedOut(let host, let seconds):
            return "\(host) timed out after \(String(format: "%.1fs", seconds))"
        case .allFailed(let attempts):
            let summary = attempts.map { item in
                let detail = item.errorDescription ?? "failed"
                return "\(item.host):\(item.port) (\(detail))"
            }.joined(separator: "; ")
            return "All \(attempts.count) peer addresses failed: \(summary)"
        }
    }
}

/// Deterministic ordered-address fallback executor with per-attempt timeout enforcement.
/// Tries each unique non-empty address in exact user order and returns on the first success.
public enum AddressFallbackRunner {
    public static func run<T: Sendable>(
        addresses: [String],
        port: UInt16,
        perAttemptTimeout: TimeInterval = 3.0,
        attempt: @escaping @Sendable (_ host: String, _ port: UInt16, _ timeout: TimeInterval) async throws -> T
    ) async throws -> (host: String, value: T, attempts: [AddressAttemptOutcome]) {
        let normalized = PeerAddressConfig.normalizedAddresses(addresses)
        guard !normalized.isEmpty else {
            throw AddressFallbackError.emptyAddressList
        }

        let effectiveTimeout = max(0.05, perAttemptTimeout)
        var outcomes: [AddressAttemptOutcome] = []

        for host in normalized {
            do {
                let value = try await runWithTimeout(host: host, timeout: effectiveTimeout) {
                    try await attempt(host, port, effectiveTimeout)
                }
                outcomes.append(AddressAttemptOutcome(host: host, port: port, succeeded: true))
                return (host: host, value: value, attempts: outcomes)
            } catch {
                outcomes.append(AddressAttemptOutcome(
                    host: host,
                    port: port,
                    succeeded: false,
                    errorDescription: error.localizedDescription
                ))
            }
        }

        throw AddressFallbackError.allFailed(attempts: outcomes)
    }

    private static func runWithTimeout<T: Sendable>(
        host: String,
        timeout: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                let ns = UInt64(max(1, Int64(timeout * 1_000_000_000)))
                try await Task.sleep(nanoseconds: ns)
                throw AddressFallbackError.attemptTimedOut(host: host, timeoutSeconds: timeout)
            }
            guard let first = try await group.next() else {
                throw AddressFallbackError.attemptTimedOut(host: host, timeoutSeconds: timeout)
            }
            group.cancelAll()
            return first
        }
    }
}
