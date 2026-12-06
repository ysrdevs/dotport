import AppKit
import Darwin

/// Checks against this Mac itself: that macOS really hands over what the app is built on.
///
/// It reads the real connections of this Mac, so it prints no name and no address: only how many, and
/// totals. The only traffic it makes is between two sockets of its own inside this Mac, to see its own bytes
/// counted. Run it as `DOTPORT_HOME=<scratch> Dotport --self-test real --real-network`.
@MainActor
enum RealSelfTest {
    static func run() async -> Int {
        guard CommandLine.arguments.contains("--real-network") else {
            print("Add --real-network: this check reads this Mac's own connections. It prints only how many.")
            return 1
        }
        await live()
        others()
        await stream()
        links()
        identity()
        await together()
        return SelfTest.finish()
    }

    private static func check(_ ok: Bool, _ what: String) { SelfTest.check(ok, what) }

    /// One look through the reader, or nil when macOS did not answer in five seconds.
    private static func look(_ reader: NStatReader) async -> (open: [Flow], closed: [Flow])? {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func first() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if done { return false }
                done = true
                return true
            }
        }
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<(open: [Flow], closed: [Flow])?, Never>) in
            reader.read { open, closed in
                if once.first() { continuation.resume(returning: (open, closed)) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if once.first() { continuation.resume(returning: nil) }
            }
        }
    }

    // MARK: Sockets of the check's own, inside this Mac

    /// A socket that listens on 127.0.0.1, on a port macOS picks.
    private nonisolated static func listener() -> (socket: Int32, port: Int)? {
        let made = socket(AF_INET, SOCK_STREAM, 0)
        guard made >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, listen(made, 4) == 0 else {
            close(made)
            return nil
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(made, $0, &length) } }
        guard named == 0 else {
            close(made)
            return nil
        }
        return (made, Int(UInt16(bigEndian: address.sin_port)))
    }

    private nonisolated static func connect(to port: Int) -> Int32? {
        let made = socket(AF_INET, SOCK_STREAM, 0)
        guard made >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let joined = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard joined == 0 else {
            close(made)
            return nil
        }
        return made
    }

    private nonisolated static func send(_ socket: Int32, _ count: Int) -> Bool {
        let chunk = [UInt8](repeating: 0x5A, count: 16_384)
        var left = count
        while left > 0 {
            let wrote = chunk.withUnsafeBytes { write(socket, $0.baseAddress, min(left, $0.count)) }
            if wrote <= 0 { return false }
            left -= wrote
        }
        return true
    }

    private nonisolated static func receive(_ socket: Int32, _ count: Int) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var left = count
        while left > 0 {
            let got = buffer.withUnsafeMutableBytes { read(socket, $0.baseAddress, min(left, $0.count)) }
            if got <= 0 { return false }
            left -= got
        }
        return true
    }

    /// Sends `out` bytes to the listener and gets `back` bytes from it. Returns the two connected sockets,
    /// still open: the one that connected and the one the listener accepted.
    private static func exchange(_ listening: Int32, port: Int, out: Int, back: Int) async -> (client: Int32, server: Int32)? {
        await withCheckedContinuation { (continuation: CheckedContinuation<(client: Int32, server: Int32)?, Never>) in
            DispatchQueue.global().async {
                final class Held: @unchecked Sendable { var server: Int32 = -1; var ok = false }
                let held = Held()
                let serving = DispatchGroup()
                serving.enter()
                DispatchQueue.global().async {
                    held.server = accept(listening, nil, nil)
                    held.ok = held.server >= 0 && receive(held.server, out) && send(held.server, back)
                    serving.leave()
                }
                guard let client = connect(to: port) else {
                    continuation.resume(returning: nil)
                    return
                }
                let sent = send(client, out) && receive(client, back)
                serving.wait()
                continuation.resume(returning: sent && held.ok ? (client, held.server) : nil)
            }
        }
    }

    // MARK: What macOS tells as it happens

    private static func live() async {
        check(NStatReader.available, "live: this Mac has the network statistics the app reads")
        let reader = NStatReader()
        guard reader.start() else {
            check(false, "live: macOS starts handing over connections")
            return
        }
        defer { reader.stop() }
        check(true, "live: macOS starts handing over connections")
        _ = await look(reader)
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard let first = await look(reader) else {
            check(false, "live: macOS answers when asked what is open")
            return
        }
        let pids = Set(first.open.map(\.pid))
        print("     \(first.open.count) connections and sockets of this account, from \(pids.count) processes; \(first.open.filter(\.loopback).count) inside this Mac, \(first.open.filter(\.isListening).count) listening")
        check(!first.open.isEmpty, "live: macOS answers when asked what is open")
        let me = getuid()
        let foreign = pids.filter { pid in SystemFacts.uid(pid).map { $0 != me } ?? false }.count
        check(foreign == 0, "live: everything handed over belongs to this account, as expected of an ordinary app (\(foreign) do not)")
        check(first.open.allSatisfy { $0.remote.isEmpty || Address.isAddress($0.remote) }, "live: every far end is an address in numbers; macOS gives no names")
        let mine = first.open.filter { $0.pid == getpid() && !$0.loopback }
        check(mine.isEmpty, "live: Dotport itself has no connection that leaves this Mac (\(mine.count))")

        // The speed of one look.
        let started = ProcessInfo.processInfo.systemUptime
        for _ in 0..<10 { _ = await look(reader) }
        let each = (ProcessInfo.processInfo.systemUptime - started) / 10 * 1000
        print("     one look takes \(String(format: "%.1f", each)) ms")
        check(each < 100, "live: a look is quick enough to take every second")

        // The check's own bytes, between two sockets of its own inside this Mac.
        guard let waiting = listener() else {
            check(false, "live: the check can open a socket of its own inside this Mac")
            return
        }
        defer { close(waiting.socket) }
        let out = 300_000, back = 150_000
        guard let pair = await exchange(waiting.socket, port: waiting.port, out: out, back: back) else {
            check(false, "live: the check sends itself \(out) bytes and gets \(back) back")
            return
        }
        check(true, "live: the check sends itself \(out) bytes and gets \(back) back")
        try? await Task.sleep(nanoseconds: 200_000_000)
        let now = await look(reader)
        let own = (now?.open ?? []).filter { $0.pid == getpid() }
        let client = own.first { $0.remotePort == waiting.port && !$0.isListening }
        let server = own.first { $0.localPort == waiting.port && !$0.isListening && $0.remotePort != 0 }
        let listening = own.first { $0.localPort == waiting.port && $0.isListening }
        check(client != nil && server != nil, "live: both ends of the check's connection are handed over, under this process")
        print("     the end that connected: \(client?.sent ?? 0) sent, \(client?.received ?? 0) received; the end that accepted: \(server?.sent ?? 0) sent, \(server?.received ?? 0) received")
        check(client?.sent == UInt64(out) && client?.received == UInt64(back), "live: the end that connected is counted to the byte")
        check(server?.received == UInt64(out) && server?.sent == UInt64(back), "live: so is the end that accepted")
        check(client?.loopback == true && server?.loopback == true && client?.remote == "127.0.0.1" && client?.state == .open, "live: the connection is known to run inside this Mac, and to be open")
        check(listening != nil && listening?.remote == "", "live: the socket that listens is handed over as one that listens")

        // A connection that opens and closes between two looks.
        _ = await look(reader)
        let brief = 50_000
        guard let quick = await exchange(waiting.socket, port: waiting.port, out: brief, back: 0) else {
            check(false, "live: the check makes a second, short connection")
            return
        }
        close(quick.client)
        close(quick.server)
        var closed: [Flow] = []
        let end = Date().addingTimeInterval(6)
        while Date() < end {
            try? await Task.sleep(nanoseconds: 250_000_000)
            closed += (await look(reader))?.closed.filter { $0.pid == getpid() } ?? []
            if closed.contains(where: { $0.remotePort == waiting.port }) && closed.contains(where: { $0.localPort == waiting.port }) { break }
        }
        let gone = closed.first { $0.remotePort == waiting.port }
        let accepted = closed.first { $0.localPort == waiting.port && $0.remotePort != 0 }
        print("     a connection closed between two looks: \(gone?.sent ?? 0) sent, the other end \(accepted?.received ?? 0) received")
        check(gone?.sent == UInt64(brief) && accepted?.received == UInt64(brief), "live: a connection that opens and closes between two looks is still counted to the byte")

        close(pair.client)
        close(pair.server)
        var last: [Flow] = []
        let until = Date().addingTimeInterval(6)
        while Date() < until {
            try? await Task.sleep(nanoseconds: 250_000_000)
            last += (await look(reader))?.closed.filter { $0.pid == getpid() } ?? []
            if last.contains(where: { $0.remotePort == waiting.port }) { break }
        }
        check(last.first { $0.remotePort == waiting.port }?.sent == UInt64(out), "live: a connection that closes takes its totals with it into the list of the closed")

        // The same through the model: what the app would have shown, had it not left loopback out.
        let watch = Watch(history: History(url: nil))
        watch.identify = { _ in AppIdentity(key: "check", name: "check", path: nil) }
        var probe = Flow(id: "x", pid: getpid(), process: "check", transport: .tcp, localPort: 1, remote: "192.0.2.1", remotePort: 443, received: 0, sent: 0)
        watch.ingest(Reading(time: 0, flows: [probe]), at: Date())
        probe.received = client?.received ?? 0
        probe.sent = client?.sent ?? 0
        watch.ingest(Reading(time: 1, flows: [probe]), at: Date())
        check(watch.apps["check"]?.session == Pair(down: UInt64(back), up: UInt64(out)), "live: those figures, given to the model, come out as the app's totals")
    }

    // MARK: nettop

    private static func others() {
        let started = ProcessInfo.processInfo.systemUptime
        guard let text = Nettop.run() else {
            check(false, "nettop: it runs and prints")
            return
        }
        let took = (ProcessInfo.processInfo.systemUptime - started) * 1000
        check(true, "nettop: it runs and prints")
        let flows = Nettop.parse(text)
        let pids = Set(flows.map(\.pid))
        let me = getuid()
        let foreign = pids.filter { pid in SystemFacts.uid(pid).map { $0 != me } ?? false }
        print("     \(flows.count) sockets from \(pids.count) processes, \(foreign.count) of them not this account's; one run takes \(Int(took)) ms")
        check(!flows.isEmpty && pids.count > 1, "nettop: what it prints is read as sockets and their processes")
        check(!foreign.isEmpty, "nettop: it shows processes of macOS and other accounts, which macOS does not hand an app itself")
        check(flows.allSatisfy { $0.remote.isEmpty || Address.isAddress($0.remote) }, "nettop: every far end it gives is an address in numbers")
        check(flows.allSatisfy { !$0.process.isEmpty && $0.localPort >= 0 && $0.localPort < 65_536 && $0.remotePort < 65_536 }, "nettop: every socket has a program and ports that are ports")
        let lines = text.split(separator: "\n").count
        let rows = text.split(separator: "\n").filter { Nettop.socket(String($0.split(separator: ",", omittingEmptySubsequences: false).first ?? "")) != nil }.count
        check(rows >= flows.count && rows - flows.count < rows / 2 && lines > rows, "nettop: every socket line printed is read, \(rows) lines as \(flows.count) sockets")
        check(took < 900, "nettop: a run is quick enough to do every second while the window is open")
        check(Set(flows.map(\.id)).count == flows.count, "nettop: every socket has a name of its own")
    }

    /// The same tool left running, as the app uses it.
    private static func stream() async {
        let stream = NettopStream()
        guard stream.start(every: 1) else {
            check(false, "nettop: it can be left running")
            return
        }
        check(stream.interval == 1, "nettop: it can be left running")
        var samples: [[Flow]] = []
        let started = ProcessInfo.processInfo.systemUptime
        var first = 0.0
        _ = await CoreSelfTest.wait(8) {
            if let text = stream.take() {
                if samples.isEmpty { first = ProcessInfo.processInfo.systemUptime - started }
                samples.append(Nettop.parse(text))
            }
            return samples.count >= 3
        }
        stream.stop()
        print("     left running: \(samples.count) samples of \(samples.map(\.count)) sockets, the first whole after \(String(format: "%.1f", first)) s")
        check(samples.count >= 3 && samples.allSatisfy { $0.count > 10 }, "nettop: left running, it gives a whole sample every second")
        if samples.count >= 2 {
            let before = Dictionary(samples[0].map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let shared = samples[samples.count - 1].filter { before[$0.id] != nil }
            let back = shared.filter { $0.received < before[$0.id]!.received || $0.sent < before[$0.id]!.sent }.count
            check(shared.count > 10 && back == 0, "nettop: its figures are totals that only grow, \(shared.count) sockets compared")
        }
        let stopped = await CoreSelfTest.wait(3) { stream.interval == 0 }
        check(stopped && stream.take() == nil, "nettop: and it stops when told to")
    }

    // MARK: The interfaces

    private static func links() {
        let now = LinkCounter.read()
        print("     \(now.count) interfaces counted")
        check(!now.isEmpty, "link: the Mac's interfaces give their counters")
        let counter = LinkCounter()
        check(counter.advance(now) == LinkTotals(), "link: the first look counts nothing")
        let next = counter.advance(LinkCounter.read())
        check(next.received < 1_000_000_000 && next.sent < 1_000_000_000, "link: the next look counts only what went by in between")
    }

    // MARK: Whose a process is

    private static func identity() {
        let own = SystemFacts.identity(pid: getpid(), name: "Dotport", assumeOwn: true)
        check(own.key == App.bundleID && own.name == App.name && own.system == false && own.path?.hasSuffix("Dotport.app") == true, "owner: Dotport is recognised as itself, an app of the user's")
        let first = SystemFacts.identity(pid: 1, name: "launchd", assumeOwn: false)
        check(first.system && first.name == "launchd", "owner: the first process of macOS is listed apart")
        check(SystemFacts.uid(getpid()) == getuid() && SystemFacts.uid(1) == 0, "owner: the account a process runs as can be read")
        let gone = SystemFacts.identity(pid: 99_999_999, name: "gone", assumeOwn: true)
        check(gone.key == "program:gone" && !gone.system, "owner: a process that is not there is listed by the name it was given")
    }

    // MARK: All of it together

    private static func together() async {
        let source = SystemSource()
        let watch = Watch(history: History(url: nil))
        var readings: [Reading] = []
        source.start { reading in
            readings.append(reading)
            watch.ingest(reading, at: Date())
        }
        let came = await CoreSelfTest.wait(14) { readings.count >= 9 }
        source.stop()
        check(came, "together: this Mac is read once a second")
        guard readings.count >= 9 else { return }
        let times = readings.map(\.time)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        print("     \(readings.count) looks, \(String(format: "%.2f", gaps.min() ?? 0)) to \(String(format: "%.2f", gaps.max() ?? 0)) s apart")
        check(gaps.allSatisfy { $0 > 0.5 && $0 < 2.5 }, "together: the looks are about a second apart")
        check(readings.allSatisfy { $0.link != nil }, "together: every look has the interfaces' totals")
        let sampled = readings.filter(\.sampledOthers).count
        print("     nettop gave a sample at \(sampled) of \(readings.count) looks")
        check(sampled >= readings.count - 3, "together: nettop gives a sample every second once it has started")
        let last = readings.last { $0.sampledOthers } ?? readings[readings.count - 1]
        let own = last.flows.filter { !$0.sampled }, theirs = last.flows.filter(\.sampled)
        check(!own.isEmpty && !theirs.isEmpty && Set(own.map(\.pid)).isDisjoint(with: Set(theirs.map(\.pid))), "together: no process is read both ways")
        let apps = watch.apps.values
        let user = apps.filter { !$0.identity.system }.count, system = apps.filter { $0.identity.system }.count
        print("     \(apps.count) apps and services with something open: \(user) of the user's, \(system) of macOS or other accounts; \(watch.counts.connections) connections")
        check(user > 0 && system > 0, "together: the model sorts what it reads into the user's apps and macOS's own")
        check(apps.allSatisfy { !$0.identity.name.isEmpty && !$0.identity.key.isEmpty }, "together: every one of them has a name")
        check(apps.allSatisfy { $0.flows.allSatisfy { !$0.loopback } }, "together: nothing that runs inside this Mac is listed")
        check(watch.mac.down.isFinite && watch.mac.up.isFinite && watch.mac.down < 2_000_000_000 && watch.macTrace.samples.count == readings.count - 1, "together: the Mac has a rate for every second")
        check(watch.reads == Watch.Reads(), "together: the model is free of what this check noted")
        check(Watch.shared.reads == Watch.Reads(live: true, others: true), "together: the app knows it can read both ways on this Mac")
        check(apps.allSatisfy { $0.rate.down.isFinite && $0.rate.down >= 0 && $0.rate.up >= 0 }, "together: no app has a rate that is not a number")
    }
}
