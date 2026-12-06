import AppKit

extension Notification.Name {
    /// Posted when the lit colour changes, so everything drawn in it is drawn again.
    static let lookChanged = Notification.Name("DotportLookChanged")
}

/// A view that counts from its top left, like a page.
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

enum Make {
    /// A line of plain text that is not for typing in.
    static func label(_ text: String = "", size: CGFloat = 12, weight: NSFont.Weight = .regular, color: RGB = Look.label) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = Look.font(size, weight)
        field.textColor = color.ns()
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.isSelectable = false
        return field
    }

    /// Shows a menu just under a view.
    static func popUp(_ items: [NSMenuItem], under view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        items.forEach { menu.addItem($0) }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4), in: view)
    }
}

/// A quiet button that shows what is chosen and opens a menu of the other choices.
final class MenuButton: NSView {
    var action: ((MenuButton) -> Void)?
    var title: String { didSet { if title != oldValue { redraw() } } }
    var isEnabled = true { didSet { redraw() } }
    /// Whether the two small arrows that say "there is a menu here" are shown.
    var arrows = true { didSet { redraw() } }
    private let label = CATextLayer()
    private let glyph = CALayer.plain()
    private var hovering = false { didSet { redraw() } }
    private var tracking: NSTrackingArea?

    static let height: CGFloat = 24

    init(_ title: String, action: ((MenuButton) -> Void)? = nil) {
        self.title = title
        self.action = action
        super.init(frame: CGRect(x: 0, y: 0, width: 80, height: Self.height))
        wantsLayer = true
        layer?.cornerRadius = 7
        label.fontSize = 12
        label.font = Look.font(12, .medium)
        label.truncationMode = .end
        label.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        glyph.contentsGravity = .center
        layer?.addSublayer(label)
        layer?.addSublayer(glyph)
        setAccessibilityRole(.popUpButton)
        redraw()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The width the words need.
    var fitting: CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: Look.font(12, .medium)]).width) + (arrows ? 34 : 20)
    }

    override func layout() {
        super.layout()
        withoutAnimation {
            label.contentsScale = dotScale
            label.frame = CGRect(x: 10, y: (bounds.height - 15) / 2 - 0.5, width: bounds.width - (arrows ? 28 : 20), height: 15)
            glyph.frame = CGRect(x: bounds.width - 20, y: 0, width: 14, height: bounds.height)
        }
        redraw()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        action?(self)
        hovering = false
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        action?(self)
        return true
    }

    private func redraw() {
        setAccessibilityLabel(title)
        withoutAnimation {
            label.string = title
            label.foregroundColor = (isEnabled ? Look.label : Look.tertiary).cg()
            layer?.backgroundColor = (hovering && isEnabled ? Look.buttonHover : Look.button).cg()
            glyph.isHidden = !arrows
            glyph.contentsScale = dotScale
            glyph.contents = NSImage.symbol("chevron.up.chevron.down", pointSize: 8, weight: .bold, color: Look.secondary.ns(), scale: dotScale)
        }
    }
}

/// A picture in a layer: an app's icon or a symbol on a tile.
final class PictureView: NSView {
    enum Picture: Equatable {
        case app(String?)
        case symbol(String)
    }

    var picture: Picture = .symbol("network") { didSet { if picture != oldValue { redraw() } } }
    /// The symbol shown for a program that has no icon of its own.
    var fallback = "terminal" { didSet { if fallback != oldValue { redraw() } } }
    var dimmed = false { didSet { if dimmed != oldValue { layer?.opacity = dimmed ? 0.4 : 1 } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        redraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    private func redraw() {
        let scale = dotScale
        let size = bounds.width
        guard size > 0 else { return }
        withoutAnimation {
            layer?.contentsScale = scale
            switch picture {
            case .app(let path): layer?.contents = Icons.app(path, size: size, scale: scale, fallback: fallback)
            case .symbol(let name): layer?.contents = Icons.tile(name, size: size, scale: scale)
            }
        }
    }
}

/// A small display of lit dots as a view.
final class DotDisplayView: NSView {
    let display = DotDisplayLayer()

    init(columns: Int, pitch: CGFloat = Look.displayPitch, align: Dots.Align = .left) {
        super.init(frame: .zero)
        wantsLayer = true
        display.columns = columns
        display.pitch = pitch
        display.align = align
        layer?.addSublayer(display)
        setFrameSize(display.size)
        NotificationCenter.default.addObserver(forName: .lookChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.display.redraw() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        withoutAnimation {
            display.contentsScale = dotScale
            display.frame = CGRect(origin: .zero, size: display.size)
        }
        display.redraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    func set(_ text: String, lit: RGB? = nil) {
        if let lit, display.lit != lit { display.lit = lit }
        display.set(text)
    }
}
