import Foundation
import RipulCmsCore
import RipulCmsUI

/// One thing that is so of a piece of a site: its size is 17, it can be pressed, it is on Home.
///
/// A question is asked of these (`SiteQuestion`). Some are there in the site's settings, and a setting that is added to the editor's
/// own list is one of them from then on. The rest are read off a drawing (`SiteFace`, `SiteBoxLook`).
struct SiteFact: Equatable, Sendable {
    /// What it is about. A setting's is `set.` and its key.
    enum Key {
        static let ink = "ink", size = "size", weight = "weight", under = "under", corners = "corners", height = "height", symbol = "symbol"
        static let name = "name", nameInk = "nameInk", nameWeight = "nameWeight", nameSize = "nameSize", side = "side", lines = "lines"
        static let kind = "is", pressed = "pressed", says = "says", line = "line", place = "place"
        static func setting(_ key: String) -> String { "set." + key }
    }

    let key: String
    /// "Size".
    let label: String
    /// Two with the same are alike in this.
    let id: String
    /// "17", "Dark, #373635": for somebody who chooses by it.
    let shown: String
    /// "white words": in the name of a look. Empty where there is nothing to say.
    var said = ""
    /// What it says goes without saying: only the other way of it is said.
    var isUsual = false
    /// "a purple line round it": what a thing has that another hasn't.
    var having: String?
    /// For a number, what a larger and a smaller one of it are called.
    var number: Double?, larger = "", smaller = ""
    /// How much of a difference it makes, beside the others.
    var far = 1
    /// Said of a difference only when there is no other.
    var isQuiet = false
    /// Read off a drawing, or worked out from the theme as the drawing would be.
    var isSeen = false

    static func yes(_ isSo: Bool) -> (id: String, shown: String) { isSo ? ("yes", "Yes") : ("no", "No") }

    /// What it has here that it hasn't there.
    func unlike(_ other: SiteFact) -> String {
        if let number, let theirs = other.number, !larger.isEmpty { return (number > theirs ? larger : smaller).replacing("{by}", with: "\(Int(abs(number - theirs)))\(Int(abs(number - theirs)) == 1 ? " point" : " points")") }
        if said == other.said, !said.isEmpty { return "another \(said)" }
        return having ?? (said.isEmpty ? "\(label.lowercased()) \(shown)" : said)
    }
}

/// All that is so of one piece, what tells most first.
struct SiteFacts: Equatable, Sendable {
    private(set) var all: [SiteFact]
    init(_ all: [SiteFact] = []) { self.all = all }

    subscript(key: String) -> SiteFact? { all.first { $0.key == key } }

    /// With these in place of what it had for the same.
    func with(_ more: [SiteFact]) -> SiteFacts {
        let keys = Set(more.map(\.key))
        return SiteFacts(more + all.filter { !keys.contains($0.key) })
    }
}
