import AppKit
import Foundation
import KancerberoCore
import os

enum KBLogCategory: String, CaseIterable, Sendable {
    case app
    case lifecycle
    case onboarding
    case daemon
    case filter
    case xpc
    case permissions
}

enum KBLogLevel: String, Sendable {
    case debug = "D"
    case info = "I"
    case notice = "N"
    case warning = "W"
    case error = "E"
}

/// App-scoped file log under `~/Library/Logs/Kancerbero` (inside the sandbox
/// container in the App Store build) mirrored to the unified log. The daemon
/// and the system extension keep writing only to `os.Logger`.
enum KBLog {
    private static let writer = KBLogWriter()

    static var directory: URL { writer.directory }
    static var currentFileURL: URL { writer.currentFileURL }

    static func debug(_ message: @autoclosure () -> String,
                      category: KBLogCategory = .app) {
        writer.log(.debug, category, message())
    }

    static func info(_ message: @autoclosure () -> String,
                     category: KBLogCategory = .app) {
        writer.log(.info, category, message())
    }

    static func notice(_ message: @autoclosure () -> String,
                       category: KBLogCategory = .app) {
        writer.log(.notice, category, message())
    }

    static func warning(_ message: @autoclosure () -> String,
                        category: KBLogCategory = .app) {
        writer.log(.warning, category, message())
    }

    static func error(_ message: @autoclosure () -> String,
                      error: Error? = nil,
                      category: KBLogCategory = .app) {
        var text = message()
        if let error {
            let nsError = error as NSError
            text += " · \(nsError.domain) code=\(nsError.code) "
                + nsError.localizedDescription
        }
        writer.log(.error, category, text)
    }

    static func flush() {
        writer.flush()
    }

    static func revealInFinder() {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: currentFileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([currentFileURL])
        } else {
            try? fileManager.createDirectory(at: directory,
                                             withIntermediateDirectories: true)
            NSWorkspace.shared.open(directory)
        }
    }
}

private final class KBLogWriter: @unchecked Sendable {
    let directory: URL
    let currentFileURL: URL

    private let rotator: KBFileLogRotator
    private let queue = DispatchQueue(label: "uno.kayros.kancerbero.file-log",
                                      qos: .utility)
    private let queueKey = DispatchSpecificKey<Void>()
    private let formatter: ISO8601DateFormatter
    private var loggers: [KBLogCategory: Logger] = [:]

    init() {
        let base = FileManager.default.urls(for: .libraryDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("Kancerbero", isDirectory: true)
        self.directory = directory
        currentFileURL = directory.appendingPathComponent("kancerbero.log")
        rotator = KBFileLogRotator(directory: directory)
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        queue.setSpecific(key: queueKey, value: ())
        for category in KBLogCategory.allCases {
            loggers[category] = Logger(subsystem: "uno.kayros.kancerbero",
                                       category: category.rawValue)
        }
    }

    func log(_ level: KBLogLevel, _ category: KBLogCategory, _ message: String) {
        let logger = logger(for: category)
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

        let timestamp = Date()
        queue.async { [self] in
            let line = "\(formatter.string(from: timestamp)) "
                + "[\(level.rawValue)] [\(category.rawValue)] \(message)\n"
            rotator.append(Data(line.utf8))
        }
    }

    func flush() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            rotator.flush()
            return
        }
        queue.sync {
            rotator.flush()
        }
    }

    private func logger(for category: KBLogCategory) -> Logger {
        loggers[category] ?? Logger(subsystem: "uno.kayros.kancerbero",
                                    category: category.rawValue)
    }
}
