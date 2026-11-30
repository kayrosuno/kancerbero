import Darwin
import Foundation

/// Appends lines to a size-bounded log file, rotating `base.log` →
/// `base.1.log` → `base.2.log`. Not thread-safe: callers serialize access
/// (KBLog uses a dedicated queue).
public final class KBFileLogRotator {
    public let directory: URL
    public let baseName: String
    public let maxFileSize: Int
    /// Total files kept: the current one plus `maxFileCount - 1` rotations.
    public let maxFileCount: Int

    public private(set) var isDisabled = false

    private var fileDescriptor: Int32 = -1
    private var currentSize = 0

    public init(directory: URL,
                baseName: String = "kancerbero",
                maxFileSize: Int = 1_048_576,
                maxFileCount: Int = 3) {
        self.directory = directory
        self.baseName = baseName
        self.maxFileSize = max(1, maxFileSize)
        self.maxFileCount = max(1, maxFileCount)
    }

    deinit {
        close()
    }

    public var currentFileURL: URL {
        directory.appendingPathComponent("\(baseName).log")
    }

    public func historyFileURL(_ index: Int) -> URL {
        directory.appendingPathComponent("\(baseName).\(index).log")
    }

    public func append(_ data: Data) {
        guard !data.isEmpty, !isDisabled else { return }
        openIfNeeded()
        guard fileDescriptor >= 0 else { return }

        if currentSize > 0, currentSize + data.count > maxFileSize {
            rotate()
            openIfNeeded()
            guard fileDescriptor >= 0 else { return }
        }

        let wroteAll = data.withUnsafeBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else { return true }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fileDescriptor,
                                           base.advanced(by: offset),
                                           buffer.count - offset)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
        if wroteAll {
            currentSize += data.count
        } else {
            close()
            isDisabled = true
        }
    }

    public func flush() {
        guard fileDescriptor >= 0 else { return }
        _ = fsync(fileDescriptor)
    }

    public func close() {
        guard fileDescriptor >= 0 else { return }
        _ = Darwin.close(fileDescriptor)
        fileDescriptor = -1
    }

    private func openIfNeeded() {
        guard fileDescriptor < 0, !isDisabled else { return }
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fileManager.setAttributes([.posixPermissions: 0o700],
                                           ofItemAtPath: directory.path)
        } catch {
            isDisabled = true
            return
        }

        let descriptor = currentFileURL.path.withCString { path in
            Darwin.open(path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, 0o600)
        }
        guard descriptor >= 0 else {
            isDisabled = true
            return
        }
        _ = fchmod(descriptor, 0o600)
        fileDescriptor = descriptor
        let attributes = try? fileManager.attributesOfItem(atPath: currentFileURL.path)
        currentSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func rotate() {
        guard maxFileCount > 1 else {
            close()
            try? FileManager.default.removeItem(at: currentFileURL)
            currentSize = 0
            return
        }

        close()
        let fileManager = FileManager.default
        for index in stride(from: maxFileCount - 1, through: 1, by: -1) {
            let target = historyFileURL(index)
            if index == maxFileCount - 1 {
                try? fileManager.removeItem(at: target)
            }
            let source = index == 1 ? currentFileURL : historyFileURL(index - 1)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try? fileManager.moveItem(at: source, to: target)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        currentSize = 0
    }
}
