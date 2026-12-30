import Foundation
import RipulCmsCore

/// A text people read that each row of a list says for itself: a choice's label, a row's title.
///
/// A site keeps one value as the name of a column (`labelColumn: "company"`), and words with values among them beside that
/// (`labelTemplate: "{company} – {role}"`), with the first of them as the column still, for apps from before. A person has one text,
/// known by where its words are, whichever of the two has it. Peter, 28 December 2026: "shouldn't that field be templates instead
/// of single value?"
enum SiteRowText {
    private static let words = "Template", column = "Column"

    private static func other(_ path: [SiteKey], from end: String, to other: String) -> [SiteKey]? {
        guard case .key(let key)? = path.last, key.hasSuffix(end), key.count > end.count else { return nil }
        return path.dropLast() + [.key(String(key.dropLast(end.count)) + other)]
    }

    /// `labelTemplate`, of `labelColumn`.
    static func path(ofColumn path: [SiteKey]) -> [SiteKey]? { other(path, from: column, to: words) }
    /// `labelColumn`, of `labelTemplate`.
    static func column(of path: [SiteKey]) -> [SiteKey]? { other(path, from: words, to: column) }

    /// What it says now, as one text. Nil when neither is set, and for a column whose name can't stand in a text.
    static func text(at path: [SiteKey], in block: CmsJSON) -> String? {
        if let own = block[path]?.stringValue, !own.isEmpty { return own }
        guard let name = column(of: path).flatMap({ block[$0] })?.stringValue, name.wholeMatch(of: #/[A-Za-z0-9_.]+/#) != nil else { return nil }
        return "{\(name)}"
    }

    /// The two settings that keep it. With no value of the list's in it, the column is left as it was: that is all an older app has.
    static func kept(_ text: String, column now: CmsJSON?) -> (words: CmsJSON?, column: CmsJSON?) {
        let template = SiteTemplate(text)
        guard let first = template.values.first(where: { value in !SiteValues.builtIn.contains { $0.name == value.name } }) else { return text.isEmpty ? (nil, nil) : (.string(text), now) }
        return (template.pieces == [.value(first)] && first.format == nil ? nil : .string(text), .string(first.name))
    }
}

extension SiteBlockCatalogue.Field {
    /// It names a column, and people read what is in that.
    var isRowText: Bool { if case .column = kind { asking.values != nil } else { false } }
}

extension [SiteBlockCatalogue.Field] {
    /// The words beside a column that people read are no setting of their own: the two are one text.
    var withRowTextsAsOne: Self {
        let texts = Set(filter(\.isRowText).compactMap { SiteRowText.path(ofColumn: [.key($0.key)])?.last })
        return texts.isEmpty ? self : filter { !texts.contains(.key($0.key)) }
    }
}

extension SiteBlockCatalogue.BlockType {
    /// The texts that a row says, from a place in a block down to the things that are picked by themselves.
    func rowTexts(at place: [SiteKey], in block: [String: CmsJSON]) -> [SitePhrase] {
        let json = CmsJSON.object(block)
        func visit(_ fields: [SiteBlockCatalogue.Field], _ path: [SiteKey]) -> [SitePhrase] {
            fields.flatMap { field -> [SitePhrase] in
                let here = path + [.key(field.key)]
                if field.isRowText {
                    guard let words = SiteRowText.path(ofColumn: here), let text = SiteRowText.text(at: words, in: json) else { return [] }
                    return [SitePhrase(row: words, label: field.label, text: text)]
                }
                guard let value = json[here], value.objectValue != nil, case .group(let parts) = field.settled(for: value).kind else { return [] }
                return visit(parts, here)
            }
        }
        return visit(fields(at: place, in: block), place)
    }
}
