import Foundation

/// Something that looks at a network once a second and hands over what it saw: this Mac, or a made-up one.
@MainActor
protocol ReadingSource: AnyObject {
    /// Whether macOS's own services and other accounts are read too. Reading them is what costs most, so it
    /// stops while their list is switched off.
    var readsOthers: Bool { get set }
    func start(_ deliver: @escaping @MainActor (Reading) -> Void)
    func stop()
}

/// This Mac's network, read three ways and put together.
///
/// - The user's own apps come from macOS's network statistics as they happen (`NStatReader`).
/// - macOS's own services and other accounts come from `nettop`, left running (`NettopStream`): a sample every
///   second.
/// - The Mac's total comes from its interfaces' counters (`LinkCounter`).
///
/// Nothing here opens a connection, and nothing is asked of any server.
@MainActor
final class SystemSource: ReadingSource {
    var readsOthers = true {
        didSet { box.readsOthers = readsOthers }
    }

    /// What the reading thread shares with the main one.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var _busy = false
        private var _readsOthers = true
        var readsOthers: Bool {
            get { lock.lock(); defer { lock.unlock() }; return _readsOthers }
            set { lock.lock(); _readsOthers = newValue; lock.unlock() }
        }
        /// When nettop last gave a sample, and when it was last started. Only the reading queue touches them.
        var lastSample: TimeInterval = -100
        var lastStart: TimeInterval = -100
        private var since: TimeInterval = 0

        /// False if a look is already under way: then this one is left out. A look that has not come back
        /// after ten seconds is given up on, so one question macOS never answers does not stop the reading.
        func begin() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let now = ProcessInfo.processInfo.systemUptime
            if _busy, now - since < 10 { return false }
            _busy = true
            since = now
            return true
        }

        func end() {
            lock.lock()
            _busy = false
            lock.unlock()
        }
    }

    private let box = Box()
    private let reader = NStatReader()
    private let stream = NettopStream()
    private let work = DispatchQueue(label: "com.ysr.dotport.read", qos: .utility)
    private var timer: DispatchSourceTimer?

    /// How long between two single runs of nettop, where it will not stay running.
    nonisolated static let singleSpacing: TimeInterval = 5

    func start(_ deliver: @escaping @MainActor (Reading) -> Void) {
        guard timer == nil else { return }
        let live = reader.start()
        let others = FileManager.default.isExecutableFile(atPath: Nettop.tool)
        Watch.shared.note(Watch.Reads(live: live, others: others))
        let reader = reader
        let stream = stream
        let box = box
        let work = work
        let links = LinkCounter()
        let me = getuid()

        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.schedule(deadline: .now(), repeating: 1.0, leeway: .milliseconds(20))
        timer.setEventHandler {
            guard box.begin() else { return }
            let finish: @Sendable ([Flow], [Flow]) -> Void = { open, closed in
                work.async {
                    var reading = Reading(time: ProcessInfo.processInfo.systemUptime, flows: open, ended: closed)
                    if others, live, !box.readsOthers {
                        if stream.interval != 0 { stream.stop() }
                        reading.othersOff = true
                    } else if others {
                        // One nettop is kept running and gives a sample a second. It costs the same however
                        // far apart its samples are, so they are never further apart than that.
                        if stream.interval == 0, reading.time - box.lastStart >= 3 {
                            box.lastStart = reading.time
                            stream.start(every: 1)
                        }
                        var text = stream.take()
                        // Where it will not stay running, it is run once now and then.
                        if text == nil, stream.interval == 0, reading.time - box.lastSample >= Self.singleSpacing { text = Nettop.run() }
                        if let text {
                            box.lastSample = reading.time
                            reading.sampledOthers = true
                            // What macOS already tells as it happens is not taken twice.
                            let told = Set(open.map(\.pid))
                            for flow in Nettop.parse(text) {
                                if live {
                                    if told.contains(flow.pid) { continue }
                                    // A process of the user's own, or one already gone: macOS told about it itself.
                                    guard let uid = SystemFacts.uid(flow.pid), uid != me else { continue }
                                }
                                reading.flows.append(flow)
                            }
                        }
                    }
                    reading.link = links.advance(LinkCounter.read())
                    box.end()
                    DispatchQueue.main.async { MainActor.assumeIsolated { deliver(reading) } }
                }
            }
            if live { reader.read(finish) } else { finish([], []) }
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        reader.stop()
        stream.stop()
    }
}
