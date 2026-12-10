import Foundation

/// Lightweight Darwin notification observer shared by the app and the agent.
final class DarwinNotificationObserver {
    private let box: Box
    private let pointer: UnsafeMutableRawPointer
    private let name: String

    init(name: String, handler: @escaping @MainActor () -> Void) {
        self.name = name
        let box = Box(handler)
        self.box = box
        self.pointer = Unmanaged.passRetained(box).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            pointer,
            darwinNotificationCallback,
            name as CFString,
            nil,
            .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            pointer,
            CFNotificationName(name as CFString),
            nil)
        Unmanaged<Box>.fromOpaque(pointer).release()
    }

    fileprivate final class Box: @unchecked Sendable {
        let handler: @MainActor () -> Void
        init(_ handler: @escaping @MainActor () -> Void) { self.handler = handler }
    }
}

private func darwinNotificationCallback(center: CFNotificationCenter?,
                                        observer: UnsafeMutableRawPointer?,
                                        name: CFNotificationName?,
                                        object: UnsafeRawPointer?,
                                        userInfo: CFDictionary?) {
    guard let observer else { return }
    let box = Unmanaged<DarwinNotificationObserver.Box>
        .fromOpaque(observer)
        .takeUnretainedValue()
    Task { @MainActor in box.handler() }
}
