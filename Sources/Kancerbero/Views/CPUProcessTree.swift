import Foundation
import KancerberoCore

/// Flattened, display-ready view of the CPU process table.
///
/// `rows` is already in paint order and is what the `Table` receives: flat and
/// sorted when tree mode is off, pre-order DFS when it is on. `depthByID` is
/// empty in flat mode, which lets the Command cell tell the modes apart without
/// an extra flag.
struct CPUProcessTreeLayout {
    let rows: [CPUProcessRow]
    let depthByID: [KBProcessKey: Int]
    let hasChildren: Set<KBProcessKey>
    let isFiltering: Bool
}

/// Builds the PPID hierarchy for the CPU table.
///
/// SwiftUI's `Table` does not sort the collection it is given (the `sortOrder`
/// binding only reports header clicks), so the flattened order produced here is
/// preserved. Header sorting therefore applies between siblings at each level.
enum CPUProcessTreeBuilder {
    static func sorted(_ rows: [CPUProcessRow],
                       using sortOrder: [KeyPathComparator<CPUProcessRow>]) -> [CPUProcessRow] {
        rows.sorted(using: comparators(sortOrder))
    }

    static func build(rows: [CPUProcessRow],
                      matchedIDs: Set<KBProcessKey>,
                      isFiltering: Bool,
                      sortOrder: [KeyPathComparator<CPUProcessRow>],
                      collapsed: Set<KBProcessKey>) -> CPUProcessTreeLayout {
        var byPID: [Int32: CPUProcessRow] = [:]
        byPID.reserveCapacity(rows.count)
        for row in rows where byPID[row.process.pid] == nil {
            byPID[row.process.pid] = row
        }
        let nodes = Array(byPID.values)
        let sortKeys = Self.comparators(sortOrder)

        // Root when the parent is not usable: no parent, self-parent, parent
        // outside the snapshot (common without the root daemon), or a parent
        // that started later, which means the pid was recycled.
        var childrenByPID: [Int32: [CPUProcessRow]] = [:]
        childrenByPID.reserveCapacity(byPID.count)
        var roots: [CPUProcessRow] = []
        roots.reserveCapacity(nodes.count)

        for node in nodes {
            let ppid = node.process.ppid
            if ppid >= 0,
               ppid != node.process.pid,
               let parent = byPID[ppid],
               isUsableParent(parent, of: node) {
                childrenByPID[ppid, default: []].append(node)
            } else {
                roots.append(node)
            }
        }

        childrenByPID = childrenByPID.mapValues { $0.sorted(using: sortKeys) }
        roots.sort(using: sortKeys)

        // While filtering, keep the matches and every ancestor so a matched
        // child is never hidden behind a parent that does not match.
        var visibleIDs: Set<KBProcessKey> = []
        if isFiltering {
            visibleIDs.reserveCapacity(matchedIDs.count * 2)
            let hopLimit = max(1, nodes.count)
            for node in nodes where matchedIDs.contains(node.id) {
                var current = node
                var hops = 0
                while visibleIDs.insert(current.id).inserted {
                    let ppid = current.process.ppid
                    guard ppid >= 0,
                          ppid != current.process.pid,
                          let parent = byPID[ppid],
                          isUsableParent(parent, of: current),
                          hops < hopLimit else { break }
                    current = parent
                    hops += 1
                }
            }
        } else {
            visibleIDs = Set(nodes.map(\.id))
        }

        var out: [CPUProcessRow] = []
        var depthByID: [KBProcessKey: Int] = [:]
        var hasChildren: Set<KBProcessKey> = []
        var emitted: Set<KBProcessKey> = []
        out.reserveCapacity(visibleIDs.count)
        depthByID.reserveCapacity(visibleIDs.count)
        emitted.reserveCapacity(visibleIDs.count)

        func emit(_ node: CPUProcessRow, depth: Int) {
            guard visibleIDs.contains(node.id),
                  emitted.insert(node.id).inserted else { return }

            out.append(node)
            depthByID[node.id] = depth

            let children = (childrenByPID[node.process.pid] ?? []).filter {
                visibleIDs.contains($0.id) && !emitted.contains($0.id)
            }
            if !children.isEmpty { hasChildren.insert(node.id) }

            // Search forces ancestors open; otherwise honor the user's collapse.
            guard isFiltering || !collapsed.contains(node.id) else { return }
            for child in children { emit(child, depth: depth + 1) }
        }

        for root in roots { emit(root, depth: 0) }

        // A ppid cycle would leave nodes unreachable from every root. Emit them
        // at depth 0; `emitted` breaks the cycle.
        if emitted.count < visibleIDs.count {
            for node in nodes.sorted(using: sortKeys)
            where visibleIDs.contains(node.id) && !emitted.contains(node.id) {
                emit(node, depth: 0)
            }
        }

        return CPUProcessTreeLayout(rows: out,
                                    depthByID: depthByID,
                                    hasChildren: hasChildren,
                                    isFiltering: isFiltering)
    }

    /// A parent must have started no later than its child, which rejects a
    /// recycled pid. pid 0 (kernel_task) is exempt: Darwin reports an
    /// unreliable start time for it and it can never be recycled.
    private static func isUsableParent(_ parent: CPUProcessRow,
                                       of child: CPUProcessRow) -> Bool {
        parent.process.pid == 0 || parent.process.startTimeUS <= child.process.startTimeUS
    }

    /// The user's header comparators plus a pid tiebreak. `sorted(using:)` is
    /// not stable, and hundreds of idle processes share the same sort keys.
    private static func comparators(_ sortOrder: [KeyPathComparator<CPUProcessRow>])
        -> [KeyPathComparator<CPUProcessRow>] {
        let base = sortOrder.isEmpty
            ? [KeyPathComparator(\CPUProcessRow.cpuSortValue, order: .reverse)]
            : sortOrder
        return base + [KeyPathComparator(\CPUProcessRow.process.pid, order: .forward)]
    }
}
