import Darwin
import Foundation

/// The connections of this account's programs, as macOS's own network statistics hand them over.
///
/// The part of macOS that `nettop` and Activity Monitor read is a framework with no public header. It is
/// looked up by name when the app starts, so a Mac that no longer has it only loses this reader. An ordinary
/// app is told about the sockets of its own account; macOS's own services and other accounts need a right
/// only Apple's tools have, and those are read through `nettop` instead (`Nettop`).
///
/// Each connection is announced once, described and counted when asked, and counted one last time as it
/// closes, so a connection that lives for a moment between two looks is still counted in full.
final class NStatReader: @unchecked Sendable {
    private typealias Manager = OpaquePointer
    private typealias Source = OpaquePointer
    private typealias Create = @convention(c) (CFAllocator?, DispatchQueue, @escaping @convention(block) (Source, UnsafeRawPointer?) -> Void) -> Manager?
    private typealias Add = @convention(c) (Manager, Int32, Int32) -> Int32
    private typealias SetDictionary = @convention(c) (Source, @escaping @convention(block) (NSDictionary) -> Void) -> Void
    private typealias SetBlock = @convention(c) (Source, @escaping @convention(block) () -> Void) -> Void
    private typealias Query = @convention(c) (Manager, (@convention(block) () -> Void)?) -> Void
    private typealias Destroy = @convention(c) (Manager) -> Void

    private struct Calls {
        let create: Create
        let addTCP: Add
        let addUDP: Add
        let setDescription: SetDictionary
        let setCounts: SetDictionary
        let setRemoved: SetBlock
        let update: Query
        let destroy: Destroy?
    }

    private static let calls: Calls? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_NOW) else { return nil }
        func find<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let create = find("NStatManagerCreate", Create.self),
              let addTCP = find("NStatManagerAddAllTCPWithFilter", Add.self),
              let addUDP = find("NStatManagerAddAllUDPWithFilter", Add.self),
              let setDescription = find("NStatSourceSetDescriptionBlock", SetDictionary.self),
              let setCounts = find("NStatSourceSetCountsBlock", SetDictionary.self),
              let setRemoved = find("NStatSourceSetRemovedBlock", SetBlock.self),
              let update = find("NStatManagerQueryAllSourcesUpdate", Query.self)
        else { return nil }
        return Calls(create: create, addTCP: addTCP, addUDP: addUDP, setDescription: setDescription, setCounts: setCounts, setRemoved: setRemoved, update: update, destroy: find("NStatManagerDestroy", Destroy.self))
    }()

    /// Whether this Mac has the framework and every call the reader needs.
    static var available: Bool { calls != nil }

    private final class Record {
        var facts: NSDictionary?
        var counts: NSDictionary?
    }

    private let queue = DispatchQueue(label: "com.ysr.dotport.nstat", qos: .utility)
    private var manager: Manager?
    private var records: [Int: Record] = [:]
    private var ended: [Flow] = []
    private var serial = 0

    /// Starts listening. False when the framework is not there or refuses.
    func start() -> Bool {
        guard let calls = Self.calls else { return false }
        return queue.sync {
            guard manager == nil else { return true }
            // Called on the queue for every socket macOS tells about.
            let made = calls.create(nil, queue) { [weak self] source, _ in
                guard let self else { return }
                self.serial += 1
                let id = self.serial
                let record = Record()
                self.records[id] = record
                calls.setDescription(source) { record.facts = $0 }
                calls.setCounts(source) { record.counts = $0 }
                calls.setRemoved(source) {
                    if let flow = Self.flow(id: id, record) { self.ended.append(flow) }
                    self.records[id] = nil
                }
            }
            guard let made else { return false }
            manager = made
            _ = calls.addTCP(made, 0, 0)
            _ = calls.addUDP(made, 0, 0)
            return true
        }
    }

    func stop() {
        queue.sync {
            if let manager, let destroy = Self.calls?.destroy { destroy(manager) }
            manager = nil
            records = [:]
            ended = []
        }
    }

    /// Asks macOS for every connection's facts and counts, and hands over what is open and what has closed
    /// since the last time. `done` is called on the reader's own queue.
    func read(_ done: @escaping @Sendable ([Flow], [Flow]) -> Void) {
        queue.async {
            guard let manager = self.manager, let calls = Self.calls else {
                done([], [])
                return
            }
            calls.update(manager) {
                let open = self.records.compactMap { Self.flow(id: $0.key, $0.value) }
                let closed = self.ended
                self.ended = []
                done(open, closed)
            }
        }
    }

    /// A connection from what macOS said about it. Nil until it has been described.
    private static func flow(id: Int, _ record: Record) -> Flow? {
        guard let facts = record.facts else { return nil }
        return flow(id: "n\(id)", facts: facts as? [String: Any] ?? [:], counts: record.counts as? [String: Any])
    }

    /// The same, from plain dictionaries: what the checks feed it.
    static func flow(id: String, facts: [String: Any], counts: [String: Any]?) -> Flow? {
        guard let pid = (facts["processID"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        let provider = facts["provider"] as? String ?? ""
        let transport: Transport = provider.uppercased().hasPrefix("UDP") || provider.uppercased().hasPrefix("QUIC") ? .udp : .tcp
        let local = (facts["localAddress"] as? Data).flatMap(Address.read)
        let remote = (facts["remoteAddress"] as? Data).flatMap(Address.read)
        let numbers = counts ?? facts
        var flow = Flow(id: id, pid: pid, process: facts["processName"] as? String ?? "", transport: transport,
                        localPort: local?.port ?? 0, remote: remote?.address ?? "", remotePort: remote?.port ?? 0,
                        received: (numbers["rxBytes"] as? NSNumber)?.uint64Value ?? 0, sent: (numbers["txBytes"] as? NSNumber)?.uint64Value ?? 0)
        flow.loopback = facts["ifLoopback"] != nil || Address.kind(flow.remote) == .loopback || (flow.remote.isEmpty && Address.kind(local?.address ?? "") == .loopback)
        if transport == .tcp { flow.state = state(facts["TCPState"] as? String ?? "") }
        return flow
    }

    static func state(_ name: String) -> Flow.State {
        switch name {
        case "Listen": return .listening
        case "Established": return .open
        case "SynSent", "SynReceived": return .connecting
        case "": return .none
        default: return .closing
        }
    }
}
