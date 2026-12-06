import AppKit

/// The list down the left side: the whole Mac at the top, then the apps, then macOS's own services.
@MainActor
final class Sidebar: FlippedView {
    static let width: CGFloat = 268
    static let rowHeight: CGFloat = 46
    static let top: CGFloat = 50

    /// One app in the list.
    final class Row: FlippedView {
        let key: String
        let icon = PictureView()
        let name = Make.label(size: 13, weight: .medium, color: Look.label)
        let facts = Make.number(size: 11, color: Look.secondary)
        let total = Make.number(size: 11, color: Look.secondary)
        var onClick: (() -> Void)?
        var selected = false { didSet { if selected != oldValue { layer?.backgroundColor = selected ? Look.button.cg() : nil } } }

        init(key: String) {
            self.key = key
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 8
            facts.alignment = .left
            for view in [icon, name, facts, total] as [NSView] { addSubview(view) }
            setAccessibilityRole(.button)
        }

        required init?(coder: NSCoder) { fatalError() }

        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { onClick?() }

        override func accessibilityPerformPress() -> Bool {
            onClick?()
            return true
        }

        func set(_ row: AppRow, selected: Bool) {
            self.selected = selected
            icon.fallback = row.identity.system ? "gearshape" : "terminal"
            icon.picture = .app(row.identity.path)
            icon.dimmed = !row.connected
            name.stringValue = row.identity.name
            let busy = row.rate.total >= 50
            name.textColor = (row.connected ? Look.label : Look.secondary).ns()
            facts.stringValue = Say.facts(row)
            facts.textColor = (busy ? Look.accent.mixed(with: .white, 0.25) : Look.secondary).ns()
            total.stringValue = row.total.isZero ? "" : Amount.bytes(row.total.total)
            setAccessibilityLabel("\(row.identity.name), \(Say.facts(row))")
        }

        override func layout() {
            super.layout()
            icon.frame = CGRect(x: 10, y: 9, width: 28, height: 28)
            total.sizeToFit()
            let wide = min(total.frame.width, 70)
            total.frame = CGRect(x: bounds.width - 10 - wide, y: 7, width: wide, height: 15)
            name.frame = CGRect(x: 48, y: 6, width: max(total.frame.minX - 54, 0), height: 17)
            facts.frame = CGRect(x: 48, y: 24, width: max(bounds.width - 58, 0), height: 15)
        }
    }

    /// The whole Mac: its two rates in dots.
    final class MacRow: FlippedView {
        let title = Make.label("THIS MAC", size: 10, weight: .semibold, color: Look.tertiary)
        let down = DotDisplayView(columns: 76, pitch: 3)
        let up = DotDisplayView(columns: 76, pitch: 3)
        var onClick: (() -> Void)?
        var selected = false { didSet { if selected != oldValue { layer?.backgroundColor = selected ? Look.button.cg() : nil } } }
        static let height: CGFloat = 86

        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 10
            for view in [title, down, up] as [NSView] { addSubview(view) }
            setAccessibilityRole(.button)
        }

        required init?(coder: NSCoder) { fatalError() }

        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { onClick?() }

        override func accessibilityPerformPress() -> Bool {
            onClick?()
            return true
        }

        func set(_ rate: Rate) {
            down.set("↓ " + Amount.rate(rate.down), lit: Look.accent)
            up.set("↑ " + Amount.rate(rate.up), lit: Look.up)
            setAccessibilityLabel("This Mac, \(Say.both(rate))")
        }

        override func layout() {
            super.layout()
            title.frame = CGRect(x: 12, y: 10, width: bounds.width - 24, height: 13)
            down.frame = CGRect(origin: CGPoint(x: 12, y: 30), size: down.display.size)
            up.frame = CGRect(origin: CGPoint(x: 12, y: 56), size: up.display.size)
        }
    }

    let mac = MacRow()
    private let appsHeading = Make.label("APPS", size: 10, weight: .semibold, color: Look.tertiary)
    private let systemHeading = Make.label("MACOS AND OTHER ACCOUNTS", size: 10, weight: .semibold, color: Look.tertiary)
    private let empty = Make.label("Nothing has connected yet.", size: 12, color: Look.secondary)
    private let scroll = NSScrollView()
    private let list = FlippedView()
    private(set) var appRows: [Row] = []
    private(set) var systemRows: [Row] = []
    private var byKey: [String: Row] = [:]
    let range = MenuButton("Today")
    let more = RoundButton(symbol: "ellipsis", help: "Settings")

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Look.well.cg()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        scroll.automaticallyAdjustsContentInsets = false
        for view in [appsHeading, systemHeading, empty] as [NSView] { list.addSubview(view) }
        mac.onClick = { Watch.shared.selected = nil }
        range.action = { [weak self] button in self?.showRanges(under: button) }
        more.action = { [weak self] in
            guard let self else { return }
            AppMenu.build().popUp(positioning: nil, at: CGPoint(x: 0, y: -6), in: self.more)
        }
        more.pointSize = 11
        for view in [mac, scroll, range, more] as [NSView] { addSubview(view) }
        for name in [Watch.changed, Watch.chose, .lookChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func showRanges(under button: NSView) {
        Make.popUp(History.Range.allCases.map { choice in
            ActionItem(choice.title, checked: Watch.shared.range == choice) { Watch.shared.range = choice }
        }, under: button)
    }

    func refresh() {
        let watch = Watch.shared
        guard window?.isVisible == true || MainWindow.offScreen else { return }
        mac.set(watch.mac)
        mac.selected = watch.selected == nil
        range.title = watch.range.title
        let apps = watch.rows(system: false)
        let system = Preferences.shared.showsSystem ? watch.rows(system: true) : []
        var kept: [String: Row] = [:]
        func rows(_ source: [AppRow]) -> [Row] {
            source.map { item in
                let key = item.identity.key
                let row = byKey[key] ?? Row(key: key)
                if row.superview == nil { list.addSubview(row) }
                row.onClick = { Watch.shared.selected = key }
                row.set(item, selected: watch.selected == key)
                kept[key] = row
                return row
            }
        }
        appRows = rows(apps)
        systemRows = rows(system)
        for (key, row) in byKey where kept[key] == nil { row.removeFromSuperview() }
        byKey = kept
        empty.isHidden = !(apps.isEmpty && system.isEmpty)
        appsHeading.isHidden = apps.isEmpty
        systemHeading.isHidden = system.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        mac.frame = CGRect(x: 8, y: Self.top, width: bounds.width - 16, height: MacRow.height)
        let bottom = bounds.height - 14 - MenuButton.height
        range.frame = CGRect(x: 12, y: bottom, width: min(range.fitting, bounds.width - 60), height: MenuButton.height)
        more.frame = CGRect(x: bounds.width - 12 - 24, y: bottom, width: 24, height: 24)
        let listTop = mac.frame.maxY + 10
        scroll.frame = CGRect(x: 0, y: listTop, width: bounds.width, height: max(bottom - 10 - listTop, 0))
        var y: CGFloat = 6
        empty.frame = CGRect(x: 20, y: y + 4, width: bounds.width - 40, height: 16)
        func place(_ heading: NSTextField, _ rows: [Row]) {
            guard !rows.isEmpty else { return }
            heading.frame = CGRect(x: 20, y: y, width: bounds.width - 40, height: 13)
            y += 21
            for row in rows {
                row.frame = CGRect(x: 8, y: y, width: bounds.width - 16, height: Self.rowHeight)
                y += Self.rowHeight + 2
            }
            y += 14
        }
        place(appsHeading, appRows)
        place(systemHeading, systemRows)
        list.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(y, scroll.frame.height))
    }
}

/// The window's whole content: the list on the left, the chosen page on the right.
@MainActor
final class RootView: FlippedView {
    let sidebar = Sidebar()
    let page = PageView()
    private let edge = CALayer.plain()

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Look.card.cg()
        addSubview(sidebar)
        addSubview(page)
        edge.backgroundColor = RGB.white.cg(0.06)
        layer?.addSublayer(edge)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        sidebar.frame = CGRect(x: 0, y: 0, width: Sidebar.width, height: bounds.height)
        page.frame = CGRect(x: Sidebar.width, y: 0, width: bounds.width - Sidebar.width, height: bounds.height)
        withoutAnimation {
            edge.frame = CGRect(x: Sidebar.width - 1, y: 0, width: 1, height: bounds.height)
            edge.zPosition = 10
        }
    }
}

/// A window that stays where it is put, even far off screen, for runs that must never show on the display.
final class PortWindow: NSWindow {
    var pinned = false
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        pinned ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

/// The app's one window: made when first asked for, shown and closed after that.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()

    let window: PortWindow
    let root = RootView()

    /// In a scratch home the window stays far off screen: pictures come from the views themselves.
    static let offScreen = App.scratchHome != nil

    /// Debug: DOTPORT_SIZE=900x620 sets the window's size for a picture.
    static let size: CGSize = {
        let parts = (App.environment["DOTPORT_SIZE"] ?? "").split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : CGSize(width: 1080, height: 760)
    }()

    /// The smallest the window goes: every line still has room for its words and its figures.
    static let smallest = CGSize(width: 760, height: 480)

    override init() {
        window = PortWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = App.name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Look.card.ns()
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = Self.smallest
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentView = root
        window.initialFirstResponder = root
        window.delegate = self
        if Self.offScreen {
            window.pinned = true
            window.setFrameOrigin(CGPoint(x: -30000, y: -30000))
        } else {
            window.center()
            window.setFrameAutosaveName("DotportMain")
        }
    }

    var isOpen: Bool { window.isVisible }

    func show() {
        let wasOpen = window.isVisible
        if !wasOpen { window.makeFirstResponder(root) }
        if Self.offScreen {
            window.orderFrontRegardless()
        } else {
            // The app is in the Dock for as long as its window is open, and only in the menu bar after that.
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        root.sidebar.refresh()
        root.page.refresh()
    }

    func close() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard !Self.offScreen else { return }
        NSApp.setActivationPolicy(.accessory)
    }
}
