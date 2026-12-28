import Foundation

public enum KBWireKind: String, Codable, Sendable {
    case hello
    case subscribeAck
    case snapshot
    case processDetail
    case error
    case state
}

public struct KBWireEnvelope: Codable, Sendable {
    public var schemaVersion: Int
    public var kind: KBWireKind
    public var sequence: UInt64
    public var generatedAt: Date
    public var monotonicNanoseconds: UInt64
    public var payload: Data

    public init(schemaVersion: Int = KBVersion.schema, kind: KBWireKind, sequence: UInt64,
                generatedAt: Date = Date(), monotonicNanoseconds: UInt64,
                payload: Data) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.sequence = sequence
        self.generatedAt = generatedAt
        self.monotonicNanoseconds = monotonicNanoseconds
        self.payload = payload
    }
}

public struct KBHelloRequest: Codable, Sendable {
    public var appVersion: String
    public var appBuild: String?
    public var schemaVersion: Int

    public init(appVersion: String = KBVersion.current, appBuild: String? = KBVersion.build,
                schemaVersion: Int = KBVersion.schema) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.schemaVersion = schemaVersion
    }
}

public struct KBHelloResponse: Codable, Sendable {
    public var daemonVersion: String
    /// Nil when talking to a daemon built before build numbers were added.
    public var daemonBuild: String?
    public var coreVersion: String
    public var schemaVersion: Int
    public var capabilities: KBCapabilities

    public init(daemonVersion: String = KBVersion.daemonVersion,
                daemonBuild: String? = KBVersion.daemonBuild,
                coreVersion: String = KBVersion.coreVersion,
                schemaVersion: Int = KBVersion.schema, capabilities: KBCapabilities) {
        self.daemonVersion = daemonVersion
        self.daemonBuild = daemonBuild
        self.coreVersion = coreVersion
        self.schemaVersion = schemaVersion
        self.capabilities = capabilities
    }
}

public enum KBSubscriptionTopic: String, Codable, Sendable {
    case networkByProcess
    case connections
    case interfaces
}

public struct KBSubscription: Codable, Sendable {
    public var interval: TimeInterval
    public var topics: [KBSubscriptionTopic]
    /// Extra work the app is showing. Nil when the app predates this field,
    /// which reads as `.all`; an older daemon ignores it.
    public var needs: KBCollectionNeeds?

    public init(interval: TimeInterval = 1.0,
                topics: [KBSubscriptionTopic] = [.networkByProcess, .connections, .interfaces],
                needs: KBCollectionNeeds? = .all) {
        self.interval = interval
        self.topics = topics
        self.needs = needs
    }
}

public struct KBRequestMessage: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case snapshot
        case processDetail
        case daemonServices
        case daemonAction
        case trashItems
        case processSignal
        case unlockVolume
    }

    public var kind: Kind
    public var pid: Int32?
    public var daemonRequest: KBDaemonActionRequest?
    public var trashRequest: KBTrashRequest?
    public var signalRequest: KBProcessSignalRequest?
    public var unlockRequest: KBUnlockVolumeRequest?

    public init(kind: Kind, pid: Int32? = nil,
                daemonRequest: KBDaemonActionRequest? = nil,
                trashRequest: KBTrashRequest? = nil,
                signalRequest: KBProcessSignalRequest? = nil,
                unlockRequest: KBUnlockVolumeRequest? = nil) {
        self.kind = kind
        self.pid = pid
        self.daemonRequest = daemonRequest
        self.trashRequest = trashRequest
        self.signalRequest = signalRequest
        self.unlockRequest = unlockRequest
    }
}

public struct KBProcessSignalRequest: Codable, Sendable {
    public var pid: Int32
    /// Exact process start time; required and must not be zero.
    public var startTimeUS: UInt64
    /// Authoritative check is server-side; the daemon re-derives the current UID.
    public var expectedUID: UInt32
    public var expectedPath: String?
    public var signal: KBProcessSignal
    /// 32-byte AuthorizationExternalForm; only sent for cross-UID/root targets.
    public var authorizationExternalForm: Data?

    public init(pid: Int32, startTimeUS: UInt64, expectedUID: UInt32,
                expectedPath: String? = nil, signal: KBProcessSignal,
                authorizationExternalForm: Data? = nil) {
        self.pid = pid
        self.startTimeUS = startTimeUS
        self.expectedUID = expectedUID
        self.expectedPath = expectedPath
        self.signal = signal
        self.authorizationExternalForm = authorizationExternalForm
    }
}

public struct KBProcessSignalResult: Codable, Sendable {
    public var ok: Bool
    public var code: String?
    public var message: String?
    public var pid: Int32
    public var startTimeUS: UInt64

    public init(ok: Bool, code: String? = nil, message: String? = nil,
                pid: Int32, startTimeUS: UInt64) {
        self.ok = ok
        self.code = code
        self.message = message
        self.pid = pid
        self.startTimeUS = startTimeUS
    }
}

public struct KBProcessSignalResponsePayload: Codable, Sendable {
    public var result: KBProcessSignalResult

    public init(result: KBProcessSignalResult) {
        self.result = result
    }
}

/// Privileged retry for unlocking an encrypted APFS volume. The app only
/// sends this after the in-process attempt failed for lack of privileges.
public struct KBUnlockVolumeRequest: Codable, Sendable {
    /// Volume BSD name only (`disk4s2`), never a path or a shell fragment.
    public var deviceIdentifier: String
    /// APFS volume UUID; the daemon compares it with its own inventory.
    public var volumeUUID: String?
    /// UTF-8 passphrase. Never logged and never placed in argv.
    public var passphrase: Data

    public init(deviceIdentifier: String, volumeUUID: String? = nil,
                passphrase: Data) {
        self.deviceIdentifier = deviceIdentifier
        self.volumeUUID = volumeUUID
        self.passphrase = passphrase
    }
}

public struct KBUnlockVolumeResult: Codable, Sendable {
    public var ok: Bool
    public var code: String?
    public var message: String?
    public var deviceIdentifier: String
    public var volumeUUID: String?

    public init(ok: Bool, code: String? = nil, message: String? = nil,
                deviceIdentifier: String, volumeUUID: String? = nil) {
        self.ok = ok
        self.code = code
        self.message = message
        self.deviceIdentifier = deviceIdentifier
        self.volumeUUID = volumeUUID
    }
}

public struct KBUnlockVolumeResponsePayload: Codable, Sendable {
    public var result: KBUnlockVolumeResult

    public init(result: KBUnlockVolumeResult) {
        self.result = result
    }
}

public struct KBDaemonSnapshotPayload: Codable, Sendable {
    public var snapshot: KBDaemonSnapshot

    public init(snapshot: KBDaemonSnapshot) {
        self.snapshot = snapshot
    }
}

public struct KBDaemonActionResultPayload: Codable, Sendable {
    public var result: KBDaemonActionResult

    public init(result: KBDaemonActionResult) {
        self.result = result
    }
}

/// One path the uninstaller wants moved to the trash. `kind` is an advisory
/// string (application, widget, plugin, file, launchAgent, launchDaemon); the
/// daemon re-derives identities from the file system instead of trusting it.
public struct KBTrashItem: Codable, Sendable {
    public var path: String
    public var kind: String
    public var bundleIdentifier: String?

    public init(path: String, kind: String, bundleIdentifier: String? = nil) {
        self.path = path
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
    }
}

public struct KBTrashRequest: Codable, Sendable {
    public var items: [KBTrashItem]

    public init(items: [KBTrashItem]) {
        self.items = items
    }
}

public struct KBTrashResult: Codable, Sendable {
    public var path: String
    public var trashedPath: String?
    public var ok: Bool
    public var code: String?
    public var message: String?

    public init(path: String, trashedPath: String? = nil, ok: Bool,
                code: String? = nil, message: String? = nil) {
        self.path = path
        self.trashedPath = trashedPath
        self.ok = ok
        self.code = code
        self.message = message
    }
}

public enum KBTrashError {
    /// Result code used when the file system (or TCC) refused a trash move.
    public static let permissionCode = "permission"

    /// True for a Cocoa write/read permission error or a POSIX EPERM/EACCES,
    /// including the underlying error Foundation wraps in `NSUnderlyingErrorKey`.
    public static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == CocoaError.Code.fileWriteNoPermission.rawValue
               || nsError.code == CocoaError.Code.fileReadNoPermission.rawValue {
            return true
        }
        if isPosixPermission(nsError) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           isPosixPermission(underlying) {
            return true
        }
        return false
    }

    private static func isPosixPermission(_ error: NSError) -> Bool {
        error.domain == NSPOSIXErrorDomain
            && (error.code == Int(EPERM) || error.code == Int(EACCES))
    }
}

public struct KBTrashResponsePayload: Codable, Sendable {
    public var results: [KBTrashResult]

    public init(results: [KBTrashResult]) {
        self.results = results
    }
}

public struct KBSnapshotPayload: Codable, Sendable {
    public var collection: KBCollectionSnapshot
    public var capabilities: KBCapabilities
    public var diagnostics: KBDiagnostics

    public init(collection: KBCollectionSnapshot, capabilities: KBCapabilities,
                diagnostics: KBDiagnostics) {
        self.collection = collection
        self.capabilities = capabilities
        self.diagnostics = diagnostics
    }
}

public struct KBDetailPayload: Codable, Sendable {
    public var detail: KBProcessDetail

    public init(detail: KBProcessDetail) {
        self.detail = detail
    }
}

public struct KBErrorMessage: Codable, Sendable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

public enum KBWireCodec {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try PropertyListDecoder().decode(type, from: data)
    }
}
