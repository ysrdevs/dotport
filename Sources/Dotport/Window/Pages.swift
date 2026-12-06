import AppKit

/// A small square of colour with a word after it: what a colour in a chart stands for.
final class Legend: FlippedView {
    private let dot = CALayer.plain()
    private let name = Make.label(size: 11.5, weight: .medium, color: Look.label)
    let figures = Make.number(size: 11.5, color: Look.secondary)
    var colour: () -> RGB

    init(_ title: String, colour: @escaping () -> RGB) {
        self.colour = colour
        super.init(frame: .zero)
        wantsLayer = true
        dot.cornerRadius = 2
        layer?.addSublayer(dot)
        name.stringValue = title
        addSubview(name)
        addSubview(figures)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        withoutAnimation {
            dot.frame = CGRect(x: 0, y: 4, width: 8, height: 8)
            dot.backgroundColor = colour().cg()
        }
        name.frame = CGRect(x: 14, y: 0, width: 90, height: 16)
        figures.frame = CGRect(x: 104, y: 0, width: max(bounds.width - 104, 0), height: 16)
    }
}

/// The last minutes, second by second.
final class NowCard: Card {
    let chart = TraceChart()
    private let down = Legend("Download") { Look.accent }
    private let up = Legend("Upload") { Look.up }

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.stringValue = "Now"
        for view in [down, chart, up] as [NSView] { addSubview(view) }
        NotificationCenter.default.addObserver(forName: .lookChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.down.needsLayout = true
                self?.up.needsLayout = true
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func height(for width: CGFloat) -> CGFloat { Self.headHeight + 20 + TraceChart.height + 26 + 12 }

    func set(_ trace: Trace, rate: Rate, slide: Bool) {
        chart.set(trace, slide: slide)
        let seen = trace.last(chart.columns)
        let peak = seen.reduce(Rate()) { Rate(down: max($0.down, $1.down), up: max($0.up, $1.up)) }
        down.figures.stringValue = "now \(Amount.rate(rate.down))  ·  peak \(Amount.rate(peak.down))"
        up.figures.stringValue = "now \(Amount.rate(rate.up))  ·  peak \(Amount.rate(peak.up))"
        let seconds = chart.columns
        let span = seconds >= 120 ? "last \(seconds / 60) minutes" : "last \(seconds) seconds"
        // The second half is said only where there is room for all of it.
        note.stringValue = bounds.width >= 640 ? span + ", each direction on its own scale" : span
        trailing.stringValue = "top \(Amount.rate(chart.top.down)) down, \(Amount.rate(chart.top.up)) up"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let room = content
        down.frame = CGRect(x: room.minX, y: room.minY, width: room.width, height: 16)
        chart.frame = CGRect(x: room.minX, y: room.minY + 22, width: room.width, height: TraceChart.height)
        up.frame = CGRect(x: room.minX, y: chart.frame.maxY + 8, width: room.width, height: 16)
    }
}

/// Today hour by hour, or the last seven days.
final class HistoryCard: Card {
    let chart = BarChart()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(chart)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func height(for width: CGFloat) -> CGFloat { Self.headHeight + BarChart.height + 16 }

    func set(app: String?, watch: Watch) {
        let range = watch.range
        let bars = watch.history.bars(app, range, now: watch.now)
        let current = range == .today ? watch.history.calendar.component(.hour, from: watch.now) : 6
        chart.set(bars, labels: watch.history.labels(range, now: watch.now), current: current)
        let sum = bars.reduce(Pair(), +)
        title.stringValue = range == .today ? "Today" : "Last 7 days"
        note.stringValue = range == .today ? "hour by hour" : "day by day"
        trailing.stringValue = sum.isZero ? "nothing yet" : Say.both(sum)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let room = content
        chart.frame = CGRect(x: room.minX, y: room.minY, width: room.width, height: BarChart.height)
    }
}

/// A card that holds a list of lines, with a line of words when the list is empty and one when it is cut short.
final class ListCard: Card {
    let list = LineList()
    private let empty = Make.label(size: 12, color: Look.secondary)
    private let more = Make.label(size: 11.5, color: Look.tertiary)

    override init(frame: CGRect) {
        super.init(frame: frame)
        for view in [list, empty, more] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    var emptyWords: String { empty.stringValue }
    var moreWords: String { more.stringValue }

    func set(_ lines: [Line], empty words: String, more count: Int = 0, of what: String = "") {
        list.set(lines)
        empty.stringValue = lines.isEmpty ? words : ""
        empty.isHidden = !lines.isEmpty
        more.stringValue = count > 0 ? "and \(count) more \(what)" : ""
        more.isHidden = count == 0
        needsLayout = true
    }

    override func height(for width: CGFloat) -> CGFloat {
        Self.headHeight + (list.views.isEmpty ? 24 : list.height) + (more.isHidden ? 0 : 24) + 12
    }

    override func layout() {
        super.layout()
        let room = content
        list.frame = CGRect(x: room.minX - 8, y: room.minY - 4, width: room.width + 16, height: list.height)
        empty.frame = CGRect(x: room.minX, y: room.minY, width: room.width, height: 16)
        more.frame = CGRect(x: room.minX, y: list.frame.maxY + 6, width: room.width, height: 15)
    }
}

/// A few plain sentences, each on lines of its own.
final class WordsCard: Card {
    private var lines: [NSTextField] = []

    func set(_ words: [String]) {
        guard words != lines.map(\.stringValue) else { return }
        lines.forEach { $0.removeFromSuperview() }
        lines = words.map { text in
            let field = Make.label(text, size: 12, color: Look.secondary)
            field.maximumNumberOfLines = 0
            field.lineBreakMode = .byWordWrapping
            field.cell?.wraps = true
            addSubview(field)
            return field
        }
        needsLayout = true
    }

    private func place(_ width: CGFloat, apply: Bool) -> CGFloat {
        var y = Self.headHeight
        for field in lines {
            let size = field.sizeThatFits(CGSize(width: max(width - Self.inset * 2, 40), height: 10_000))
            if apply { field.frame = CGRect(x: Self.inset, y: y, width: max(width - Self.inset * 2, 40), height: ceil(size.height)) }
            y += ceil(size.height) + 8
        }
        return y + 8
    }

    override func height(for width: CGFloat) -> CGFloat { place(width, apply: false) }

    override func layout() {
        super.layout()
        _ = place(bounds.width, apply: true)
    }
}

/// The page on the right: one app, or the whole Mac.
@MainActor
final class PageView: FlippedView {
    private let scroll = NSScrollView()
    private let page = FlippedView()
    private let icon = PictureView()
    private let name = Make.label(size: 22, weight: .semibold, color: Look.text)
    private let summary = Make.label(size: 12.5, color: Look.secondary)
    let down = DotDisplayView(columns: 72, pitch: 3, align: .right)
    let up = DotDisplayView(columns: 72, pitch: 3, align: .right)
    let now = NowCard()
    let history = HistoryCard()
    let connections = ListCard()
    let places = ListCard()
    let busiest = ListCard()
    let limits = WordsCard()
    private var shown: String?? = .none
    private var lastReading = -1

    static let margin: CGFloat = 26
    static let headHeight: CGFloat = 104

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = page
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        up.display.lit = Look.up
        for view in [icon, name, summary, down, up, now, history, connections, places, busiest, limits] as [NSView] { page.addSubview(view) }
        connections.title.stringValue = "Connections"
        places.title.stringValue = "Where to"
        busiest.title.stringValue = "Apps"
        limits.title.stringValue = "What Dotport sees"
        busiest.list.onClick = { key in Watch.shared.selected = key }
        NotificationCenter.default.addObserver(forName: Watch.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        NotificationCenter.default.addObserver(forName: Watch.chose, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        NotificationCenter.default.addObserver(forName: .lookChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.up.display.lit = Look.up
                self?.down.display.lit = Look.accent
                self?.refresh()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// What the heading says, for checks.
    var heading: (name: String, summary: String) { (name.stringValue, summary.stringValue) }

    func refresh() {
        let watch = Watch.shared
        // Nothing is worked out for a window nobody sees.
        guard window?.isVisible == true || MainWindow.offScreen else { return }
        let key = watch.selected.flatMap { watch.identity($0) == nil ? nil : $0 }
        let fresh = watch.readings != lastReading
        let turned = shown != .some(key)
        lastReading = watch.readings
        shown = .some(key)
        if turned { page.scroll(.zero) }

        if let key, let identity = watch.identity(key) {
            let state = watch.apps[key]
            icon.fallback = identity.system ? "gearshape" : "terminal"
            icon.picture = .app(identity.path)
            name.stringValue = identity.name
            let known = identity.path == nil ? Owner.knownServices[identity.name] : nil
            summary.stringValue = [known, Say.summary(state)].compactMap { $0 }.joined(separator: " · ")
            let rate = state?.rate ?? Rate()
            down.set("↓ " + Amount.rate(rate.down), lit: Look.accent)
            up.set("↑ " + Amount.rate(rate.up), lit: Look.up)
            now.set(state?.trace ?? Trace(), rate: rate, slide: fresh && !turned)
            history.set(app: key, watch: watch)
            let lines: (lines: [Line], more: Int) = state.map { Say.lines($0) } ?? ([], 0)
            connections.note.stringValue = "open right now"
            connections.trailing.stringValue = state.map { $0.flows.isEmpty ? "" : Amount.count($0.connections.count, "connection") } ?? ""
            connections.set(lines.lines, empty: "Nothing is open.", more: lines.more, of: "connections")
            let range = watch.range
            let all = watch.history.places(key, range, now: watch.now)
            let whole = all.reduce(UInt64(0)) { $0 + $1.bytes.total }
            places.note.stringValue = range.words
            places.trailing.stringValue = all.isEmpty ? "" : Amount.count(all.count, "place")
            places.set(all.prefix(12).map { Say.line($0.place, $0.bytes, of: whole) }, empty: "Nothing was sent or received \(range.words).", more: max(all.count - 12, 0), of: "places")
        } else {
            icon.picture = .symbol("network")
            name.stringValue = "This Mac"
            let counts = watch.counts
            summary.stringValue = Say.summary(connections: counts.connections, apps: counts.apps)
            down.set("↓ " + Amount.rate(watch.mac.down), lit: Look.accent)
            up.set("↑ " + Amount.rate(watch.mac.up), lit: Look.up)
            now.set(watch.macTrace, rate: watch.mac, slide: fresh && !turned)
            history.set(app: nil, watch: watch)
            let range = watch.range
            let rows = watch.rows(system: false) + (Preferences.shared.showsSystem ? watch.rows(system: true) : [])
            let sorted = rows.filter { !$0.total.isZero }.sorted { $0.total.total > $1.total.total }
            let most = sorted.first?.total.total ?? 0
            busiest.note.stringValue = range.words
            busiest.trailing.stringValue = sorted.isEmpty ? "" : Amount.count(sorted.count, "app")
            busiest.set(sorted.prefix(8).map { Say.line($0, of: most) }, empty: "Nothing has used the network \(range.words) while Dotport was open.", more: max(sorted.count - 8, 0), of: "apps")
            limits.set(Say.limits(watch.reads, listed: Preferences.shared.showsSystem))
        }
        let whole = key == nil
        connections.isHidden = whole
        places.isHidden = whole
        busiest.isHidden = !whole
        limits.isHidden = !whole
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let width = bounds.width
        let margin = Self.margin
        let inner = max(width - margin * 2, 200)
        icon.frame = CGRect(x: margin, y: 46, width: 44, height: 44)
        let displays = min(down.display.size.width, max(inner - 240, 0))
        down.isHidden = displays < down.display.size.width
        up.isHidden = down.isHidden
        down.frame = CGRect(origin: CGPoint(x: width - margin - down.display.size.width, y: 46), size: down.display.size)
        up.frame = CGRect(origin: CGPoint(x: width - margin - up.display.size.width, y: 46 + down.display.size.height + 5), size: up.display.size)
        let wordsEnd = down.isHidden ? width - margin : down.frame.minX - 12
        name.frame = CGRect(x: margin + 58, y: 44, width: max(wordsEnd - margin - 58, 0), height: 28)
        summary.frame = CGRect(x: margin + 58, y: 73, width: max(wordsEnd - margin - 58, 0), height: 17)

        var y = Self.headHeight + 8
        for card in [now, history, connections, places, busiest, limits] as [Card] where !card.isHidden {
            let height = card.height(for: inner)
            card.frame = CGRect(x: margin, y: y, width: inner, height: height)
            y += height + 14
        }
        page.frame = CGRect(x: 0, y: 0, width: width, height: max(y + 12, bounds.height))
    }

    /// Debug: how far down the page a picture is scrolled, from 0 to 1.
    func scroll(to part: CGFloat) {
        let most = max(page.frame.height - scroll.contentView.bounds.height, 0)
        page.scroll(CGPoint(x: 0, y: most * min(max(part, 0), 1)))
    }
}
