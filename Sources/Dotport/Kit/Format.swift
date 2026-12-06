import Foundation

/// Amounts and rates in words. A thousand bytes is a kilobyte, as Finder counts.
enum Amount {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    private static func scaled(_ value: Double) -> (number: String, unit: String) {
        var value = max(value, 0)
        var unit = 0
        while value >= 999.5, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        // Whole bytes and kilobytes; one place after the point from there on, until there are three digits.
        if unit <= 1 || value >= 99.95 { return (String(Int(value.rounded())), units[unit]) }
        return (String(format: "%.1f", value), units[unit])
    }

    /// "1.4 GB", "637 KB", "0 B".
    static func bytes(_ bytes: UInt64) -> String {
        let (number, unit) = scaled(Double(bytes))
        return "\(number) \(unit)"
    }

    /// "9.5 MB/s". Less than a kilobyte a second is given in kilobytes, so the unit does not flicker.
    static func rate(_ perSecond: Double) -> String {
        if perSecond < 999.5 {
            let kilo = perSecond / 1000
            return kilo < 0.05 ? "0 KB/s" : String(format: "%.1f KB/s", kilo)
        }
        let (number, unit) = scaled(perSecond)
        return "\(number) \(unit)/s"
    }

    /// A rate short enough for the menu bar: "9.5M", "637K", "0K".
    static func short(_ perSecond: Double) -> String {
        if perSecond < 999.5 { return perSecond < 50 ? "0K" : String(format: "%.1fK", perSecond / 1000) }
        let (number, unit) = scaled(perSecond)
        return number + String(unit.prefix(1))
    }

    static func count(_ number: Int, _ one: String, _ many: String? = nil) -> String {
        "\(number) \(number == 1 ? one : many ?? one + "s")"
    }
}
