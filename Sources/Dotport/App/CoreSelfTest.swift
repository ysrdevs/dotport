import AppKit

/// Checks of everything that needs nothing from this Mac's network: reading what macOS and nettop hand over,
/// deciding whose a connection is, the counting, the history, the words, and the window on a made-up Mac.
@MainActor
enum CoreSelfTest {
    static func run() async -> Int {
        addresses()
        ports()
        nettop()
        described()
        owners()
        links()
        amounts()
        history()
        files()
        counting()
        sampling()
        incoming()
        wholeMac()
        lists()
        words()
        charts()
        madeUp()
        await window()
        return SelfTest.finish()
    }

    private static func check(_ ok: Bool, _ what: String) { SelfTest.check(ok, what) }

    static func wait(_ seconds: Double = 5, until done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    // MARK: What the checks are made of

    /// A socket address the way the kernel lays one out: length, family, port, then the address.
    static func socket4(_ address: [UInt8], _ port: UInt16) -> Data {
        Data([16, UInt8(AF_INET), UInt8(port >> 8), UInt8(port & 0xff)] + address + [UInt8](repeating: 0, count: 8))
    }

    static func socket6(_ address: [UInt8], _ port: UInt16) -> Data {
        Data([28, UInt8(AF_INET6), UInt8(port >> 8), UInt8(port & 0xff), 0, 0, 0, 0] + address + [0, 0, 0, 0])
    }

    static func bytes6(_ text: String) -> [UInt8] { Address.parts6(text) ?? [] }

    static func flow(_ id: String, pid: pid_t = 100, _ received: UInt64, _ sent: UInt64, remote: String = "198.51.100.9", port: Int = 443,
                     local: Int = 50_000, transport: Transport = .tcp, state: Flow.State = .open, sampled: Bool = false, loopback: Bool = false,
                     process: String = "alpha") -> Flow {
        var flow = Flow(id: id, pid: pid, process: process, transport: transport, localPort: local, remote: remote, remotePort: port, received: received, sent: sent)
        flow.state = transport == .tcp ? state : .none
        flow.sampled = sampled
        flow.loopback = loopback
        return flow
    }

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// Noon on a Wednesday, 3 June 2026, in UTC.
    static let noon = Date(timeIntervalSince1970: 1_780_488_000)

    /// A model of its own, with a history kept in memory, that says every process is its own app.
    static func model() -> Watch {
        let watch = Watch(history: History(url: nil, calendar: utc))
        watch.identify = { flow in AppIdentity(key: "app.\(flow.pid)", name: "App \(flow.pid)", path: nil, system: flow.sampled) }
        return watch
    }

    static func reading(_ time: TimeInterval, _ flows: [Flow], ended: [Flow] = [], link: LinkTotals? = nil, others: Bool = false) -> Reading {
        var reading = Reading(time: time)
        reading.flows = flows
        reading.ended = ended
        reading.link = link
        reading.sampledOthers = others
        return reading
    }

    // MARK: Addresses

    private static func addresses() {
        let four = Address.read(socket4([198, 51, 100, 9], 443))
        check(four?.address == "198.51.100.9" && four?.port == 443, "an IPv4 socket address is read with its port")
        let six = Address.read(socket6(bytes6("2001:db8:4c2::1f"), 8443))
        check(six?.address == "2001:db8:4c2::1f" && six?.port == 8443, "an IPv6 socket address is read with its port")
        let mapped = Address.read(socket6(bytes6("::ffff:192.0.2.7"), 80))
        check(mapped?.address == "192.0.2.7" && mapped?.port == 80, "an IPv4 address carried inside an IPv6 one is given as the IPv4 address")
        var scoped = bytes6("fe80::1c2b:3aff:fe4d:5e6f")
        scoped[3] = 14
        check(Address.read(socket6(scoped, 5353))?.address == "fe80::1c2b:3aff:fe4d:5e6f", "a link-local address loses the interface number the kernel keeps in it")
        check(Address.read(socket4([0, 0, 0, 0], 0))?.address == "" && Address.read(socket6([UInt8](repeating: 0, count: 16), 22))?.address == "", "no address is an empty one, not zeros")
        check(Address.read(Data([1, 2, 3])) == nil && Address.read(Data([16, 1] + [UInt8](repeating: 0, count: 14))) == nil, "what is not a socket address is not read")
        check(Address.read(Data([28, UInt8(AF_INET6)] + [UInt8](repeating: 0, count: 14))) == nil, "an IPv6 address cut short is not read")

        let kinds: [(String, AddressKind)] = [
            ("127.0.0.1", .loopback), ("::1", .loopback), ("10.0.0.4", .local), ("172.16.9.1", .local), ("172.32.0.1", .internet),
            ("192.168.1.20", .local), ("169.254.3.3", .local), ("100.64.0.9", .shared), ("100.128.0.1", .internet), ("224.0.0.251", .multicast),
            ("255.255.255.255", .multicast), ("0.0.0.0", .none), ("", .none), ("*", .none), ("198.51.100.9", .internet),
            ("fe80::1", .local), ("fe80::1%en0", .local), ("fd00::5", .local), ("ff02::fb", .multicast), ("2001:db8::1", .internet), ("::", .none),
        ]
        let wrong = kinds.filter { Address.kind($0.0) != $0.1 }.map(\.0)
        check(wrong.isEmpty, "every kind of address is told apart from the address alone\(wrong.isEmpty ? "" : ": not " + wrong.joined(separator: ", "))")
        check(Address.isAddress("192.0.2.1") && Address.isAddress("2001:db8::1") && !Address.isAddress("example.com") && !Address.isAddress("1.2.3") && !Address.isAddress("1.2.3.999"), "an address is told from a name")
        check(Address.withPort("192.0.2.1", 443) == "192.0.2.1:443" && Address.withPort("2001:db8::1", 443) == "[2001:db8::1]:443" && Address.withPort("", 22) == "port 22" && Address.withPort("192.0.2.1", 0) == "192.0.2.1", "an address is written with its port the way each kind is")
        check(AddressKind.local.words == "Local network" && AddressKind.loopback.words == "This Mac", "each kind of address has plain words")
    }

    private static func ports() {
        check(Ports.name(443, .tcp) == "HTTPS" && Ports.name(443, .udp) == "QUIC", "port 443 is HTTPS over TCP and QUIC over UDP")
        check(Ports.name(53, .udp) == "DNS" && Ports.name(22, .tcp) == "SSH" && Ports.name(5353, .udp) == "Bonjour" && Ports.name(993, .tcp) == "IMAP", "well-known ports have their names")
        check(Ports.name(49_152, .tcp) == nil && Ports.name(0, .udp) == nil, "a port nobody agreed on has no name")
        check(Say.service(port: 443, transport: .tcp) == "HTTPS · port 443 · TCP" && Say.service(port: 61_000, transport: .udp) == "port 61000 · UDP" && Say.service(port: 0, transport: .tcp) == "TCP", "a port is put in words with what it usually carries")
    }

    // MARK: nettop

    static let printed = """
    ,interface,state,bytes_in,bytes_out,
    mDNSResponder.412,,,1200,2400,
    udp4 *:5353<->*:*,en0,,1200,2400,
    udp6 *.5353<->*.*,,,0,0,
    Safari Networki.5120,,,5010,720,
    tcp4 192.168.1.20:52100<->198.51.100.9:443,en0,Established,5000,700,
    tcp6 2001:db8::5.52101<->2001:db8:4c2::1f.443,en0,Established,10,20,
    tcp6 fe80::1%en0.50000<->fe80::2%en0.8770,en0,SynSent,0,0,
    cupsd.388,,,0,0,
    tcp4 127.0.0.1:631<->*:*,lo0,Listen,0,0,
    tcp6 ::1.631<->*.*,lo0,Listen,0,0,
    com.example.app.v2.77,,,9,8,
    tcp4 192.168.1.20:52200<->203.0.113.4:8443,en0,FinWait1,9,8,
    kernel_task.0,,,50,60,
    """

    private static func nettop() {
        let flows = Nettop.parse(printed)
        check(flows.count == 8, "nettop: every socket of every program is read, \(flows.count) of 8")
        check(flows.allSatisfy(\.sampled), "nettop: what it gives is marked as read by looking, not as it happens")
        let first = flows.first
        check(first?.pid == 412 && first?.process == "mDNSResponder" && first?.transport == .udp && first?.localPort == 5353 && first?.remote == "" && first?.received == 1200 && first?.sent == 2400,
              "nettop: a socket with no far end has its own port and its bytes")
        let web = flows.first { $0.remote == "198.51.100.9" }
        check(web?.pid == 5120 && web?.process == "Safari Networki" && web?.remotePort == 443 && web?.localPort == 52_100 && web?.state == .open && web?.loopback == false, "nettop: a program's name may hold spaces, and the number after its last dot is the process")
        let six = flows.first { $0.remote == "2001:db8:4c2::1f" }
        check(six?.remotePort == 443 && six?.localPort == 52_101 && six?.transport == .tcp, "nettop: IPv6 puts the port after a dot")
        let scoped = flows.first { $0.remote == "fe80::2" }
        check(scoped?.remotePort == 8770 && scoped?.state == .connecting, "nettop: the interface after a % is left off the address")
        let listeners = flows.filter(\.isListening)
        check(listeners.count == 2 && listeners.allSatisfy { $0.loopback && $0.pid == 388 && $0.localPort == 631 }, "nettop: a socket that listens on this Mac only is loopback")
        let dotted = flows.first { $0.pid == 77 }
        check(dotted?.process == "com.example.app.v2" && dotted?.state == .closing && dotted?.remotePort == 8443, "nettop: a program's name may hold dots")
        check(Set(flows.map(\.id)).count == flows.count, "nettop: every socket has a name of its own to be known by next time")
        check(Nettop.parse("").isEmpty && Nettop.parse("nonsense\n,,,\n").isEmpty, "nettop: nothing printed is nothing read")
        check(Nettop.parse("tcp4 192.0.2.1:1<->192.0.2.2:2,en0,Established,5,5,").isEmpty, "nettop: a socket with no program before it is left out")
        check(Nettop.socket("tcp4 192.0.2.7:52100<->198.51.100.9:443") == Nettop.Socket(transport: .tcp, local: "192.0.2.7", localPort: 52_100, remote: "198.51.100.9", remotePort: 443), "nettop: a socket is taken apart into its two ends")
        check(Nettop.socket("udp6 *.5353<->*.*") == Nettop.Socket(transport: .udp, local: "", localPort: 5353, remote: "", remotePort: 0), "nettop: a star is no address and no port")
        check(Nettop.socket("Safari.512") == nil && Nettop.socket("icmp4 192.0.2.1<->192.0.2.2") == nil, "nettop: a line that is no socket is not taken for one")
        let twins = Nettop.parse(",interface,state,bytes_in,bytes_out,\nrapportd.600,,,0,0,\nudp4 *:*<->*:*,en0,,100,10,\nudp4 *:*<->*:*,en0,,5,7,\nother.601,,,0,0,\nudp4 *:*<->*:*,en0,,1,1,\n")
        check(twins.count == 2 && twins[0].received == 105 && twins[0].sent == 17 && twins[1].pid == 601 && twins[1].received == 1, "nettop: sockets of one program that print the same are taken as one, their bytes added up")
        check(Nettop.parse("udp4 *:5353<->*:*,en0,,1200,2400,\nmDNSResponder.412,,,1200,2400,\nudp4 *:5353<->*:*,en0,,1200,2400,").isEmpty, "nettop: a piece with no heading is not read, so a figure is never taken from the wrong column")

        // The tool left running hands its samples over in pieces that end anywhere.
        let stream = NettopStream()
        let one = Nettop.heading + "alpha.10,,,5,5,\ntcp4 192.0.2.1:50000<->198.51.100.9:443,en0,Established,5,5,\n"
        let two = Nettop.heading + "alpha.10,,,9,9,\ntcp4 192.0.2.1:50000<->198.51.100.9:443,en0,Established,9,9,\n"
        let all = Data(("tail of a sample cut off,en0,,1,1,\n" + one + two + one + Nettop.heading).utf8)
        var taken: [String] = []
        var at = 0
        for size in [7, 30, 41, 3, 50, 1, 50, 12, 50, 5] + [Int](repeating: 50, count: 12) where at < all.count {
            stream.feed(all.subdata(in: at..<min(at + size, all.count)))
            at = min(at + size, all.count)
            if let sample = stream.take() { taken.append(sample) }
        }
        check(taken == [one, two, one], "nettop: left running, each sample is taken whole once the next has begun, whatever pieces it comes in: \(taken.count) of 3")
        check(stream.take() == nil && taken.allSatisfy { Nettop.parse($0).count == 1 } && Nettop.parse(taken[1]).first?.received == 9, "nettop: a sample is handed over once, and reads like a single run")
        stream.feed(Data((one + two + Nettop.heading).utf8))
        check(stream.take().map { Nettop.parse($0).first?.received } == .some(9) && stream.take() == nil && stream.interval == 0, "nettop: when two samples come at once, the newer is the one handed over; its totals hold the older's")
        let again = Nettop.parse(printed.replacingOccurrences(of: ",5000,700,", with: ",9000,900,"))
        check(again.first { $0.remote == "198.51.100.9" }?.id == web?.id, "nettop: the same socket is known by the same name the next time")
    }

    // MARK: What macOS says about a connection

    private static func described() {
        let facts: [String: Any] = [
            "processID": NSNumber(value: 812), "processName": "alpha", "provider": "TCP", "TCPState": "Established",
            "localAddress": socket4([192, 168, 1, 20], 52_000), "remoteAddress": socket4([198, 51, 100, 9], 443),
            "rxBytes": NSNumber(value: 1), "txBytes": NSNumber(value: 2),
        ]
        let counts: [String: Any] = ["rxBytes": NSNumber(value: 300_000), "txBytes": NSNumber(value: 4_200)]
        let flow = NStatReader.flow(id: "n1", facts: facts, counts: counts)
        check(flow?.pid == 812 && flow?.process == "alpha" && flow?.transport == .tcp && flow?.remote == "198.51.100.9" && flow?.remotePort == 443 && flow?.localPort == 52_000 && flow?.state == .open,
              "a connection macOS describes is read: whose, where to, and how it stands")
        check(flow?.received == 300_000 && flow?.sent == 4_200, "its bytes come from the counts, not from the description")
        check(flow?.sampled == false && flow?.loopback == false, "it is marked as told about as it happens")
        let bare = NStatReader.flow(id: "n2", facts: facts, counts: nil)
        check(bare?.received == 1 && bare?.sent == 2, "before any counts have come, the description's own are used")
        var udp = facts
        udp["provider"] = "UDP"
        udp["TCPState"] = nil
        udp["remoteAddress"] = socket6(bytes6("2001:db8::9"), 443)
        let datagram = NStatReader.flow(id: "n3", facts: udp, counts: counts)
        check(datagram?.transport == .udp && datagram?.state == Flow.State.none && datagram?.remote == "2001:db8::9", "a UDP socket has no state")
        var inside = facts
        inside["ifLoopback"] = NSNumber(value: true)
        check(NStatReader.flow(id: "n4", facts: inside, counts: counts)?.loopback == true, "a connection macOS says runs inside this Mac is loopback")
        var home = facts
        home["remoteAddress"] = socket4([127, 0, 0, 1], 8080)
        check(NStatReader.flow(id: "n5", facts: home, counts: counts)?.loopback == true, "so is one to 127.0.0.1")
        var listener = facts
        listener["TCPState"] = "Listen"
        listener["remoteAddress"] = socket4([0, 0, 0, 0], 0)
        listener["localAddress"] = socket4([0, 0, 0, 0], 8080)
        let waits = NStatReader.flow(id: "n6", facts: listener, counts: nil)
        check(waits?.isListening == true && waits?.remote == "" && waits?.localPort == 8080 && waits?.loopback == false, "a socket that listens on every address is a listener on the network")
        var nobody = facts
        nobody["processID"] = nil
        check(NStatReader.flow(id: "n7", facts: nobody, counts: counts) == nil && NStatReader.flow(id: "n8", facts: [:], counts: nil) == nil, "a connection with no process is not read")
        check(NStatReader.state("Established") == .open && NStatReader.state("Listen") == .listening && NStatReader.state("SynSent") == .connecting && NStatReader.state("SynReceived") == .connecting
              && NStatReader.state("FinWait1") == .closing && NStatReader.state("TimeWait") == .closing && NStatReader.state("") == Flow.State.none, "every TCP state is one of five")
        check(flow?.kind == .internet && waits?.kind == AddressKind.none, "a connection knows what kind of place its far end is")
    }

    // MARK: Whose a connection is

    private static func owners() {
        let me: uid_t = 501
        let processes: [pid_t: ProcessFacts] = [
            // A browser and the helper inside its own bundle.
            10: ProcessFacts(name: "Browser", path: "/Applications/Browser.app/Contents/MacOS/Browser", responsible: 10, parent: 1, uid: me),
            11: ProcessFacts(name: "Browser Helper", path: "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Browser Helper", responsible: 10, parent: 10, uid: me),
            // The shared helper that loads pages, answerable to whichever app asked.
            20: ProcessFacts(name: "com.apple.WebKit.Networking", path: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking", responsible: 10, parent: 1, uid: me),
            // A program started in a terminal.
            30: ProcessFacts(name: "Terminal", path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", responsible: 30, parent: 1, uid: me),
            31: ProcessFacts(name: "zsh", path: "/bin/zsh", responsible: 30, parent: 30, uid: me),
            32: ProcessFacts(name: "curl", path: "/usr/bin/curl", responsible: 30, parent: 31, uid: me),
            // A program of the user's own, started by nothing that is an app.
            40: ProcessFacts(name: "syncthing", path: "/Users/someone/bin/syncthing", responsible: 40, parent: 1, uid: me),
            // Services of macOS: one the user's, one root's.
            50: ProcessFacts(name: "cloudd", path: "/System/Library/PrivateFrameworks/CloudKitDaemon.framework/Support/cloudd", responsible: 50, parent: 1, uid: me),
            51: ProcessFacts(name: "mDNSResponder", path: "/usr/sbin/mDNSResponder", responsible: nil, parent: 1, uid: 65),
            // Somebody else's app.
            60: ProcessFacts(name: "Other", path: "/Applications/Other.app/Contents/MacOS/Other", responsible: 60, parent: 1, uid: 502),
            // Two that point at each other.
            70: ProcessFacts(name: "ping", path: "/Users/someone/ping", responsible: 71, parent: 71, uid: me),
            71: ProcessFacts(name: "pong", path: "/Users/someone/pong", responsible: 70, parent: 70, uid: me),
            // An app of macOS that is not one the user opens.
            80: ProcessFacts(name: "ControlCenter", path: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", responsible: 80, parent: 1, uid: me),
        ]
        var asked = 0
        func identity(_ pid: pid_t, name: String = "", own: Bool = false, running: @escaping (pid_t) -> AppIdentity? = { _ in nil }) -> AppIdentity {
            Owner.identity(pid: pid, fallbackName: name, me: me, assumeOwn: own, facts: { asked += 1; return processes[$0] }, app: { path in
                AppIdentity(key: "id:" + path, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, path: path)
            }, running: running)
        }
        check(identity(10).key == "id:/Applications/Browser.app" && identity(10).system == false, "owner: an app is itself")
        check(identity(11) == identity(10), "owner: a helper inside an app's bundle belongs to the app, not to the helper app nested in it")
        check(identity(20) == identity(10), "owner: the shared page loader belongs to the app macOS holds answerable for it")
        check(identity(32).name == "Terminal" && identity(32).system == false, "owner: a program started in a terminal belongs to the terminal")
        let bare = identity(40)
        check(bare.key == "program:syncthing" && bare.path == nil && bare.system == false, "owner: a program that belongs to no app is listed by its own name, among the user's")
        let service = identity(50)
        check(service.key == "program:cloudd" && service.system, "owner: a service of macOS is itself, and listed apart")
        check(identity(51).system && identity(51).name == "mDNSResponder", "owner: so is one that runs as another account")
        let theirs = identity(60)
        check(theirs.key == "id:/Applications/Other.app" && theirs.system, "owner: another account's app keeps its name and is listed apart")
        asked = 0
        let lost = identity(70)
        check(lost.key == "program:ping" && asked < 40, "owner: two processes that point at each other do not hang the search")
        check(identity(80).system && identity(80).name == "ControlCenter", "owner: an app that is part of macOS and not one the user opens is listed apart")
        let gone = identity(999, name: "vanished", own: true)
        check(gone.key == "program:vanished" && gone.system == false, "owner: a process that has gone, known to be the user's, is still listed by the name macOS gave")
        check(identity(999, name: "vanished").system, "owner: one that has gone and was only seen through nettop is listed apart")
        check(identity(998).key == "process:998" && identity(998).system, "owner: with no name at all, the process number is what is left")
        let named = identity(40) { _ in AppIdentity(key: "org.example.sync", name: "Sync", path: "/Users/someone/Sync") }
        check(named.key == "org.example.sync" && named.name == "Sync" && named.system == false, "owner: an app macOS shows under a name is taken by that name, whatever its folder is called")
        check(Owner.outermostApp(in: "/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B") == "/Applications/A.app" && Owner.outermostApp(in: "/usr/bin/curl") == nil, "owner: the outermost bundle is the app")
        check(Owner.isSystem(path: "/usr/libexec/trustd") && Owner.isSystem(path: "/System/Library/CoreServices/ControlCenter.app/") && !Owner.isSystem(path: "/System/Applications/Mail.app/")
              && !Owner.isSystem(path: "/System/Library/CoreServices/Finder.app/") && !Owner.isSystem(path: "/Applications/Browser.app/") && !Owner.isSystem(path: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/"),
              "owner: what is part of macOS is told from the apps that come with it")
        check(Owner.knownServices["mDNSResponder"] != nil && Owner.knownServices.values.allSatisfy { !$0.isEmpty && !$0.hasSuffix(".") }, "owner: the services macOS is known to run have a few plain words each")
    }

    // MARK: The interfaces' counters

    private static func links() {
        let counter = LinkCounter()
        check(counter.advance(["en0": (1000, 500)]) == LinkTotals(), "link: what an interface carried before the first look is not counted")
        check(counter.advance(["en0": (4000, 700)]) == LinkTotals(received: 3000, sent: 200), "link: the step between two looks is")
        let wrapped = counter.advance(["en0": (UInt32.max - 99, 700)])
        let before = wrapped
        let after = counter.advance(["en0": (400, 800)])
        check(after.received - before.received == 500 && after.sent - before.sent == 100, "link: a counter that starts over at 4 GB still gives the right step")
        let joined = counter.advance(["en0": (400, 800), "en5": (9_000_000, 9_000_000)])
        check(joined == after, "link: an interface that appears adds nothing the first time it is seen")
        let both = counter.advance(["en0": (500, 800), "en5": (9_000_100, 9_000_010)])
        check(both.received - joined.received == 200 && both.sent - joined.sent == 10, "link: interfaces are added up")
        _ = counter.advance(["en0": (600, 800)])
        let back = counter.advance(["en0": (600, 800), "en5": (50, 50)])
        check(back.received - both.received == 100, "link: an interface that went away and came back starts afresh")
        check(LinkCounter.counts("en0") && LinkCounter.counts("pdp_ip0") && LinkCounter.counts("awdl0") && !LinkCounter.counts("lo0") && !LinkCounter.counts("utun3") && !LinkCounter.counts("bridge0"), "link: loopback, tunnels and bridges are left out")
    }

    // MARK: Amounts in words

    private static func amounts() {
        check(Amount.bytes(0) == "0 B" && Amount.bytes(999) == "999 B" && Amount.bytes(1000) == "1 KB" && Amount.bytes(637_400) == "637 KB", "amount: bytes and kilobytes are whole numbers")
        check(Amount.bytes(1_400_000) == "1.4 MB" && Amount.bytes(99_940_000) == "99.9 MB" && Amount.bytes(99_960_000) == "100 MB" && Amount.bytes(1_000_000_000) == "1.0 GB" && Amount.bytes(999_600_000) == "1.0 GB", "amount: from a megabyte on there is one place after the point, until there are three digits")
        check(Amount.bytes(23_300_000_000) == "23.3 GB" && Amount.bytes(5_000_000_000_000) == "5.0 TB" && Amount.bytes(9_000_000_000_000_000) == "9000 TB", "amount: it goes up to terabytes and stays there")
        check(Amount.rate(0) == "0 KB/s" && Amount.rate(49) == "0 KB/s" && Amount.rate(300) == "0.3 KB/s" && Amount.rate(9_400) == "9 KB/s" && Amount.rate(9_500_000) == "9.5 MB/s" && Amount.rate(1_260_000_000) == "1.3 GB/s", "amount: a rate under a kilobyte a second is still given in kilobytes")
        check(Amount.short(0) == "0K" && Amount.short(400) == "0.4K" && Amount.short(637_000) == "637K" && Amount.short(9_500_000) == "9.5M" && Amount.short(13_700_000) == "13.7M" && Amount.short(120_000_000) == "120M", "amount: a rate for the menu bar is short")
        check((0...2_000_000_000).lazy.filter { $0 % 7_919_993 == 0 }.allSatisfy { Amount.short(Double($0)).count <= 5 }, "amount: and never longer than five characters")
        check(Amount.count(1, "connection") == "1 connection" && Amount.count(0, "app") == "0 apps" && Amount.count(2, "address", "addresses") == "2 addresses", "amount: one of a thing is not many")
        check(Say.both(Pair(down: 1_200_000, up: 30_000)) == "↓ 1.2 MB  ↑ 30 KB" && Say.both(Rate(down: 2_000, up: 0)) == "↓ 2 KB/s  ↑ 0 KB/s", "amount: both ways are said with their arrows")
    }

    // MARK: History

    private static func history() {
        let calendar = utc
        let history = History(url: nil, calendar: calendar)
        let alpha = AppIdentity(key: "org.example.alpha", name: "Alpha", path: "/Applications/Alpha.app")
        let beta = AppIdentity(key: "program:beta", name: "beta", path: nil, system: true)
        let there = Place(address: "198.51.100.9", port: 443, transport: .tcp)
        let elsewhere = Place(address: "2001:db8::7", port: 443, transport: .udp)
        check(history.isEmpty && history.total(nil, .today, now: noon).isZero, "history: a new one is empty")
        history.add(alpha, place: there, Pair(down: 1000, up: 100), at: noon)
        history.add(alpha, place: there, Pair(down: 500, up: 50), at: noon.addingTimeInterval(600))
        history.add(alpha, place: elsewhere, Pair(down: 20, up: 2), at: noon.addingTimeInterval(-3 * 3600))
        history.add(beta, place: nil, Pair(down: 7, up: 70), at: noon.addingTimeInterval(-30 * 60))
        history.add(alpha, place: there, Pair(), at: noon)
        let today = history.bars(alpha.key, .today, now: noon)
        check(today.count == 24 && today[12] == Pair(down: 1500, up: 150) && today[9] == Pair(down: 20, up: 2) && today.reduce(Pair(), +) == Pair(down: 1520, up: 152), "history: today is twenty-four hours, each with what the app carried in it")
        let all = history.bars(nil, .today, now: noon)
        check(all[11] == Pair(down: 7, up: 70) && all.reduce(Pair(), +) == Pair(down: 1527, up: 222), "history: every app added up is the Mac")
        check(history.total(alpha.key, .today, now: noon) == Pair(down: 1520, up: 152) && history.totals(.today, now: noon)[beta.key] == Pair(down: 7, up: 70), "history: totals are the bars added up")
        // Yesterday, six days ago, and seven days ago.
        history.add(alpha, place: elsewhere, Pair(down: 300, up: 3), at: noon.addingTimeInterval(-86_400))
        history.add(alpha, place: there, Pair(down: 40, up: 4), at: noon.addingTimeInterval(-6 * 86_400))
        history.add(alpha, place: there, Pair(down: 9999, up: 9999), at: noon.addingTimeInterval(-7 * 86_400))
        let week = history.bars(alpha.key, .week, now: noon)
        check(week.count == 7 && week[6] == Pair(down: 1520, up: 152) && week[5] == Pair(down: 300, up: 3) && week[0] == Pair(down: 40, up: 4), "history: a week is seven days ending today")
        check(history.total(alpha.key, .week, now: noon) == Pair(down: 1860, up: 159) && history.total(alpha.key, .today, now: noon) == Pair(down: 1520, up: 152), "history: the day before the week is outside it, and yesterday outside today")
        check(history.totals(.week, now: noon)[alpha.key] == Pair(down: 1860, up: 159), "history: the list's totals agree with the chart's")
        let places = history.places(alpha.key, .week, now: noon)
        check(places.count == 2 && places[0].place == there && places[0].bytes == Pair(down: 1540, up: 154) && places[1].place == elsewhere && places[1].bytes == Pair(down: 320, up: 5), "history: where an app's traffic went is added up over the days, the most first")
        check(history.places(alpha.key, .today, now: noon).map(\.bytes.total) == [1650, 22] && history.places(beta.key, .week, now: noon).isEmpty, "history: places follow the range, and bytes with no place have none")
        check(history.labels(.today, now: noon).map(\.text) == ["00", "06", "12", "18"] && history.labels(.week, now: noon).map(\.text) == ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"], "history: the bars are labelled by hour and by weekday")
        check(history.apps[alpha.key] == History.AppNote(name: "Alpha", path: "/Applications/Alpha.app", system: false) && history.apps[beta.key]?.system == true, "history: each app's name and place are kept with its figures")

        // The day turns: yesterday's hours are no longer today's.
        let tomorrow = noon.addingTimeInterval(86_400)
        check(history.total(alpha.key, .today, now: tomorrow).isZero && history.bars(alpha.key, .week, now: tomorrow)[5] == Pair(down: 1520, up: 152), "history: after midnight today starts empty and yesterday is a bar of the week")

        // Eight days are kept.
        history.add(beta, place: nil, Pair(down: 1, up: 1), at: noon.addingTimeInterval(-8 * 86_400))
        history.trim(now: noon)
        check(history.total(alpha.key, .week, now: noon.addingTimeInterval(-86_400)).down == 9999 + 300 + 40 && history.bars(beta.key, .week, now: noon.addingTimeInterval(-8 * 86_400))[6].isZero, "history: eight days are kept and the ninth is let go")
        history.trim(now: noon.addingTimeInterval(9 * 86_400))
        check(history.isEmpty && history.apps.isEmpty, "history: when all of it is old, nothing is left, not even the apps' names")

        // More places than are kept for one app and day.
        let crowded = History(url: nil, calendar: calendar)
        for index in 0..<(History.mostPlaces + 25) {
            crowded.add(alpha, place: Place(address: "192.0.2.\(index % 250)", port: 1000 + index, transport: .tcp), Pair(down: 10, up: 1), at: noon)
        }
        crowded.add(alpha, place: Place(address: "192.0.2.0", port: 1000, transport: .tcp), Pair(down: 5, up: 0), at: noon)
        let kept = crowded.places(alpha.key, .today, now: noon)
        check(kept.count == History.mostPlaces + 1 && kept.first?.place == Place.others && kept.first?.bytes == Pair(down: 250, up: 25), "history: past \(History.mostPlaces) places in a day the rest are added up as one")
        check(kept.first { $0.place.port == 1000 }?.bytes == Pair(down: 15, up: 1), "history: a place already kept still counts under its own name")
        check(kept.reduce(UInt64(0)) { $0 + $1.bytes.total } == crowded.total(alpha.key, .today, now: noon).total, "history: nothing is lost by that")

        // Places and their names.
        let incoming = Place(address: "192.168.1.50", port: 8080, transport: .tcp, incoming: true)
        check(Place(key: there.key) == there && Place(key: incoming.key) == incoming && Place(key: elsewhere.key) == elsewhere && Place(key: Place.others.key) == Place.others, "history: a place survives being written down")
        check(Place(key: "nonsense") == nil && Place(key: "a|b|tcp|") == nil && Place(key: "a|1|sctp|") == nil, "history: what is not a place is not read as one")
        let out = flow("x", 0, 0, remote: "198.51.100.9", port: 443, local: 51_000)
        let into = flow("y", 0, 0, remote: "192.168.1.50", port: 61_000, local: 8080)
        let any = flow("z", 0, 0, remote: "", port: 0, local: 5353, transport: .udp)
        check(Place(out, listening: [8080]) == there && Place(into, listening: [8080]) == incoming && Place(into, listening: []) == Place(address: "192.168.1.50", port: 61_000, transport: .tcp), "history: a connection to a port the program listens on counts as made to this Mac")
        check(Place(any, listening: []) == Place(address: "", port: 5353, transport: .udp), "history: a socket with no far end counts under its own port")

        // A calendar half an hour off the hour, and a day with an hour missing.
        var india = Calendar(identifier: .gregorian)
        india.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let east = History(url: nil, calendar: india)
        east.add(alpha, place: nil, Pair(down: 5, up: 5), at: noon)
        check(east.bars(alpha.key, .today, now: noon).count == 24 && east.total(alpha.key, .today, now: noon) == Pair(down: 5, up: 5) && east.bars(alpha.key, .week, now: noon)[6] == Pair(down: 5, up: 5), "history: a time zone half an hour off still has twenty-four bars and loses nothing")
        var paris = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        let spring = History(url: nil, calendar: paris)
        let shortDay = Date(timeIntervalSince1970: 1_774_785_600) // 29 March 2026, 12:00 UTC: clocks went forward that night
        spring.add(alpha, place: nil, Pair(down: 8, up: 8), at: shortDay)
        check(spring.bars(alpha.key, .today, now: shortDay).count == 23 && spring.total(alpha.key, .today, now: shortDay) == Pair(down: 8, up: 8), "history: the day the clocks go forward has twenty-three bars")
    }

    private static func files() {
        guard let home = App.scratchHome else {
            check(false, "files: the checks run in a scratch home")
            return
        }
        let url = home.appendingPathComponent("check-history.json")
        try? FileManager.default.removeItem(at: url)
        let calendar = utc
        let alpha = AppIdentity(key: "org.example.alpha", name: "Alpha", path: "/Applications/Alpha.app")
        let there = Place(address: "198.51.100.9", port: 443, transport: .tcp)
        let first = History(url: url, calendar: calendar)
        check(first.isEmpty && first.save() && !FileManager.default.fileExists(atPath: url.path), "files: a history with nothing new writes nothing")
        first.add(alpha, place: there, Pair(down: 123_456, up: 789), at: noon)
        check(first.dirty && first.save() && !first.dirty && FileManager.default.fileExists(atPath: url.path), "files: what was counted is written down")
        let second = History(url: url, calendar: calendar)
        check(second.total(alpha.key, .today, now: noon) == Pair(down: 123_456, up: 789) && second.places(alpha.key, .today, now: noon).first?.place == there && second.apps[alpha.key]?.name == "Alpha", "files: and read back the same: totals, places and names")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        check(text.contains("[123456,789]") && text.contains("org.example.alpha"), "files: a pair of figures is kept as two numbers in a row")
        second.clear()
        check(second.isEmpty && second.save() && History(url: url, calendar: calendar).isEmpty, "files: clearing the history empties the file too")
        try? "not a history".write(to: url, atomically: true, encoding: .utf8)
        let broken = History(url: url, calendar: calendar)
        check(broken.isEmpty, "files: a file that cannot be read is an empty history, not a crash")
        broken.add(alpha, place: nil, Pair(down: 1, up: 1), at: noon)
        check(broken.save() && History(url: url, calendar: calendar).total(alpha.key, .today, now: noon) == Pair(down: 1, up: 1), "files: and is written over with a good one")
        try? FileManager.default.removeItem(at: url)
        let nowhere = History(url: home.appendingPathComponent("no-such-folder/history.json"), calendar: calendar)
        nowhere.add(alpha, place: nil, Pair(down: 1, up: 1), at: noon)
        check(!nowhere.save() && nowhere.dirty, "files: a history that cannot be written says so and keeps what it has")
    }

    // MARK: Counting

    private static func counting() {
        let watch = model()
        var asked = 0
        let identify = watch.identify
        watch.identify = { flow in asked += 1; return identify(flow) }
        let key = "app.100"

        watch.ingest(reading(100, [flow("a", 1000, 500)]), at: noon)
        check(watch.apps[key]?.flows.count == 1 && watch.apps[key]?.session == Pair() && watch.history.isEmpty, "count: what a connection carried before the first look is not counted")
        check(watch.apps[key]?.rate == Rate() && watch.readings == 1, "count: one look gives no rate yet")

        watch.ingest(reading(101, [flow("a", 1500, 700)]), at: noon.addingTimeInterval(1))
        check(watch.apps[key]?.session == Pair(down: 500, up: 200) && watch.apps[key]?.rate == Rate(down: 500, up: 200), "count: the step between two looks is counted, and is the rate")
        check(watch.history.total(key, .today, now: noon) == Pair(down: 500, up: 200) && watch.history.places(key, .today, now: noon).first?.place == Place(address: "198.51.100.9", port: 443, transport: .tcp), "count: it goes into the history under the app, with where it went")
        check(watch.apps[key]?.moving["a"] == Pair(down: 500, up: 200), "count: each connection knows what it moved in the last second")

        watch.ingest(reading(102, [flow("a", 1500, 700), flow("b", 300, 40, remote: "203.0.113.5", port: 80)]), at: noon.addingTimeInterval(2))
        check(watch.apps[key]?.session == Pair(down: 800, up: 240) && watch.apps[key]?.rate == Rate(down: 300, up: 40), "count: a connection that was not there at the last look is counted from its first byte")
        check(watch.apps[key]?.moving["a"] == nil && watch.apps[key]?.moving["b"] == Pair(down: 300, up: 40), "count: a connection that moved nothing is idle")
        check(watch.apps[key]?.connections.count == 2 && watch.apps[key]?.hosts == 2, "count: connections and the different places they go to are counted")

        // "a" runs backwards, which macOS should never do; "b" closes having carried more since the last look.
        watch.ingest(reading(103, [flow("a", 100, 50)], ended: [flow("b", 900, 100, remote: "203.0.113.5", port: 80)]), at: noon.addingTimeInterval(3))
        check(watch.apps[key]?.session == Pair(down: 1400, up: 300), "count: a connection that closes is counted to its last byte, and a counter that runs backwards adds nothing")
        check(watch.apps[key]?.flows.map(\.id) == ["a"] && watch.history.places(key, .today, now: noon).map(\.bytes.total) == [1000, 700], "count: a closed connection is gone from the list and stays in the history")

        watch.ingest(reading(108, [flow("a", 5100, 50)]), at: noon.addingTimeInterval(8))
        check(watch.apps[key]?.rate == Rate(down: 1000, up: 0) && watch.apps[key]?.session.down == 6400, "count: after a gap the rate is spread over the gap")

        watch.ingest(reading(109, [flow("a", 5100, 50), flow("c", pid: 200, 1_000_000, 1_000_000, remote: "127.0.0.1", loopback: true), flow("d", pid: 201, 10, 10, remote: "", port: 0, local: 631, state: .listening, loopback: true)], ended: [flow("e", pid: 202, 77, 77, loopback: true)]), at: noon.addingTimeInterval(9))
        check(watch.apps["app.200"] == nil && watch.apps["app.201"] == nil && watch.apps["app.202"] == nil && watch.history.totals(.today, now: noon).count == 1, "count: connections inside this Mac are left out altogether")
        check(asked == 1, "count: a process is asked about once for as long as it has connections, \(asked) time(s)")

        watch.ingest(reading(110, []), at: noon.addingTimeInterval(10))
        check(watch.apps[key]?.flows.isEmpty == true && watch.apps[key]?.rate == Rate() && watch.counts.connections == 0, "count: with nothing open an app is still known, at rest")
        watch.ingest(reading(111, [flow("a2", 40, 4)]), at: noon.addingTimeInterval(11))
        check(asked == 2 && watch.apps[key]?.session.down == 6440, "count: a process that connects again is asked about again and counted in full")

        // Two processes of one app, and the names of its programs.
        let shared = model()
        shared.identify = { _ in AppIdentity(key: "org.example.browser", name: "Browser", path: nil) }
        shared.ingest(reading(1, []), at: noon)
        shared.ingest(reading(2, [flow("p", pid: 10, 100, 10, process: "Browser"), flow("q", pid: 11, 200, 20, process: "Browser Helper"), flow("r", pid: 11, 5, 5, remote: "", port: 0, local: 9000, state: .listening, process: "Browser Helper")]), at: noon)
        let browser = shared.apps["org.example.browser"]
        check(shared.apps.count == 1 && browser?.session == Pair(down: 305, up: 35) && browser?.programs == ["Browser", "Browser Helper"] && browser?.connections.count == 2 && browser?.listening.count == 1, "count: the processes of one app are added up as the app")
        check(shared.counts.connections == 2 && shared.counts.apps == 1, "count: the Mac's connections are counted without the sockets that only listen")

        // The traces.
        var trace = Trace()
        for index in 0..<(Trace.length + 50) { trace.add(Rate(down: Double(index), up: 1)) }
        check(trace.samples.count == Trace.length && trace.samples.first?.down == 50 && trace.peak.down == Double(Trace.length + 49), "count: a trace keeps the last ten minutes and no more")
        check(trace.last(3).map(\.down) == [647, 648, 649] && Trace().last(4) == [Rate](repeating: Rate(), count: 4), "count: the newest seconds are given newest last, with nothing where there is none yet")
        var short = Trace()
        short.add(Rate(down: 9, up: 9))
        check(short.last(3).map(\.down) == [0, 0, 9], "count: a short trace is filled from the left")
        check(watch.apps[key]?.trace.samples.count == 7, "count: every look after the first adds a second to an app's trace")

        // An app long at rest is let go; its history stays.
        let idle = model()
        idle.ingest(reading(0, [flow("a", 0, 0)]), at: noon)
        idle.ingest(reading(1, [flow("a", 50, 50)]), at: noon)
        for second in 2..<(Trace.length + 122) { idle.ingest(reading(Double(second), []), at: noon) }
        check(idle.apps[key] == nil && idle.history.total(key, .today, now: noon) == Pair(down: 50, up: 50) && idle.rows(system: false, range: .today).first?.identity.key == key, "count: an app with nothing open for as long as a chart remembers is let go, and still listed from its history")
    }

    private static func sampling() {
        let watch = model()
        let mine = "app.100", theirs = "app.300"
        // nettop is asked at the first look, not at the second, and again at the third.
        watch.ingest(reading(0, [flow("l", 0, 0), flow("s1", pid: 300, 1000, 0, sampled: true)], others: true), at: noon)
        check(watch.apps[theirs]?.identity.system == true && watch.apps[theirs]?.session == Pair(), "sampled: what nettop shows at its first run is not counted")
        watch.ingest(reading(1, [flow("l", 10, 0)]), at: noon)
        check(watch.apps[theirs]?.flows.count == 1 && watch.apps[theirs]?.session == Pair() && watch.apps[mine]?.session.down == 10, "sampled: between two runs of nettop its connections stay as they were")
        watch.ingest(reading(2, [flow("l", 10, 0), flow("s1", pid: 300, 1600, 0, sampled: true), flow("s2", pid: 300, 50, 6, sampled: true)], others: true), at: noon)
        check(watch.apps[theirs]?.session == Pair(down: 650, up: 6), "sampled: at the next run the step is counted, and a connection new since the last run in full")
        check(watch.apps[theirs]?.rate == Rate(down: 325, up: 3), "sampled: the rate is spread over the time between the two runs")
        watch.ingest(reading(3, [flow("l", 30, 0)]), at: noon)
        check(watch.apps[theirs]?.rate == Rate(down: 325, up: 3) && watch.apps[theirs]?.session == Pair(down: 650, up: 6) && watch.apps[mine]?.rate == Rate(down: 20, up: 0), "sampled: and held until nettop is asked again, while the user's own apps move every second")
        watch.ingest(reading(4, [flow("l", 30, 0), flow("s2", pid: 300, 50, 6, sampled: true)], others: true), at: noon)
        check(watch.apps[theirs]?.flows.map(\.id) == ["s2"] && watch.apps[theirs]?.rate == Rate() && watch.apps[theirs]?.session == Pair(down: 650, up: 6), "sampled: a connection nettop no longer shows is gone, with what was last seen of it")
        watch.ingest(reading(5, [flow("l", 30, 0), flow("s1", pid: 300, 90, 0, sampled: true), flow("s2", pid: 300, 50, 6, sampled: true)], others: true), at: noon)
        check(watch.apps[theirs]?.session == Pair(down: 740, up: 6), "sampled: a socket under a name seen before, gone and back, is a new one")
        check(watch.history.total(theirs, .today, now: noon) == Pair(down: 740, up: 6) && watch.history.apps[theirs]?.system == true, "sampled: it is kept in the history as something listed apart")

        // Their list is switched off for a while, and on again.
        var off = reading(6, [flow("l", 30, 0)])
        off.othersOff = true
        watch.ingest(off, at: noon)
        check(watch.apps[theirs]?.flows.isEmpty == true && watch.apps[theirs]?.rate == Rate(), "sampled: with their list switched off, macOS's own services have nothing open")
        watch.ingest(reading(7, [flow("l", 30, 0), flow("s2", pid: 300, 9_000_000, 6, sampled: true)], others: true), at: noon)
        check(watch.apps[theirs]?.session == Pair(down: 740, up: 6), "sampled: switched on again, what they carried in between is not counted as if it had just happened")
        watch.ingest(reading(8, [flow("l", 30, 0), flow("s2", pid: 300, 9_000_100, 6, sampled: true)], others: true), at: noon)
        check(watch.apps[theirs]?.session == Pair(down: 840, up: 6), "sampled: and counting goes on from there")

        // A Mac that hands over nothing as it happens: everything comes through nettop.
        let only = model()
        only.ingest(reading(0, [flow("s", pid: 300, 5, 5, sampled: true)], others: true), at: noon)
        only.ingest(reading(1, [flow("s", pid: 300, 105, 25, sampled: true), flow("t", pid: 301, 7, 0, sampled: true)], others: true), at: noon)
        check(only.apps["app.300"]?.rate == Rate(down: 100, up: 20) && only.apps["app.301"]?.session == Pair(down: 7, up: 0), "sampled: with nettop alone everything is still counted, second by second")
    }

    private static func incoming() {
        let watch = model()
        let key = "app.400"
        let listener = flow("w", pid: 400, 0, 0, remote: "", port: 0, local: 8080, state: .listening)
        watch.ingest(reading(0, [listener]), at: noon)
        watch.ingest(reading(1, [listener, flow("in", pid: 400, 100, 900, remote: "192.168.1.50", port: 61_000, local: 8080), flow("out", pid: 400, 30, 3, remote: "203.0.113.4", port: 443, local: 52_000)]), at: noon)
        let places = watch.history.places(key, .today, now: noon)
        check(places.count == 2 && places[0].place == Place(address: "192.168.1.50", port: 8080, transport: .tcp, incoming: true) && places[0].bytes == Pair(down: 100, up: 900), "incoming: a connection made to a port the app listens on is kept as made to this Mac, under that port")
        check(places[1].place == Place(address: "203.0.113.4", port: 443, transport: .tcp), "incoming: one the app made itself is kept under the far port")
        check(watch.apps[key]?.listening.count == 1 && watch.apps[key]?.connections.count == 2, "incoming: the listening socket is listed apart from the connections")
        // A listener that carries bytes itself, as a UDP socket does.
        let udp = model()
        udp.ingest(reading(0, []), at: noon)
        udp.ingest(reading(1, [flow("u", pid: 500, 400, 40, remote: "", port: 0, local: 5353, transport: .udp)]), at: noon)
        check(udp.history.places("app.500", .today, now: noon).first?.place == Place(address: "", port: 5353, transport: .udp) && udp.history.total("app.500", .today, now: noon) == Pair(down: 400, up: 40), "incoming: a UDP socket with no far end is counted under its own port")
    }

    private static func wholeMac() {
        let watch = model()
        watch.ingest(reading(0, [flow("a", 0, 0)], link: LinkTotals(received: 1000, sent: 1000)), at: noon)
        check(watch.mac == Rate() && watch.macSession == Pair(), "mac: the first look at the interfaces counts nothing")
        watch.ingest(reading(1, [flow("a", 100, 10)], link: LinkTotals(received: 4000, sent: 1500)), at: noon)
        check(watch.mac == Rate(down: 3000, up: 500) && watch.macSession == Pair(down: 3000, up: 500) && watch.apps["app.100"]?.rate == Rate(down: 100, up: 10), "mac: the whole Mac's rate comes from its interfaces, whatever the apps add up to")
        watch.ingest(reading(3, [flow("a", 100, 10)], link: LinkTotals(received: 4000, sent: 2500)), at: noon)
        check(watch.mac == Rate(down: 0, up: 500) && watch.macTrace.samples.count == 2, "mac: and is spread over the time between two looks")
        let blind = model()
        blind.ingest(reading(0, []), at: noon)
        blind.ingest(reading(1, [flow("a", 700, 70), flow("b", pid: 101, 300, 30)]), at: noon)
        check(blind.mac == Rate(down: 1000, up: 100) && blind.macSession == Pair(down: 1000, up: 100), "mac: where the interfaces cannot be read, the apps are added up")
    }

    // MARK: The lists

    private static func lists() {
        let watch = model()
        watch.identify = { flow in AppIdentity(key: "app.\(flow.pid)", name: ["Alpha", "Bravo", "Charlie", "delta"][Int(flow.pid) % 4], path: nil, system: flow.pid == 303) }
        watch.ingest(reading(0, [], others: true), at: noon)
        watch.ingest(reading(1, [flow("a", pid: 300, 5000, 500), flow("b", pid: 301, 9000, 100), flow("c", pid: 302, 0, 0), flow("d", pid: 303, 70, 7, sampled: true)], others: true), at: noon)
        watch.ingest(reading(2, [flow("a", pid: 300, 5600, 500), flow("b", pid: 301, 9000, 100), flow("c", pid: 302, 0, 0), flow("d", pid: 303, 70, 7, sampled: true)], others: true), at: noon)
        watch.history.add(AppIdentity(key: "org.example.gone", name: "Gone", path: nil), place: nil, Pair(down: 20_000, up: 0), at: noon.addingTimeInterval(-3600))
        watch.history.add(AppIdentity(key: "org.example.old", name: "Old", path: nil), place: nil, Pair(down: 50_000, up: 0), at: noon.addingTimeInterval(-2 * 86_400))
        let today = watch.rows(system: false, range: .today)
        check(today.map(\.identity.name) == ["Gone", "Bravo", "Alpha", "Charlie"], "list: apps are listed by what they carried in the range, the most first: \(today.map(\.identity.name))")
        check(today[0].connected == false && today[0].connections == 0 && today[1].total == Pair(down: 9000, up: 100) && today[2].rate == Rate(down: 600, up: 0) && today[3].connected && today[3].total.isZero, "list: an app from the history alone is not connected; a connected one that carried nothing is still listed")
        let week = watch.rows(system: false, range: .week)
        check(week.first?.identity.name == "Old" && week.count == 5, "list: a week lists what today no longer does")
        let system = watch.rows(system: true, range: .today)
        check(system.map(\.identity.key) == ["app.303"] && system[0].total == Pair(down: 70, up: 7), "list: macOS's own and other accounts' are listed apart")
        let busiest = watch.busiest(2)
        check(busiest.map(\.identity.name) == ["Alpha", "Bravo"], "list: the busiest right now come first in the panel, then the most carried today: \(busiest.map(\.identity.name))")
        check(watch.busiest(10).count == 4, "list: the panel only lists what is connected")
        check(watch.identity("app.300")?.name == "Alpha" && watch.identity("org.example.gone")?.name == "Gone" && watch.identity("nobody") == nil, "list: an app is known from what is open or from the history")
        check(watch.counts.connections == 4 && watch.counts.apps == 4, "list: the Mac's connections and their apps are counted")

        var chose = 0
        let token = NotificationCenter.default.addObserver(forName: Watch.chose, object: nil, queue: nil) { _ in chose += 1 }
        watch.selected = "app.300"
        watch.selected = "app.300"
        watch.selected = nil
        NotificationCenter.default.removeObserver(token)
        check(chose == 2, "list: choosing an app is told once, and choosing it again not at all")

        watch.clearHistory()
        check(watch.history.isEmpty && watch.rows(system: false, range: .week).count == 3 && watch.rows(system: false, range: .week).allSatisfy { $0.total.isZero } && watch.apps["app.300"]?.session == Pair(), "list: clearing the history leaves what is connected and forgets the rest")
    }

    // MARK: Words

    private static func words() {
        let identity = AppIdentity(key: "org.example.alpha", name: "Alpha", path: "/Applications/Alpha.app")
        func row(_ rate: Rate, connections: Int, connected: Bool, total: Pair = Pair(), identity: AppIdentity = identity) -> AppRow {
            AppRow(identity: identity, rate: rate, total: total, connections: connections, connected: connected)
        }
        check(Say.facts(row(Rate(down: 110_000, up: 9_000), connections: 6, connected: true)) == "↓ 110 KB/s  ↑ 9 KB/s", "words: a busy app says its rates")
        check(Say.facts(row(Rate(down: 10, up: 10), connections: 1, connected: true)) == "1 connection, idle" && Say.facts(row(Rate(), connections: 3, connected: true)) == "3 connections, idle", "words: one at rest says how many connections it holds")
        check(Say.facts(row(Rate(), connections: 0, connected: true)) == "Listening" && Say.facts(row(Rate(), connections: 0, connected: false)) == "Not connected", "words: one that only listens, and one that is not connected, say so")
        let service = AppIdentity(key: "program:cloudd", name: "cloudd", path: nil, system: true)
        check(Say.detail(row(Rate(), connections: 1, connected: true, identity: service)) == "iCloud · 1 connection, idle" && Say.detail(row(Rate(), connections: 1, connected: true)) == "1 connection, idle", "words: a service of macOS says what it is for")

        var state = AppState(identity: identity)
        check(Say.summary(state) == "Not connected to anything right now" && Say.summary(nil) == "Not connected to anything right now", "words: an app with nothing open says so")
        state.flows = [flow("a", 900, 90), flow("b", 5000, 5, remote: "203.0.113.5", port: 80, process: "Alpha Helper"), flow("c", 0, 0, remote: "203.0.113.5", port: 8080, state: .connecting),
                       flow("l", 0, 0, remote: "", port: 0, local: 7000, state: .listening), flow("u", 60, 60, remote: "192.168.1.1", port: 53, transport: .udp)]
        state.programs = ["alpha", "Alpha Helper"]
        state.moving = ["a": Pair(down: 3000, up: 500)]
        check(Say.summary(state) == "4 connections to 3 addresses · listening on 1 port · 2 programs", "words: an app's page says what it has open: \(Say.summary(state))")
        var one = AppState(identity: identity)
        one.flows = [flow("a", 1, 1)]
        check(Say.summary(one) == "1 connection to 1 address", "words: one of each is said as one")
        var waits = AppState(identity: identity)
        waits.flows = [flow("l", 0, 0, remote: "", port: 0, local: 7000, state: .listening)]
        check(Say.summary(waits) == "Listening on 1 port", "words: an app that only listens starts its line with a capital")
        check(Say.summary(connections: 0, apps: 0) == "Nothing is connected right now" && Say.summary(connections: 23, apps: 12) == "23 connections from 12 apps" && Say.summary(connections: 1, apps: 1) == "1 connection from 1 app", "words: the Mac's page says how much is open")

        let lines = Say.lines(state)
        check(lines.lines.map(\.id) == ["a", "b", "u", "c", "l"] && lines.more == 0, "words: connections are listed with what is moving first, then the most carried, listeners last")
        let moving = lines.lines[0]
        check(moving.title == "198.51.100.9" && moving.detail == "HTTPS · port 443 · TCP" && moving.top == "↓ 900 B  ↑ 90 B" && moving.bottom == "4 KB/s" && moving.lead == .chip("443") && moving.copy == "198.51.100.9" && !moving.dim, "words: a connection says where to, what the port usually carries, what it has carried and how fast it moves")
        check(lines.lines[1].detail == "HTTP · port 80 · TCP · Alpha Helper" && lines.lines[1].bottom == "idle" && lines.lines[1].dim, "words: a helper's connection names the helper, and one at rest is idle")
        check(lines.lines[2].detail == "DNS · port 53 · UDP · Local network", "words: an address on the local network is said to be")
        let cut = Say.line(flow("t", 1, 1, process: "Activity Monito"), appName: "Activity Monitor", moving: nil)
        check(cut.detail == "HTTPS · port 443 · TCP", "words: a program whose name nettop cut short is still known as the app itself")
        check(lines.lines[3].bottom == "connecting", "words: a connection still being made says so")
        let listening = lines.lines[4]
        check(listening.title == "Listening" && listening.detail == "AirPlay · port 7000 · TCP · waits for others to connect" && listening.lead == .chip("7000") && listening.copy == nil, "words: a socket that listens says what it waits for")
        check(Say.lines(state, most: 2).lines.count == 2 && Say.lines(state, most: 2).more == 3, "words: past what is shown the rest are counted")
        let nowhere = Say.line(flow("n", 5, 5, remote: "", port: 0, local: 5353, transport: .udp), appName: "alpha", moving: nil)
        check(nowhere.title == "Any host" && nowhere.detail == "Bonjour · port 5353 · UDP · Any host" && nowhere.copy == nil, "words: a socket with no far end is said to have none")

        let place = Say.line(Place(address: "198.51.100.9", port: 443, transport: .tcp), Pair(down: 600, up: 200), of: 1600)
        check(place.title == "198.51.100.9" && place.detail == "HTTPS · port 443 · TCP" && place.top == "800 B" && place.bottom == "↓ 600 B  ↑ 200 B" && place.share == Line.Pair2(down: 0.375, up: 0.125), "words: a place says its part of everything the app carried")
        let into = Say.line(Place(address: "192.168.1.50", port: 8080, transport: .tcp, incoming: true), Pair(down: 1, up: 1), of: 2)
        check(into.detail == "HTTP · port 8080 · TCP · connected to this Mac · Local network", "words: a connection made to this Mac says so")
        let rest = Say.line(Place.others, Pair(down: 10, up: 0), of: 100)
        check(rest.title == "Other places" && rest.share == nil, "words: the places past the number kept are one line")
        let appLine = Say.line(row(Rate(), connections: 0, connected: false, total: Pair(down: 300, up: 100)), of: 800)
        check(appLine.title == "Alpha" && appLine.top == "400 B" && appLine.share == Line.Pair2(down: 0.375, up: 0.125) && appLine.dim && appLine.lead == .app("/Applications/Alpha.app", fallback: "terminal"), "words: an app on the Mac's page says its part of the busiest app's total")
        check(Say.line(row(Rate(), connections: 0, connected: true), of: 0).share == Line.Pair2(down: 0, up: 0), "words: with nothing carried anywhere, nobody has a part")

        let all = Say.limits(Watch.Reads(live: true, others: true))
        check(all.count == 4 && all[0].contains("as it happens") && all[1].contains("nettop, once a second") && all[2].contains("asks no server") && all[3].contains("\(History.days) days") && all[3].contains("inside this Mac are left out"), "words: the app says what it sees and what it does not")
        let sampledOnly = Say.limits(Watch.Reads(live: false, others: true))
        check(sampledOnly.count == 3 && sampledOnly[0].contains("once a second through nettop") && sampledOnly[0].contains("missed"), "words: on a Mac that hands over nothing as it happens, it says everything is read by looking")
        let ownOnly = Say.limits(Watch.Reads(live: true, others: false))
        check(ownOnly.count == 4 && ownOnly[1] == "macOS’s own services and other accounts cannot be read on this Mac.", "words: on a Mac without nettop, it says what cannot be read")
        let off = Say.limits(Watch.Reads(live: true, others: true), listed: false)
        check(off.count == 4 && off[1] == "macOS’s own services and other accounts are not read while their list is switched off." && Say.limits(Watch.Reads(live: false, others: true), listed: false) == sampledOnly, "words: with their list switched off, it says macOS's own services are not read")
        check((all + sampledOnly + ownOnly + off).allSatisfy { $0.hasSuffix(".") && !$0.contains("  ") }, "words: every such sentence is a whole one")

        let panel = PanelView.lines([row(Rate(down: 11_900_000, up: 97_000), connections: 3, connected: true), row(Rate(), connections: 0, connected: true)])
        check(panel[0].top == "↓ 11.9 MB/s" && panel[0].bottom == "↑ 97 KB/s" && panel[0].detail == "3 connections" && !panel[0].dim && panel[1].detail == "Listening" && panel[1].dim, "words: the panel says each app's rates and connections")
        let menu = StatusItemController.words(Rate(down: 13_700_000, up: 1_500_000), rates: true)
        check(menu?.down == "13.7M" && menu?.up == "1.5M" && StatusItemController.words(Rate(), rates: false) == nil, "words: the menu bar item says the two rates, or nothing when they are switched off")
        check(History.Range.today.title == "Today" && History.Range.week.title == "7 Days" && History.Range.week.words == "in 7 days", "words: the two ranges have their names")
    }

    // MARK: Charts

    private static func charts() {
        check(ChartScale.top(for: 0) == 10_000 && ChartScale.top(for: 9_999) == 10_000 && ChartScale.top(for: 10_500) == 20_000 && ChartScale.top(for: 3_100_000) == 5_000_000 && ChartScale.top(for: 5_000_000) == 5_000_000 && ChartScale.top(for: 16_800_000) == 20_000_000 && ChartScale.top(for: 70_000_000) == 100_000_000,
              "chart: the top is the next of 1, 2, 5 that holds the peak, and never under 10 KB/s")
        check(ChartScale.lit(0, top: 100, rows: 14) == 0 && ChartScale.lit(1, top: 1_000_000, rows: 14) == 1 && ChartScale.lit(50, top: 100, rows: 14) == 7 && ChartScale.lit(100, top: 100, rows: 14) == 14 && ChartScale.lit(900, top: 100, rows: 14) == 14 && ChartScale.lit(5, top: 0, rows: 14) == 0,
              "chart: nothing lights nothing, anything lights a dot at least, and nothing goes over the top")

        let chart = TraceChart(frame: CGRect(x: 0, y: 0, width: 400, height: TraceChart.height))
        chart.layoutSubtreeIfNeeded()
        var trace = Trace()
        for second in 0..<200 { trace.add(Rate(down: second == 150 ? 3_100_000 : 1_000_000, up: 20_000)) }
        chart.set(trace, slide: false)
        check(chart.columns == 100 && chart.top == Rate(down: 5_000_000, up: 20_000), "chart: a second is a column, and each direction has a scale of its own")
        check(chart.newest.down == 3 && chart.newest.up == TraceChart.upRows, "chart: the newest second lights its share of each scale")
        trace.add(Rate(down: 0, up: 0))
        chart.set(trace, slide: true)
        check(chart.newest == (0, 0), "chart: a second with nothing lights nothing")
        for _ in 0..<110 { trace.add(Rate(down: 1_000, up: 0)) }
        chart.set(trace, slide: true)
        check(chart.top == Rate(down: 10_000, up: 10_000), "chart: when the peak has slid out of sight the scale comes back down")

        let bars = BarChart(frame: CGRect(x: 0, y: 0, width: 600, height: BarChart.height))
        bars.layoutSubtreeIfNeeded()
        var hours = [Pair](repeating: Pair(), count: 24)
        hours[9] = Pair(down: 1_000_000, up: 10)
        hours[10] = Pair(down: 500_000, up: 1_000)
        hours[11] = Pair(down: 1, up: 0)
        bars.set(hours, labels: [(0, "00"), (12, "12")], current: 11)
        check(bars.top == Pair(down: 1_000_000, up: 1_000) && bars.lit(9).down == BarChart.downRows && bars.lit(10).down == BarChart.downRows / 2 && bars.lit(10).up == BarChart.upRows && bars.lit(11) == (1, 0) && bars.lit(12) == (0, 0) && bars.lit(99) == (0, 0),
              "chart: the tallest bar each way fills the chart and the rest are measured against it")
        bars.set([Pair](repeating: Pair(), count: 7), labels: [], current: 6)
        check(bars.lit(3) == (0, 0) && bars.top == Pair(), "chart: a week of nothing lights nothing")

        let share = ShareBar(frame: CGRect(x: 0, y: 0, width: 120, height: ShareBar.height))
        share.layoutSubtreeIfNeeded()
        share.set(down: 0.5, up: 0.25)
        check(share.columns == 30 && share.lit.down + share.lit.up == 23 && share.lit.up == 8, "chart: a share lights its part of the dots, what went up after what came down: \(share.lit)")
        share.set(down: 0.0001, up: 0)
        check(share.lit == (1, 0), "chart: the smallest share still lights a dot")
        share.set(down: 0, up: 0)
        check(share.lit == (0, 0), "chart: no share lights none")
        share.set(down: 0.9, up: 0.9)
        check(share.lit.down + share.lit.up == 30, "chart: a share is never more than the whole")

        let glyphs = "↓↑0123456789. KMGTB/S"
        check(glyphs.allSatisfy { $0 == " " || DotFont.rows($0).contains { $0 != 0 } }, "chart: the dot font has every character a rate is written with")
        check(DotFont.columns("↓ 13.7 MB/S") > 0 && DotFont.columns("↓ 999 KB/S") <= 72 && DotFont.columns("↑ 13.7 MB/S") <= 72, "chart: the longest rate fits the dot displays")
        check(Accent.allCases.count == 7 && Accent.allCases.first == .lime && Set(Accent.allCases.map(\.title)).count == 7, "chart: there are seven colours, lime first")
    }

    // MARK: The made-up Mac

    private static func madeUp() {
        let names = ["busy", "quiet", "download", "call", "overview", "empty", "new"]
        let scenes = names.map { Demo.scene($0) }
        check(scenes[0].programs.count >= 12 && scenes[5].programs.isEmpty && scenes[6].programs.isEmpty && scenes[1].programs.count < scenes[0].programs.count, "made-up: there is a busy Mac, a quiet one and an empty one")
        // Only addresses set aside for examples, private ones, or ones that go to everybody on a network.
        func example(_ address: String) -> Bool {
            if let b = Address.parts4(address) {
                return (b[0] == 192 && b[1] == 0 && b[2] == 2) || (b[0] == 198 && b[1] == 51 && b[2] == 100) || (b[0] == 203 && b[1] == 0 && b[2] == 113) || Address.kind(address) != .internet
            }
            if let b = Address.parts6(address) { return (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) || Address.kind(address) != .internet }
            return false
        }
        let addresses = Set(scenes.flatMap { $0.programs.flatMap { $0.links.map(\.address) } })
        let real = addresses.filter { !example($0) }
        check(addresses.count >= 15 && real.isEmpty, "made-up: every address in a picture is one set aside for examples\(real.isEmpty ? "" : ": not " + real.sorted().joined(separator: ", "))")
        check(scenes.allSatisfy { $0.programs.allSatisfy { abs($0.links.reduce(0) { $0 + $1.share } - 1) < 0.001 || $0.links.isEmpty } }, "made-up: every program's connections share out all of its traffic")
        check(Demo.chance("a", 1) == Demo.chance("a", 1) && Demo.chance("a", 1) != Demo.chance("a", 2) && (0..<2000).allSatisfy { (0..<1).contains(Demo.chance("x", $0)) }, "made-up: chance is the same every time, and between nothing and one")
        let shapes: [Demo.Shape] = [.steady, .bursts, .chunks, .blips, .call, .idle]
        check(shapes.allSatisfy { shape in (0..<3000).allSatisfy { (0...1.6).contains(Demo.level(shape, "p", $0)) } } && (0..<100).allSatisfy { Demo.level(.idle, "p", $0) == 0 }, "made-up: no program is ever busier than a little over full")

        let watch = model()
        let source = DemoSource(scene: scenes[0])
        source.prepare(watch)
        check(watch.readings == DemoSource.lead && watch.apps.count == scenes[0].programs.count && watch.macTrace.samples.count == DemoSource.lead - 1, "made-up: a made-up Mac starts with five minutes behind it")
        let today = watch.history.total(nil, .today, now: watch.now), week = watch.history.total(nil, .week, now: watch.now)
        check(!today.isZero && week.total > today.total && watch.history.bars(nil, .week, now: watch.now).allSatisfy { !$0.isZero }, "made-up: and a week of history")
        let safari = watch.apps[Demo.safari.key]
        check(safari?.connections.count == 6 && safari?.programs.count == 2 && watch.selected == scenes[0].selected, "made-up: its browser has connections of its own and its helper's")
        check(watch.rows(system: true, range: .today).count >= 4 && watch.rows(system: false, range: .today).count >= 8, "made-up: it has apps and services of macOS")
        let control = watch.apps["com.apple.controlcenter"]
        check(control?.listening.count == 2 && control?.connections.isEmpty == true && control?.identity.system == true, "made-up: one program only listens")
        let before = watch.macSession
        watch.ingest(source.next(), at: watch.now.addingTimeInterval(1))
        check(watch.macSession.total > before.total && watch.mac.down > 0, "made-up: each second more goes through")
        let sum = watch.apps.values.reduce(0.0) { $0 + $1.rate.down }
        check(watch.mac.down >= sum && watch.mac.down < sum * 1.1, "made-up: the Mac's rate is the apps' and a little more for the wrapping")

        let empty = model()
        DemoSource(scene: scenes[5]).prepare(empty)
        check(empty.apps.isEmpty && empty.history.isEmpty && empty.mac == Rate() && empty.rows(system: false, range: .week).isEmpty, "made-up: the empty Mac has nothing at all")
    }

    // MARK: The window

    private static func window() async {
        Preferences.shared.range = "today"
        Preferences.shared.showsSystem = true
        let watch = Watch.shared
        let scene = Demo.scene("busy")
        let source = DemoSource(scene: scene)
        source.prepare(watch)
        watch.selected = Demo.safari.key
        let requests = LoginItem.requests

        let main = MainWindow.shared
        main.show()
        let root = main.root
        root.sidebar.refresh()
        root.page.refresh()
        root.layoutSubtreeIfNeeded()
        check(MainWindow.offScreen && main.window.frame.maxX < 0, "window: in a scratch home it stays far off screen")
        check(main.window.minSize == MainWindow.smallest && main.window.title == App.name, "window: it has a smallest size and the app's name")
        let apps = root.sidebar.appRows, system = root.sidebar.systemRows
        check(apps.count == watch.rows(system: false).count && system.count == watch.rows(system: true).count && apps.count >= 8 && system.count >= 4, "window: the list has a row for every app, the user's and macOS's apart")
        check(apps.first?.name.stringValue == "Safari" && apps.first?.total.stringValue == Amount.bytes(watch.history.total(Demo.safari.key, .today, now: watch.now).total), "window: the app that carried most today is first, with its total")
        check(apps.allSatisfy { !$0.facts.stringValue.isEmpty } && apps.contains { $0.facts.stringValue.hasPrefix("↓") } && apps.contains { $0.facts.stringValue.hasSuffix("idle") }, "window: every row says what its app is doing")
        check(root.page.heading.name == "Safari" && root.page.heading.summary == "6 connections to 6 addresses · 2 programs", "window: the page is the chosen app's: \(root.page.heading)")
        check(!root.page.connections.isHidden && !root.page.places.isHidden && root.page.busiest.isHidden && root.page.limits.isHidden, "window: an app's page shows its connections and where to")
        check(root.page.connections.list.views.count == 6 && root.page.places.list.views.count == 6 && root.page.connections.trailing.stringValue == "6 connections" && root.page.places.trailing.stringValue == "6 places", "window: every connection and every place has a line")
        let line = root.page.connections.list.views.first?.words ?? []
        check(line.count == 4 && Address.isAddress(line[0]) && line[1].contains("port") && line[2].hasPrefix("↓"), "window: a line says the address, the port and the bytes: \(line)")
        check(root.page.history.title.stringValue == "Today" && root.page.history.chart.bars.count == 24 && root.page.history.trailing.stringValue == Say.both(watch.history.total(Demo.safari.key, .today, now: watch.now)), "window: the history is today's, hour by hour")
        check(root.page.now.chart.columns > 100 && root.page.now.trailing.stringValue.hasPrefix("top "), "window: the last minutes are drawn second by second")
        let shares = root.page.places.list.views.map { $0.shareBar.lit.down + $0.shareBar.lit.up }
        check(shares == shares.sorted(by: >) && (shares.first ?? 0) > (shares.last ?? 0) && (shares.last ?? 0) >= 1, "window: each place's bar is its share, the largest first: \(shares)")

        // Another app, by a click on its row.
        if let row = apps.first(where: { $0.name.stringValue == "FaceTime" }) {
            row.onClick?()
            root.page.refresh()
            check(watch.selected == Demo.facetime.key && root.page.heading.name == "FaceTime" && root.page.connections.list.views.count == 2, "window: a click on a row opens that app's page")
            check(root.page.connections.list.views.contains { $0.words[1].contains("avconferenced") }, "window: a helper's connection names the helper")
        } else {
            check(false, "window: there is a row for the app on a call")
        }
        // A service of macOS.
        system.first { $0.name.stringValue == "cloudd" }?.onClick?()
        root.page.refresh()
        check(root.page.heading.name == "cloudd" && root.page.heading.summary.hasPrefix("iCloud · "), "window: a service's page says what the service is for: \(root.page.heading.summary)")
        // A program that only listens.
        watch.selected = "com.apple.controlcenter"
        root.page.refresh()
        check(root.page.heading.summary == "Listening on 2 ports" && root.page.connections.list.views.count == 2 && root.page.connections.list.views.allSatisfy { $0.words[0] == "Listening" } && root.page.places.emptyWords == "Nothing was sent or received today.", "window: a program that only listens shows its ports and says nothing was sent")

        // The whole Mac.
        root.sidebar.mac.onClick?()
        root.page.refresh()
        root.sidebar.refresh()
        let counts = watch.counts
        check(watch.selected == nil && root.page.heading.name == "This Mac" && root.page.heading.summary == Say.summary(connections: counts.connections, apps: counts.apps), "window: a click on This Mac opens the whole Mac's page")
        check(root.page.connections.isHidden && root.page.places.isHidden && !root.page.busiest.isHidden && !root.page.limits.isHidden, "window: it shows the apps and what Dotport sees")
        check(root.page.busiest.list.views.count == 8 && root.page.busiest.moreWords.contains("more apps") && root.page.busiest.list.views.first?.words[0] == "Safari", "window: the apps that carried most are listed, and the rest counted")
        check(root.sidebar.mac.selected && apps.allSatisfy { !$0.selected }, "window: This Mac is marked as chosen and no app is")

        // A week.
        watch.range = .week
        root.sidebar.refresh()
        root.page.refresh()
        check(root.sidebar.range.title == "7 Days" && root.page.history.title.stringValue == "Last 7 days" && root.page.history.chart.bars.count == 7 && root.page.busiest.note.stringValue == "in 7 days", "window: the range changes the list, the chart and the words")
        check(root.sidebar.appRows.first?.total.stringValue == Amount.bytes(watch.history.total(Demo.safari.key, .week, now: watch.now).total), "window: totals are the week's")
        watch.range = .today
        check(Preferences.shared.range == "today", "window: the range chosen is remembered")

        // Without macOS's own services.
        Preferences.shared.showsSystem = false
        root.sidebar.refresh()
        root.page.refresh()
        check(root.sidebar.systemRows.isEmpty && root.sidebar.appRows.count == apps.count && !root.page.busiest.list.views.contains { $0.words[0] == "cloudd" }, "window: macOS's own services can be left out of the lists")
        Preferences.shared.showsSystem = true
        root.sidebar.refresh()

        // A new second arrives.
        let readings = watch.readings
        watch.take(source.next(), at: watch.now.addingTimeInterval(1))
        check(watch.readings == readings + 1 && root.page.now.chart.newest.down >= 1, "window: each second is drawn as it comes")

        // Every size the window can be: nothing runs past the edge.
        var tight: [String] = []
        for size in [MainWindow.smallest, CGSize(width: 900, height: 600), CGSize(width: 1440, height: 900)] {
            for choice in [Demo.safari.key, nil] {
                watch.selected = choice
                main.window.setContentSize(size)
                root.layoutSubtreeIfNeeded()
                root.page.refresh()
                root.layoutSubtreeIfNeeded()
                let page = root.page
                let cards = [page.now, page.history, page.connections, page.places, page.busiest, page.limits].filter { !$0.isHidden }
                if cards.contains(where: { $0.frame.maxX > page.bounds.width + 0.5 || $0.frame.minX < 0 || $0.frame.width < 300 }) { tight.append("\(Int(size.width)) wide: a card runs off the page") }
                let lines = (page.connections.isHidden ? [] : page.connections.list.views) + (page.busiest.isHidden ? [] : page.busiest.list.views)
                if lines.contains(where: { $0.frame.width < 300 }) { tight.append("\(Int(size.width)) wide: a line has no room") }
                if root.sidebar.frame.width != Sidebar.width || page.frame.minX < Sidebar.width { tight.append("\(Int(size.width)) wide: the list is squeezed") }
            }
        }
        check(tight.isEmpty, "window: from the smallest size to a large one everything has its room\(tight.isEmpty ? "" : ": " + tight.joined(separator: "; "))")
        main.window.setContentSize(MainWindow.size)

        // The panel under the menu bar item.
        let panel = PanelController.shared
        panel.open(under: nil)
        panel.view.refresh(force: true)
        panel.view.layoutSubtreeIfNeeded()
        check(panel.isOpen && panel.panel.frame.maxX < 0, "panel: in a scratch home it opens far off screen")
        check(panel.view.list.views.count == PanelView.most && panel.view.list.views.first?.words[0] == "App Store", "panel: it lists the five busiest apps, the busiest first: \(panel.view.list.views.first?.words[0] ?? "none")")
        check(abs(panel.panel.frame.height - panel.view.fittingHeight) < 1 && panel.panel.frame.width == PanelView.width, "panel: it is as tall as what it holds")
        panel.toggle(under: nil)
        check(!panel.isOpen, "panel: a click on the item puts it away")
        panel.open(under: nil)
        panel.clickedOutside(at: 50)
        panel.toggle(under: nil, at: 50.1)
        check(!panel.isOpen, "panel: the click that put it away does not open it again")
        panel.toggle(under: nil, at: 52)
        check(panel.isOpen, "panel: the next click does")
        panel.close()
        let high = PanelController.frame(size: CGSize(width: 348, height: 400), anchor: CGRect(x: 1000, y: 1056, width: 60, height: 24), screen: CGRect(x: 0, y: 0, width: 1728, height: 1080))
        check(high.maxY <= 1056 && high.midX > 900 && high.midX < 1160, "panel: it hangs under the menu bar item")
        let edge = PanelController.frame(size: CGSize(width: 348, height: 400), anchor: CGRect(x: 1700, y: 1056, width: 60, height: 24), screen: CGRect(x: 0, y: 0, width: 1728, height: 1080))
        check(edge.maxX <= 1728 && edge.minX >= 0, "panel: and stays on the screen at its edge")

        // The menu.
        let menu = AppMenu.build()
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        check(titles == ["Open Dotport", "Show Rates in Menu Bar", "List macOS’s Own Services", "Open at Login", "Colour", "Clear History…", "Check for Updates…", "Look for Updates Daily", "About Dotport", "Quit Dotport"], "menu: it holds what it should, in order: \(titles)")
        let colours = menu.items.first { $0.title == "Colour" }?.submenu?.items ?? []
        check(colours.map(\.title) == Accent.allCases.map(\.title) && colours.filter { $0.state == .on }.map(\.title) == [Preferences.shared.accent.title], "menu: the colours are listed with the chosen one ticked")
        check(menu.items.first { $0.title == "Clear History…" }?.isEnabled == true && menu.items.first { $0.title == "Show Rates in Menu Bar" }?.state == .on, "menu: the history can be cleared when there is one")
        check(StatusItemController.disabled && StatusItemController.shared.item == nil, "menu: a check puts nothing in the real menu bar")
        let icon = StatusItemController.icon(), both = StatusItemController.picture(("13.7M", "1.5M"))
        check(icon.isTemplate && icon.size == CGSize(width: 18, height: 18) && both.size.width == 18 + 3 + StatusItemController.figuresWidth && both.size.height == 18, "menu: the item's picture is the mark, with room for the two rates beside it")
        check(LoginItem.requests == requests && LoginItem.state == .off, "menu: looking at all this asked nothing of the login items")

        // Clearing the history.
        watch.clearHistory()
        root.sidebar.refresh()
        watch.selected = nil
        root.page.refresh()
        check(watch.history.isEmpty && root.page.history.trailing.stringValue == "nothing yet" && root.page.busiest.emptyWords == "Nothing has used the network today while Dotport was open." && root.page.busiest.list.views.isEmpty, "window: with the history cleared the page says there is nothing yet")
        check(root.sidebar.appRows.allSatisfy { $0.total.stringValue.isEmpty } && !root.sidebar.appRows.isEmpty, "window: and the apps still connected are listed without totals")
        check(AppMenu.build().items.first { $0.title == "Clear History…" }?.isEnabled == false, "menu: an empty history cannot be cleared")
        main.close()
        check(!main.isOpen, "window: it closes")
    }
}
