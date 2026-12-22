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
        // interfaceName is intentionally ignored: callers must not pass NWPath.availableInterfaces,
        // which lists interfaces available to the path, not the one carrying the traffic.
        _ = interfaceName
        // Resolve .local / hostnames to the IPv4 actually used, then decide route-first.
        guard let ipv4 = cachedResolvedIPv4(remoteHost), !isLoopbackIPv4(ipv4) else { return .unknown }
        let subnetMatches = subnetLinkMatches(remoteIP: ipv4)
        return choosePathLink(route: cachedRouteLinkType(forRemoteHost: ipv4), subnetMatches: subnetMatches)
    }

    /// Single production decision for the path in use:
    /// route first; otherwise an unambiguous subnet match (only when the route is unknown); otherwise unknown.
    /// Never uses interface-list order or Thunderbolt/Ethernet/Wi-Fi preference ranking.
    public static func choosePathLink(route: LinkType?, subnetMatches: [LinkType]) -> LinkType {
        if let route, route != .unknown, route != .loopback {
            return route
        }
        if route == .loopback { return .loopback }
        if let agreed = unambiguousLink(fromSubnetMatches: subnetMatches) {
            return agreed
        }
        return .unknown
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

    /// Chooses the replacement link for a peer whose Thunderbolt path is gone, without guessing by preference order.
    /// Order: link observed on the live authenticated connection, then the kernel route to the (resolved) peer address.
    /// Only if neither is known and exactly one non-Thunderbolt link has carrier is that single remaining link used.
    /// Returns nil when the real path cannot be determined (never picks Ethernet merely because it ranks above Wi-Fi).
    public static func fallbackLinkForPeer(
        host: String,
        observedLink: LinkType?,
        routeLink: ((String) -> LinkType?)? = nil,
        carrierLinks: [LinkType]? = nil
    ) -> LinkType? {
        func usable(_ l: LinkType?) -> LinkType? {
            guard let l, l != .thunderbolt, l != .loopback, l != .unknown else { return nil }
            return l
        }
        if let o = usable(observedLink) { return o }
        let route = routeLink ?? { h in cachedRouteLinkType(forRemoteHost: h) }
        if let r = usable(route(host)) { return r }
        let carriers = (carrierLinks ?? carrierActiveLinks()).filter { $0 != .thunderbolt && $0 != .loopback && $0 != .unknown }
        return carriers.count == 1 ? carriers[0] : nil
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

    /// Resolves a numeric IPv4 or a hostname (including Bonjour "<name>.local") to the IPv4 address used to reach it.
    /// Numeric input is returned unchanged. Returns nil if the name does not resolve to IPv4.
    /// Blocking system resolution of all IPv4 answers for a hostname.
    static func resolveAllIPv4Blocking(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            if let sa = current.pointee.ai_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    out.append(String(cString: buf))
                }
            }
            cursor = current.pointee.ai_next
        }
        return out
    }

    static func isLoopbackIPv4(_ ip: String) -> Bool {
        ip.hasPrefix("127.")
    }

    /// Picks the address actually used: first non-loopback IPv4 when one exists, otherwise the first answer.
    public static func preferredResolvedIPv4(_ answers: [String]) -> String? {
        if let lan = answers.first(where: { !isLoopbackIPv4($0) }) { return lan }
        return answers.first
    }

    /// Resolves a numeric IPv4 or a hostname (including Bonjour "<name>.local") to the IPv4 address used to reach it.
    /// Numeric input is returned unchanged. Loopback answers are skipped when a non-loopback IPv4 exists
    /// (a Mac's own ".local" name commonly resolves to 127.0.0.1 before its LAN address).
    /// This may block on name resolution; UI paths must use cachedResolvedIPv4 instead.
    public static func resolveIPv4(_ host: String) -> String? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var probe = in_addr()
        if inet_pton(AF_INET, trimmed, &probe) == 1 { return trimmed }
        if trimmed.contains(":") { return nil } // IPv6 literal: route lookup handles IPv4 only
        return preferredResolvedIPv4(resolveAllIPv4Blocking(trimmed))
    }

    /// Thread-safe cache of hostname -> resolved IPv4. Misses trigger a background resolve so callers never block.
    final class ResolutionCache: @unchecked Sendable {
        static let shared = ResolutionCache()
        private let lock = NSLock()
        private var entries: [String: (ip: String?, at: Date)] = [:]
        private var inFlight: Set<String> = []
        private let queue = DispatchQueue(label: "hivedeck.resolution", qos: .utility)
        let ttl: TimeInterval = 20

        func cached(_ host: String) -> String?? {
            lock.lock(); defer { lock.unlock() }
            guard let e = entries[host], Date().timeIntervalSince(e.at) < ttl else { return nil }
            return .some(e.ip)
        }

        func refreshInBackground(_ host: String) {
            lock.lock()
            if inFlight.contains(host) { lock.unlock(); return }
            inFlight.insert(host)
            lock.unlock()
            queue.async {
                let ip = InterfaceClassifier.resolveIPv4(host)
                self.lock.lock()
                self.entries[host] = (ip, Date())
                self.inFlight.remove(host)
                self.lock.unlock()
            }
        }

        /// Synchronously resolves and stores (for tests and background callers).
        func resolveNow(_ host: String) -> String? {
            let ip = InterfaceClassifier.resolveIPv4(host)
            lock.lock(); entries[host] = (ip, Date()); lock.unlock()
            return ip
        }
    }

    /// Non-blocking resolution: numeric IPv4 returned directly; hostnames served from cache, with a background refresh on miss/expiry.
    public static func cachedResolvedIPv4(_ host: String) -> String? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var probe = in_addr()
        if inet_pton(AF_INET, trimmed, &probe) == 1 { return trimmed }
        if let hit = ResolutionCache.shared.cached(trimmed) { return hit }
        ResolutionCache.shared.refreshInBackground(trimmed)
        return nil
    }

    /// Route lookup for a peer host using only cached resolution (safe on the main thread).
    public static func cachedRouteLinkType(forRemoteHost host: String) -> LinkType? {
        guard let ipv4 = cachedResolvedIPv4(host), !isLoopbackIPv4(ipv4) else { return nil }
        guard let name = routeInterfaceName(forRemoteIPv4: ipv4) else { return nil }
        let kind = classify(interfaceName: name)
        return (kind == .unknown || kind == .loopback) ? nil : kind
    }

    /// Link type of the interface that can actually reach a peer host, if determinable.
    /// Hostnames (e.g. Bonjour "<name>.local") are resolved to the IPv4 address actually used before the route lookup.
    public static func routeLinkType(forRemoteHost host: String) -> LinkType? {
        guard let ipv4 = resolveIPv4(host), !isLoopbackIPv4(ipv4) else { return nil }
        ResolutionCache.shared.resolveNow(host)
        guard let name = routeInterfaceName(forRemoteIPv4: ipv4) else { return nil }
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

    /// Pure rule: a subnet match is usable only when all matching interfaces agree on one link type.
    public static func unambiguousLink(fromSubnetMatches matches: [LinkType]) -> LinkType? {
        let distinct = Set(matches.filter { $0 != .unknown && $0 != .loopback })
        return distinct.count == 1 ? distinct.first : nil
    }

    /// All link types of local IPv4 interfaces whose subnet contains remoteIP.
    static func subnetLinkMatches(remoteIP: String) -> [LinkType] {
        var targetAddr = in_addr()
        guard inet_pton(AF_INET, remoteIP, &targetAddr) == 1 else { return [] }
        let targetVal = targetAddr.s_addr
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }
        var matches: [LinkType] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let namePtr = current.pointee.ifa_name,
               let addrPtr = current.pointee.ifa_addr,
               let maskPtr = current.pointee.ifa_netmask,
               addrPtr.pointee.sa_family == UInt8(AF_INET) {
                let ifAddr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let mask = maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                if mask != 0 && (targetVal & mask) == (ifAddr & mask) {
                    matches.append(classify(interfaceName: String(cString: namePtr)))
                }
            }
            ptr = current.pointee.ifa_next
        }
        return matches
    }

    /// Link type from subnet matching only if every matching local interface has the same link type.
    static func unambiguousSubnetLink(remoteIP: String) -> LinkType? {
        var targetAddr = in_addr()
        guard inet_pton(AF_INET, remoteIP, &targetAddr) == 1 else { return nil }
        let targetVal = targetAddr.s_addr
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
        defer { freeifaddrs(first) }
        var matches: [LinkType] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let namePtr = current.pointee.ifa_name,
               let addrPtr = current.pointee.ifa_addr,
               let maskPtr = current.pointee.ifa_netmask,
               addrPtr.pointee.sa_family == UInt8(AF_INET) {
                let ifAddr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let mask = maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                if mask != 0 && (targetVal & mask) == (ifAddr & mask) {
                    matches.append(classify(interfaceName: String(cString: namePtr)))
                }
            }
            ptr = current.pointee.ifa_next
        }
        return unambiguousLink(fromSubnetMatches: matches)
    }

    /// Interface carrying traffic to a remote host: the kernel route for the resolved remote IPv4.
    /// Uses cached resolution only (safe on the main thread). Returns nil when it cannot be determined.
    public static func carryingInterfaceLink(forRemoteHost host: String) -> LinkType? {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" { return .loopback }
        return cachedRouteLinkType(forRemoteHost: host)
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
