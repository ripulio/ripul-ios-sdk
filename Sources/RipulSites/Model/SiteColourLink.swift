import Foundation
import RipulCmsCore

/// What a colour set on a block goes by.
///
/// Peter, 30 December 2026, of the square beside "Job name" that picked another colour in its place: "This is dangerous as it
/// allows decoupling from the theme without realising it". So the settings say which it is, and one is made from the other only
/// when somebody asks for that.
enum SiteColourLink: Equatable, Sendable {
    /// One of the theme's, by its name there. What colour that is, the theme says.
    case theme(String, CmsColourName.Variant? = nil)
    /// Written out on the block, where the theme can't change it.
    case fixed
    /// What each row says, or a name that is nobody's.
    case other
    case unset

    init(_ value: String?) {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { self = .unset; return }
        if let named = CmsColourName(value) { self = .theme(named.name, named.variant) }
        else if CmsPaletteRole.allCases.contains(where: { $0.rawValue == value }) { self = .theme(value) }
        else { self = Self.isWrittenOut(value) ? .fixed : .other }
    }

    private static func isWrittenOut(_ value: String) -> Bool {
        if value.hasPrefix("#") { return [4, 5, 7, 9].contains(value.utf8.count) && value.dropFirst().allSatisfy(\.isHexDigit) }
        return !value.contains("{") && ["rgb(", "rgba(", "hsl(", "hsla("].contains(where: value.lowercased().hasPrefix)
    }

    /// By the name the theme editor and the tags on the page have for it: "Job name".
    var title: String? {
        guard case .theme(let name, let variant) = self else { return nil }
        let title = SiteThemeWords.title(name)
        switch variant {
        case nil: return title
        case .soft: return "\(title), faint"
        case .contrast: return "On \(title)"
        }
    }
}

/// A colour that was the theme's, and is written out on the block now. Or a size and weight, which came with the name.
struct SiteThemeCut: Hashable, Sendable {
    /// The words it colours, where it colours any.
    let words: String?
    /// The name it went by.
    let name: String
    var isLettering = false

    var line: String {
        isLettering ? "\(words.map { "“\($0)”" } ?? "A text") has a size and weight of its own, not those of “\(name)” in the theme"
            : "\(words.map { "“\($0)”" } ?? "A colour") no longer follows “\(name)” in the theme"
    }

    /// All there are between two copies of a block, or of anything else that is kept as one.
    static func all(from old: CmsJSON?, to new: CmsJSON?) -> [SiteThemeCut] {
        var found: [SiteThemeCut] = []
        func walk(_ old: CmsJSON, _ new: CmsJSON, _ key: String, _ words: String?) {
            guard old != new else { return }
            switch (old, new) {
            case (.object(let a), .object(let b)):
                let words = Self.words(of: b) ?? words
                if b.string("lettering") == "own", a.string("lettering") != "own", let name = SiteColourLink(b.string("color")).title {
                    let cut = SiteThemeCut(words: words, name: name, isLettering: true)
                    if !found.contains(cut) { found.append(cut) }
                }
                for key in b.keys.sorted() { if let was = a[key], let now = b[key] { walk(was, now, key, words) } }
            case (.array(let a), .array(let b)):
                if a.count == b.count { for (was, now) in zip(a, b) { walk(was, now, key, words) }; return }
                // Something came or went: each goes with the one that has its name, or says what it says.
                var left = a
                for now in b { if let at = left.firstIndex(where: { isSame($0, now) }) { walk(left.remove(at: at), now, key, words) } }
            case (.string(let was), .string(let now)):
                guard was.hasPrefix("color.") || SiteThemeUses.holdsColour(key), SiteColourLink(now) == .fixed, let name = SiteColourLink(was).title else { return }
                let cut = SiteThemeCut(words: words, name: name)
                // Each look of a design says the same again.
                if !found.contains(cut) { found.append(cut) }
            default: return
            }
        }
        if let old, let new { walk(old, new, "", nil) }
        return found
    }

    private static func isSame(_ a: CmsJSON, _ b: CmsJSON) -> Bool {
        guard let a = a.objectValue, let b = b.objectValue else { return false }
        if let id = a.string("id") ?? a.string("slug") { return id == b.string("id") ?? b.string("slug") }
        return a.string("kind") == b.string("kind") && words(of: a) == words(of: b)
    }

    static func words(of node: [String: CmsJSON]) -> String? {
        for key in ["text", "title", "label", "heading", "content"] {
            guard let text = node.string(key), !text.isEmpty, SiteColourLink(text) == .other else { continue }
            let plain = SiteTemplate(text).plain { SiteFieldShape.words($0) }
            return plain.count > 40 ? plain.prefix(39) + "…" : plain
        }
        return nil
    }
}
