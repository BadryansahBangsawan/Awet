import Foundation

/// Lenient JSON helpers: external tool output can add fields, change types or be cut off.
enum JSONValue {
    static func object(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return object(data)
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func double(_ any: Any?) -> Double? {
        if let number = any as? NSNumber { return number.doubleValue }
        if let value = any as? Double { return value }
        if let value = any as? Int { return Double(value) }
        if let text = any as? String { return Double(text) }
        return nil
    }

    static func int(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let value = any as? Int { return value }
        if let value = any as? Double { return Int(value) }
        if let text = any as? String { return Int(text) }
        return nil
    }

    static func bool(_ any: Any?) -> Bool? {
        if let value = any as? Bool { return value }
        if let number = any as? NSNumber { return number.boolValue }
        return nil
    }

    /// Accepts Unix seconds or an ISO 8601 string.
    static func date(_ any: Any?) -> Date? {
        if let text = any as? String { return ISO8601Date.date(text) }
        if let seconds = double(any) { return Date(timeIntervalSince1970: seconds) }
        return nil
    }
}

enum JSONRPC {
    static func line(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func data(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

enum ISO8601Date {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ string: String) -> Date? {
        fractional.date(from: string) ?? plain.date(from: string)
    }
}
