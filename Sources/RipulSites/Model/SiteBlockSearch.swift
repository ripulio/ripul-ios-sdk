import Foundation
import RipulAgentCore

/// Finding a block by what it is for. Its name counts most, then the everyday words for it, then
/// its description. An old kind that has been replaced comes last, and only when looked for.
enum SiteBlockSearch {
    static func find(_ words: String, in types: [SiteBlockCatalogue.BlockType]) -> [SiteBlockCatalogue.BlockType] {
        let asked = words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !asked.isEmpty else {
            return types.filter { $0.replacedBy == nil }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        }
        let scored = types.compactMap { type -> (SiteBlockCatalogue.BlockType, Int)? in
            let name = type.label.lowercased() + " " + type.type.lowercased(), uses = type.useFor.map { $0.lowercased() }, summary = (type.summary ?? "").lowercased()
            var score = 0
            for word in asked {
                if name.hasPrefix(word) { score += 12 }
                else if name.contains(word) { score += 8 }
                else if uses.contains(where: { $0.contains(word) }) { score += 5 }
                else if summary.contains(word) { score += 2 }
                else { return nil }  // every word asked for must be there somewhere
            }
            return (type, type.replacedBy == nil ? score : score - 10)
        }
        return scored.sorted { $0.1 == $1.1 ? $0.0.label.localizedStandardCompare($1.0.label) == .orderedAscending : $0.1 > $1.1 }.map(\.0)
    }
}
