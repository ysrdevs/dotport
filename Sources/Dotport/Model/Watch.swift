import AppKit

/// Bytes a second, each way.
struct Rate: Equatable {
    var down: Double = 0
    var up: Double = 0

    var total: Double { down + up }
}

/// The last minutes of a rate, second by second, newest last.
struct Trace: Equatable {
    static let length = 600
    private(set) var samples: [Rate] = []

    mutating func add(_ rate: Rate) {
        samples.append(rate)
        if samples.count > Self.length { samples.removeFirst(samples.count - Self.length) }
    }

    /// The newest `count` samples, with nothing where there is no sample yet.
    func last(_ count: Int) -> [Rate] {
        let have = samples.suffix(count)
        return [Rate](repeating: Rate(), count: max(count - have.count, 0)) + have
    }

    var peak: Rate {
        Rate(down: samples.map(\.down).max() ?? 0, up: samples.map(\.up).max() ?? 0)
    }
}

/// What is known about one app right now.
struct AppState {
    var identity: AppIdentity
    var rate = Rate()
    /// Since Dotport started.
    var session = Pair()
    /// What is open now, loopback left out.
    var flows: [Flow] = []
    var trace = Trace()
    /// The programs its connections belong to, by name.
    var programs: Set<String> = []
    /// Bytes each open connection moved in the last second, by the connection's id.
    var moving: [String: Pair] = [:]

    var connections: [Flow] { flows.filter { !$0.isListening } }
    var listening: [Flow] { flows.filter(\.isListening) }
    /// How many different far ends its connections have.
    var hosts: Int { Set(connections.map(\.remote).filter { !$0.isEmpty }).count }
}

/// One line of the list of apps.
struct AppRow: Equatable {
    var identity: AppIdentity
    var rate: Rate
    /// What it carried in the chosen range.
    var total: Pair
    var connections: Int
    var connected: Bool
}

/// The one model: takes each look at the network, works out who moved how much, and keeps the history.
@MainActor
final class Watch {
    static let shared = Watch()
    /// Posted after every look at the network.
    static let changed = Notification.Name("DotportWatchChanged")
    /// Posted when what is chosen changes: the app, or the range.
    static let chose = Notification.Name("DotportWatchChose")

    private(set) var apps: [String: AppState] = [:]
    private(set) var mac = Rate()
    private(set) var macTrace = Trace()
    private(set) var macSession = Pair()
    private(set) var history: History
    /// What can be read on this Mac.
    private(set) var reads = Reads()
    /// The clock of the newest look.
    private(set) var now = Date()
    private(set) var readings = 0

    struct Reads: Equatable {
        /// The user's own apps, connection by connection, as it happens.
        var live = true
        /// macOS's own services and other accounts, through nettop.
        var others = true
    }

    /// The app whose page is shown; nil is the whole Mac.
    var selected: String? {
        didSet { if selected != oldValue { NotificationCenter.default.post(name: Self.chose, object: nil) } }
    }

    var range: History.Range {
        get { History.Range(rawValue: Preferences.shared.range) ?? .today }
        set {
            guard newValue != range else { return }
            Preferences.shared.range = newValue.rawValue
            NotificationCenter.default.post(name: Self.chose, object: nil)
        }
    }

    /// Finds the app behind a connection. The real answer comes from the process list; checks and pictures
    /// put their own in.
    var identify: (Flow) -> AppIdentity = { flow in
        SystemFacts.identity(pid: flow.pid, name: flow.process, assumeOwn: !flow.sampled)
    }

    private var source: ReadingSource?
    private var known: [String: Pair] = [:]
    private var owners: [pid_t: AppIdentity] = [:]
    private var sampled: [Flow] = []
    private var primed = false
    private var primedSampled = false
    private var lastTime: TimeInterval?
    private var lastLink: LinkTotals?
    private var lastSave: TimeInterval = 0
    /// When nettop last gave a sample, and what each app's sampled connections moved a second between the
    /// last two. Held until the next, so a sample that comes late is not shown as one second of twice as much
    /// and one of nothing.
    private var lastSample: TimeInterval?
    private var held: [String: Rate] = [:]

    init(history: History? = nil) {
        self.history = history ?? History(url: App.home.appendingPathComponent("history.json"))
    }

    // MARK: Running

    /// Starts looking: at this Mac, or at a made-up one in a scratch home.
    func start() {
        guard source == nil else { return }
        if App.scratchHome != nil, !CommandLine.arguments.contains("--real-network") {
            let demo = DemoSource(scene: Demo.scene(App.environment["DOTPORT_DEMO"] ?? "busy"))
            demo.prepare(self)
            source = demo
        } else {
            source = SystemSource()
        }
        source?.readsOthers = Preferences.shared.showsSystem
        history.trim(now: Date())
        source?.start { [weak self] reading in self?.take(reading, at: Date()) }
    }

    func stop() {
        source?.stop()
        source = nil
        history.save()
    }

    /// The list of macOS's own services was switched on or off: they are only read while it is on.
    func readOthers(_ on: Bool) {
        source?.readsOthers = on
    }

    func use(_ source: ReadingSource?) {
        self.source?.stop()
        self.source = source
    }

    func replaceHistory(_ history: History) {
        self.history = history
    }

    func clearHistory() {
        history.clear()
        history.save()
        for key in apps.keys { apps[key]?.session = Pair() }
        apps = apps.filter { !$0.value.flows.isEmpty }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // MARK: Taking a look in

    func note(_ reads: Reads) {
        self.reads = reads
    }

    func take(_ reading: Reading, at date: Date) {
        ingest(reading, at: date)
        if reading.time - lastSave > 60 {
            lastSave = reading.time
            history.trim(now: date)
            history.save()
        }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Works one look into the rates, the totals and the history. Nothing else changes them.
    func ingest(_ reading: Reading, at date: Date) {
        now = date
        readings += 1
        let seconds = lastTime.map { min(max(reading.time - $0, 0.2), 30) }
        lastTime = reading.time

        if reading.sampledOthers { sampled = reading.flows.filter(\.sampled) }
        if reading.othersOff {
            // When they are read again, what their connections carried in between is not this moment's.
            sampled = []
            primedSampled = false
            lastSample = nil
            held = [:]
        }
        let live = reading.flows.filter { !$0.sampled }
        let open = (live + sampled).filter { !$0.loopback }
        let ended = reading.ended.filter { !$0.loopback }

        // Whose each connection is. A process keeps its answer for as long as it has connections.
        var owner: [String: AppIdentity] = [:]
        var pids = Set<pid_t>()
        for flow in open + ended {
            pids.insert(flow.pid)
            let identity = owners[flow.pid] ?? identify(flow)
            owners[flow.pid] = identity
            owner[flow.id] = identity
        }

        // The ports each process listens on, to tell a connection made to this Mac from one made by it.
        var listening: [pid_t: Set<Int>] = [:]
        for flow in open where flow.isListening { listening[flow.pid, default: []].insert(flow.localPort) }

        var moved: [String: Pair] = [:]
        var movedSampled: [String: Pair] = [:]
        var moving: [String: [String: Pair]] = [:]
        func count(_ flow: Flow, closing: Bool) {
            guard let identity = owner[flow.id] else { return }
            let before = known[flow.id]
            var step = Pair()
            if let before {
                step = Pair(down: flow.received >= before.down ? flow.received - before.down : 0, up: flow.sent >= before.up ? flow.sent - before.up : 0)
            } else if flow.sampled ? primedSampled : primed {
                // Not there at the last look: all of it is new.
                step = Pair(down: flow.received, up: flow.sent)
            }
            if closing { known[flow.id] = nil } else { known[flow.id] = Pair(down: flow.received, up: flow.sent) }
            guard !step.isZero else { return }
            moved[identity.key, default: Pair()] += step
            if flow.sampled { movedSampled[identity.key, default: Pair()] += step }
            if !closing { moving[identity.key, default: [:]][flow.id] = step }
            history.add(identity, place: flow.isListening ? nil : Place(flow, listening: listening[flow.pid] ?? []), step, at: date)
        }
        open.forEach { count($0, closing: false) }
        ended.forEach { count($0, closing: true) }

        // What is no longer open is forgotten, except what nettop was not asked about this time.
        let ids = Set(open.map(\.id))
        known = known.filter { ids.contains($0.key) }
        owners = owners.filter { pids.contains($0.key) }
        primed = true
        if reading.sampledOthers {
            primedSampled = true
            let span = lastSample.map { min(max(reading.time - $0, 0.2), 30) }
            lastSample = reading.time
            held = [:]
            if let span {
                for (key, step) in movedSampled { held[key] = Rate(down: Double(step.down) / span, up: Double(step.up) / span) }
            }
        }

        var flowsByApp: [String: [Flow]] = [:]
        for flow in open { if let identity = owner[flow.id] { flowsByApp[identity.key, default: []].append(flow) } }
        for flow in open + ended {
            guard let identity = owner[flow.id], apps[identity.key] == nil else { continue }
            apps[identity.key] = AppState(identity: identity)
        }
        for key in apps.keys {
            guard var state = apps[key] else { continue }
            let step = moved[key] ?? Pair()
            state.flows = flowsByApp[key] ?? []
            state.programs = Set(state.flows.map(\.process).filter { !$0.isEmpty })
            state.session += step
            state.moving = moving[key] ?? [:]
            if let seconds {
                let slow = movedSampled[key] ?? Pair(), steady = held[key] ?? Rate()
                state.rate = Rate(down: Double(step.down - slow.down) / seconds + steady.down, up: Double(step.up - slow.up) / seconds + steady.up)
                state.trace.add(state.rate)
            }
            if let fresh = state.flows.first.flatMap({ owner[$0.id] }), fresh != state.identity { state.identity = fresh }
            apps[key] = state
        }

        // An app that has had nothing open and moved nothing for as long as a chart remembers is let go. What
        // it carried stays in the history.
        if readings % 60 == 0 {
            apps = apps.filter { !$0.value.flows.isEmpty || $0.value.trace.peak.total > 0 || $0.key == selected }
        }

        // The Mac as a whole, from its interfaces where they can be read and from the apps' sum where not.
        var step = moved.values.reduce(Pair(), +)
        if let link = reading.link {
            if let before = lastLink {
                step = Pair(down: link.received >= before.received ? link.received - before.received : 0, up: link.sent >= before.sent ? link.sent - before.sent : 0)
            } else {
                step = Pair()
            }
            lastLink = link
        }
        macSession += step
        if let seconds {
            mac = Rate(down: Double(step.down) / seconds, up: Double(step.up) / seconds)
            macTrace.add(mac)
        }
    }

    // MARK: What the views ask

    /// The list of apps for a range: everything connected now and everything with history in the range, the
    /// busiest first.
    func rows(system: Bool, range: History.Range? = nil) -> [AppRow] {
        let range = range ?? self.range
        let totals = history.totals(range, now: now)
        var rows: [String: AppRow] = [:]
        for (key, state) in apps where state.identity.system == system {
            guard !state.flows.isEmpty || totals[key] != nil else { continue }
            rows[key] = AppRow(identity: state.identity, rate: state.rate, total: totals[key] ?? Pair(), connections: state.connections.count, connected: !state.flows.isEmpty)
        }
        for (key, total) in totals where rows[key] == nil {
            guard let note = history.apps[key], note.system == system, apps[key] == nil else { continue }
            rows[key] = AppRow(identity: AppIdentity(key: key, name: note.name, path: note.path, system: note.system), rate: Rate(), total: total, connections: 0, connected: false)
        }
        return rows.values.sorted {
            if $0.total.total != $1.total.total { return $0.total.total > $1.total.total }
            if $0.connected != $1.connected { return $0.connected }
            return $0.identity.name.localizedCaseInsensitiveCompare($1.identity.name) == .orderedAscending
        }
    }

    /// The busiest apps right now, for the panel under the menu bar item.
    func busiest(_ count: Int) -> [AppRow] {
        let totals = history.totals(.today, now: now)
        return apps.values.filter { !$0.flows.isEmpty || $0.rate.total > 0 }
            .sorted {
                if $0.rate.total != $1.rate.total { return $0.rate.total > $1.rate.total }
                let a = totals[$0.identity.key]?.total ?? 0, b = totals[$1.identity.key]?.total ?? 0
                return a != b ? a > b : $0.identity.name < $1.identity.name
            }
            .prefix(count)
            .map { AppRow(identity: $0.identity, rate: $0.rate, total: totals[$0.identity.key] ?? Pair(), connections: $0.connections.count, connected: !$0.flows.isEmpty) }
    }

    func identity(_ key: String) -> AppIdentity? {
        if let state = apps[key] { return state.identity }
        return history.apps[key].map { AppIdentity(key: key, name: $0.name, path: $0.path, system: $0.system) }
    }

    /// How many connections are open on the whole Mac, and to how many apps they belong.
    var counts: (connections: Int, apps: Int) {
        let busy = apps.values.filter { !$0.connections.isEmpty }
        return (busy.reduce(0) { $0 + $1.connections.count }, busy.count)
    }
}
