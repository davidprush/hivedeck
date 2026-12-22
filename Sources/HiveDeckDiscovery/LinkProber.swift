import Foundation
import Network
import HiveDeckCore

public struct LinkProbeResult: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let linkType: LinkType
    public let rttMs: Double
    public let goodputGbps: Double
    public let reachable: Bool

    public init(host: String, port: UInt16, linkType: LinkType, rttMs: Double, goodputGbps: Double, reachable: Bool) {
        self.host = host
        self.port = port
        self.linkType = linkType
        self.rttMs = rttMs
        self.goodputGbps = goodputGbps
        self.reachable = reachable
    }
}

public enum LinkProber {
    public static func probe(host: String, port: UInt16, timeoutSeconds: TimeInterval = 3.0) async -> LinkProbeResult {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return LinkProbeResult(host: host, port: port, linkType: .unknown, rttMs: 0, goodputGbps: 0, reachable: false)
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let connection = NWConnection(to: endpoint, using: .tcp)
        let start = CFAbsoluteTimeGetCurrent()

        let (connected, connectedAddress): (Bool, String?) = await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "hivedeck.linkprobe.\(UUID().uuidString)")
            final class Gate: @unchecked Sendable {
                var resumed = false
            }
            let gate = Gate()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !gate.resumed {
                        gate.resumed = true
                        let address = NumericAddress.text(of: connection.currentPath?.remoteEndpoint)
                        connection.cancel()
                        continuation.resume(returning: (true, address))
                    }
                case .failed, .cancelled:
                    if !gate.resumed {
                        gate.resumed = true
                        continuation.resume(returning: (false, nil))
                    }
                default:
                    break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                if !gate.resumed {
                    gate.resumed = true
                    connection.cancel()
                    continuation.resume(returning: (false, nil))
                }
            }
        }

        let elapsedMs = max(0.1, (CFAbsoluteTimeGetCurrent() - start) * 1000.0)
        // Same route-first decision as recorded observations. Unknown stays unknown: no subnet-order or
        // preference-rank guess, and no label at all for a path that did not connect.
        let linkType = connected
            ? await InterfaceClassifier.classifyConnectedPath(remoteHost: host, connectedAddress: connectedAddress)
            : .unknown

        let estimatedGbps = InterfaceClassifier.estimatedBandwidthGbps(for: linkType)
        return LinkProbeResult(
            host: host,
            port: port,
            linkType: linkType,
            rttMs: (elapsedMs * 10).rounded() / 10.0,
            goodputGbps: connected ? estimatedGbps : 0,
            reachable: connected
        )
    }
}
