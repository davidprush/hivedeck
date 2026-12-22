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

    /// Link label for the path to a remote host: kernel route first, then an unambiguous subnet match,
    /// otherwise .unknown. Used by recorded observations, link probes, pairing on both sides, and fallback adoption.
    /// Uses cached name resolution only; background callers that need an answer now use classifyPathResolving.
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
        return choosePathLink(
            route: cachedRouteLinkType(forRemoteHost: ipv4),
            subnetMatches: subnetLinkMatches(remoteIP: ipv4),
            thunderboltHasCarrier: isLinkCarrierActive(.thunderbolt)
        )
    }

    /// Same decision as classifyPathInUse, but resolves an uncached hostname first (off the calling thread),
    /// so a first pairing with a ".local" name is not reported unknown merely because the cache is cold.
    public static func classifyPathResolving(remoteHost: String) async -> LinkType {
        let trimmed = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if numericIPv4(trimmed) == nil, ResolutionCache.shared.cached(trimmed) == nil {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    _ = ResolutionCache.shared.resolveNow(trimmed)
                    continuation.resume()
                }
            }
        }
        return classifyPathInUse(remoteHost: trimmed, interfaceName: nil)
    }

    /// Numeric IPv4 without any interface scope suffix ("a.b.c.d%en5" -> "a.b.c.d"), or nil if not a numeric IPv4.
    /// Network.framework can append the scope when describing the remote address of an accepted connection.
    static func numericIPv4(_ host: String) -> String? {
        let bare = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var probe = in_addr()
        return inet_pton(AF_INET, bare, &probe) == 1 ? bare : nil
    }

    /// Single production decision for the path in use:
    /// route first; otherwise an unambiguous subnet match (only when the route is unknown); otherwise unknown.
    /// Never uses interface-list order or Thunderbolt/Ethernet/Wi-Fi preference ranking.
    /// A Thunderbolt answer without Thunderbolt carrier is a stale route, so the path is unknown.
    public static func choosePathLink(
        route: LinkType?,
        subnetMatches: [LinkType],
        thunderboltHasCarrier: Bool = true
    ) -> LinkType {
        let link = choosePathLinkIgnoringCarrier(route: route, subnetMatches: subnetMatches)
        return (link == .thunderbolt && !thunderboltHasCarrier) ? .unknown : link
    }

    private static func choosePathLinkIgnoringCarrier(route: LinkType?, subnetMatches: [LinkType]) -> LinkType {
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
        if let numeric = numericIPv4(trimmed) { return numeric }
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
        if let numeric = numericIPv4(trimmed) { return numeric }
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

    /// Hint for ordering alternate candidate hosts (unambiguous subnet match only; otherwise .unknown).
    /// This is never shown as the path in use: adoption re-derives the link from the kernel route.
    public static func classifyCandidate(host: String) -> LinkType {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" {
            return .loopback
        }
        return unambiguousLink(fromSubnetMatches: subnetLinkMatches(remoteIP: host)) ?? .unknown
    }

    /// Pure rule: a subnet match is usable only when all matching interfaces agree on one link type.
    public static func unambiguousLink(fromSubnetMatches matches: [LinkType]) -> LinkType? {
        let distinct = Set(matches.filter { $0 != .unknown && $0 != .loopback })
        return distinct.count == 1 ? distinct.first : nil
    }

    /// One local IPv4 address with the state needed to decide whether it can carry traffic.
    struct LocalIPv4Interface {
        var name: String
        var address: in_addr_t
        var netmask: in_addr_t
        var flagsUpAndRunning: Bool
        var linkStateActive: Bool?
    }

    /// All link types of usable local IPv4 interfaces whose subnet contains remoteIP.
    /// Interfaces that are down, or whose link status is inactive, are skipped.
    static func subnetLinkMatches(remoteIP: String) -> [LinkType] {
        subnetLinkMatches(remoteIP: remoteIP, interfaces: localIPv4Interfaces())
    }

    /// Pure form of the subnet match, so interface state can be supplied by tests.
    static func subnetLinkMatches(remoteIP: String, interfaces: [LocalIPv4Interface]) -> [LinkType] {
        var target = in_addr()
        guard inet_pton(AF_INET, remoteIP, &target) == 1 else { return [] }
        return interfaces.compactMap { item in
            guard carrierActive(flagsUpAndRunning: item.flagsUpAndRunning, linkStateActive: item.linkStateActive),
                  item.netmask != 0,
                  (target.s_addr & item.netmask) == (item.address & item.netmask) else { return nil }
            return classify(interfaceName: item.name)
        }
    }

    private static func localIPv4Interfaces() -> [LocalIPv4Interface] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }
        var result: [LocalIPv4Interface] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let namePtr = current.pointee.ifa_name,
               let addrPtr = current.pointee.ifa_addr,
               let maskPtr = current.pointee.ifa_netmask,
               addrPtr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: namePtr)
                let flags = Int32(current.pointee.ifa_flags)
                result.append(LocalIPv4Interface(
                    name: name,
                    address: addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr },
                    netmask: maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr },
                    flagsUpAndRunning: (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0,
                    linkStateActive: linkStateActive(interfaceName: name)
                ))
            }
            ptr = current.pointee.ifa_next
        }
        return result
    }

    /// Interface carrying traffic to a remote host: the kernel route for the resolved remote IPv4.
    /// Uses cached resolution only (safe on the main thread). Returns nil when it cannot be determined.
    public static func carryingInterfaceLink(forRemoteHost host: String) -> LinkType? {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" { return .loopback }
        return cachedRouteLinkType(forRemoteHost: host)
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
