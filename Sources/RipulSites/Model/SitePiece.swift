import Foundation
import RipulCmsCore

/// One of the things a design is made of: a text, a badge, a symbol, or some of them side by side.
///
/// A site keeps a design as a tree of nodes, and a person sees a few things on a card. Each is listed by what it says or
/// shows, further in when it stands in another, and has settings with names (`SiteBlockCatalogue.Piece`).
struct SitePiece: Equatable, Identifiable {
    let path: [SiteKey]
    let kind: String
    let json: [String: CmsJSON]
    /// How many of the others it stands in.
    let depth: Int
    var id: [SiteKey] { path }
    /// What says that its settings are open. Not its own place: that is what the whole design goes by.
    var opens: [SiteKey] { path + ["#"] }

    /// Whether a value is a design, whatever setting holds it.
    static func isDesign(_ value: CmsJSON?, _ catalogue: SiteBlockCatalogue) -> Bool {
        value?.objectValue?.string("kind").map { catalogue.piece($0) != nil } ?? false
    }

    /// Everything in a design, in the order it is drawn.
    static func all(in design: CmsJSON?, at path: [SiteKey]) -> [SitePiece] {
        var out: [SitePiece] = []
        func visit(_ value: CmsJSON?, _ path: [SiteKey], _ depth: Int) {
            guard let node = value?.objectValue, let kind = node.string("kind") else { return }
            out.append(SitePiece(path: path, kind: kind, json: node, depth: depth))
            for (key, inside) in holds(node) {
                if let list = inside.arrayValue { for (index, one) in list.enumerated() { visit(one, path + [.key(key), .index(index)], depth + 1) } } else { visit(inside, path + [.key(key)], depth + 1) }
            }
        }
        visit(design, path, 0)
        return out
    }

    /// What says which kind it is, and holds the others: listed, and never asked for by name.
    static let nodes: Set<String> = ["kind", "children", "child", "empty"]

    /// Where a node keeps others.
    private static func holds(_ node: [String: CmsJSON]) -> [(String, CmsJSON)] { ["children", "child", "empty"].compactMap { key in node[key].map { (key, $0) } } }

    /// The piece that holds a setting: a text's, by where its words are.
    static func path(holding words: [SiteKey]) -> [SiteKey]? {
        guard words.contains(where: { if case .key(let key) = $0 { SitePhrase.tree.contains(key) } else { false } }), case .key? = words.last else { return nil }
        return Array(words.dropLast())
    }

    /// For each text that is kept in several pieces: its own, and the others.
    static func twins(of phrases: [SitePhrase]) -> [[SiteKey]: [[SiteKey]]] {
        phrases.reduce(into: [:]) { out, phrase in
            guard !phrase.copies.isEmpty, let home = path(holding: phrase.path) else { return }
            let others = phrase.copies.compactMap(path(holding:))
            if !others.isEmpty { out[home] = others }
        }
    }

    // MARK: - What it is called

    /// "Heading", "Small text", "Badge". A text goes by its size, as that is how it is known on the page.
    static func name(of node: [String: CmsJSON], _ catalogue: SiteBlockCatalogue) -> String {
        let kind = node.string("kind") ?? "", piece = catalogue.piece(kind)
        guard kind == "text" else { return piece?.label ?? SiteFieldShape.words(kind) }
        let style = node.string("style") ?? "body"
        guard case .choice(let sizes, _)? = piece?.fields.first(where: { $0.key == "style" })?.kind, let size = sizes.first(where: { $0.value == style })?.label else { return piece?.label ?? "Text" }
        return size.split(separator: "·").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? size
    }

    /// The name the site has for a text of this kind, by the colour it goes by: "Job name". Nil for one that every site has.
    static func themeName(of node: [String: CmsJSON]) -> String? {
        let link = SiteColourLink(node.string("color"))
        guard case .theme(let name, _) = link, !CmsPaletteRole.allCases.contains(where: { $0.rawValue == name }) else { return nil }
        return link.title
    }

    /// What it says or shows, in a line. `values` are called what they are called in a text.
    func says(_ label: (String) -> String) -> String? {
        // Of a picture a placeholder is how it waits, and no words.
        for key in ["text", "title", "labelText"] + (["textField", "searchField"].contains(kind) ? ["placeholder"] : []) {
            if let words = json.string(key), !words.isEmpty { return SiteTemplate(words).plain(label) }
        }
        switch kind {
        case "icon": return (json.string("sf") ?? json.string("name") ?? json.string("material")).map { $0.contains("{") ? SiteTemplate($0).plain(label) : SiteFieldShape.words($0.replacing(".", with: "_")) }
        case "image": return json.string("src").flatMap { $0.hasPrefix("{") ? SiteTemplate($0).plain(label) : nil }
        case "repeat": return json.string("fromColumn").map(label)
        default: return nil
        }
    }
}

extension SiteTemplate {
    /// Its words, with each value by what it is called: "Unit Base rate/hr".
    func plain(_ label: (String) -> String) -> String {
        var out = "", wasValue = false
        for part in pieces {
            switch part {
            case .words(let words): out += words; wasValue = false
            case .value(let value): out += (wasValue ? " " : "") + label(value.name); wasValue = true
            }
        }
        return out
    }
}

