import Foundation

/// One-shot continuation shared by the `NEFilterManager`/`NEDNSProxyManager`
/// wrappers. The framework callback and the deadline may both fire; only the
/// first one resumes the await.
final class ExtensionResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<Void, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}

/// Adds a deadline to a NetworkExtension preference operation. The network
/// extension daemon can stop answering (sysex wedged, system dialog pending),
/// and without a deadline the awaiting UI would stay disabled forever.
@MainActor
func withNetworkExtensionTimeout(
    timeout: TimeInterval = 5,
    _ operation: @escaping (@escaping @Sendable (Error?) -> Void) -> Void
) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let once = ExtensionResumeOnce(continuation)
        operation { error in
            if let error {
                once.resume(.failure(error))
            } else {
                once.resume(.success(()))
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            once.resume(.failure(NSError(
                domain: "uno.kayros.kancerbero.filter",
                code: 15,
                userInfo: [NSLocalizedDescriptionKey:
                            String(localized: "The network extension did not respond in time.", comment: "Network extension error")])))
        }
    }
}
