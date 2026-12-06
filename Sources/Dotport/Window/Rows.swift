import AppKit

extension Make {
    /// A line of figures: digits all one width, so a changing number does not shiver.
    static func number(_ text: String = "", size: CGFloat = 12, weight: NSFont.Weight = .regular, color: RGB = Look.label) -> NSTextField {
        let field = label(text, size: size, weight: weight, color: color)
        field.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        field.alignment = .right
        return field
    }
}

/// A rounded panel with a heading, a few words beside it and something at the far end of the heading line.
class Card: FlippedView {
    static let headHeight: CGFloat = 44
    static let inset: CGFloat = 18

    let title = Make.label(size: 13.5, weight: .semibold, color: Look.text)
    let note = Make.label(size: 11.5, color: Look.secondary)
    let trailing = Make.number(size: 11.5, color: Look.secondary)

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Look.cardRadius
        layer?.backgroundColor = Look.cardTop.cg()
        layer?.borderWidth = 1
        layer?.borderColor = RGB.white.cg(0.055)
        for view in [title, note, trailing] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The room inside, under the heading.
    var content: CGRect {
        CGRect(x: Self.inset, y: Self.headHeight, width: max(bounds.width - Self.inset * 2, 0), height: max(bounds.height - Self.headHeight - 14, 0))
    }

    /// How tall the card wants to be at a width. Each kind of card says.
    func height(for width: CGFloat) -> CGFloat { Self.headHeight + 14 }

    override func layout() {
        super.layout()
        title.sizeToFit()
        let titleWidth = min(title.frame.width, bounds.width - Self.inset * 2)
        title.frame = CGRect(x: Self.inset, y: 15, width: titleWidth, height: 18)
        trailing.sizeToFit()
        let trailingWidth = min(trailing.frame.width, max(bounds.width - Self.inset * 2 - titleWidth - 12, 0))
        trailing.frame = CGRect(x: bounds.width - Self.inset - trailingWidth, y: 17, width: trailingWidth, height: 15)
        note.frame = CGRect(x: title.frame.maxX + 8, y: 17, width: max(trailing.frame.minX - title.frame.maxX - 16, 0), height: 15)
    }
}

/// What one line of a list says.
struct Line: Equatable {
    enum Lead: Equatable {
        case none
        /// An app's icon, or the symbol for a program that has none.
        case app(String?, fallback: String)
        /// A few characters on a small tile: a port number.
        case chip(String)
    }

    var id: String
    var lead: Lead = .none
    var title: String
    var detail: String = ""
    var top: String = ""
    var bottom: String = ""
    /// The lit part of a bar, as fractions of its whole length. Nil is no bar.
    var share: Pair2?
    var dim = false
    /// What Copy puts on the clipboard.
    var copy: String?

    struct Pair2: Equatable {
        var down: Double
        var up: Double
    }
}

/// One line: something at the front, two lines of words, a bar, and two lines of figures at the end.
final class LineView: FlippedView {
    static let height: CGFloat = 40

    private let icon = PictureView()
    private let chip = FlippedView()
    private let chipText = Make.label(size: 10.5, weight: .semibold, color: Look.secondary)
    private let title = Make.label(size: 12.5, weight: .medium, color: Look.label)
    private let detail = Make.label(size: 11, color: Look.secondary)
    private let top = Make.number(size: 12, weight: .medium, color: Look.label)
    private let bottom = Make.number(size: 11, color: Look.secondary)
    private let bar = ShareBar()
    private let rule = CALayer.plain()
    private(set) var line = Line(id: "", title: "")
    var onClick: ((String) -> Void)?
    private var hovering = false { didSet { tint() } }
    private var tracking: NSTrackingArea?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 6
        chip.layer?.backgroundColor = Look.tile.mixed(with: .white, 0.04).cg()
        chipText.alignment = .center
        chipText.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        chip.addSubview(chipText)
        rule.backgroundColor = RGB.white.cg(0.05)
        layer?.addSublayer(rule)
        for view in [icon, chip, title, detail, top, bottom, bar] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    /// The words on the line, for checks.
    var words: [String] { [line.title, line.detail, line.top, line.bottom] }
    var shareBar: ShareBar { bar }

    func set(_ next: Line) {
        guard next != line else { return }
        line = next
        switch next.lead {
        case .none:
            icon.isHidden = true
            chip.isHidden = true
        case .app(let path, let fallback):
            icon.fallback = fallback
            icon.picture = .app(path)
            icon.isHidden = false
            chip.isHidden = true
        case .chip(let text):
            chipText.stringValue = text
            chip.isHidden = false
            icon.isHidden = true
        }
        title.stringValue = next.title
        detail.stringValue = next.detail
        top.stringValue = next.top
        bottom.stringValue = next.bottom
        bar.isHidden = next.share == nil
        if let share = next.share { bar.set(down: share.down, up: share.up) }
        title.textColor = (next.dim ? Look.secondary : Look.label).ns()
        top.textColor = (next.dim ? Look.secondary : Look.label).ns()
        icon.dimmed = next.dim
        setAccessibilityLabel([next.title, next.detail, next.top, next.bottom].filter { !$0.isEmpty }.joined(separator: ", "))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 8
        switch line.lead {
        case .none: break
        case .app:
            icon.frame = CGRect(x: x, y: 7, width: 26, height: 26)
            x += 36
        case .chip:
            chip.frame = CGRect(x: x, y: 9, width: 46, height: 22)
            chipText.frame = CGRect(x: 2, y: 4, width: 42, height: 14)
            x += 56
        }
        let figures = min(max(bounds.width * 0.3, 96), 168)
        let right = bounds.width - 8
        top.frame = CGRect(x: right - figures, y: 5, width: figures, height: 16)
        bottom.frame = CGRect(x: right - figures, y: 21, width: figures, height: 14)
        var wordsEnd = right - figures - 10
        if line.share != nil, bounds.width > 420 {
            let wide = (min(max(bounds.width * 0.2, 60), 132) / ShareBar.pitch).rounded(.down) * ShareBar.pitch
            bar.frame = CGRect(x: wordsEnd - wide, y: (bounds.height - ShareBar.height) / 2, width: wide, height: ShareBar.height)
            bar.isHidden = false
            wordsEnd -= wide + 14
        } else {
            bar.isHidden = true
        }
        let single = line.detail.isEmpty
        title.frame = CGRect(x: x, y: single ? 12 : 5, width: max(wordsEnd - x, 0), height: 16)
        detail.frame = CGRect(x: x, y: 21, width: max(wordsEnd - x, 0), height: 14)
        detail.isHidden = single
        withoutAnimation { rule.frame = CGRect(x: 8, y: bounds.height - 0.5, width: max(bounds.width - 16, 0), height: 0.5) }
    }

    private func tint() {
        layer?.backgroundColor = hovering && onClick != nil ? RGB.white.cg(0.04) : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { showMenu(event) } else { onClick?(line.id) }
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(event) }

    /// The items of the line's own menu.
    func menuItems() -> [NSMenuItem] {
        guard let copy = line.copy, !copy.isEmpty else { return [] }
        return [ActionItem("Copy \(copy)") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copy, forType: .string)
        }]
    }

    private func showMenu(_ event: NSEvent) {
        let items = menuItems()
        guard !items.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        items.forEach { menu.addItem($0) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

/// Lines one under the other. A line's view is kept for as long as the line is in the list.
final class LineList: FlippedView {
    private(set) var views: [LineView] = []
    private var byID: [String: LineView] = [:]
    var onClick: ((String) -> Void)?

    var height: CGFloat { CGFloat(views.count) * LineView.height }

    func set(_ lines: [Line]) {
        var next: [LineView] = []
        var kept: [String: LineView] = [:]
        for line in lines {
            let view = byID[line.id] ?? LineView()
            if view.superview == nil { addSubview(view) }
            view.onClick = onClick
            view.set(line)
            next.append(view)
            kept[line.id] = view
        }
        for (id, view) in byID where kept[id] == nil { view.removeFromSuperview() }
        let changed = next.map(\.line.id) != views.map(\.line.id)
        views = next
        byID = kept
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        for (index, view) in views.enumerated() {
            view.frame = CGRect(x: 0, y: CGFloat(index) * LineView.height, width: bounds.width, height: LineView.height)
        }
    }
}
