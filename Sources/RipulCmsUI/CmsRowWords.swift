import Foundation
import RipulCmsCore

/// Words people read that come from a row.
///
/// A setting names one of the row's columns (`labelColumn: "company"`), or has words with the row's values among them beside that
/// (`labelTemplate: "{company} – {role}"`). The template wins. The column is kept as the first of its values, for apps from before
/// it, which read only that.
///
/// Within a block either is one string, passed on wherever a column's name was: the name, or `=` and the template.
///
/// One rule on the web (`rowWords.ts`), here and on Android (`CmsRowWords.kt`), held to `cmsRowWords.cases.json`.
enum CmsRowWords {
    /// What a row says for them, "" when it has nothing. `text` is how one value is said that has no format of its own.
    static func says(_ words: String?, _ row: [String: CmsJSON], text: (CmsJSON) -> String = \.displayString) -> String {
        guard let words, !words.isEmpty else { return "" }
        guard words.hasPrefix("=") else { return row[words].map(text) ?? "" }
        return CmsListRowLayout.fill(String(words.dropFirst()), row: row) { CmsCards.presentation($0, columns: nil) } ?? ""
    }

    /// The same, nil when it has nothing: for a block that then says something else.
    static func said(_ words: String?, _ row: [String: CmsJSON]) -> String? {
        let said = says(words, row)
        return said.isEmpty ? nil : said
    }
}

extension [String: CmsJSON] {
    /// What these settings have for `label`: its template (`labelTemplate`), or else its column (`labelColumn`).
    func words(_ name: String) -> String? {
        if let template = string("\(name)Template"), !template.isEmpty { return "=" + template }
        return string("\(name)Column").flatMap { $0.isEmpty ? nil : $0 }
    }
}
