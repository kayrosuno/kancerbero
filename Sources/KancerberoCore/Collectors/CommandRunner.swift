import Darwin
import Foundation

public struct CommandResult: Sendable {
    public var status: Int32
    public var stdout: Data
    public var stderr: Data
    public var timedOut: Bool
    public var launchError: String?

    public var ok: Bool {
        status == 0 && !timedOut && launchError == nil
    }

    public var stdoutString: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrString: String { String(decoding: stderr, as: UTF8.self) }
}

public enum CommandRunner {
    /// Runs an absolute executable with stdout/stderr redirected to temporary
    /// files. Pipes are deliberately avoided: child processes can inherit the
    /// descriptors and keep reads open after the process exits.
    public static func run(executableURL: URL,
                           arguments: [String],
                           environment: [String: String]? = nil,
                           currentDirectoryURL: URL? = nil,
                           timeout: TimeInterval = 10) -> CommandResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }

        let fileManager = FileManager.default
        let identifier = UUID().uuidString
        let stdoutURL = fileManager.temporaryDirectory
            .appendingPathComponent("kancerbero-command-\(identifier).out")
        let stderrURL = fileManager.temporaryDirectory
            .appendingPathComponent("kancerbero-command-\(identifier).err")
        fileManager.createFile(atPath: stdoutURL.path, contents: nil)
        fileManager.createFile(atPath: stderrURL.path, contents: nil)

        guard let stdoutHandle = try? FileHandle(forWritingTo: stdoutURL),
              let stderrHandle = try? FileHandle(forWritingTo: stderrURL) else {
            return CommandResult(status: -1, stdout: Data(), stderr: Data(),
                                 timedOut: false, launchError: "cannot open output files")
        }
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        defer {
            try? stdoutHandle.close()
            try? stderrHandle.close()
            try? fileManager.removeItem(at: stdoutURL)
            try? fileManager.removeItem(at: stderrURL)
        }

        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, stdout: Data(), stderr: Data(),
                                 timedOut: false, launchError: error.localizedDescription)
        }

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }
        var timedOut = false
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if semaphore.wait(timeout: .now() + 0.5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = semaphore.wait(timeout: .now() + 0.5)
            }
        }

        try? stdoutHandle.close()
        try? stderrHandle.close()
        let stdoutData = (try? Data(contentsOf: stdoutURL)) ?? Data()
        let stderrData = (try? Data(contentsOf: stderrURL)) ?? Data()

        return CommandResult(
            status: timedOut ? -1 : process.terminationStatus,
            stdout: stdoutData,
            stderr: stderrData,
            timedOut: timedOut,
            launchError: nil
        )
    }
}
