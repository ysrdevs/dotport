import AppKit

/// The top of a chart for a largest value: the next of 1, 2, 5, 10, 20, 50… that holds it.
enum ChartScale {
    static func top(for peak: Double, least: Double = 10_000) -> Double {
        let value = max(peak, least)
        let power = pow(10, floor(log10(value)))
        for step in [1.0, 2, 5, 10] where step * power >= value * 0.999 { return step * power }
        return 10 * power
    }

    /// How many of `rows` dots a value lights: none for nothing, one at least for anything.
    static func lit(_ value: Double, top: Double, rows: Int) -> Int {
        guard value > 0, top > 0 else { return 0 }
        return min(max(Int((value / top * Double(rows)).rounded()), 1), rows)
    }
}

/// The last minutes as columns of dots: what came down rises from the middle line, what went up hangs from it.
/// A second is a column. Each direction has its own scale.
///
/// The picture is drawn once a second and then slid one column to the left by the render server, so the chart
/// moves evenly without being drawn in between.
final class TraceChart: NSView {
    static let pitch = Look.chartPitch
    static let downRows = 14
    static let upRows = 7
    static let height = CGFloat(downRows + 1 + upRows) * pitch

    private let picture = CALayer.plain()
    private var samples: [Rate] = []
    private(set) var top = Rate(down: 10_000, up: 10_000)
    private var key = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        picture.contentsGravity = .topLeft
        picture.anchorPoint = .zero
        layer?.addSublayer(picture)
        NotificationCenter.default.addObserver(forName: .lookChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redraw(slide: false) }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// How many seconds fit.
    var columns: Int { max(Int(bounds.width / Self.pitch), 1) }

    override func layout() {
        super.layout()
        redraw(slide: false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw(slide: false)
    }

    /// Shows a trace. `slide` moves the chart one column, as a new second has come in.
    func set(_ trace: Trace, slide: Bool) {
        samples = trace.last(columns + 1)
        let peak = samples.reduce(Rate()) { Rate(down: max($0.down, $1.down), up: max($0.up, $1.up)) }
        top = Rate(down: ChartScale.top(for: peak.down), up: ChartScale.top(for: peak.up))
        redraw(slide: slide)
    }

    /// How many dots the newest second lights, down and up. For checks.
    var newest: (down: Int, up: Int) {
        guard let last = samples.last else { return (0, 0) }
        return (ChartScale.lit(last.down, top: top.down, rows: Self.downRows), ChartScale.lit(last.up, top: top.up, rows: Self.upRows))
    }

    private func redraw(slide: Bool) {
        let scale = dotScale
        let count = columns + 1
        guard bounds.width > 0 else { return }
        let shown = samples.count == count ? samples : [Rate](repeating: Rate(), count: max(count - samples.count, 0)) + samples.suffix(count)
        let pitch = Self.pitch
        let size = CGSize(width: CGFloat(count) * pitch, height: Self.height)
        let down = Look.accent, up = Look.up, top = top
        let image = Dots.bitmap(size: size, scale: scale) { context in
            let diameter = Dots.diameter(pitch: pitch, scale: scale)
            let offset = (pitch - diameter) / 2
            for (column, rate) in shown.enumerated() {
                let x = CGFloat(column) * pitch + offset
                let litDown = ChartScale.lit(rate.down, top: top.down, rows: Self.downRows)
                let litUp = ChartScale.lit(rate.up, top: top.up, rows: Self.upRows)
                for row in 0..<Self.downRows {
                    let on = row >= Self.downRows - litDown
                    context.setFillColor(on ? down.cg(row == Self.downRows - litDown ? 1 : 0.82) : RGB.white.cg(0.045))
                    Dots.dot(context, x: x, y: CGFloat(row) * pitch + offset, diameter: diameter, scale: scale)
                }
                for row in 0..<Self.upRows {
                    let on = row < litUp
                    context.setFillColor(on ? up.cg(row == litUp - 1 ? 0.95 : 0.7) : RGB.white.cg(0.045))
                    Dots.dot(context, x: x, y: CGFloat(Self.downRows + 1 + row) * pitch + offset, diameter: diameter, scale: scale)
                }
            }
        }
        // The whole columns that fit are kept against the right edge.
        let left = bounds.width - CGFloat(columns) * pitch - pitch
        withoutAnimation {
            picture.contentsScale = scale
            picture.contents = image
            picture.bounds = CGRect(origin: .zero, size: size)
            picture.position = CGPoint(x: left, y: 0)
        }
        picture.removeAnimation(forKey: "slide")
        guard slide, !Look.still, window != nil else { return }
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = left + pitch
        move.toValue = left
        move.duration = 1
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        picture.add(move, forKey: "slide")
    }
}

/// A day's hours or a week's days as bars of dots, down above the middle line and up below it.
final class BarChart: NSView {
    static let pitch = Look.chartPitch
    static let downRows = 12
    static let upRows = 6
    static let labelHeight: CGFloat = 18
    static let height = CGFloat(downRows + 1 + upRows) * pitch + labelHeight

    private let picture = CALayer.plain()
    private(set) var bars: [Pair] = []
    private var labels: [(index: Int, text: String)] = []
    /// The bar that stands for now, lit a little brighter. Bars after it are still to come.
    private var current = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        picture.contentsGravity = .topLeft
        picture.anchorPoint = .zero
        layer?.addSublayer(picture)
        NotificationCenter.default.addObserver(forName: .lookChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redraw() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        redraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    func set(_ bars: [Pair], labels: [(index: Int, text: String)], current: Int) {
        let same = bars == self.bars && current == self.current && labels.map(\.text) == self.labels.map(\.text)
        self.bars = bars
        self.labels = labels
        self.current = current
        if !same { redraw() }
    }

    /// The largest bar each way, as the tops of the chart.
    var top: Pair {
        Pair(down: bars.map(\.down).max() ?? 0, up: bars.map(\.up).max() ?? 0)
    }

    /// How many dots a bar lights, down and up. For checks.
    func lit(_ index: Int) -> (down: Int, up: Int) {
        guard bars.indices.contains(index) else { return (0, 0) }
        let top = top
        return (ChartScale.lit(Double(bars[index].down), top: Double(max(top.down, 1)), rows: Self.downRows),
                ChartScale.lit(Double(bars[index].up), top: Double(max(top.up, 1)), rows: Self.upRows))
    }

    private func redraw() {
        let scale = dotScale
        guard bounds.width > 0, !bars.isEmpty else {
            withoutAnimation { picture.contents = nil }
            return
        }
        let pitch = Self.pitch
        let all = max(Int(bounds.width / pitch), bars.count)
        // The bars are spread over the whole width, each as many whole columns wide as the next and the gaps
        // between them a column wider here and there. A week has few bars, so they are wider.
        let each = max(all / bars.count, 2)
        let width = min(max(each - (each > 3 ? 2 : 1), 1), bars.count <= 7 ? 16 : 8)
        let starts = bars.indices.map { Int((Double($0) + 0.5) * Double(all) / Double(bars.count)) - width / 2 }
        let size = CGSize(width: bounds.width, height: Self.height)
        let down = Look.accent, up = Look.up
        let bars = bars, labels = labels, current = current
        let lit = bars.indices.map { self.lit($0) }
        let image = Dots.bitmap(size: size, scale: scale) { context in
            let diameter = Dots.diameter(pitch: pitch, scale: scale)
            let offset = (pitch - diameter) / 2
            for index in bars.indices {
                let start = starts[index]
                let strength = index == current ? 1.0 : 0.78
                for column in 0..<width {
                    let x = CGFloat(start + column) * pitch + offset
                    for row in 0..<Self.downRows {
                        let on = row >= Self.downRows - lit[index].down
                        context.setFillColor(on ? down.cg(strength) : RGB.white.cg(index > current && current >= 0 ? 0.025 : 0.05))
                        Dots.dot(context, x: x, y: CGFloat(row) * pitch + offset, diameter: diameter, scale: scale)
                    }
                    for row in 0..<Self.upRows {
                        let on = row < lit[index].up
                        context.setFillColor(on ? up.cg(strength * 0.85) : RGB.white.cg(index > current && current >= 0 ? 0.025 : 0.05))
                        Dots.dot(context, x: x, y: CGFloat(Self.downRows + 1 + row) * pitch + offset, diameter: diameter, scale: scale)
                    }
                }
            }
            for label in labels where bars.indices.contains(label.index) {
                let text = NSAttributedString(string: label.text, attributes: [.font: Look.font(9.5, .medium), .foregroundColor: (label.index == current ? Look.label : Look.tertiary).ns()])
                let line = CTLineCreateWithAttributedString(text)
                let wide = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let middle = (CGFloat(starts[label.index]) + CGFloat(width) / 2) * pitch
                context.saveGState()
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = CGPoint(x: min(max(middle - wide / 2, 0), size.width - wide), y: CGFloat(Self.downRows + 1 + Self.upRows) * pitch + 13)
                CTLineDraw(line, context)
                context.restoreGState()
            }
        }
        withoutAnimation {
            picture.contentsScale = scale
            picture.contents = image
            picture.bounds = CGRect(origin: .zero, size: size)
            picture.position = .zero
        }
    }
}

/// A short row of dots, part of it lit: how much of the whole something is. What came down is lit in the
/// accent and what went up after it in the second colour.
///
/// The dots are one picture used as a mask over coloured layers whose widths are whole dots, so nothing is
/// drawn when the amounts change.
final class ShareBar: NSView {
    static let pitch: CGFloat = 4
    static let rows = 2
    static let height = CGFloat(rows) * pitch

    private let holder = CALayer.plain()
    private let dots = CALayer.plain()
    private let unlit = CALayer.plain()
    private let first = CALayer.plain()
    private let second = CALayer.plain()
    private var maskKey = ""
    private var parts = (down: 0.0, up: 0.0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(holder)
        for part in [unlit, first, second] { holder.addSublayer(part) }
        dots.contentsGravity = .resize
        dots.magnificationFilter = .nearest
        holder.mask = dots
        NotificationCenter.default.addObserver(forName: .lookChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var columns: Int { max(Int(bounds.width / Self.pitch), 1) }

    /// How many dots are lit for each part. For checks.
    var lit: (down: Int, up: Int) {
        let count = columns
        let whole = parts.down + parts.up
        guard whole > 0 else { return (0, 0) }
        let all = min(max(Int((whole * Double(count)).rounded()), 1), count)
        let up = parts.up > 0 ? min(max(Int((parts.up * Double(count)).rounded()), 1), all) : 0
        return (all - up, up)
    }

    override func layout() {
        super.layout()
        let size = CGSize(width: CGFloat(columns) * Self.pitch, height: Self.height)
        withoutAnimation {
            holder.frame = CGRect(x: 0, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
            dots.frame = holder.bounds
        }
        let scale = dotScale
        let key = "\(columns)|\(scale)"
        if key != maskKey {
            maskKey = key
            dots.contentsScale = scale
            dots.contents = Dots.grid(columns: columns, rows: Self.rows, pitch: Self.pitch, scale: scale, color: .white)
        }
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    /// The two parts as fractions of the whole bar.
    func set(down: Double, up: Double) {
        let next = (min(max(down, 0), 1), min(max(up, 0), 1))
        guard next != parts else { return }
        parts = next
        refresh()
    }

    private func refresh() {
        let count = columns
        let lit = lit
        func span(_ from: Int, _ to: Int) -> CGRect {
            CGRect(x: CGFloat(from) * Self.pitch, y: 0, width: CGFloat(max(to - from, 0)) * Self.pitch, height: Self.height)
        }
        withoutAnimation {
            unlit.frame = span(0, count)
            unlit.backgroundColor = RGB.white.cg(0.08)
            first.frame = span(0, lit.down)
            first.backgroundColor = Look.accent.cg()
            second.frame = span(lit.down, lit.down + lit.up)
            second.backgroundColor = Look.up.cg(0.9)
        }
    }
}
