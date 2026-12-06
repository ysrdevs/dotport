import AppKit

/// Where the app keeps what it must remember, and what it is called.
enum App {
    static let name = "Dotport"
    static let bundleID = "com.ysr.dotport"
    /// Where the app's code and releases are, as owner/name on GitHub.
    static let repository = "ysrdevs/dotport"

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static let environment = ProcessInfo.processInfo.environment

    /// Debug: DOTPORT_HOME=<folder> keeps a run's settings and history in that folder, away from the real ones,
    /// shows a made-up Mac in place of this one's network, and keeps every window far off screen. Every
    /// automated run sets it.
    static let scratchHome: URL? = environment["DOTPORT_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }

    /// A folder of the app's own, for files it must keep: the scratch home in a test run.
    static let home: URL = {
        let folder = scratchHome ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
}

/// Settings as keys and values: the user's defaults, or a file in the scratch folder for a test run.
final class SettingsStore {
    private let defaults: UserDefaults?
    private let file: URL?
    private var values: [String: Any] = [:]

    init() {
        if let scratch = App.scratchHome {
            defaults = nil
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            file = scratch.appendingPathComponent("settings.plist")
            if let data = try? Data(contentsOf: file!), let read = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                values = read
            }
        } else {
            defaults = .standard
            file = nil
        }
    }

    func object(_ key: String) -> Any? {
        defaults?.object(forKey: key) ?? values[key]
    }

    func set(_ value: Any?, for key: String) {
        if let defaults {
            defaults.set(value, forKey: key)
            return
        }
        values[key] = value
        if let file, let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0) {
            try? data.write(to: file, options: .atomic)
        }
    }
}

/// Everything the user can choose. A change is kept at once.
///
/// Debug: DOTPORT_SET="key=value,key=value" sets choices for one run without keeping them.
final class Preferences {
    static let shared = Preferences()

    private let store = SettingsStore()
    private var overrides: [String: String] = [:]

    private init() {
        for pair in (App.environment["DOTPORT_SET"] ?? "").split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { overrides[parts[0]] = parts[1] }
        }
    }

    private func flag(_ key: String, _ fallback: Bool) -> Bool {
        overrides[key].map { $0 == "true" } ?? (store.object(key) as? Bool ?? fallback)
    }

    var accent: Accent {
        get { Accent(rawValue: overrides["accent"] ?? store.object("accent") as? String ?? "") ?? .lime }
        set { store.set(newValue.rawValue, for: "accent") }
    }

    /// Whether the app asks GitHub once a day which version is the newest.
    var checksForUpdates: Bool {
        get { flag("checksForUpdates", true) }
        set { store.set(newValue, for: "checksForUpdates") }
    }

    /// Whether the menu bar item shows the two rates beside its picture.
    var showsRates: Bool {
        get { flag("showsRates", true) }
        set { store.set(newValue, for: "showsRates") }
    }

    /// Whether macOS's own services are listed under the apps.
    var showsSystem: Bool {
        get { flag("showsSystem", true) }
        set { store.set(newValue, for: "showsSystem") }
    }

    /// The range the list and the history show: today or week.
    var range: String {
        get { overrides["range"] ?? store.object("range") as? String ?? "today" }
        set { store.set(newValue, for: "range") }
    }

    /// Things the app notes for itself, such as when it last looked for a new version.
    func note(_ key: String) -> Any? { store.object(key) }
    func setNote(_ value: Any?, for key: String) { store.set(value, for: key) }
}
