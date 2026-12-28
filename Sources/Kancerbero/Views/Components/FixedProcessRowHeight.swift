import AppKit
import SwiftUI

/// SwiftUI's macOS `Table` uses `NSTableView` automatic row heights and
/// re-measures every visible row on each data update. With hundreds of
/// processes that measurement dominates the update cost, so the process
/// tables pin their row height once their backing table exists.
struct FixedProcessRowHeight: NSViewRepresentable {
    var height: CGFloat = 24

    func makeNSView(context: Context) -> FixedProcessRowHeightView {
        let view = FixedProcessRowHeightView()
        view.height = height
        return view
    }

    func updateNSView(_ nsView: FixedProcessRowHeightView, context: Context) {
        nsView.height = height
        _ = nsView.apply()
    }
}

final class FixedProcessRowHeightView: NSView {
    var height: CGFloat = 24
    private var attempts = 0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        retryApply()
    }

    /// The backing `NSTableView` can be installed a few layout passes after
    /// the representable appears, and may start with no rows yet.
    private func retryApply() {
        guard window != nil, attempts < 20 else { return }
        attempts += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            if !self.apply() {
                self.retryApply()
            }
        }
    }

    @discardableResult
    func apply() -> Bool {
        guard let root = window?.contentView,
              let table = Self.largestProcessTable(in: root) else { return false }
        if table.usesAutomaticRowHeights {
            table.usesAutomaticRowHeights = false
        }
        if table.rowHeight != height {
            table.rowHeight = height
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<table.numberOfRows))
        }
        return true
    }

    /// The process list is the only table in the window with hundreds of rows;
    /// small sidebar/menu tables are left untouched.
    private static func largestProcessTable(in view: NSView) -> NSTableView? {
        var best: NSTableView?
        var bestRows = 50
        func walk(_ view: NSView) {
            if let table = view as? NSTableView, table.numberOfRows > bestRows {
                bestRows = table.numberOfRows
                best = table
            }
            for subview in view.subviews {
                walk(subview)
            }
        }
        walk(view)
        return best
    }
}
