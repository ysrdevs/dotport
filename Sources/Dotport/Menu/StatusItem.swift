import AppKit

/// The menu both the menu bar item (on a right click) and the window's own button show.
@MainActor
enum AppMenu {
    static func build() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionItem("Open \(App.name)") {
            PanelController.shared.close()
            MainWindow.shared.show()
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Show Rates in Menu Bar", checked: Preferences.shared.showsRates) {
            Preferences.shared.showsRates.toggle()
            StatusItemController.shared.refresh(force: true)
        })
        menu.addItem(ActionItem("List macOS’s Own Services", checked: Preferences.shared.showsSystem) {
            Preferences.shared.showsSystem.toggle()
            Watch.shared.readOthers(Preferences.shared.showsSystem)
            NotificationCenter.default.post(name: Watch.chose, object: nil)
        })
        let login = LoginItem.state
        menu.addItem(ActionItem(login == .needsApproval ? "Open at Login (allow it in System Settings)" : "Open at Login", checked: login != .off) {
            if login == .needsApproval { LoginItem.openSystemSettings() } else { LoginItem.set(login == .off) }
        })
        let colour = NSMenuItem(title: "Colour", action: nil, keyEquivalent: "")
        let colours = NSMenu()
        colours.autoenablesItems = false
        for accent in Accent.allCases {
            colours.addItem(ActionItem(accent.title, checked: Preferences.shared.accent == accent) {
                Preferences.shared.accent = accent
                NotificationCenter.default.post(name: .lookChanged, object: nil)
                Updates.accentChanged()
            })
        }
        colour.submenu = colours
        menu.addItem(colour)
        menu.addItem(.separator())
        menu.addItem(ActionItem("Clear History…", enabled: !Watch.shared.history.isEmpty) {
            PanelController.shared.close()
            AppMenu.confirmClear()
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem(Updates.waitingVersion.map { "Update to \($0)…" } ?? "Check for Updates…") {
            PanelController.shared.close()
            Updates.check(byHand: true)
        })
        menu.addItem(ActionItem("Look for Updates Daily", checked: Preferences.shared.checksForUpdates) {
            Preferences.shared.checksForUpdates.toggle()
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("About \(App.name)") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(nil)
        })
        menu.addItem(ActionItem("Quit \(App.name)", key: "q") { NSApp.terminate(nil) })
        return menu
    }

    /// Asks before the history goes: it does not come back.
    static func confirmClear() {
        guard App.scratchHome == nil else {
            Watch.shared.clearHistory()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Clear the history?"
        alert.informativeText = "Everything \(App.name) has kept about what your apps sent and received, and where to, is removed from this Mac. It starts again from now."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { Watch.shared.clearHistory() }
    }
}

/// The item in the menu bar: the app's mark and, beside it, what the Mac is receiving and sending. A click
/// opens the panel, a right click the menu.
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    private(set) var item: NSStatusItem?
    private var key = ""

    /// Debug: a scratch home keeps a run out of the menu bar unless DOTPORT_MENU=on asks for the item.
    static let disabled = App.environment["DOTPORT_MENU"] == "off" || (App.scratchHome != nil && App.environment["DOTPORT_MENU"] != "on")

    func install() {
        guard !Self.disabled, item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.setAccessibilityLabel(App.name)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageOnly
        self.item = item
        NotificationCenter.default.addObserver(forName: Watch.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh(force: true)
    }

    /// Draws the item again, but only when what it says has changed: touching a menu bar item is not free.
    func refresh(force: Bool = false) {
        guard let button = item?.button else { return }
        let rate = Watch.shared.mac
        let words = Self.words(rate, rates: Preferences.shared.showsRates)
        let next = words.map { "\($0.down)|\($0.up)" } ?? "icon"
        guard force || next != key else { return }
        key = next
        button.image = Self.picture(words)
        button.toolTip = "\(App.name): \(Say.both(rate))"
    }

    /// The two short figures beside the mark, or nil when only the mark is shown.
    static func words(_ rate: Rate, rates: Bool) -> (down: String, up: String)? {
        rates ? (Amount.short(rate.down), Amount.short(rate.up)) : nil
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            guard let button = item?.button else { return }
            PanelController.shared.close()
            AppMenu.build().popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + 5), in: button)
        } else {
            PanelController.shared.toggle(under: item?.button?.window?.frame, at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        }
    }

    func showPanel() {
        PanelController.shared.open(under: item?.button?.window?.frame)
    }

    static let figuresWidth: CGFloat = 34

    /// The mark and, when given, the two figures one over the other: up on top, down under it. A template, so
    /// the menu bar inks it itself. The width is the same whatever the figures, so the item never shifts.
    static func picture(_ words: (down: String, up: String)?) -> NSImage {
        let width: CGFloat = words == nil ? 18 : 18 + 3 + figuresWidth
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            drawMark(at: CGPoint(x: 0, y: 0))
            if let words {
                let style = NSMutableParagraphStyle()
                style.alignment = .right
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold), .foregroundColor: NSColor.black, .paragraphStyle: style]
                (words.up as NSString).draw(in: CGRect(x: 21, y: -0.5, width: figuresWidth, height: 10), withAttributes: attributes)
                (words.down as NSString).draw(in: CGRect(x: 21, y: 8.5, width: figuresWidth, height: 10), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// An arrow down and an arrow up, each a column of dots with a head of three: 18 points square.
    static func drawMark(at origin: CGPoint) {
        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat = 1.05) {
            NSBezierPath(ovalIn: CGRect(x: origin.x + x - radius, y: origin.y + y - radius, width: radius * 2, height: radius * 2)).fill()
        }
        let rows: [CGFloat] = [3, 6, 9, 12, 15]
        // Down, on the left: the head is at the bottom.
        for y in rows { dot(5, y) }
        dot(2.2, 12.2)
        dot(7.8, 12.2)
        // Up, on the right: the head is at the top.
        for y in rows { dot(13, y) }
        dot(10.2, 5.8)
        dot(15.8, 5.8)
    }

    static func icon() -> NSImage { picture(nil) }
}
