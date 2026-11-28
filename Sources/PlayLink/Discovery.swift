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

    static func search(ip: String, ps5: Bool, attempts: Int = 3) throws -> ConsoleInfo {
        let port: UInt16 = ps5 ? 9302 : 987
        let version = ps5 ? "00030010" : "00020020"

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw DiscoveryError.system("socket", errno) }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { throw DiscoveryError.badAddress(ip) }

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
