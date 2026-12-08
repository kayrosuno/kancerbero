import Foundation

/// Minimal C-string helper for the standalone DiskScanner test. The app uses
/// `Sources/KancerberoCore/Support/KBInterop.swift`, which also depends on the
/// process models and would drag the whole core target into this test.
enum KBInterop {
    static func string<T>(_ tuple: T) -> String {
        var value = tuple
        return withUnsafeBytes(of: &value) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
