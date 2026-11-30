import Foundation
import KancerberoCore

/// Owns the launch/periodic/terminate logging and the permission snapshot
/// updates. Keeping this outside the store lets the store stay a pure state
/// document while the lifecycle policy lives in one place.
@MainActor
final class ApplicationLog {
    static let shared = ApplicationLog()

    private weak var model: AppModel?
    private weak var filter: FilterModel?
    private weak var store: InstallStateStore?
    private var snapshotTask: Task<Void, Never>?

    private init() {}

    func launch(model: AppModel, filter: FilterModel, store: InstallStateStore) {
        guard self.model == nil else { return }
        self.model = model
        self.filter = filter
        self.store = store

        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "—"
        let macOS = ProcessInfo.processInfo.operatingSystemVersionString
        let path = bundle.bundlePath
        let inApplications = path.hasPrefix("/Applications/")

        store.recordLaunch(appVersion: version,
                           appBuild: build,
                           macOSVersion: macOS,
                           bundlePath: path,
                           inApplications: inApplications)
        KBLog.notice(
            "launch variant=\(Self.variant) app=\(version) build=\(build) "
                + "macOS=\(macOS) path=\(path) logs=\(KBLog.directory.path)",
            category: .lifecycle
        )
        recordStateChange("launch")

        snapshotTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.recordStateChange("periodic")
            }
        }
    }

    func recordStateChange(_ reason: String) {
        guard let model, let filter, let store else { return }
        store.recordSnapshot(model: model, filter: filter, reason: reason)
    }

    func terminate() {
        snapshotTask?.cancel()
        snapshotTask = nil
        recordStateChange("terminate")
        KBLog.notice("terminating", category: .lifecycle)
        store?.flush()
        KBLog.flush()
    }

    private static var variant: String {
#if APP_STORE
        return "appStore"
#elseif DEBUG
        return "debug"
#else
        return "direct"
#endif
    }
}
