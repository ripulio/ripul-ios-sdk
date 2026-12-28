import Foundation
import RipulAgentCore

/// Finding a block by what it is for. Half a word answers by its name, a request ("a list of customers") by the block that
/// says most of it. An old kind that has been replaced comes last, and only when looked for; so do Ripul's own, which show
/// Ripul's projects and nobody else's (the web's `isBlockOffered`).
enum SiteBlockSearch {
    static func isOffered(_ type: SiteBlockCatalogue.BlockType) -> Bool {
        type.replacedBy == nil && SiteBlockLooks.shelf(type.type) != .ripul
    }

    static func find(_ words: String, in types: [SiteBlockCatalogue.BlockType]) -> [SiteBlockCatalogue.BlockType] {
        let asked = Set(told(by: words)).sorted()
        guard !asked.isEmpty else {
            return types.filter(isOffered).sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        }
        let texts = types.map(Text.init)
        // A word that many blocks say tells little about which of them is meant.
        var worth: [String: Double] = [:]
        for word in asked {
            let having = texts.count { $0.place(of: word) > 0 }
            if having > 0 { worth[word] = log(1 + Double(types.count) / Double(having)) }
        }
        let all = worth.values.reduce(0, +)
        guard all > 0 else { return [] }

        var scored: [(type: SiteBlockCatalogue.BlockType, score: Double)] = []
        for (type, text) in zip(types, texts) {
            var said = 0.0, found = 0.0
            for (word, value) in worth {
                let place = text.place(of: word)
                said += place * value
                if place > 0 { found += value }
            }
            guard found * 3 >= all else { continue }
            let score = (said + 8 * text.fit(worth, all: all)) * found / all
            scored.append((type, isOffered(type) ? score : score * 0.3))
        }
        return scored.sorted { $0.score == $1.score ? $0.type.label.localizedStandardCompare($1.type.label) == .orderedAscending : $0.score > $1.score }.map(\.type)
    }

    /// What a block says of itself, each word with a space before it so that one is looked for from its start.
    private struct Text {
        let name, summary: String
        let uses: [String]

        init(_ type: SiteBlockCatalogue.BlockType) {
            name = Self.line("\(type.label) \(type.type)")
            summary = Self.line(type.summary ?? "")
            uses = type.useFor.map(Self.line)
        }

        private static func line(_ text: String) -> String { told(by: text).map { " " + $0 }.joined() }

        /// How much it counts where the word is: in the name or in what the block is for, then in its description.
        func place(of word: String) -> Double {
            if name.contains(" " + word) || uses.contains(where: { $0.contains(" " + word) }) { return 3 }
            return summary.contains(" " + word) || name.contains(word) ? 1 : 0
        }

        /// One phrase that is the whole request beats the same words here and there.
        func fit(_ worth: [String: Double], all: Double) -> Double {
            var best = 0.0
            for use in uses {
                var shared = 0.0
                for (word, value) in worth where use.contains(" " + word) { shared += value }
                let length = Double(use.split(separator: " ").count) * all / Double(worth.count)
                best = max(best, 2 * shared / (all + length))
            }
            return best
        }
    }

    /// The words that say something, without their plural.
    private static func told(by text: String) -> [String] {
        let said = text.lowercased().replacingOccurrences(of: "log in", with: "signin").replacingOccurrences(of: "sign in", with: "signin")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let telling = said.filter { !fillers.contains($0) }
        return (telling.isEmpty ? said : telling).map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 }
    }

    /// What a request is made of and no block is chosen by: the web search's own (`STOP` in cmsChatBlockCatalog.ts).
    private static let fillers = Set("""
        a an the of in on to for my me some these this that those show showing shown make display present please with and or as it \
        is are be can could would you i we want need give put into from by at like using use their our your all any each every one \
        thing things something way how what which when where who they them its than then so if there here has have do does did will \
        let lets get see own also just very really actually nice somewhere someone somebody everyone everything anyone anything people
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
