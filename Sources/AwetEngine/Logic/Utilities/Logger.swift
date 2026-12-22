import Foundation
import os

enum LogLevel {
    case debug
    case info
    case warning
    case error

    fileprivate var osLogType: OSLogType {
        switch self {
        case .debug: return .debug
        case .info: return .info
        case .warning: return .default
        case .error: return .error
        }
    }
}

/// The engine's lines in the system log.
struct Logger: Sendable {
    static let shared = Logger()

    private let osLogger = os.Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.awet.app", category: "engine")

    func log(_ message: String, level: LogLevel = .info) {
        osLogger.log(level: level.osLogType, "\(message, privacy: .public)")
    }
}
