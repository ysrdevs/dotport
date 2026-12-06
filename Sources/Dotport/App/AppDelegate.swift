import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?

    /// Whether macOS opened the app at login, and not the user by hand: then no window is put in their way.
    private static var openedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        let atLogin = Self.openedAtLogin
        installMainMenu()
        if DebugTools.runIfAsked() { return }

        Watch.shared.start()
        StatusItemController.shared.install()
        Updates.start()
        // Debug: DOTPORT_WINDOW=off starts as at login, with no window, to measure the app at rest.
        if !atLogin, App.environment["DOTPORT_WINDOW"] != "off" { MainWindow.shared.show() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // What was counted since the last minute is written down before the app goes.
        Watch.shared.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again while it runs shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindow.shared.show()
        return false
    }

    private func installMainMenu() {
        let main = NSMenu()
        func add(_ menu: NSMenu) {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }

        let app = NSMenu(title: App.name)
        app.addItem(withTitle: "About \(App.name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(ActionItem("Check for Updates…") { Updates.check(byHand: true) })
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(App.name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit \(App.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app)

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(file)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit)

        let view = NSMenu(title: "View")
        view.autoenablesItems = false
        view.addItem(ActionItem("This Mac", key: "1") { Watch.shared.selected = nil })
        view.addItem(.separator())
        view.addItem(ActionItem("Today", key: "t") { Watch.shared.range = .today })
        view.addItem(ActionItem("7 Days", key: "7") { Watch.shared.range = .week })
        add(view)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(ActionItem("\(App.name)", key: "0") { MainWindow.shared.show() })
        add(window)
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }
}
