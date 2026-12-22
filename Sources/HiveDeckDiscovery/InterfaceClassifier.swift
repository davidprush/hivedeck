import Foundation
import Darwin
import SystemConfiguration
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
    /// NOTE: UP/RUNNING flags stay set on a Thunderbolt bridge whose cable is unplugged, so this
    /// does NOT mean the link has carrier. Use isLinkCarrierActive for path decisions.
    public static func isLinkUp(_ link: LinkType) -> Bool {
        activeInterfaces().contains { $0.linkType == link }
    }

    /// Reads the link state for one interface from the SystemConfiguration dynamic store
    /// (State:/Network/Interface/<name>/Link -> Active). Same unprivileged source behind ifconfig's status line.
    /// Reports false for an inactive Thunderbolt bridge even while its flags still say UP and RUNNING.
    /// Returns nil when no link state is published.
    public static func linkStateActive(interfaceName: String) -> Bool? {
        guard let store = SCDynamicStoreCreate(nil, "HiveDeckLinkState" as CFString, nil, nil) else { return nil }
        let key = "State:/Network/Interface/" + interfaceName + "/Link"
        guard let value = SCDynamicStoreCopyValue(store, key as CFString),
              CFGetTypeID(value) == CFDictionaryGetTypeID() else { return nil }
        let dict = unsafeBitCast(value, to: CFDictionary.self)
        var raw: UnsafeRawPointer?
        let activeKey = "Active" as CFString
        guard CFDictionaryGetValueIfPresent(dict, Unmanaged.passUnretained(activeKey).toOpaque(), &raw), let raw else { return nil }
        let object = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        if CFGetTypeID(object) == CFBooleanGetTypeID() {
            return CFBooleanGetValue(unsafeBitCast(object, to: CFBoolean.self))
        }
        if CFGetTypeID(object) == CFNumberGetTypeID() {
            var out: Int32 = 0
            CFNumberGetValue(unsafeBitCast(object, to: CFNumber.self), .sInt32Type, &out)
            return out != 0
        }
        return nil
    }

    /// Names of all interfaces (any address family) from getifaddrs.
    static func allInterfaceNames() -> [String] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }
        var names: [String] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let namePtr = current.pointee.ifa_name {
                let name = String(cString: namePtr)
                if !names.contains(name) { names.append(name) }
            }
            ptr = current.pointee.ifa_next
        }
        return names
    }

    /// Pure decision rule: carries traffic only if UP/RUNNING and link status is not inactive.
    /// Unknown link status falls back to the flags.
    public static func carrierActive(flagsUpAndRunning: Bool, linkStateActive: Bool?) -> Bool {
        guard flagsUpAndRunning else { return false }
        return linkStateActive ?? true
    }

    /// True when at least one interface of this link type publishes an active link status.
    public static func isLinkCarrierActive(_ link: LinkType) -> Bool {
        for name in allInterfaceNames() where classify(interfaceName: name) == link {
            if linkStateActive(interfaceName: name) == true { return true }
        }
        return false
    }

    /// Link types that currently have active link status, excluding loopback.
    public static func carrierActiveLinks() -> [LinkType] {
        var result: [LinkType] = []
        for name in allInterfaceNames() {
            let kind = classify(interfaceName: name)
            guard kind != .loopback, kind != .unknown else { continue }
            if linkStateActive(interfaceName: name) == true, !result.contains(kind) { result.append(kind) }
        }
        return result.sorted { priority($0) < priority($1) }
    }

    /// Interface the kernel routes traffic to for a numeric remote IPv4 (longest prefix match in NET_RT_DUMP).
    public static func routeInterfaceName(forRemoteIPv4 host: String) -> String? {
        var target = in_addr()
        guard inet_pton(AF_INET, host, &target) == 1 else { return nil }
        let targetVal = UInt32(bigEndian: target.s_addr)
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        let rc = buf.withUnsafeMutableBytes { sysctl(&mib, 6, $0.baseAddress, &len, nil, 0) }
        guard rc == 0 else { return nil }
        var bestPrefix = -1
        var bestIndex: UInt16?
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + MemoryLayout<rt_msghdr>.size <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: off, as: rt_msghdr.self)
                let msglen = Int(hdr.rtm_msglen)
                if msglen <= 0 { break }
                defer { off += msglen }
                let addrs = hdr.rtm_addrs
                guard (addrs & RTA_DST) != 0 else { continue }
                var saOff = off + MemoryLayout<rt_msghdr>.size
                func nextSA(_ o: Int) -> Int {
                    let l = Int(raw.load(fromByteOffset: o, as: UInt8.self))
                    return o + (l == 0 ? 4 : ((l + 3) & ~3))
                }
                guard saOff + 8 <= len else { continue }
                let fam = raw.load(fromByteOffset: saOff + 1, as: UInt8.self)
                guard fam == UInt8(AF_INET) else { continue }
                let dst = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: saOff + 4, as: UInt32.self))
                var maskVal: UInt32 = 0
                var cursor = nextSA(saOff)
                if (addrs & RTA_GATEWAY) != 0 { cursor = nextSA(cursor) }
                if (addrs & RTA_NETMASK) != 0, cursor < len {
                    let l = Int(raw.load(fromByteOffset: cursor, as: UInt8.self))
                    if l >= 8 { maskVal = UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: cursor + 4, as: UInt32.self)) }
                }
                let isHost = (hdr.rtm_flags & RTF_HOST) != 0
                let effectiveMask: UInt32 = isHost ? 0xFFFF_FFFF : maskVal
                if (targetVal & effectiveMask) == (dst & effectiveMask) {
                    let prefix = effectiveMask.nonzeroBitCount
                    if prefix > bestPrefix {
                        bestPrefix = prefix
                        bestIndex = hdr.rtm_index
                    }
                }
            }
        }
        guard let idx = bestIndex else { return nil }
        var name = [CChar](repeating: 0, count: Int(IFNAMSIZ) + 1)
        guard if_indextoname(UInt32(idx), &name) != nil else { return nil }
        return String(cString: name)
    }

    /// Link type of the interface that can actually reach a peer host, if determinable.
    public static func routeLinkType(forRemoteHost host: String) -> LinkType? {
        guard let name = routeInterfaceName(forRemoteIPv4: host) else { return nil }
        let kind = classify(interfaceName: name)
        return (kind == .unknown || kind == .loopback) ? nil : kind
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
