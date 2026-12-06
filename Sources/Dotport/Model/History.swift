import Foundation

/// Bytes one way and the other.
struct Pair: Equatable, Codable {
    var down: UInt64 = 0
    var up: UInt64 = 0

    var total: UInt64 { down + up }
    var isZero: Bool { down == 0 && up == 0 }

    init(down: UInt64 = 0, up: UInt64 = 0) {
        self.down = down
        self.up = up
    }

    static func + (a: Pair, b: Pair) -> Pair { Pair(down: a.down + b.down, up: a.up + b.up) }
    static func += (a: inout Pair, b: Pair) { a = a + b }

    // Kept as two numbers in a row: the file holds a great many of these.
    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        down = try list.decode(UInt64.self)
        up = try list.decode(UInt64.self)
    }

    func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(down)
        try list.encode(up)
    }
}

/// Where traffic went: an address and the port there. For a connection somebody made to this Mac, the address
/// it came from and the port here.
struct Place: Hashable {
    var address: String
    var port: Int
    var transport: Transport
    var incoming = false

    /// Everything past the number of places kept for one app and day.
    static let others = Place(address: "…", port: 0, transport: .tcp)

    var key: String { "\(address)|\(port)|\(transport.rawValue)|\(incoming ? "in" : "")" }

    init(address: String, port: Int, transport: Transport, incoming: Bool = false) {
        self.address = address
        self.port = port
        self.transport = transport
        self.incoming = incoming
    }

    init?(key: String) {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, let port = Int(parts[1]), let transport = Transport(rawValue: parts[2]) else { return nil }
        self.init(address: parts[0], port: port, transport: transport, incoming: parts[3] == "in")
    }

    /// The place a connection counts under. A connection to a port the same program listens on was made to
    /// this Mac, not by it.
    init(_ flow: Flow, listening: Set<Int>) {
        let incoming = flow.transport == .tcp && listening.contains(flow.localPort) && !flow.remote.isEmpty
        self.init(address: flow.remote, port: incoming || flow.remote.isEmpty ? flow.localPort : flow.remotePort, transport: flow.transport, incoming: incoming)
    }
}

/// How much each app sent and received, hour by hour, and where to, day by day. Kept in one file on this Mac
/// for eight days and never sent anywhere.
final class History {
    enum Range: String, CaseIterable {
        case today, week

        var title: String { self == .today ? "Today" : "7 Days" }
        var words: String { self == .today ? "today" : "in 7 days" }
    }

    struct AppNote: Codable, Equatable {
        var name: String
        var path: String?
        var system: Bool
    }

    private struct File: Codable {
        var version = 1
        var apps: [String: AppNote] = [:]
        var hours: [Int: [String: Pair]] = [:]
        var places: [Int: [String: [String: Pair]]] = [:]
    }

    /// How many days are kept, today included.
    static let days = 8
    /// How many places are kept for one app and one day; the rest are added up as one.
    static let mostPlaces = 300

    private var file = File()
    private let url: URL?
    var calendar: Calendar
    private(set) var dirty = false

    /// `url` is where it is kept; nil keeps it in memory only.
    init(url: URL?, calendar: Calendar = .current) {
        self.url = url
        self.calendar = calendar
        guard let url, let data = try? Data(contentsOf: url), let read = try? JSONDecoder().decode(File.self, from: data) else { return }
        file = read
    }

    var apps: [String: AppNote] { file.apps }
    var isEmpty: Bool { file.hours.isEmpty }

    static func hour(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 3600).rounded(.down)) }

    /// The hour a day starts at, where the user is.
    func day(_ date: Date) -> Int { Self.hour(calendar.startOfDay(for: date)) }

    func add(_ app: AppIdentity, place: Place?, _ bytes: Pair, at date: Date) {
        guard !bytes.isZero else { return }
        let note = AppNote(name: app.name, path: app.path, system: app.system)
        if file.apps[app.key] != note { file.apps[app.key] = note }
        file.hours[Self.hour(date), default: [:]][app.key, default: Pair()] += bytes
        if let place {
            let day = day(date)
            var known = file.places[day, default: [:]][app.key, default: [:]]
            let key = known[place.key] != nil || known.count < Self.mostPlaces ? place.key : Place.others.key
            known[key, default: Pair()] += bytes
            file.places[day, default: [:]][app.key] = known
        }
        dirty = true
    }

    /// The first hour of a range that ends now.
    func start(of range: Range, now: Date) -> Int {
        let today = calendar.startOfDay(for: now)
        switch range {
        case .today: return Self.hour(today)
        case .week: return Self.hour(calendar.date(byAdding: .day, value: -6, to: today) ?? today)
        }
    }

    /// What every app carried in a range.
    func totals(_ range: Range, now: Date) -> [String: Pair] {
        let first = start(of: range, now: now)
        var sums: [String: Pair] = [:]
        for (hour, apps) in file.hours where hour >= first {
            for (app, bytes) in apps { sums[app, default: Pair()] += bytes }
        }
        return sums
    }

    func total(_ app: String?, _ range: Range, now: Date) -> Pair {
        bars(app, range, now: now).reduce(Pair(), +)
    }

    /// The bars of a chart: the twenty-four hours of today, or seven days ending today. `app` nil is every app.
    func bars(_ app: String?, _ range: Range, now: Date) -> [Pair] {
        func sum(_ hour: Int) -> Pair {
            guard let apps = file.hours[hour] else { return Pair() }
            if let app { return apps[app] ?? Pair() }
            return apps.values.reduce(Pair(), +)
        }
        let today = calendar.startOfDay(for: now)
        switch range {
        case .today:
            let first = Self.hour(today)
            let next = Self.hour(calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86400))
            return (first..<max(next, first + 1)).map(sum)
        case .week:
            return (0..<7).map { index in
                let from = calendar.date(byAdding: .day, value: index - 6, to: today) ?? today
                let to = calendar.date(byAdding: .day, value: 1, to: from) ?? from.addingTimeInterval(86400)
                return (Self.hour(from)..<max(Self.hour(to), Self.hour(from) + 1)).map(sum).reduce(Pair(), +)
            }
        }
    }

    /// What stands under each bar that gets a label: the hour of the day, or the day of the week.
    func labels(_ range: Range, now: Date) -> [(index: Int, text: String)] {
        switch range {
        case .today:
            return [0, 6, 12, 18].map { ($0, String(format: "%02d", $0)) }
        case .week:
            let today = calendar.startOfDay(for: now)
            let names = calendar.shortWeekdaySymbols
            return (0..<7).map { index in
                let date = calendar.date(byAdding: .day, value: index - 6, to: today) ?? today
                return (index, names[(calendar.component(.weekday, from: date) - 1) % max(names.count, 1)])
            }
        }
    }

    /// Where an app's traffic went in a range, the most first.
    func places(_ app: String, _ range: Range, now: Date) -> [(place: Place, bytes: Pair)] {
        let first = start(of: range, now: now)
        var sums: [String: Pair] = [:]
        for (day, apps) in file.places where day >= first {
            for (key, bytes) in apps[app] ?? [:] { sums[key, default: Pair()] += bytes }
        }
        return sums.compactMap { key, bytes in Place(key: key).map { ($0, bytes) } }
            .sorted { $0.1.total != $1.1.total ? $0.1.total > $1.1.total : $0.0.key < $1.0.key }
    }

    /// Lets go of everything older than the days kept, and of apps nothing is known about any more.
    func trim(now: Date) {
        let today = calendar.startOfDay(for: now)
        let first = Self.hour(calendar.date(byAdding: .day, value: -(Self.days - 1), to: today) ?? today)
        let hours = file.hours.count, places = file.places.count
        file.hours = file.hours.filter { $0.key >= first }
        file.places = file.places.filter { $0.key >= first }
        var alive = Set<String>()
        for apps in file.hours.values { alive.formUnion(apps.keys) }
        let apps = file.apps.count
        file.apps = file.apps.filter { alive.contains($0.key) }
        if hours != file.hours.count || places != file.places.count || apps != file.apps.count { dirty = true }
    }

    func clear() {
        file = File()
        dirty = true
    }

    /// Writes the file if anything changed. Returns whether it is now up to date.
    @discardableResult
    func save() -> Bool {
        guard dirty else { return true }
        guard let url else {
            dirty = false
            return true
        }
        guard let data = try? JSONEncoder().encode(file) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            dirty = false
            return true
        } catch {
            return false
        }
    }
}
