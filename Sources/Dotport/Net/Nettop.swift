import Foundation

/// The connections of every program on the Mac, read from one run of `nettop`, the tool that comes with macOS.
///
/// `nettop` has a right ordinary apps do not: it is told about macOS's own services and other accounts too.
/// It prints what is open at one moment. A connection that opens and closes between two such moments is
/// never seen, and one that closes takes its last bytes with it, so these figures can only fall short.
///
/// Starting the tool costs about a quarter of a second of processor time, so the app keeps one running
/// (`NettopStream`) and only falls back to single runs where that fails.
enum Nettop {
    static let tool = "/usr/bin/nettop"
    static let columns = "interface,state,bytes_in,bytes_out"
    static let arguments = ["-L", "1", "-x", "-n", "-J", columns]
    /// The line every sample starts with.
    static let heading = "," + columns + ",\n"

    /// Runs the tool once and waits for it. Nil when it is missing or fails.
    static func run() -> String? {
        guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // The tool watches its input for keys. An input that is always at its end keeps it spinning, so it
        // gets one that stays open and says nothing.
        let quiet = Pipe()
        process.standardInput = quiet
        defer { try? quiet.fileHandleForWriting.close() }
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The connections in what the tool printed.
    ///
    /// A line that names a program ("mDNSResponder.412,…") is followed by its sockets
    /// ("udp4 192.0.2.7:5353<->*:*,en0,,120,240,"). Program names are cut to fifteen characters and may hold
    /// dots and spaces; the number after the last dot is the process. IPv4 puts a port after a colon, IPv6
    /// after a dot.
    static func parse(_ text: String) -> [Flow] {
        var flows: [Flow] = []
        var pid: pid_t = 0
        var name = ""
        var columns: [String] = []
        var seen: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard let first = fields.first else { continue }
            if columns.isEmpty, first == "time" || first.isEmpty, fields.contains("bytes_in") {
                columns = fields
                continue
            }
            let received = number(fields, columns, "bytes_in")
            let sent = number(fields, columns, "bytes_out")
            if let socket = socket(first) {
                // A socket before the line that names the columns, or before any program, cannot be read right.
                guard pid > 0, !columns.isEmpty else { continue }
                let interface = field(fields, columns, "interface")
                var flow = Flow(id: "t\(pid) \(first)", pid: pid, process: name, transport: socket.transport,
                                localPort: socket.localPort, remote: socket.remote, remotePort: socket.remotePort,
                                received: received, sent: sent)
                flow.sampled = true
                flow.loopback = interface.hasPrefix("lo") || Address.kind(socket.remote) == .loopback || (socket.remote.isEmpty && Address.kind(socket.local) == .loopback)
                if socket.transport == .tcp { flow.state = NStatReader.state(field(fields, columns, "state")) }
                // A program may hold several sockets that print the same. They are taken as one, their bytes
                // added up, since nothing tells them apart from one run to the next.
                if let index = seen[flow.id] {
                    flows[index].received += received
                    flows[index].sent += sent
                } else {
                    seen[flow.id] = flows.count
                    flows.append(flow)
                }
            } else if let dot = first.lastIndex(of: "."), let number = pid_t(first[first.index(after: dot)...]) {
                pid = number
                name = String(first[..<dot])
            }
        }
        return flows
    }

    private static func field(_ fields: [String], _ columns: [String], _ name: String) -> String {
        guard let index = columns.firstIndex(of: name), fields.indices.contains(index) else { return "" }
        return fields[index]
    }

    private static func number(_ fields: [String], _ columns: [String], _ name: String) -> UInt64 {
        UInt64(field(fields, columns, name)) ?? 0
    }

    struct Socket: Equatable {
        var transport: Transport
        var local: String
        var localPort: Int
        var remote: String
        var remotePort: Int
    }

    /// "tcp4 192.0.2.7:52100<->198.51.100.9:443" or "udp6 *.5353<->*.*" taken apart; nil for any other line.
    static func socket(_ text: String) -> Socket? {
        let words = text.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2, let arrow = words[1].range(of: "<->") else { return nil }
        let transport: Transport
        switch words[0] {
        case "tcp4", "tcp6": transport = .tcp
        case "udp4", "udp6": transport = .udp
        default: return nil
        }
        let six = words[0].hasSuffix("6")
        let local = end(String(words[1][..<arrow.lowerBound]), six: six)
        let remote = end(String(words[1][arrow.upperBound...]), six: six)
        return Socket(transport: transport, local: local.address, localPort: local.port, remote: remote.address, remotePort: remote.port)
    }

    /// One end of a socket: the address without any "%en0", and the port. "*" is no address and no port.
    private static func end(_ text: String, six: Bool) -> (address: String, port: Int) {
        guard let cut = text.lastIndex(of: six ? "." : ":") else { return (text == "*" ? "" : text, 0) }
        var address = String(text[..<cut])
        let port = Int(text[text.index(after: cut)...]) ?? 0
        if let scope = address.firstIndex(of: "%") { address = String(address[..<scope]) }
        if address == "*" { address = "" }
        return (address, port)
    }
}

/// One `nettop` left running, printing what is open every few seconds.
///
/// The tool hands its output over in pieces that do not end where a sample ends, so a sample is only taken as
/// whole once the next one's first line has come: what this gives is one interval old. If the app goes away
/// without stopping it, the tool ends by itself the next time it has something to print and nobody to print to.
final class NettopStream: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    /// The tool's input, held open for as long as it runs.
    private var input: Pipe?
    private var buffer = Data()
    private var latest: String?
    private var generation = 0
    private var _interval = 0
    private static let mark = Data(Nettop.heading.utf8)

    /// How many seconds apart the samples are, or 0 when it is not running.
    var interval: Int {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true ? _interval : 0
    }

    /// Starts the tool, in place of one already running. False when it cannot be started.
    @discardableResult
    func start(every seconds: Int) -> Bool {
        stop()
        guard FileManager.default.isExecutableFile(atPath: Nettop.tool) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Nettop.tool)
        process.arguments = ["-L", "0", "-s", "\(max(seconds, 1))", "-x", "-n", "-J", Nettop.columns]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // An input that stays open and says nothing: see `Nettop.run`.
        let quiet = Pipe()
        process.standardInput = quiet
        lock.lock()
        generation += 1
        let mine = generation
        lock.unlock()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else {
                handle.readabilityHandler = nil
                return
            }
            self.feed(data, generation: mine)
        }
        do { try process.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return false
        }
        lock.lock()
        self.process = process
        input = quiet
        _interval = max(seconds, 1)
        lock.unlock()
        return true
    }

    func stop() {
        lock.lock()
        let old = process
        process = nil
        input = nil
        generation += 1
        buffer = Data()
        latest = nil
        _interval = 0
        lock.unlock()
        if let old, old.isRunning { old.terminate() }
    }

    /// The newest whole sample that has not been handed over yet, or nil.
    func take() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let text = latest
        latest = nil
        return text
    }

    /// Takes in what the tool printed. Internal so that the checks can feed it pieces of their own.
    func feed(_ data: Data, generation mine: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let mine, mine != generation { return }
        // A heading may lie across two pieces: look again from a little before the join.
        var search = max(buffer.count - Self.mark.count, 0)
        buffer.append(data)
        while search < buffer.count, let found = buffer.range(of: Self.mark, in: search..<buffer.count) {
            // Only what follows a heading is a sample; anything before the first one is dropped.
            if found.lowerBound > 0, buffer.starts(with: Self.mark) {
                latest = String(decoding: buffer[..<found.lowerBound], as: UTF8.self)
            }
            buffer = Data(buffer[found.lowerBound...])
            search = Self.mark.count
        }
        if !buffer.starts(with: Self.mark), buffer.count > Self.mark.count { buffer = Data(buffer.suffix(Self.mark.count)) }
        if buffer.count > 8_000_000 { buffer = Data() }
    }
}
