import Darwin
import Foundation

enum Transport: String, Codable {
    case tcp, udp

    var title: String { rawValue.uppercased() }
}

/// One connection, or one socket that waits for connections, as macOS reports it.
struct Flow: Equatable, Identifiable {
    enum State: String {
        case open
        case connecting
        case closing
        /// Waits for others to connect.
        case listening
        /// Has no state: UDP.
        case none
    }

    /// The same for as long as the connection lives.
    var id: String
    var pid: pid_t
    /// What macOS calls the process. May be cut short.
    var process: String
    var transport: Transport
    var localPort: Int
    /// The far end's address in numbers, or empty when there is none.
    var remote: String
    var remotePort: Int
    /// Bytes since the connection was made.
    var received: UInt64
    var sent: UInt64
    var state: State = .none
    /// Whether it runs inside this Mac and never touches a network.
    var loopback = false
    /// Read from nettop once a second and not handed over by macOS as it happens.
    var sampled = false

    var kind: AddressKind { loopback ? .loopback : Address.kind(remote) }
    var isListening: Bool { state == .listening }
}

/// The whole Mac's counters, from its network interfaces.
struct LinkTotals: Equatable {
    var received: UInt64 = 0
    var sent: UInt64 = 0
}

/// One look at the network.
struct Reading {
    /// On the clock that only runs forward, in seconds.
    var time: TimeInterval
    /// Everything open right now, with its totals so far.
    var flows: [Flow] = []
    /// Connections that closed since the look before, with their last totals.
    var ended: [Flow] = []
    /// The Mac's interfaces added up, already free of counters starting over. Nil when they could not be read.
    var link: LinkTotals?
    /// Whether the connections of other accounts and of macOS's own services were read this time.
    var sampledOthers = false
    /// They are not being read at all: the user has switched their list off.
    var othersOff = false
}

/// The interfaces' counters, added up over the links that carry real traffic.
///
/// The counters are 32 bits wide and start over every 4 GB, so what is kept is the sum of the steps between
/// looks. Tunnels and bridges are left out: what goes through them is counted on the link underneath.
/// Used from one queue only.
final class LinkCounter: @unchecked Sendable {
    private var last: [String: (UInt32, UInt32)] = [:]
    private(set) var totals = LinkTotals()

    static func counts(_ name: String) -> Bool {
        ["en", "pdp_ip", "awdl", "llw"].contains { name.hasPrefix($0) }
    }

    /// The counters as they stand, by interface name.
    static func read() -> [String: (UInt32, UInt32)] {
        var found: [String: (UInt32, UInt32)] = [:]
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return found }
        defer { freeifaddrs(first) }
        var next: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = next {
            defer { next = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK), let data = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard counts(name) else { continue }
            let numbers = data.assumingMemoryBound(to: if_data.self).pointee
            found[name] = (numbers.ifi_ibytes, numbers.ifi_obytes)
        }
        return found
    }

    /// Takes the counters as they stand and returns the running totals. An interface seen for the first time
    /// adds nothing: what it carried before is not this run's.
    func advance(_ now: [String: (UInt32, UInt32)]) -> LinkTotals {
        for (name, value) in now {
            if let before = last[name] {
                totals.received += UInt64(value.0 &- before.0)
                totals.sent += UInt64(value.1 &- before.1)
            }
            last[name] = value
        }
        last = last.filter { now[$0.key] != nil }
        return totals
    }
}
