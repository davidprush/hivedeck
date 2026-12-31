import Foundation
import Darwin
import Network
import HiveDeckCore

/// A numeric IPv4 or IPv6 address, with the interface scope when one was attached ("fe80::1%en5").
/// IPv4-mapped IPv6 addresses are treated as IPv4.
struct NumericAddress: Equatable, Sendable {
    let bytes: [UInt8] // 4 (IPv4) or 16 (IPv6), network order
    let scope: String?

    var isIPv6: Bool { bytes.count == 16 }
    var isLoopback: Bool { isIPv6 ? bytes == [UInt8](repeating: 0, count: 15) + [1] : bytes[0] == 127 }
    var isIPv6LinkLocal: Bool { isIPv6 && bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 }
    /// Tailscale IPv4 CGNAT range: 100.64.0.0/10 (RFC 6598).
    var isTailscaleCGNAT: Bool { !isIPv6 && bytes.count == 4 && bytes[0] == 100 && (bytes[1] & 0xc0) == 64 }
    /// Tailscale IPv6 ULA prefix: fd7a:115c:a1e0::/48.
    var isTailscaleULA: Bool {
        isIPv6 && bytes.count == 16
            && bytes[0] == 0xfd && bytes[1] == 0x7a
            && bytes[2] == 0x11 && bytes[3] == 0x5c
            && bytes[4] == 0xa1 && bytes[5] == 0xe0
    }
    var isTailscale: Bool { isTailscaleCGNAT || isTailscaleULA }

    init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "%", maxSplits: 1)
        guard let bare = parts.first.map(String.init) else { return nil }
        let scope = parts.count > 1 ? String(parts[1]) : nil
        var v4 = in_addr()
        if inet_pton(AF_INET, bare, &v4) == 1 {
            self.init(bytes: withUnsafeBytes(of: v4) { Array($0) }, scope: scope)
            return
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, bare, &v6) == 1 else { return nil }
        self.init(bytes: withUnsafeBytes(of: v6) { Array($0) }, scope: scope)
    }

    init(bytes: [UInt8], scope: String?) {
        let mappedPrefix = [UInt8](repeating: 0, count: 10) + [0xff, 0xff]
        self.bytes = bytes.count == 16 && Array(bytes.prefix(12)) == mappedPrefix ? Array(bytes.suffix(4)) : bytes
        self.scope = scope
    }

    /// Numeric host of a Network.framework endpoint; nil for names and other endpoint kinds.
    static func text(of endpoint: NWEndpoint?) -> String? {
        guard case let .hostPort(host, _)? = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address): return "\(address)"
        default: return nil
        }
    }
}

/// One address assigned to a local interface, with the state needed to decide whether it can carry traffic.
struct LocalInterfaceAddress: Sendable {
    var name: String
    var address: NumericAddress
    var flagsUpAndRunning: Bool
    var linkStateActive: Bool?
}

/// Unprivileged, read-only kernel queries behind path labels: which interface a destination is routed through,
/// and which interface owns the local address an incoming connection was accepted on.
enum KernelPathLookup {
    /// Interface the kernel would send through for this address, for IPv4 and IPv6 (RTM_GET on a routing socket,
    /// the same query /sbin/route uses). nil when there is no route or the route rejects traffic.
    static func routeInterfaceName(for address: NumericAddress) -> String? {
        var scopeIndex: UInt32 = 0
        if address.isIPv6LinkLocal {
            // A link-local address exists on every interface, so without its scope there is no single answer.
            guard let scope = address.scope else { return nil }
            scopeIndex = if_nametoindex(scope)
            if scopeIndex == 0 { scopeIndex = UInt32(scope) ?? 0 }
            guard scopeIndex != 0, scopeIndex <= UInt32(UInt16.max) else { return nil }
        }
        let fd = socket(PF_ROUTE, SOCK_RAW, address.isIPv6 ? AF_INET6 : AF_INET)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var destination: [UInt8]
        if address.isIPv6 {
            var sa = sockaddr_in6()
            sa.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sa.sin6_family = sa_family_t(AF_INET6)
            withUnsafeMutableBytes(of: &sa.sin6_addr) { raw in
                raw.copyBytes(from: address.bytes)
                if scopeIndex != 0 { // routing sockets expect the scope embedded in the address
                    raw[2] = UInt8(scopeIndex >> 8)
                    raw[3] = UInt8(scopeIndex & 0xff)
                }
            }
            destination = withUnsafeBytes(of: sa) { Array($0) }
        } else {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            withUnsafeMutableBytes(of: &sa.sin_addr) { $0.copyBytes(from: address.bytes) }
            destination = withUnsafeBytes(of: sa) { Array($0) }
        }

        let headerSize = MemoryLayout<rt_msghdr>.size
        let sequence = Int32.random(in: 1...Int32.max)
        var header = rt_msghdr()
        header.rtm_msglen = UInt16(headerSize + destination.count)
        header.rtm_version = UInt8(RTM_VERSION)
        header.rtm_type = UInt8(RTM_GET)
        header.rtm_addrs = RTA_DST
        header.rtm_seq = sequence
        let request = withUnsafeBytes(of: header) { Array($0) } + destination
        // Fails with ESRCH when the destination has no route.
        guard write(fd, request, request.count) == request.count else { return nil }

        var reply = [UInt8](repeating: 0, count: 2048)
        let ownPID = getpid()
        for _ in 0..<64 {
            let count = read(fd, &reply, reply.count)
            guard count >= headerSize else { return nil }
            let answer = reply.withUnsafeBytes { $0.loadUnaligned(as: rt_msghdr.self) }
            guard answer.rtm_type == UInt8(RTM_GET), answer.rtm_seq == sequence, answer.rtm_pid == ownPID else { continue }
            guard answer.rtm_errno == 0, (answer.rtm_flags & (RTF_REJECT | RTF_BLACKHOLE)) == 0 else { return nil }
            var name = [CChar](repeating: 0, count: Int(IFNAMSIZ) + 1)
            guard if_indextoname(UInt32(answer.rtm_index), &name) != nil else { return nil }
            return String(cString: name)
        }
        return nil
    }

    /// Link type for a set of addresses that all belong to one host. Addresses without a route are skipped.
    /// If the remaining routes use different links, or any uses an unclassified interface (such as a tunnel),
    /// it is not known which one a connection will use, so the answer is nil.
    static func routeLink(
        for addresses: [NumericAddress],
        route: (NumericAddress) -> String? = usableRouteInterface
    ) -> LinkType? {
        let kinds = Set(addresses.filter { !$0.isLoopback }.compactMap { addr -> LinkType? in
            guard let iface = route(addr) else { return nil }
            return InterfaceClassifier.classify(interfaceName: iface, destinationAddress: addr)
        })
        guard kinds.count == 1, let kind = kinds.first, kind != .unknown, kind != .loopback else { return nil }
        return kind
    }

    /// Route interface, ignoring a stale route through an interface whose link status is inactive.
    static func usableRouteInterface(_ address: NumericAddress) -> String? {
        guard let name = routeInterfaceName(for: address),
              InterfaceClassifier.linkStateActive(interfaceName: name) != false else { return nil }
        return name
    }

    /// Link type of the interface an accepted connection arrived on: the one interface that owns the
    /// connection's local address. The route back to the sender is never consulted, because replies can leave
    /// through a different interface. Unknown when the address is missing, not on exactly one interface, or on an
    /// interface that is down or has no carrier.
    static func arrivalLink(
        localAddress: String?,
        remoteAddress: String?,
        interfaces: [LocalInterfaceAddress] = localAddresses()
    ) -> LinkType {
        guard let local = localAddress.flatMap(NumericAddress.init) else { return .unknown }
        if local.isLoopback { return .loopback }
        func owners(_ address: NumericAddress) -> [LocalInterfaceAddress] {
            interfaces.filter {
                $0.address.bytes == address.bytes
                    && (!address.isIPv6LinkLocal || address.scope == nil || address.scope == $0.name)
            }
        }
        // A sender using one of this Mac's own addresses is on this Mac: that traffic stays on loopback.
        if let remote = remoteAddress.flatMap(NumericAddress.init), !owners(remote).isEmpty { return .loopback }
        let matches = owners(local)
        guard Set(matches.map(\.name)).count == 1, let match = matches.first,
              InterfaceClassifier.carrierActive(
                  flagsUpAndRunning: match.flagsUpAndRunning, linkStateActive: match.linkStateActive
              ) else { return .unknown }
        return InterfaceClassifier.classify(interfaceName: match.name, destinationAddress: match.address)
    }

    /// Numeric local and remote address of an accepted connection.
    static func arrivalAddresses(of connection: NWConnection) -> (local: String?, remote: String?) {
        let path = connection.currentPath
        return (
            NumericAddress.text(of: path?.localEndpoint),
            NumericAddress.text(of: path?.remoteEndpoint) ?? NumericAddress.text(of: connection.endpoint)
        )
    }

    /// All IPv4 and IPv6 addresses assigned to local interfaces.
    static func localAddresses() -> [LocalInterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }
        var result: [LocalInterfaceAddress] = []
        var linkStates: [String: Bool?] = [:]
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = item.pointee.ifa_addr else { continue }
            let name = String(cString: item.pointee.ifa_name)
            let bytes: [UInt8]
            switch Int32(sa.pointee.sa_family) {
            case AF_INET:
                bytes = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in
                    withUnsafeBytes(of: p.pointee.sin_addr) { Array($0) }
                }
            case AF_INET6:
                bytes = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in
                    withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) }
                }
            default: continue
            }
            var address = NumericAddress(bytes: bytes, scope: nil)
            if address.isIPv6LinkLocal { // drop any scope index the kernel embedded in the address
                var clean = bytes
                clean[2] = 0
                clean[3] = 0
                address = NumericAddress(bytes: clean, scope: name)
            }
            let state = linkStates[name] ?? InterfaceClassifier.linkStateActive(interfaceName: name)
            linkStates[name] = .some(state)
            let flags = Int32(bitPattern: item.pointee.ifa_flags)
            result.append(LocalInterfaceAddress(
                name: name,
                address: address,
                flagsUpAndRunning: (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0,
                linkStateActive: state
            ))
        }
        return result
    }

    /// Blocking resolution of a host to every IPv4 and IPv6 address it has. Numeric input is returned as is.
    static func resolveAddresses(_ host: String) -> [NumericAddress] {
        if let numeric = NumericAddress(host) { return [numeric] }
        guard !host.isEmpty else { return [] }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &head) == 0, let first = head else { return [] }
        defer { freeaddrinfo(first) }
        var result: [NumericAddress] = []
        for item in sequence(first: first, next: { $0.pointee.ai_next }) {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(item.pointee.ai_addr, item.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0,
                  let address = NumericAddress(String(cString: text)), !result.contains(address) else { continue }
            result.append(address)
        }
        return result
    }
}
