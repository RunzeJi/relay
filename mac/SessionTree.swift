import Foundation

enum SessionTree {
    // Input is already sorted and constrained by search, client and eligibility.
    // Expand only explicit Codex thread links, never shared session IDs or titles.
    // A parent can own dozens of tasks. Show the first few until all are requested.
    static let batch = 5

    static func rows(_ entries: [Entry], types: Set<RecordType>, expanded: Set<String>,
                     revealed: Set<String> = [], limited: Bool = false) -> [Entry] {
        var parents = [String: String]()
        var children = [String: [Entry]]()
        for item in entries where item.client == "codex" && item.record != .approval {
            if let key = item.identity?.exactID, parents[key] == nil { parents[key] = item.id }
        }
        for item in entries where item.record == .subagent && item.identity?.exactID != nil {
            if let key = item.identity?.parentID, let parent = parents[key], parent != item.id {
                children[parent, default: []].append(item)
            }
        }
        // An explicitly selected type remains independently discoverable, even
        // when every ancestor is missing or filtered out. Place it under the
        // nearest visible expanded parent when possible.
        var nested = Set<String>()
        var queue = entries.filter { types.contains($0.record) && expanded.contains($0.id) }
        var walked = Set<String>()
        while let parent = queue.popLast() {
            guard walked.insert(parent.id).inserted else { continue }
            for child in children[parent.id] ?? [] {
                nested.insert(child.id)
                if expanded.contains(child.id) { queue.append(child) }
            }
        }
        var result = [Entry]()
        var seen = Set<String>()
        func appendTree(_ root: Entry) {
            enum Step { case row(Entry, Int), more(MoreTasks) }
            var stack = [Step.row(root, 0)]
            while let step = stack.popLast() {
                guard case .row(let entry, let depth) = step else {
                    // Attach the control to the last visible row of the group, below its subtree.
                    if case .more(let more) = step { result[result.count - 1].more = (result[result.count - 1].more ?? []) + [more] }
                    continue
                }
                guard seen.insert(entry.id).inserted else { continue }
                var row = entry
                row.indent = depth
                let group = children[entry.id] ?? []
                row.childCount = group.count
                result.append(row)
                if expanded.contains(row.id) {
                    // Never leave a single task behind the button.
                    let cut = limited && !revealed.contains(row.id) && group.count > batch + 1 ? batch : group.count
                    if cut < group.count { stack.append(.more(MoreTasks(parent: row.id, count: group.count - cut, indent: depth + 1))) }
                    stack.append(contentsOf: group[..<cut].reversed().map { .row($0, depth + 1) })
                }
            }
        }
        for item in entries where types.contains(item.record) && !nested.contains(item.id) {
            appendTree(item)
        }
        // A cycle may have no root. Use the first matching row in sort order.
        for item in entries where types.contains(item.record) && !seen.contains(item.id) {
            appendTree(item)
        }
        return result
    }
}
