import AppKit
import Darwin

/// What is known about a process, for deciding whose traffic it carries.
struct ProcessFacts: Equatable {
    var name: String
    /// The program's own file.
    var path: String
    /// The process macOS holds answerable for this one: Safari for the helper that loads its pages.
    var responsible: pid_t?
    var parent: pid_t?
    /// The account it runs as.
    var uid: uid_t?
}

/// The app a connection belongs to, as the user knows it.
struct AppIdentity: Hashable, Codable {
    /// What history is kept under: the app's identifier, or the program's name where there is no app.
    let key: String
    let name: String
    /// The app's bundle, for its icon.
    let path: String?
    /// Part of macOS itself, or run by another account: listed apart from the user's apps.
    var system = false
}

/// Finding the app behind a process that uses the network.
///
/// Browsers and many other apps connect through helper programs. A helper inside an app's bundle belongs to
/// that app. One that lives elsewhere (the shared one that loads pages for Safari and for every web view)
/// belongs to whichever app macOS holds answerable for it. A bare program started from a terminal belongs to
/// the terminal.
enum Owner {
    /// The outermost app bundle a file sits in: `/Applications/A.app` for `/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B`.
    static func outermostApp(in path: String) -> String? {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            parts.append(part)
            if part.hasSuffix(".app"), parts.count > 0 { return "/" + parts.joined(separator: "/") }
        }
        return nil
    }

    /// What some of macOS's own services are for, in a few words, by the program's name.
    static let knownServices: [String: String] = [
        "mDNSResponder": "Name look-ups and Bonjour",
        "apsd": "Apple push notifications",
        "trustd": "Certificate checks",
        "nsurlsessiond": "Background downloads",
        "softwareupdated": "macOS updates",
        "mobileassetd": "System downloads",
        "cloudd": "iCloud",
        "bird": "iCloud Drive",
        "rapportd": "Nearby Apple devices",
        "sharingd": "AirDrop and Handoff",
        "identityservicesd": "Messages and FaceTime sign-in",
        "timed": "The clock",
        "configd": "Network settings",
        "netbiosd": "Windows network names",
        "syspolicyd": "App checks",
        "akd": "Apple Account sign-in",
        "appstoreagent": "App Store",
        "symptomsd": "Network diagnostics",
        "locationd": "Location",
        "remoted": "Nearby devices",
        "cupsd": "Printing",
        "launchd": "Sockets held for services",
        "sshd": "Remote Login",
        "screensharingd": "Screen Sharing",
        "smbd": "File Sharing",
        "ARDAgent": "Remote Management",
        "kdc": "Sign-in tickets",
        "ControlCenter": "AirPlay Receiver",
    ]

    /// Whether a program's file is part of macOS itself and not an app the user opens.
    static func isSystem(path: String) -> Bool {
        let own = ["/System/Applications/", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/", "/System/Library/CoreServices/Finder.app/"]
        if own.contains(where: { path.hasPrefix($0) }) { return false }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    /// `running` is the last thing asked: what macOS itself calls the process, for an app whose program does
    /// not sit in a folder ending in .app. `assumeOwn` says the process is known to be the user's even if it
    /// has already gone: macOS only tells an app about its own account's sockets.
    static func identity(pid: pid_t, fallbackName: String = "", me: uid_t = getuid(), assumeOwn: Bool = false, facts: (pid_t) -> ProcessFacts?, app: (String) -> AppIdentity?, running: (pid_t) -> AppIdentity? = { _ in nil }) -> AppIdentity {
        let own = facts(pid)
        let other = own?.uid.map { $0 != me } ?? false
        var seen = Set<pid_t>()
        var current: pid_t? = pid
        var steps = 0
        while let now = current, now > 1, steps < 12, seen.insert(now).inserted, let fact = facts(now) {
            if let bundle = outermostApp(in: fact.path), var found = app(bundle) {
                found.system = isSystem(path: bundle + "/") || other
                return found
            }
            // A service of macOS is itself, whoever started it.
            if now == pid, isSystem(path: fact.path), fact.responsible == nil || fact.responsible == pid { break }
            if let responsible = fact.responsible, responsible != now, responsible > 1 {
                current = responsible
            } else {
                current = fact.parent
            }
            steps += 1
        }
        let name = own?.name ?? fallbackName
        let system = other || (own.map { isSystem(path: $0.path) } ?? !assumeOwn)
        if let found = running(pid) { return AppIdentity(key: found.key, name: found.name, path: found.path, system: system) }
        if !name.isEmpty { return AppIdentity(key: "program:" + name, name: name, path: nil, system: system) }
        return AppIdentity(key: "process:\(pid)", name: "Process \(pid)", path: nil, system: true)
    }
}

/// The real answers about processes and app bundles on this Mac.
enum SystemFacts {
    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t
    private static let responsibleFunction: ResponsibleFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    static func facts(_ pid: pid_t) -> ProcessFacts? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(cString: buffer)
        var info = proc_bsdshortinfo()
        let got = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size))
        let parent: pid_t? = got > 0 ? pid_t(info.pbsi_ppid) : nil
        let responsible = responsibleFunction.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil }
        return ProcessFacts(name: (path as NSString).lastPathComponent, path: path, responsible: responsible, parent: parent, uid: got > 0 ? info.pbsi_uid : nil)
    }

    /// The account a process runs as, or nil when it has gone.
    static func uid(_ pid: pid_t) -> uid_t? {
        var info = proc_bsdshortinfo()
        let got = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size))
        return got > 0 ? info.pbsi_uid : nil
    }

    private static var known: [String: AppIdentity?] = [:]
    private static let lock = NSLock()

    /// The app at a bundle path, by its own name and identifier.
    static func app(_ bundlePath: String) -> AppIdentity? {
        lock.lock()
        defer { lock.unlock() }
        if let found = known[bundlePath] { return found }
        var identity: AppIdentity?
        if let bundle = Bundle(path: bundlePath) {
            let info = bundle.infoDictionary ?? [:]
            let localized = bundle.localizedInfoDictionary ?? [:]
            let name = localized["CFBundleDisplayName"] as? String ?? info["CFBundleDisplayName"] as? String
                ?? localized["CFBundleName"] as? String ?? info["CFBundleName"] as? String
                ?? ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension
            identity = AppIdentity(key: bundle.bundleIdentifier ?? bundlePath, name: name, path: bundlePath)
        }
        known[bundlePath] = identity
        return identity
    }

    static func identity(pid: pid_t, name: String, assumeOwn: Bool) -> AppIdentity {
        Owner.identity(pid: pid, fallbackName: name, assumeOwn: assumeOwn, facts: facts, app: app, running: running)
    }

    /// An app macOS shows in the Dock or the menu bar under a name, whatever its folder is called.
    @MainActor
    private static func runningApp(_ pid: pid_t) -> AppIdentity? {
        guard let found = NSRunningApplication(processIdentifier: pid), found.activationPolicy != .prohibited,
              let name = found.localizedName, !name.isEmpty else { return nil }
        return AppIdentity(key: found.bundleIdentifier ?? "program:" + name, name: name, path: found.bundleURL?.path)
    }

    static func running(_ pid: pid_t) -> AppIdentity? {
        MainActor.assumeIsolated { runningApp(pid) }
    }
}
