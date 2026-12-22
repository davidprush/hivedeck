import Foundation
import Darwin
import HiveDeckCore

public struct DetectedInterface: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let linkType: LinkType
    public let isUp: Bool
    public let estimatedBandwidthGbps: Double

    public init(name: String, linkType: LinkType, isUp: Bool, estimatedBandwidthGbps: Double) {
        self.name = name
        self.linkType = linkType
        self.isUp = isUp
        self.estimatedBandwidthGbps = estimatedBandwidthGbps
    }
}

public enum InterfaceClassifier {
    public static func classify(interfaceName: String) -> LinkType {
        let lower = interfaceName.lowercased()
        if lower.hasPrefix("bridge") || lower.contains("thunderbolt") {
            return .thunderbolt
        }
        if lower.hasPrefix("lo") {
            return .loopback
        }
        if lower == "en0" {
            return .wifi
        }
        if lower.hasPrefix("en") {
            return .ethernet
        }
        return .unknown
    }

    public static func estimatedBandwidthGbps(for linkType: LinkType) -> Double {
        switch linkType {
        case .thunderbolt: return 20.0
        case .ethernet: return 1.0
        case .wifi: return 0.9
        case .loopback: return 40.0
        case .unknown: return 0.5
        }
    }

    public static func activeInterfaces() -> [DetectedInterface] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }

        var seen: Set<String> = []
        var result: [DetectedInterface] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first

        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if let namePtr = current.pointee.ifa_name {
                let name = String(cString: namePtr)
                let family = current.pointee.ifa_addr?.pointee.sa_family
                if isUp && (family == UInt8(AF_INET) || family == UInt8(AF_INET6)) && !seen.contains(name) {
                    let kind = classify(interfaceName: name)
                    if kind != .unknown {
                        seen.insert(name)
                        result.append(DetectedInterface(
                            name: name,
                            linkType: kind,
                            isUp: true,
                            estimatedBandwidthGbps: estimatedBandwidthGbps(for: kind)
                        ))
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }

        return result.sorted { priority($0.linkType) < priority($1.linkType) }
    }

    public static func preferredLinkType() -> LinkType {
        let active = activeInterfaces().filter { $0.linkType != .loopback }
        return active.first?.linkType ?? .loopback
    }

    /// Classifies the link type for a target host/IP using the resolved NWPath interface name first,
    /// then IPv4 subnet matching against local interfaces, falling back to preferredLinkType() (never .unknown).
    public static func classify(forRemoteHost host: String, interfaceName: String? = nil) -> LinkType {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" {
            return .loopback
        }
        if let name = interfaceName {
            let direct = classify(interfaceName: name)
            if direct != .unknown { return direct }
        }
        if let matched = matchInterfaceByIPv4Subnet(remoteIP: host), matched != .unknown {
            return matched
        }
        return preferredLinkType()
    }

    /// Classifies the path actually used to reach a numeric remote IPv4 by local subnet match first,
    /// then falls back to the NWPath interface name / preferred link.
    public static func classifyPathInUse(remoteHost: String, interfaceName: String?) -> LinkType {
        let lower = remoteHost.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" {
            return .loopback
        }
        // The NWConnection path names the local interface actually carrying this connection's traffic.
        if let name = interfaceName {
            let viaPath = classify(interfaceName: name)
            if viaPath != .unknown && viaPath != .loopback {
                return viaPath
            }
        }
        if let matched = matchInterfaceByIPv4Subnet(remoteIP: remoteHost), matched != .unknown {
            return matched
        }
        return classify(forRemoteHost: remoteHost, interfaceName: interfaceName)
    }

    /// True when at least one up, running local interface of this link type exists.
    public static func isLinkUp(_ link: LinkType) -> Bool {
        activeInterfaces().contains { $0.linkType == link }
    }

    /// Best remaining non-loopback link when a preferred interface is gone (Ethernet before Wi-Fi).
    public static func bestAvailableLink(excluding excluded: LinkType? = nil) -> LinkType? {
        let active = activeInterfaces().filter { $0.linkType != .loopback && $0.linkType != excluded }
        let order: [LinkType] = [.thunderbolt, .ethernet, .wifi]
        for link in order where active.contains(where: { $0.linkType == link }) { return link }
        return active.first?.linkType
    }

    /// Link type inferred for an alternate candidate host (subnet match only; unresolved names are .unknown
    /// until a connection reveals the interface actually used).
    public static func classifyCandidate(host: String) -> LinkType {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" {
            return .loopback
        }
        if let matched = matchInterfaceByIPv4Subnet(remoteIP: host), matched != .unknown {
            return matched
        }
        return .unknown
    }

    private static func matchInterfaceByIPv4Subnet(remoteIP: String) -> LinkType? {
        var targetAddr = in_addr()
        guard inet_pton(AF_INET, remoteIP, &targetAddr) == 1 else { return nil }
        let targetVal = targetAddr.s_addr

        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if isUp,
               let namePtr = current.pointee.ifa_name,
               let addrPtr = current.pointee.ifa_addr,
               let maskPtr = current.pointee.ifa_netmask,
               addrPtr.pointee.sa_family == UInt8(AF_INET) {
                let ifAddr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let mask = maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                if mask != 0 && (targetVal & mask) == (ifAddr & mask) {
                    let kind = classify(interfaceName: String(cString: namePtr))
                    if kind != .unknown { return kind }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return nil
    }

    private static func priority(_ link: LinkType) -> Int {
        switch link {
        case .thunderbolt: return 0
        case .ethernet: return 1
        case .wifi: return 2
        case .loopback: return 3
        case .unknown: return 4
        }
    }
}
