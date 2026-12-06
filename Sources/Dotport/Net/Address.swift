import Darwin
import Foundation

/// What kind of place an address is, told from the address alone. Nothing is asked of any server.
enum AddressKind: String, Codable {
    /// This Mac talking to itself.
    case loopback
    /// An address only reachable on the network the Mac is on.
    case local
    /// The range carriers and private networks such as VPNs share (100.64.0.0/10).
    case shared
    /// Sent to a group of listeners or to everyone on the network.
    case multicast
    /// No address: a socket that listens, or one that has not been pointed anywhere.
    case none
    case internet

    var words: String {
        switch self {
        case .loopback: return "This Mac"
        case .local: return "Local network"
        case .shared: return "Private network"
        case .multicast: return "Everyone on the network"
        case .none: return "Any host"
        case .internet: return "Internet"
        }
    }
}

enum Address {
    /// The address and port in a socket address as macOS hands it over, or nil when it is neither IPv4 nor IPv6.
    /// An IPv4 address carried inside an IPv6 one is given as the IPv4 address it is.
    static func read(_ data: Data) -> (address: String, port: Int)? {
        guard data.count >= 16 else { return nil }
        return data.withUnsafeBytes { raw -> (String, Int)? in
            let family = raw.load(fromByteOffset: 1, as: UInt8.self)
            if family == UInt8(AF_INET) {
                let port = Int(UInt16(bigEndian: raw.loadUnaligned(fromByteOffset: 2, as: UInt16.self)))
                let bytes = [UInt8](raw[4..<8])
                return (v4(bytes), port)
            }
            if family == UInt8(AF_INET6), data.count >= 28 {
                let port = Int(UInt16(bigEndian: raw.loadUnaligned(fromByteOffset: 2, as: UInt16.self)))
                var bytes = [UInt8](raw[8..<24])
                if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
                    return (v4(Array(bytes[12..<16])), port)
                }
                // A link-local address carries the interface's number in its second pair inside the kernel.
                if bytes[0] == 0xfe, bytes[1] & 0xc0 == 0x80 { bytes[2] = 0; bytes[3] = 0 }
                return (v6(bytes), port)
            }
            return nil
        }
    }

    static func v4(_ bytes: [UInt8]) -> String {
        bytes.allSatisfy { $0 == 0 } ? "" : bytes.map(String.init).joined(separator: ".")
    }

    static func v6(_ bytes: [UInt8]) -> String {
        guard !bytes.allSatisfy({ $0 == 0 }) else { return "" }
        var address = in6_addr()
        withUnsafeMutableBytes(of: &address) { $0.copyBytes(from: bytes) }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return "" }
        return String(cString: buffer)
    }

    /// The four numbers of an IPv4 address written the usual way.
    static func parts4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let numbers = parts.compactMap { UInt8($0) }
        return numbers.count == 4 ? numbers : nil
    }

    /// The sixteen bytes of an IPv6 address, with any "%en0" left off.
    static func parts6(_ text: String) -> [UInt8]? {
        let bare = text.split(separator: "%").first.map(String.init) ?? text
        guard bare.contains(":") else { return nil }
        var address = in6_addr()
        guard inet_pton(AF_INET6, bare, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { [UInt8]($0) }
    }

    static func kind(_ text: String) -> AddressKind {
        if text.isEmpty || text == "*" { return .none }
        if let b = parts4(text) {
            if b[0] == 127 { return .loopback }
            if b[0] == 0 { return .none }
            if b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) { return .local }
            if b[0] == 100 && (64...127).contains(b[1]) { return .shared }
            if b[0] >= 224 { return .multicast }
            return .internet
        }
        if let b = parts6(text) {
            if b[0..<15].allSatisfy({ $0 == 0 }) { return b[15] == 1 ? .loopback : (b[15] == 0 ? .none : .internet) }
            if b[0] == 0xff { return .multicast }
            if b[0] == 0xfe && b[1] & 0xc0 == 0x80 { return .local }
            if b[0] & 0xfe == 0xfc { return .local }
            return .internet
        }
        return .internet
    }

    /// Whether the text is an address at all, of either kind.
    static func isAddress(_ text: String) -> Bool {
        parts4(text) != nil || parts6(text) != nil
    }

    /// An address with its port, the way each kind is usually written.
    static func withPort(_ address: String, _ port: Int) -> String {
        if address.isEmpty { return port > 0 ? "port \(port)" : "" }
        guard port > 0 else { return address }
        return address.contains(":") ? "[\(address)]:\(port)" : "\(address):\(port)"
    }
}

/// What a port number usually means. A port is only a custom: the name says what is likely, not what is.
enum Ports {
    static func name(_ port: Int, _ transport: Transport) -> String? {
        if transport == .udp, port == 443 { return "QUIC" }
        return names[port]
    }

    private static let names: [Int: String] = [
        20: "FTP", 21: "FTP", 22: "SSH", 23: "Telnet", 25: "Mail", 53: "DNS", 67: "DHCP", 68: "DHCP", 80: "HTTP",
        88: "Kerberos", 110: "POP3", 123: "Time", 137: "NetBIOS", 138: "NetBIOS", 139: "NetBIOS", 143: "IMAP",
        389: "LDAP", 443: "HTTPS", 445: "SMB", 465: "Mail", 500: "IPsec", 548: "AFP", 554: "RTSP", 587: "Mail",
        631: "Printing", 853: "DNS over TLS", 873: "rsync", 993: "IMAP", 995: "POP3", 1194: "OpenVPN",
        1883: "MQTT", 1900: "Discovery", 1935: "RTMP", 2049: "NFS", 3283: "Remote Desktop", 3306: "MySQL",
        3389: "Remote Desktop", 3478: "STUN", 4500: "IPsec", 5060: "SIP", 5222: "XMPP", 5223: "Apple Push",
        5228: "Google Push", 5353: "Bonjour", 5432: "PostgreSQL", 5900: "Screen Sharing", 6379: "Redis",
        6667: "IRC", 7000: "AirPlay", 8080: "HTTP", 8443: "HTTPS", 8883: "MQTT", 9418: "Git", 27017: "MongoDB",
        41641: "Tailscale", 51820: "WireGuard",
    ]
}
