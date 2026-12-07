import Darwin
import Foundation

/// Unlocks an encrypted APFS volume by running
/// `/usr/sbin/diskutil apfs unlockVolume <device> -stdinpassphrase -plist`.
///
/// The passphrase is the only secret handled here. It is written to an
/// unnamed temporary file (`mkstemp` + immediate `unlink`) that becomes the
/// child's stdin, so it never appears in argv, the environment, the unified
/// log or on a named file. A pipe is deliberately avoided: writing to a pipe
/// whose reader already exited raises `SIGPIPE` and would kill the process.
public enum VolumeUnlockRunner {
    public static let executablePath = "/usr/sbin/diskutil"
    public static let defaultTimeout: TimeInterval = 30

    public static func unlockAPFSVolume(deviceIdentifier: String,
                                        passphrase: Data,
                                        timeout: TimeInterval = defaultTimeout)
        -> KBVolumeUnlockOutcome {
        guard VolumeUnlockPolicy.isValidDeviceIdentifier(deviceIdentifier) else {
            return KBVolumeUnlockOutcome(ok: false, code: .invalid,
                                         message: String(localized: "Invalid volume identifier.", comment: "Volume unlock error"))
        }
        guard VolumeUnlockPolicy.isValidPassphrase(passphrase) else {
            return KBVolumeUnlockOutcome(
                ok: false, code: .invalid,
                message: String(localized: "Enter the volume password (\(VolumeUnlockPolicy.maximumPassphraseBytes) bytes maximum).", comment: "Volume unlock error"))
        }

        guard let input = anonymousInput(passphrase: passphrase) else {
            return KBVolumeUnlockOutcome(ok: false, code: .failed,
                                         message: String(localized: "Could not prepare the password input.", comment: "Volume unlock error"))
        }

        let fileManager = FileManager.default
        let identifier = UUID().uuidString
        let stdoutURL = fileManager.temporaryDirectory
            .appendingPathComponent("kancerbero-unlock-\(identifier).out")
        let stderrURL = fileManager.temporaryDirectory
            .appendingPathComponent("kancerbero-unlock-\(identifier).err")
        fileManager.createFile(atPath: stdoutURL.path, contents: nil)
        fileManager.createFile(atPath: stderrURL.path, contents: nil)
        guard let stdoutHandle = try? FileHandle(forWritingTo: stdoutURL),
              let stderrHandle = try? FileHandle(forWritingTo: stderrURL) else {
            try? input.close()
            return KBVolumeUnlockOutcome(ok: false, code: .failed,
                                         message: String(localized: "Could not open output files.", comment: "Volume unlock error"))
        }

        defer {
            try? stdoutHandle.close()
            try? stderrHandle.close()
            try? fileManager.removeItem(at: stdoutURL)
            try? fileManager.removeItem(at: stderrURL)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["apfs", "unlockVolume", deviceIdentifier,
                             "-stdinpassphrase", "-plist"]
        process.standardInput = input
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        do {
            try process.run()
        } catch {
            try? input.close()
            return KBVolumeUnlockOutcome(ok: false, code: .failed,
                                         message: error.localizedDescription)
        }
        // The child owns its own descriptor; release ours so the file is
        // truly closed once the child exits.
        try? input.close()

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
        let stdout = (try? Data(contentsOf: stdoutURL)) ?? Data()
        let stderr = String(decoding: (try? Data(contentsOf: stderrURL)) ?? Data(),
                            as: UTF8.self)

        if timedOut {
            return KBVolumeUnlockOutcome(
                ok: false, code: .timeout,
                message: String(localized: "The volume did not respond in time.", comment: "Volume unlock error"))
        }
        return VolumeUnlockPolicy.classify(plist: stdout, stderr: stderr,
                                           status: process.terminationStatus)
    }

    /// Creates an unlinked file holding `passphrase` plus a newline and
    /// returns a handle positioned at the start.
    private static func anonymousInput(passphrase: Data) -> FileHandle? {
        var template = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("kancerbero-passphrase-XXXXXX")
        var pathBytes = Array(template.utf8CString)
        var descriptor: Int32 = -1
        pathBytes.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            descriptor = mkstemp(base)
            template = String(cString: base)
        }
        guard descriptor >= 0 else { return nil }
        // No directory entry survives: the file is only reachable through
        // this descriptor and the child's duplicate.
        unlink(template)

        var payload = passphrase
        payload.append(0x0A)
        let written = payload.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let count = write(descriptor, base + offset, raw.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += count
            }
            return true
        }
        zero(&payload)
        guard written, lseek(descriptor, 0, SEEK_SET) == 0 else {
            close(descriptor)
            return nil
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func zero(_ data: inout Data) {
        guard !data.isEmpty else { return }
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = memset_s(base, raw.count, 0, raw.count)
        }
        data.removeAll(keepingCapacity: false)
    }
}
