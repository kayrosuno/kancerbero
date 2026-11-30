import Foundation

/// Standalone regression tests; compile alongside KBFileLogRotator.swift.
/// See docs/verification.md for the command.
@main
enum KBLogRotationTests {
    static func main() {
        func expect(_ condition: Bool, _ message: String) {
            precondition(condition, message)
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kancerbero-log-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let rotator = KBFileLogRotator(directory: directory,
                                       baseName: "kancerbero",
                                       maxFileSize: 100,
                                       maxFileCount: 3)
        let block = Data(String(repeating: "x", count: 50).utf8)
        for _ in 0..<5 {
            rotator.append(block)
        }
        rotator.flush()

        let fileManager = FileManager.default
        let current = rotator.currentFileURL
        let first = rotator.historyFileURL(1)
        let second = rotator.historyFileURL(2)
        expect(fileManager.fileExists(atPath: current.path), "current log must exist")
        expect(fileManager.fileExists(atPath: first.path), "first rotation must exist")
        expect(fileManager.fileExists(atPath: second.path), "second rotation must exist")
        expect(!fileManager.fileExists(atPath: rotator.historyFileURL(3).path),
               "rotation must keep only maxFileCount files")

        let sizes = [current, first, second].compactMap { url -> Int? in
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            return (attributes?[.size] as? NSNumber)?.intValue
        }
        expect(sizes.reduce(0, +) == 250, "rotation must not lose appended bytes")
        expect(sizes.allSatisfy { $0 <= 100 }, "no file may exceed maxFileSize")

        let currentAttributes = try? fileManager.attributesOfItem(atPath: current.path)
        let currentSize = (currentAttributes?[.size] as? NSNumber)?.intValue
        expect(currentSize == 50, "the newest block must live in the current log")

        let permissions = (currentAttributes?[.posixPermissions] as? NSNumber)?.intValue
        expect(permissions == 0o600, "log files must be owner-only")

        print("log rotation tests passed")
    }
}
