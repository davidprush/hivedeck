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
