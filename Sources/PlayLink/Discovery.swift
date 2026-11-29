import Darwin
import Foundation

/// Finds a PS4/PS5 at a known IP address using Sony's discovery protocol
/// (the same "SRCH" packet chiaki-ng sends). Uses a direct (unicast) packet,
/// so it works without Apple's multicast entitlement, which free accounts can't get.
enum Discovery {
    struct ConsoleInfo {
        let code: Int?
        let fields: [String: String]

        var status: String {
            switch code {
            case 200: return "Awake (ready for Remote Play)"
            case 620: return "Rest mode"
            default: return "Unknown (\(code.map(String.init) ?? "?"))"
            }
        }

        var summary: String {
            var lines = [
                "✅ Found: \(fields["host-name"] ?? "PlayStation")",
                "Status: \(status)",
            ]
            if let type = fields["host-type"] { lines.append("Type: \(type)") }
            if let version = fields["system-version"] { lines.append("System version: \(version)") }
            if let game = fields["running-app-name"] { lines.append("Playing: \(game)") }
            return lines.joined(separator: "\n")
        }
    }

    enum DiscoveryError: LocalizedError {
        case badAddress(String)
        case system(String, Int32)
        case noReply(String)

        var errorDescription: String? {
            switch self {
            case .badAddress(let ip):
                return "\"\(ip)\" isn't a valid IP address. It should look like 192.168.1.50."
            case .system(let call, let code) where code == EHOSTUNREACH || code == ENETUNREACH || code == EPERM:
                return "iOS blocked the connection (\(call): \(String(cString: strerror(code)))). "
                    + "Turn on Local Network for PlayLink in Settings > Privacy & Security > Local Network, then try again."
            case .system(let call, let code):
                return "\(call) failed: \(String(cString: strerror(code)))"
            case .noReply(let ip):
                return "No reply from \(ip). Check the IP, that the console is on or in rest mode, "
                    + "and that your iPhone is on the same Wi-Fi. If iOS just asked for Local Network access, tap Allow and try again."
            }
        }
    }

    static func search(ip: String, ps5: Bool, attempts: Int = 3, timeoutMs: Int = 1000) throws -> ConsoleInfo {
        let port: UInt16 = ps5 ? 9302 : 987
        let version = ps5 ? "00030010" : "00020020"

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw DiscoveryError.system("socket", errno) }
        defer { close(fd) }

        var timeout = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard let resolved = resolveIPv4(ip) else { throw DiscoveryError.badAddress(ip) }
        addr.sin_addr = resolved

        let message = Array("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:\(version)\n".utf8)
        var buffer = [UInt8](repeating: 0, count: 2048)

        for _ in 0..<attempts {
            let sent = withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, message, message.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if sent < 0 { throw DiscoveryError.system("sendto", errno) }

            let received = recv(fd, &buffer, buffer.count, 0)
            if received > 0 {
                return parse(String(decoding: buffer[0..<received], as: UTF8.self))
            }
            if received < 0 && errno != EAGAIN && errno != EWOULDBLOCK {
                throw DiscoveryError.system("recv", errno)
            }
        }
        throw DiscoveryError.noReply(ip)
    }

    struct Found: Identifiable, Hashable {
        let ip: String
        let name: String
        let ps5: Bool
        let ready: Bool
        var id: String { ip }
    }

    /// Finds consoles on the local network by asking every address in the iPhone's
    /// subnet directly (no broadcast, so no special entitlement is needed).
    static func scanSubnet(timeoutMs: Int = 1500) -> [Found] {
        guard let (base, mask) = localIPv4() else { return [] }
        let hostBits = ~mask
        guard hostBits > 0 && hostBits <= 1023 else { return [] } // up to a /22
        let network = base & mask

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let probes: [(UInt16, String)] = [(9302, "00030010"), (987, "00020020")]
        for (port, version) in probes {
            let message = Array("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:\(version)\n".utf8)
            for host in 1..<hostBits {
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = port.bigEndian
                addr.sin_addr = in_addr(s_addr: (network | host).bigEndian)
                _ = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        var found: [String: Found] = [:]
        var buffer = [UInt8](repeating: 0, count: 2048)
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000)
        while Date() < deadline {
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &fromLen)
                }
            }
            guard n > 0 else { continue }
            let info = parse(String(decoding: buffer[0..<n], as: UTF8.self))
            var addrCopy = from.sin_addr
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &addrCopy, &text, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: text)
            let type = info.fields["host-type"] ?? ""
            found[ip] = Found(ip: ip, name: info.fields["host-name"] ?? type,
                              ps5: type.uppercased().contains("PS5"), ready: info.code == 200)
        }
        return found.values.sorted { $0.ip < $1.ip }
    }

    /// The iPhone's Wi-Fi IPv4 address and netmask (host byte order).
    static func localIPv4() -> (UInt32, UInt32)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var result: (UInt32, UInt32)?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            guard let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = entry.pointee.ifa_netmask else { continue }
            guard name.hasPrefix("en") else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if ip != 0 && m != 0 {
                result = (ip, m)
                if name == "en0" { break }
            }
        }
        return result
    }

    /// Accepts an IPv4 address or a hostname (e.g. a dynamic DNS name for remote play).
    static func resolveIPv4(_ host: String) -> in_addr? {
        var addr = in_addr()
        if inet_pton(AF_INET, host, &addr) == 1 { return addr }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let info = result else { return nil }
        defer { freeaddrinfo(result) }
        guard let sa = info.pointee.ai_addr else { return nil }
        return sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
    }

    /// Reply looks like: "HTTP/1.1 200 Ok\nhost-name:PS5-123\nhost-type:PS5\n..."
    static func parse(_ text: String) -> ConsoleInfo {
        let lines = text.split(whereSeparator: \.isNewline)
        let statusParts = lines.first?.split(separator: " ") ?? []
        let code = statusParts.count > 1 ? Int(statusParts[1]) : nil

        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields[key] = value
        }
        return ConsoleInfo(code: code, fields: fields)
    }
}
