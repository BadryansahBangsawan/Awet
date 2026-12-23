import Foundation

/// Files in `Resources/`. Inside Awet.app they sit in Contents/Resources; in debug builds outside it (tests,
/// `swift run`) they are read from the repository. SwiftPM's own resource bundles are not used because they break the app's signature.
public enum AwetResources {
    public static let folder: URL = {
        #if DEBUG
        if Bundle.main.bundleURL.pathExtension != "app" {
            return URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources")
        }
        #endif
        return Bundle.main.resourceURL ?? Bundle.main.bundleURL
    }()
    public static func url(_ path: String) -> URL { folder.appendingPathComponent(path) }
}

/// Text on screen. The Indonesian text is the key; other languages live in `Resources/strings/<code>.json`.
public enum L10n {
    nonisolated(unsafe) private static var table: [String: String] = [:]
    nonisolated(unsafe) public private(set) static var code = "id"
    public static let available = ["id", "en"]

    /// Call once at launch and after a language change, before any screen is drawn.
    public static func load(_ preferred: String?) {
        load(preferred, from: AwetResources.url("strings"))
    }
    static func load(_ preferred: String?, from folder: URL) {
        let wanted = preferred ?? Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        let chosen = available.contains(wanted) ? wanted : "en"
        let strings = chosen == "id" ? nil : try? JSONDecoder().decode(
            [String: String].self, from: Data(contentsOf: folder.appendingPathComponent("\(chosen).json")))
        table = strings ?? [:]
        // Without its strings the text stays Indonesian, so numbers and dates must too.
        code = strings == nil ? "id" : chosen
    }
    public static var locale: Locale { Locale(identifier: code == "id" ? "id_ID" : code) }
    static func lookup(_ key: String) -> String { table[key] ?? key }
}

/// `t("Kuras %@?", "75,2 GB")`
public func t(_ key: String, _ args: CVarArg...) -> String {
    let text = L10n.lookup(key)
    return args.isEmpty ? text : String(format: text, locale: L10n.locale, arguments: args)
}

public enum Fmt {
    /// Decimal units like Finder: ("17,8", "GB").
    public static func size(_ bytes: Int64) -> (value: String, unit: String) {
        let b = Double(max(0, bytes))
        let (n, unit): (Double, String) =
            b >= 1e12 ? (b / 1e12, "TB") : b >= 1e9 ? (b / 1e9, "GB") : b >= 1e6 ? (b / 1e6, "MB") : (b / 1e3, "KB")
        let digits = unit == "TB" || (unit == "GB" && n < 100) ? 1 : 0
        return (number(n, digits: digits), unit)
    }
    public static func bytes(_ bytes: Int64) -> String { let s = size(bytes); return "\(s.value) \(s.unit)" }
    public static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(L10n.locale))
    }
    public static func watts(_ w: Double) -> String { "\(number(w.rounded() == 0 ? 0 : w)) W" }
    public static func signedWatts(_ w: Double) -> String {
        w.rounded() > 0 ? "+\(number(w)) W" : w.rounded() < 0 ? "−\(number(-w)) W" : "0 W"
    }
    public static func celsius(_ c: Double) -> String { "\(number(c)) °C" }
    /// Always 24 hours with a dot in Indonesian, a colon elsewhere.
    public static func clock(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return clock(minute: (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }
    public static func clock(minute: Int) -> String {
        String(format: L10n.code == "id" ? "%02d.%02d" : "%02d:%02d", minute / 60 % 24, minute % 60)
    }
    /// "22 Des 2026, 13.11"
    public static func dateTime(_ date: Date) -> String {
        "\(date.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale))), \(clock(date))"
    }
    /// "2j 10m"
    public static func duration(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds / 60))
        let h = t("j")
        return m >= 60 ? (m % 60 == 0 ? "\(m / 60)\(h)" : "\(m / 60)\(h) \(m % 60)m") : "\(m)m"
    }
}
