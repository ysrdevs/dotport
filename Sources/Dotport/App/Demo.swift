import AppKit

/// A made-up Mac for pictures and checks. Nobody's real Mac is in it: the apps are ones that come with every
/// Mac, so their icons are there to show, and every address is from the ranges set aside for examples
/// (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24, 2001:db8::/32) or from a home network's own range.
enum Demo {
    /// How an app's traffic moves over time.
    enum Shape {
        /// A long download: nearly level, with a short dip now and then.
        case steady
        /// Pages being opened: a few busy seconds, then little.
        case bursts
        /// Something played: a piece fetched every so often.
        case chunks
        /// A trickle with a blip now and then.
        case blips
        /// A call: level both ways.
        case call
        case idle
    }

    struct Link {
        var address: String
        var port: Int
        var transport: Transport = .tcp
        /// The part of the program's traffic that goes this way.
        var share: Double
        /// The helper that holds the connection, where it is not the app itself.
        var process: String?
        /// Made to this Mac, to the port given.
        var incoming = false
    }

    struct Program {
        var identity: AppIdentity
        /// Bytes a second at its busiest.
        var down: Double
        var up: Double
        var shape: Shape
        var links: [Link]
        /// Ports it waits on.
        var listens: [Int] = []
        /// How much of each day it is in use, for the made-up history.
        var use: Double = 0.2
    }

    struct Scene {
        var programs: [Program] = []
        var selected: String?
        var history = true
    }

    /// Debug: DOTPORT_NOW=2026-12-06T21:40:00 fixes the clock of a made-up Mac, so a picture taken at any hour
    /// shows the same day.
    static let now: Date = {
        guard let text = App.environment["DOTPORT_NOW"] else { return Date() }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: text) ?? Date()
    }()

    private static func app(_ name: String, _ key: String, _ path: String, system: Bool = false) -> AppIdentity {
        AppIdentity(key: key, name: name, path: path, system: system)
    }

    private static func service(_ name: String) -> AppIdentity {
        AppIdentity(key: "program:" + name, name: name, path: nil, system: true)
    }

    static let safari = app("Safari", "com.apple.Safari", "/Applications/Safari.app")
    static let store = app("App Store", "com.apple.AppStore", "/System/Applications/App Store.app")
    static let music = app("Music", "com.apple.Music", "/System/Applications/Music.app")
    static let facetime = app("FaceTime", "com.apple.FaceTime", "/System/Applications/FaceTime.app")
    static let mail = app("Mail", "com.apple.mail", "/System/Applications/Mail.app")
    static let messages = app("Messages", "com.apple.MobileSMS", "/System/Applications/Messages.app")
    static let tv = app("TV", "com.apple.TV", "/System/Applications/TV.app")
    static let photos = app("Photos", "com.apple.Photos", "/System/Applications/Photos.app")
    static let maps = app("Maps", "com.apple.Maps", "/System/Applications/Maps.app")
    static let terminal = app("Terminal", "com.apple.Terminal", "/System/Applications/Utilities/Terminal.app")

    /// The made-up Mac of a picture. Debug: DOTPORT_DEMO=busy, quiet, download, new or empty chooses it.
    static func scene(_ name: String) -> Scene {
        var scene = Scene()
        let web = "com.apple.WebKit.Networking"
        var programs: [Program] = [
            Program(identity: store, down: 11_800_000, up: 96_000, shape: .steady, links: [
                Link(address: "203.0.113.24", port: 443, share: 0.82),
                Link(address: "203.0.113.25", port: 443, share: 0.17),
                Link(address: "198.51.100.61", port: 443, share: 0.01),
            ], use: 0.03),
            Program(identity: safari, down: 2_900_000, up: 240_000, shape: .bursts, links: [
                Link(address: "198.51.100.14", port: 443, share: 0.46, process: web),
                Link(address: "2001:db8:4c2::1f", port: 443, transport: .udp, share: 0.31, process: web),
                Link(address: "203.0.113.80", port: 443, share: 0.12, process: web),
                Link(address: "192.0.2.133", port: 443, share: 0.07, process: web),
                Link(address: "198.51.100.200", port: 80, share: 0.03, process: web),
                Link(address: "192.0.2.9", port: 443, share: 0.01),
            ], use: 0.42),
            Program(identity: facetime, down: 1_150_000, up: 980_000, shape: .call, links: [
                Link(address: "192.0.2.77", port: 3478, transport: .udp, share: 0.97, process: "avconferenced"),
                Link(address: "198.51.100.5", port: 5223, share: 0.03),
            ], use: 0.05),
            Program(identity: music, down: 760_000, up: 21_000, shape: .chunks, links: [
                Link(address: "203.0.113.140", port: 443, share: 0.94),
                Link(address: "198.51.100.61", port: 443, share: 0.06),
            ], use: 0.3),
            Program(identity: mail, down: 310_000, up: 88_000, shape: .blips, links: [
                Link(address: "192.0.2.25", port: 993, share: 0.8),
                Link(address: "192.0.2.26", port: 587, share: 0.2),
            ], use: 0.25),
            Program(identity: messages, down: 42_000, up: 30_000, shape: .blips, links: [
                Link(address: "198.51.100.5", port: 5223, share: 1),
            ], use: 0.2),
            Program(identity: terminal, down: 18_000, up: 9_000, shape: .blips, links: [
                Link(address: "192.168.1.20", port: 22, share: 1, process: "ssh"),
            ], use: 0.12),
            Program(identity: photos, down: 0, up: 0, shape: .idle, links: [
                Link(address: "203.0.113.9", port: 443, share: 1),
            ], use: 0.02),
            Program(identity: service("cloudd"), down: 180_000, up: 420_000, shape: .bursts, links: [
                Link(address: "203.0.113.9", port: 443, share: 1),
            ], use: 0.18),
            Program(identity: service("mDNSResponder"), down: 3_800, up: 2_100, shape: .blips, links: [
                Link(address: "192.168.1.1", port: 53, transport: .udp, share: 0.7),
                Link(address: "224.0.0.251", port: 5353, transport: .udp, share: 0.3),
            ], use: 0.9),
            Program(identity: service("apsd"), down: 1_200, up: 700, shape: .blips, links: [
                Link(address: "198.51.100.5", port: 5223, share: 1),
            ], use: 0.9),
            Program(identity: service("trustd"), down: 9_000, up: 2_500, shape: .blips, links: [
                Link(address: "192.0.2.201", port: 80, share: 1),
            ], use: 0.3),
            Program(identity: app("Control Center", "com.apple.controlcenter", "/System/Library/CoreServices/ControlCenter.app", system: true), down: 0, up: 0, shape: .idle, links: [], listens: [7000, 5000], use: 0),
        ]
        scene.selected = safari.key
        switch name {
        case "empty", "new":
            programs = []
            scene.history = false
            scene.selected = nil
        case "quiet":
            programs = programs.filter { [mail.key, messages.key, "program:mDNSResponder", "program:apsd", safari.key].contains($0.identity.key) }
            for index in programs.indices where programs[index].identity == safari { programs[index].shape = .blips }
            scene.selected = nil
        case "download":
            scene.selected = store.key
        case "call":
            scene.selected = facetime.key
        case "overview":
            scene.selected = nil
        default:
            break
        }
        // Debug: DOTPORT_SELECT=Music opens that app's page; "all" opens the whole Mac's.
        if let chosen = App.environment["DOTPORT_SELECT"] {
            scene.selected = programs.first { $0.identity.name.caseInsensitiveCompare(chosen) == .orderedSame }?.identity.key
        }
        scene.programs = programs
        return scene
    }

    /// A number from 0 up to 1 that is always the same for the same words and count.
    static func chance(_ words: String, _ count: Int) -> Double {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in words.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        hash = hash &+ UInt64(bitPattern: Int64(count)) &* 0x9E3779B97F4A7C15
        hash = (hash ^ (hash >> 30)) &* 0xBF58476D1CE4E5B9
        hash = (hash ^ (hash >> 27)) &* 0x94D049BB133111EB
        hash ^= hash >> 31
        return Double(hash >> 11) / Double(1 << 53)
    }

    /// How busy a program is at second `t`, from 0 to a little over 1.
    static func level(_ shape: Shape, _ name: String, _ t: Int) -> Double {
        let wobble = chance(name, t)
        switch shape {
        case .steady:
            if (t + Int(chance(name, 1) * 40)) % 97 >= 90 { return 0.22 + wobble * 0.1 }
            return 0.82 + 0.1 * sin(Double(t) / 9) + wobble * 0.1
        case .bursts:
            // Pages: a few busy seconds that tail off, at no fixed beat, and a trickle between them.
            let block = t / 6, within = Double(t % 6)
            let busy = chance(name, 5000 + block)
            if busy > 0.72 { return (0.35 + busy * 0.75) * (1 - within / 9) * (0.7 + wobble * 0.5) }
            if busy > 0.6 { return 0.12 + wobble * 0.14 }
            return 0.02 + wobble * 0.05
        case .chunks:
            // A player filling its buffer: a full second or two, then nothing for a while.
            let block = t / 4
            return chance(name, 7000 + block) > 0.7 && t % 4 < 2 ? 0.8 + wobble * 0.2 : 0.015
        case .blips:
            return chance(name, t / 2) > 0.86 ? 0.5 + wobble * 0.5 : 0.01 + wobble * 0.02
        case .call:
            return 0.86 + wobble * 0.14
        case .idle:
            return 0
        }
    }

    /// A week of made-up history ending at `now`: busy by day, quiet by night.
    static func history(for scene: Scene, now: Date, calendar: Calendar = .current) -> History {
        let history = History(url: nil, calendar: calendar)
        guard scene.history else { return history }
        let today = calendar.startOfDay(for: now)
        let thisHour = calendar.component(.hour, from: now)
        for program in scene.programs where !program.links.isEmpty {
            let name = program.identity.key
            for day in 0..<7 {
                guard let start = calendar.date(byAdding: .day, value: -day, to: today) else { continue }
                let dayFactor = 0.45 + chance(name, 100 + day) * 0.9
                for hour in 0..<24 {
                    if day == 0, hour > thisHour { continue }
                    let awake = program.identity.system ? 1.0 : max(0, sin(Double(hour - 7) / 17 * .pi))
                    var part = awake * dayFactor * program.use * (0.35 + chance(name, day * 24 + hour) * 1.3)
                    let current = day == 0 && hour == thisHour
                    if !program.identity.system, !current, chance(name, 900 + day * 24 + hour) > 0.82 { part = 0 }
                    if day == 0, hour == thisHour { part *= Double(calendar.component(.minute, from: now)) / 60 }
                    let peakDown = program.shape == .idle ? 400_000.0 : program.down
                    let peakUp = program.shape == .idle ? 60_000.0 : program.up
                    let down = peakDown * 3600 * part * 0.5, up = peakUp * 3600 * part * 0.5
                    guard down + up >= 1, let date = calendar.date(byAdding: .hour, value: hour, to: start) else { continue }
                    for link in program.links {
                        let bytes = Pair(down: UInt64(down * link.share), up: UInt64(up * link.share))
                        history.add(program.identity, place: Place(address: link.address, port: link.port, transport: link.transport, incoming: link.incoming), bytes, at: date)
                    }
                }
            }
        }
        return history
    }
}

/// The made-up Mac's network, second by second.
@MainActor
final class DemoSource: ReadingSource {
    var readsOthers = true
    let scene: Demo.Scene
    private var timer: Timer?
    private var second = 0
    private var counters: [String: (received: Double, sent: Double)] = [:]
    private var link = (received: 0.0, sent: 0.0)
    private var identities: [pid_t: AppIdentity] = [:]

    /// How many seconds of traffic are already behind a made-up Mac when it is first shown.
    static let lead = 300

    init(scene: Demo.Scene) {
        self.scene = scene
    }

    /// Puts the made-up Mac into a model: who owns what, a week of history, and the last few minutes.
    func prepare(_ watch: Watch) {
        for (index, program) in scene.programs.enumerated() {
            for offset in 0..<10 { identities[pid_t(1000 + index * 10 + offset)] = program.identity }
        }
        let identities = identities
        watch.identify = { flow in
            identities[flow.pid] ?? AppIdentity(key: "program:" + flow.process, name: flow.process, path: nil, system: flow.sampled)
        }
        watch.note(Watch.Reads(live: App.environment["DOTPORT_READS"] != "none", others: !["none", "own"].contains(App.environment["DOTPORT_READS"] ?? "")))
        let now = Demo.now
        // The last minutes first, into a history that is thrown away, so that they are not counted on top of
        // the made-up week.
        watch.replaceHistory(History(url: nil))
        for _ in 0..<Self.lead {
            watch.ingest(next(), at: now.addingTimeInterval(Double(second - Self.lead)))
        }
        watch.replaceHistory(Demo.history(for: scene, now: now))
        watch.selected = scene.selected
    }

    /// The look for the next second.
    func next() -> Reading {
        second += 1
        var reading = Reading(time: Double(second))
        reading.sampledOthers = true
        var down = 0.0, up = 0.0
        for (index, program) in scene.programs.enumerated() {
            let level = Demo.level(program.shape, program.identity.key, second)
            for (number, link) in program.links.enumerated() {
                let id = "d\(index).\(number)"
                var count = counters[id] ?? (0, 0)
                let stepDown = program.down * level * link.share, stepUp = program.up * level * link.share
                count.received += stepDown
                count.sent += stepUp
                counters[id] = count
                if Address.kind(link.address) != .loopback { down += stepDown; up += stepUp }
                var flow = Flow(id: id, pid: pid_t(1000 + index * 10 + (link.process == nil ? 0 : 1)), process: link.process ?? program.identity.name,
                                transport: link.transport, localPort: link.incoming ? link.port : 49152 + (index * 131 + number * 17) % 16000,
                                remote: link.address, remotePort: link.incoming ? 50000 + number : link.port,
                                received: UInt64(count.received), sent: UInt64(count.sent))
                flow.state = link.transport == .tcp ? .open : .none
                flow.sampled = program.identity.system && program.identity.path == nil
                reading.flows.append(flow)
            }
            for port in program.listens {
                var flow = Flow(id: "d\(index).l\(port)", pid: pid_t(1000 + index * 10), process: program.identity.name, transport: .tcp, localPort: port, remote: "", remotePort: 0, received: 0, sent: 0)
                flow.state = .listening
                flow.sampled = program.identity.system && program.identity.path == nil
                reading.flows.append(flow)
            }
        }
        // The interfaces count a little more than the connections: every packet has a wrapper.
        link.received += down * 1.03
        link.sent += up * 1.03
        reading.link = LinkTotals(received: UInt64(link.received), sent: UInt64(link.sent))
        return reading
    }

    func start(_ deliver: @escaping @MainActor (Reading) -> Void) {
        guard timer == nil, !Look.still else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                deliver(self.next())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
