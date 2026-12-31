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

    /// Returns true when the host string is a Tailscale MagicDNS name (*.ts.net) or
    /// Tailscale CGNAT/ULA IP (100.64.0.0/10 or fd7a:115c:a1e0::/48).
    /// Non-Tailscale VPN endpoints (e.g. 10.x / 192.168.x) return false.
    public static func isTailscaleHost(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        let noTrailingDot = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
        if noTrailingDot.hasSuffix(".ts.net") { return true }
        return NumericAddress(trimmed)?.isTailscale == true
    }

    /// Classifies an interface with its assigned or destination addresses so Tailscale utun
    /// interfaces (carrying 100.64.0.0/10 or fd7a:115c:a1e0::/48) are distinguished from
    /// generic/other VPN utun interfaces (which remain .unknown).
    public static func classify(interfaceName: String, addresses: [String]) -> LinkType {
        let lower = interfaceName.lowercased()
        if lower.hasPrefix("utun") {
            let hasTailscaleAddr = addresses.contains { NumericAddress($0)?.isTailscale == true }
            return hasTailscaleAddr ? .tailscale : .unknown
        }
        return classify(interfaceName: interfaceName)
    }

    static func classify(interfaceName: String, destinationAddress: NumericAddress?) -> LinkType {
        let lower = interfaceName.lowercased()
        if lower.hasPrefix("utun") {
            return (destinationAddress?.isTailscale == true) ? .tailscale : .unknown
        }
        return classify(interfaceName: interfaceName)
    }

    public static func estimatedBandwidthGbps(for linkType: LinkType) -> Double {
        switch linkType {
        case .thunderbolt: return 20.0
        case .ethernet: return 1.0
        case .wifi: return 0.9
        case .tailscale: return 0.5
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
                    var addrText = ""
                    if let sa = current.pointee.ifa_addr {
                        var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                            let utf8 = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                            addrText = String(decoding: utf8, as: UTF8.self)
                        }
                    }
                    let kind = classify(interfaceName: name, addresses: addrText.isEmpty ? [] : [addrText])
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

    /// Destinations that ask for the kernel's default IPv4 and IPv6 routes.
    private static let defaultRouteDestinations = ["0.0.0.0", "::"]

    /// This Mac's own link, from the paths really in use. With peers online it is the link they are confirmed on:
    /// one shared link, or, when they use several, the one that is also the default route. No confirmed peer link
    /// means unknown. A solo Mac shows its default route. Links that merely have carrier are never considered.
    public static func localLink(
        onlinePeerLinks: [LinkType],
        routeLink: (String) -> LinkType? = { cachedRouteLinkType(forRemoteHost: $0) }
    ) -> LinkType {
        func defaultRoute() -> LinkType? { defaultRouteDestinations.lazy.compactMap(routeLink).first }
        guard !onlinePeerLinks.isEmpty else { return defaultRoute() ?? .unknown }
        let confirmed = Set(onlinePeerLinks).subtracting([.unknown])
        if confirmed.count <= 1 { return confirmed.first ?? .unknown }
        return defaultRoute().flatMap { confirmed.contains($0) ? $0 : nil } ?? .unknown
    }

    /// Link label for the outgoing path to a remote host: the interface the kernel routes to its address, or .unknown.
    /// Used for outgoing labels only; incoming connections use KernelPathLookup.arrivalLink.
    /// Uses cached name resolution only; background callers that need an answer now use classifyPathResolving.
    public static func classifyPathInUse(remoteHost: String, interfaceName: String?) -> LinkType {
        // interfaceName is intentionally ignored: callers must not pass NWPath.availableInterfaces,
        // which lists interfaces available to the path, not the one carrying the traffic.
        _ = interfaceName
        if isLoopbackHost(remoteHost) { return .loopback }
        return choosePathLink(
            route: cachedRouteLinkType(forRemoteHost: remoteHost),
            thunderboltHasCarrier: isLinkCarrierActive(.thunderbolt)
        )
    }

    /// Same decision as classifyPathInUse, but resolves an uncached hostname first (off the calling thread),
    /// so a first pairing with a ".local" name is not reported unknown merely because the cache is cold.
    public static func classifyPathResolving(remoteHost: String) async -> LinkType {
        let trimmed = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if NumericAddress(trimmed) == nil, ResolutionCache.shared.cached(trimmed) == nil {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    ResolutionCache.shared.resolveNow(trimmed)
                    continuation.resume()
                }
            }
        }
        return classifyPathInUse(remoteHost: trimmed, interfaceName: nil)
    }

    /// Label for an outgoing connection that is already established: the route to the address it really connected to
    /// (IPv4 or IPv6), so a name with several addresses is not judged by one the connection did not use.
    static func classifyConnectedPath(remoteHost: String, connectedAddress: String?) async -> LinkType {
        if isLoopbackHost(remoteHost) { return .loopback }
        guard let connectedAddress, let address = NumericAddress(connectedAddress) else {
            return await classifyPathResolving(remoteHost: remoteHost)
        }
        return choosePathLink(
            route: KernelPathLookup.routeLink(for: [address]),
            thunderboltHasCarrier: isLinkCarrierActive(.thunderbolt)
        )
    }

    /// "localhost" or a numeric loopback address.
    static func isLoopbackHost(_ host: String) -> Bool {
        host.lowercased() == "localhost" || NumericAddress(host)?.isLoopback == true
    }

    /// True when a host is this Mac itself. This describes an address a connection used; an address that is merely
    /// listed for a peer proves nothing, because another Mac may have supplied it: a loopback host, or an address assigned to one of this Mac's interfaces.
    /// A name counts only when every address it currently resolves to does (cached resolution, safe on the main thread).
    public static func isOnThisMac(host: String) -> Bool {
        if isLoopbackHost(host) { return true }
        guard let addresses = cachedAddresses(host), !addresses.isEmpty else { return false }
        let own = KernelPathLookup.localAddresses().map(\.address)
        return addresses.allSatisfy { address in
            // The same link-local address can exist on several interfaces and Macs, so its interface must match too.
            address.isLoopback || own.contains {
                $0.bytes == address.bytes && (!address.isIPv6LinkLocal || $0.scope == address.scope)
            }
        }
    }

    /// Numeric IPv4 without any interface scope suffix ("a.b.c.d%en5" -> "a.b.c.d"), or nil if not a numeric IPv4.
    /// Network.framework can append the scope when describing the remote address of an accepted connection.
    static func numericIPv4(_ host: String) -> String? {
        let bare = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var probe = in_addr()
        return inet_pton(AF_INET, bare, &probe) == 1 ? bare : nil
    }

    /// Single production decision for the outgoing path: the kernel route, or unknown.
    /// Subnet matches are accepted only so callers can show they were ignored: sharing a subnet does not prove
    /// which interface carries the traffic, even when every match agrees. Interface order and preference ranking
    /// are never used. A Thunderbolt answer without Thunderbolt carrier is a stale route, so the path is unknown.
    public static func choosePathLink(
        route: LinkType?,
        subnetMatches: [LinkType] = [],
        thunderboltHasCarrier: Bool = true
    ) -> LinkType {
        _ = subnetMatches
        guard let route else { return .unknown }
        return (route == .thunderbolt && !thunderboltHasCarrier) ? .unknown : route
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

    /// Interface the kernel routes traffic to for a numeric remote IPv4 or IPv6 address.
    public static func routeInterfaceName(forRemoteAddress host: String) -> String? {
        NumericAddress(host).flatMap(KernelPathLookup.routeInterfaceName)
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
    /// This may block on name resolution. Path decisions use KernelPathLookup.resolveAddresses, which covers IPv6 too.
    public static func resolveIPv4(_ host: String) -> String? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let numeric = numericIPv4(trimmed) { return numeric }
        if trimmed.contains(":") { return nil }
        return preferredResolvedIPv4(resolveAllIPv4Blocking(trimmed))
    }

    /// Thread-safe cache of hostname -> resolved addresses. Misses trigger a background resolve so callers never block.
    final class ResolutionCache: @unchecked Sendable {
        static let shared = ResolutionCache()
        private let lock = NSLock()
        private var entries: [String: (addresses: [NumericAddress], at: Date)] = [:]
        private var inFlight: Set<String> = []
        private let queue = DispatchQueue(label: "hivedeck.resolution", qos: .utility)
        let ttl: TimeInterval = 20

        /// nil when not resolved recently; empty when the name does not resolve.
        func cached(_ host: String, now: Date = Date()) -> [NumericAddress]? {
            lock.lock(); defer { lock.unlock() }
            guard let e = entries[host], now.timeIntervalSince(e.at) < ttl else { return nil }
            return e.addresses
        }

        /// True in the second half of an entry's life: renewing it then avoids a gap in which the name looks unresolved.
        func isAging(_ host: String, now: Date = Date()) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return entries[host].map { now.timeIntervalSince($0.at) >= ttl / 2 } ?? true
        }

        func refreshInBackground(_ host: String) {
            lock.lock()
            if inFlight.contains(host) { lock.unlock(); return }
            inFlight.insert(host)
            lock.unlock()
            queue.async {
                self.resolveNow(host)
                self.lock.lock()
                self.inFlight.remove(host)
                self.lock.unlock()
            }
        }

        /// Synchronously resolves and stores (for tests and background callers).
        @discardableResult
        func resolveNow(_ host: String) -> [NumericAddress] {
            let addresses = KernelPathLookup.resolveAddresses(host)
            lock.lock(); entries[host] = (addresses, Date()); lock.unlock()
            return addresses
        }
    }

    /// Non-blocking resolution: numeric addresses returned directly; hostnames served from cache, with a background
    /// refresh on a miss and before expiry. nil means not resolved yet; empty means the name does not resolve.
    static func cachedAddresses(_ host: String) -> [NumericAddress]? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if let numeric = NumericAddress(trimmed) { return [numeric] }
        if ResolutionCache.shared.isAging(trimmed) { ResolutionCache.shared.refreshInBackground(trimmed) }
        return ResolutionCache.shared.cached(trimmed)
    }

    /// Route lookup for a peer host using only cached resolution (safe on the main thread).
    /// nil when undetermined, including when the host's addresses are routed through different links.
    public static func cachedRouteLinkType(forRemoteHost host: String) -> LinkType? {
        if isOnThisMac(host: host) { return nil }
        return cachedAddresses(host).flatMap { KernelPathLookup.routeLink(for: $0) }
    }

    /// Link type of the interface that can actually reach a peer host, if determinable. May block on resolution.
    public static func routeLinkType(forRemoteHost host: String) -> LinkType? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if NumericAddress(trimmed) == nil { ResolutionCache.shared.resolveNow(trimmed) }
        return cachedRouteLinkType(forRemoteHost: trimmed)
    }

    /// Hint for ordering alternate candidate hosts (unambiguous subnet match only; otherwise .unknown).
    /// This is never shown as the path in use: adoption re-derives the link from the kernel route.
    public static func classifyCandidate(host: String) -> LinkType {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" {
            return .loopback
        }
        if isTailscaleHost(host) {
            return .tailscale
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

    /// Interface carrying traffic to a remote host: the kernel route for its resolved address.
    /// Uses cached resolution only (safe on the main thread). Returns nil when it cannot be determined.
    public static func carryingInterfaceLink(forRemoteHost host: String) -> LinkType? {
        if isLoopbackHost(host) { return .loopback }
        return cachedRouteLinkType(forRemoteHost: host)
    }

    private static func priority(_ link: LinkType) -> Int {
        switch link {
        case .thunderbolt: return 0
        case .ethernet: return 1
        case .wifi: return 2
        case .tailscale: return 3
        case .loopback: return 4
        case .unknown: return 5
        }
    }
}
