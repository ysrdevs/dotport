import AppKit

/// What shows under the menu bar item: the Mac's two rates, the last minute or so, and the busiest apps.
@MainActor
final class PanelView: FlippedView {
    static let width: CGFloat = 348
    static let inset: CGFloat = 16
    static let most = 5

    private let back = CALayer.plain()
    let down = DotDisplayView(columns: 72, pitch: 3)
    let up = DotDisplayView(columns: 72, pitch: 3)
    let chart = TraceChart()
    private let heading = Make.label("BUSIEST NOW", size: 10, weight: .semibold, color: Look.tertiary)
    let list = LineList()
    private let empty = Make.label("Nothing is using the network.", size: 12, color: Look.secondary)
    private let today = Make.label(size: 11.5, color: Look.secondary)
    let open = PillButton("Open \(App.name)")
    let more = RoundButton(symbol: "ellipsis", help: "Settings")
    var onResize: (() -> Void)?
    private var lastReading = -1
    private var lastHeight: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        back.cornerRadius = 16
        back.backgroundColor = Look.card.cg()
        back.borderWidth = 1
        back.borderColor = RGB.white.cg(0.1)
        layer?.addSublayer(back)
        more.pointSize = 11
        more.action = { [weak self] in
            guard let self else { return }
            AppMenu.build().popUp(positioning: nil, at: CGPoint(x: 0, y: self.more.bounds.height + 6), in: self.more)
        }
        open.action = {
            PanelController.shared.close()
            MainWindow.shared.show()
        }
        list.onClick = { key in
            Watch.shared.selected = key
            PanelController.shared.close()
            MainWindow.shared.show()
        }
        for view in [down, up, more, chart, heading, list, empty, today, open] as [NSView] { addSubview(view) }
        for name in [Watch.changed, .lookChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh(force: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The busiest apps as lines: each with what it is doing right now.
    static func lines(_ rows: [AppRow]) -> [Line] {
        rows.map { row in
            Line(id: row.identity.key, lead: .app(row.identity.path, fallback: row.identity.system ? "gearshape" : "terminal"), title: row.identity.name,
                 detail: row.connections > 0 ? Amount.count(row.connections, "connection") : "Listening",
                 top: "↓ " + Amount.rate(row.rate.down), bottom: "↑ " + Amount.rate(row.rate.up), dim: row.rate.total < 50)
        }
    }

    var fittingHeight: CGFloat {
        let rows = list.views.isEmpty ? 30 : list.height
        return 16 + 21 + 5 + 21 + 14 + TraceChart.height + 16 + 13 + 6 + rows + 12 + PillButton.height + 16
    }

    func refresh(force: Bool = false) {
        let watch = Watch.shared
        guard force || window?.isVisible == true || PanelController.offScreen else { return }
        let fresh = watch.readings != lastReading
        lastReading = watch.readings
        down.set("↓ " + Amount.rate(watch.mac.down), lit: Look.accent)
        up.set("↑ " + Amount.rate(watch.mac.up), lit: Look.up)
        chart.set(watch.macTrace, slide: fresh)
        let rows = watch.busiest(Self.most)
        list.set(Self.lines(rows))
        empty.isHidden = !rows.isEmpty
        let sum = watch.history.total(nil, .today, now: watch.now)
        today.stringValue = sum.isZero ? "Nothing yet today" : "Today  " + Say.both(sum)
        needsLayout = true
        if fittingHeight != lastHeight {
            lastHeight = fittingHeight
            onResize?()
        }
    }

    override func layout() {
        super.layout()
        withoutAnimation { back.frame = bounds }
        let inset = Self.inset
        let inner = bounds.width - inset * 2
        down.frame = CGRect(origin: CGPoint(x: inset, y: 16), size: down.display.size)
        up.frame = CGRect(origin: CGPoint(x: inset, y: 16 + 21 + 5), size: up.display.size)
        more.frame = CGRect(x: bounds.width - inset - 24, y: 14, width: 24, height: 24)
        chart.frame = CGRect(x: inset, y: up.frame.maxY + 14, width: inner, height: TraceChart.height)
        heading.frame = CGRect(x: inset, y: chart.frame.maxY + 16, width: inner, height: 13)
        let rows = list.views.isEmpty ? 30 : list.height
        list.frame = CGRect(x: inset - 8, y: heading.frame.maxY + 6, width: inner + 16, height: list.height)
        empty.frame = CGRect(x: inset, y: heading.frame.maxY + 12, width: inner, height: 16)
        let bottom = heading.frame.maxY + 6 + rows + 12
        let wide = open.fitting
        open.frame = CGRect(x: bounds.width - inset - wide, y: bottom, width: wide, height: PillButton.height)
        today.frame = CGRect(x: inset, y: bottom + 5, width: max(open.frame.minX - inset - 10, 0), height: 16)
    }
}
