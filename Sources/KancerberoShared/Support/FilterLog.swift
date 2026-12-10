import Foundation
import os

enum FilterLogLevel: Int, Sendable {
    case debug
    case info
    case notice
    case warning
    case error
}

/// Logging seam for code shared by the app and the menu bar login item.
///
/// The app installs a sink that forwards to `KBLog`; the agent leaves it nil
/// and writes only to the unified log. This avoids two processes writing the
/// same rotating log file.
enum FilterLog {
    nonisolated(unsafe) static var sink: (@Sendable (FilterLogLevel, String) -> Void)?

    private static let logger = Logger(subsystem: "uno.kayros.kancerbero.filter",
                                       category: "shared")

    static func debug(_ message: @autoclosure () -> String) {
        emit(.debug, message())
    }

    static func info(_ message: @autoclosure () -> String) {
        emit(.info, message())
    }

    static func notice(_ message: @autoclosure () -> String) {
        emit(.notice, message())
    }

    static func warning(_ message: @autoclosure () -> String) {
        emit(.warning, message())
    }

    static func error(_ message: @autoclosure () -> String, error: Error? = nil) {
        var text = message()
        if let error {
            let nsError = error as NSError
            text += " · \(nsError.domain) code=\(nsError.code) "
                + nsError.localizedDescription
        }
        emit(.error, text)
    }

    private static func emit(_ level: FilterLogLevel, _ message: String) {
        switch level {
        case .debug:
            logger.debug("\(message, privacy: .public)")
        case .info:
            logger.info("\(message, privacy: .public)")
        case .notice:
            logger.notice("\(message, privacy: .public)")
        case .warning:
            logger.warning("\(message, privacy: .public)")
        case .error:
            logger.error("\(message, privacy: .public)")
        }
        sink?(level, message)
    }
}
