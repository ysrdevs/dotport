import Foundation

/// The words of the window, made from what the model knows. No views here, so the checks can read them.
enum Say {
    /// "↓ 1.2 MB  ↑ 30 KB"
    static func both(_ bytes: Pair) -> String {
        "↓ \(Amount.bytes(bytes.down))  ↑ \(Amount.bytes(bytes.up))"
    }

    static func both(_ rate: Rate) -> String {
        "↓ \(Amount.rate(rate.down))  ↑ \(Amount.rate(rate.up))"
    }

    /// What a port and a way of sending usually are: "HTTPS · port 443 · TCP".
    static func service(port: Int, transport: Transport) -> String {
        var parts: [String] = []
        if let name = Ports.name(port, transport) { parts.append(name) }
        if port > 0 { parts.append("port \(port)") }
        parts.append(transport.title)
        return parts.joined(separator: " · ")
    }

    /// The small line under an app's name in the list.
    static func facts(_ row: AppRow) -> String {
        if row.rate.total >= 50 { return both(row.rate) }
        if row.connections > 0 { return Amount.count(row.connections, "connection") + ", idle" }
        return row.connected ? "Listening" : "Not connected"
    }

    /// The line under an app's name at the top of its page.
    static func summary(_ state: AppState?) -> String {
        guard let state, !state.flows.isEmpty else { return "Not connected to anything right now" }
        var parts: [String] = []
        let connections = state.connections.count
        if connections > 0 {
            parts.append("\(Amount.count(connections, "connection")) to \(Amount.count(max(state.hosts, 1), "address", "addresses"))")
        }
        if !state.listening.isEmpty { parts.append("listening on \(Amount.count(state.listening.count, "port"))") }
        if state.programs.count > 1 { parts.append(Amount.count(state.programs.count, "program")) }
        let line = parts.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// The line under "This Mac".
    static func summary(connections: Int, apps: Int) -> String {
        connections == 0 ? "Nothing is connected right now" : "\(Amount.count(connections, "connection")) from \(Amount.count(apps, "app"))"
    }

    /// One connection as a line of the list.
    static func line(_ flow: Flow, appName: String, moving: Pair?, seconds: Double = 1) -> Line {
        let kind = flow.kind
        if flow.isListening {
            return Line(id: flow.id, lead: .chip("\(flow.localPort)"), title: "Listening", detail: service(port: flow.localPort, transport: flow.transport) + " · waits for others to connect", dim: true)
        }
        var detail = service(port: flow.remote.isEmpty ? flow.localPort : flow.remotePort, transport: flow.transport)
        if kind != .internet { detail += " · " + kind.words }
        // The program is named where it is not the app itself. nettop cuts names at fifteen characters.
        let same = flow.process.caseInsensitiveCompare(appName) == .orderedSame || (flow.process.count == 15 && appName.lowercased().hasPrefix(flow.process.lowercased()))
        if !flow.process.isEmpty, !same { detail += " · " + flow.process }
        var bottom = "idle"
        if let moving, !moving.isZero {
            bottom = Amount.rate(Double(moving.total) / max(seconds, 0.2))
        } else {
            switch flow.state {
            case .connecting: bottom = "connecting"
            case .closing: bottom = "closing"
            default: break
            }
        }
        let port = flow.remote.isEmpty ? flow.localPort : flow.remotePort
        return Line(id: flow.id, lead: .chip(port > 0 ? "\(port)" : "–"), title: flow.remote.isEmpty ? "Any host" : flow.remote, detail: detail,
                    top: both(Pair(down: flow.received, up: flow.sent)), bottom: bottom, dim: moving?.isZero ?? true,
                    copy: flow.remote.isEmpty ? nil : flow.remote)
    }

    /// The open connections of an app as lines: what is moving first, then the most carried, listeners last.
    static func lines(_ state: AppState, most: Int = 40) -> (lines: [Line], more: Int) {
        let sorted = state.flows.sorted { a, b in
            if a.isListening != b.isListening { return !a.isListening }
            let ma = state.moving[a.id]?.total ?? 0, mb = state.moving[b.id]?.total ?? 0
            if (ma > 0) != (mb > 0) { return ma > 0 }
            let ta = a.received + a.sent, tb = b.received + b.sent
            return ta != tb ? ta > tb : a.id < b.id
        }
        let shown = sorted.prefix(most).map { line($0, appName: state.identity.name, moving: state.moving[$0.id]) }
        return (shown, max(sorted.count - most, 0))
    }

    /// One place an app's traffic went as a line, with its part of the app's whole.
    static func line(_ place: Place, _ bytes: Pair, of whole: UInt64) -> Line {
        if place == .others {
            return Line(id: place.key, lead: .chip("…"), title: "Other places", detail: "added up", top: Amount.bytes(bytes.total), bottom: both(bytes), dim: true)
        }
        let kind = Address.kind(place.address)
        var detail = service(port: place.port, transport: place.transport)
        if place.incoming { detail += " · connected to this Mac" }
        if kind != .internet { detail += " · " + kind.words }
        let part = whole > 0 ? Double(bytes.total) / Double(whole) : 0
        let down = bytes.total > 0 ? part * Double(bytes.down) / Double(bytes.total) : 0
        return Line(id: place.key, lead: .chip(place.port > 0 ? "\(place.port)" : "–"), title: place.address.isEmpty ? "Any host" : place.address, detail: detail,
                    top: Amount.bytes(bytes.total), bottom: both(bytes), share: Line.Pair2(down: down, up: part - down),
                    copy: place.address.isEmpty ? nil : place.address)
    }

    /// An app as a line of the whole Mac's page, with its part of the busiest app's total.
    static func line(_ row: AppRow, of most: UInt64) -> Line {
        let part = most > 0 ? Double(row.total.total) / Double(most) : 0
        let down = row.total.total > 0 ? part * Double(row.total.down) / Double(row.total.total) : 0
        return Line(id: row.identity.key, lead: .app(row.identity.path, fallback: row.identity.system ? "gearshape" : "terminal"), title: row.identity.name,
                    detail: detail(row), top: Amount.bytes(row.total.total), bottom: both(row.total),
                    share: Line.Pair2(down: down, up: part - down), dim: !row.connected)
    }

    /// What a service of macOS is for where that is known, and how it stands.
    static func detail(_ row: AppRow) -> String {
        let facts = facts(row)
        guard row.identity.path == nil, let known = Owner.knownServices[row.identity.name] else { return facts }
        return known + " · " + facts.prefix(1).lowercased() + facts.dropFirst()
    }

    /// What the app can and cannot read on this Mac, in plain words.
    static func limits(_ reads: Watch.Reads, listed: Bool = true) -> [String] {
        var lines: [String] = []
        if reads.live {
            lines.append("Your own apps are read as it happens, connection by connection, so nothing they send is missed.")
        } else {
            lines.append("This Mac does not hand an app its connections as they happen, so everything is read once a second through nettop. A connection that opens and closes in between is missed.")
        }
        if reads.others, reads.live, !listed {
            lines.append("macOS’s own services and other accounts are not read while their list is switched off.")
        } else if reads.others {
            if reads.live { lines.append("macOS’s own services and other accounts are read through nettop, once a second. A connection of theirs that opens and closes in between is missed, so their totals may fall short.") }
        } else {
            lines.append("macOS’s own services and other accounts cannot be read on this Mac.")
        }
        lines.append("Addresses are shown as numbers. macOS does not tell an app which name was asked for, and Dotport asks no server for names or countries.")
        lines.append("History is what Dotport saw while it was running, kept on this Mac for \(History.days) days. Connections inside this Mac are left out.")
        return lines
    }
}
