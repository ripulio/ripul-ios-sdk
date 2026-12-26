import Foundation
import RipulCmsCore

package struct NativeToolDiffLine: Hashable, Sendable {
    package enum Kind: Hashable, Sendable { case context, removed, added }
    package let kind: Kind
    package let text: String

    package static func unified(_ patch: String) -> [Self] {
        patch.components(separatedBy: "\n").map {
            .init(kind: $0.hasPrefix("+") && !$0.hasPrefix("+++") ? .added : $0.hasPrefix("-") && !$0.hasPrefix("---") ? .removed : .context, text: $0)
        }
    }

    package static func compare(old: String, new: String) -> [Self] {
        let before = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let after = new.isEmpty ? [] : new.components(separatedBy: "\n")
        let changes = after.difference(from: before)
        var removed = Set<Int>(), added = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var rows: [Self] = [], i = 0, j = 0
        while i < before.count || j < after.count {
            if i < before.count && removed.contains(i) { rows.append(.init(kind: .removed, text: before[i])); i += 1 }
            else if j < after.count && added.contains(j) { rows.append(.init(kind: .added, text: after[j])); j += 1 }
            else if i < before.count && j < after.count { rows.append(.init(kind: .context, text: before[i])); i += 1; j += 1 }
            else { break }
        }
        return rows
    }

    package init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }
}
