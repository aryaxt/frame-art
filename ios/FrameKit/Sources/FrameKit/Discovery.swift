import Foundation
import Network
#if canImport(Darwin)
import Darwin
#endif

/// A Frame TV found on the network.
public struct FoundTV: Sendable, Equatable, Hashable, Codable {
    public var ip: String
    public var name: String
    public var model: String
    public var firmware: String?

    public init(ip: String, name: String, model: String, firmware: String? = nil) {
        self.ip = ip; self.name = name; self.model = model; self.firmware = firmware
    }
}

/// Finds Frame TVs three ways at once, like frameart/tv.py: TVs seen before, an SSDP broadcast,
/// and a probe of ports 8001/8002 across this Wi-Fi's /24. A device counts as a Frame only if
/// http://<ip>:8001/api/v2/ reports FrameTVSupport: true. A TV that is fully off doesn't answer; Art Mode is fine.
public enum Discovery {

    public static func discover(known: [String] = [], ssdpWait: TimeInterval = 4) async -> [FoundTV] {
        async let fromSSDP = ssdp(wait: ssdpWait)
        async let fromScan = scanSubnets()
        var candidates = Set(known)
        candidates.formUnion(await fromScan)
        candidates.formUnion(await fromSSDP)
        let found = await withTaskGroup(of: FoundTV?.self) { group in
            for ip in candidates { group.addTask { await deviceInfo(ip) } }
            var out: [FoundTV] = []
            for await tv in group { if let tv { out.append(tv) } }
            return out
        }
        return found.sorted { $0.name < $1.name }
    }

    /// Asks the TV what it is. Nil if it isn't a Frame or doesn't answer.
    public static func deviceInfo(_ ip: String, timeout: TimeInterval = 3) async -> FoundTV? {
        guard let url = URL(string: "http://\(ip):8001/api/v2/") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        for _ in 0..<2 {
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONValue.parse(data), let d = json["device"] else { continue }
            return parseDevice(d, ip: ip)
        }
        return nil
    }

    static func parseDevice(_ d: JSONValue, ip: String) -> FoundTV? {
        guard d["FrameTVSupport"]?.string?.lowercased() == "true" else { return nil }
        let name = d["name"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "Frame TV"
        return FoundTV(ip: ip, name: name, model: d["modelName"]?.string ?? "", firmware: d["firmwareVersion"]?.string)
    }

    // MARK: Subnet probe

    /// The private IPv4 addresses of this device's network interfaces.
    public static func localAddresses() -> [String] {
        var out: [String] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(p.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if isPrivateIPv4(ip), !ip.hasPrefix("169.254.") { out.append(ip) }
            }
        }
        return Array(Set(out))
    }

    static func hosts(around ip: String) -> [String] {
        let p = ip.split(separator: ".")
        guard p.count == 4 else { return [] }
        let base = p[0..<3].joined(separator: ".")
        return (1...254).map { "\(base).\($0)" }.filter { $0 != ip }
    }

    static func scanSubnets(limit: Int = 128) async -> Set<String> {
        let hosts = Array(Set(localAddresses().flatMap { self.hosts(around: $0) }))
        var found = Set<String>()
        await withTaskGroup(of: String?.self) { group in
            var it = hosts.makeIterator()
            for _ in 0..<limit { if let h = it.next() { group.addTask { await openPort(h) } } }
            while let r = await group.next() {
                if let r { found.insert(r) }
                if let h = it.next() { group.addTask { await openPort(h) } }
            }
        }
        return found
    }

    static func openPort(_ ip: String) async -> String? {
        for port in [8001, 8002] where await tcpOpen(ip, port: UInt16(port), timeout: 0.8) { return ip }
        return nil
    }

    static func tcpOpen(_ ip: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        let conn = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let once = Once()
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let finish: @Sendable (Bool) -> Void = { ok in
                guard once.claim() else { return }
                conn.cancel()
                cont.resume(returning: ok)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }

    // MARK: SSDP

    /// Who answers an SSDP search for Samsung TV device types. On iOS this needs the multicast entitlement;
    /// without it this returns nothing and the subnet probe still finds the TV.
    static func ssdp(wait: TimeInterval) async -> Set<String> {
        await withCheckedContinuation { (cont: CheckedContinuation<Set<String>, Never>) in
            DispatchQueue.global().async { cont.resume(returning: ssdpBlocking(wait: wait)) }
        }
    }

    static func ssdpBlocking(wait: TimeInterval) -> Set<String> {
        let targets = ["urn:samsung.com:device:RemoteControlReceiver:1", "urn:schemas-upnp-org:device:MediaRenderer:1",
                       "urn:dial-multiscreen-org:service:dial:1"]
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var ttl: UInt8 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var dest = sockaddr_in()
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = UInt16(1900).bigEndian
        inet_pton(AF_INET, "239.255.255.250", &dest.sin_addr)

        func search() {
            for st in targets {
                let msg = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: \(st)\r\n\r\n"
                _ = msg.withCString { p in
                    withUnsafePointer(to: &dest) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, p, strlen(p), 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                    }
                }
            }
        }

        var found = Set<String>()
        let start = Date()
        var sent = 0
        var buf = [UInt8](repeating: 0, count: 4096)
        while Date().timeIntervalSince(start) < wait {
            if sent < 3, Date().timeIntervalSince(start) >= Double(sent) { search(); sent += 1 }   // replies get lost on busy Wi-Fi
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            if n > 0 {
                var addr = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &from.sin_addr, &addr, socklen_t(addr.count))
                found.insert(String(cString: addr))
            }
        }
        return found
    }
}
