import Foundation

/// The SF Symbols offered for a project's picture (Peter, 26 November 2026: "the user can set an icon from sf symbols for
/// the project image"). The system has no public list of its symbols, so these are chosen ones, grouped as a piece of
/// work is thought of; a search also offers any symbol typed by its own name. The server takes any name of this shape
/// (`SYMBOL_NAME` in packages/api/src/projects/projects.ts).
public enum ProjectSymbols {
    /// A project with no picture of its own and no artefact to draw: the Projects screen's own symbol.
    public static let fallback = "briefcase"

    public static let all: [String] = [
        // Work and planning
        "briefcase", "briefcase.fill", "folder", "folder.fill", "tray.full", "archivebox", "doc.text", "doc.richtext",
        "list.bullet.clipboard", "checklist", "calendar", "clock", "flag", "flag.fill", "target", "scope", "lightbulb",
        "lightbulb.fill", "star", "star.fill", "bookmark", "pin", "paperclip", "tag", "chart.bar", "chart.pie",
        "chart.line.uptrend.xyaxis", "chart.bar.doc.horizontal",
        // Making and building
        "hammer", "hammer.fill", "wrench.and.screwdriver", "wrench.adjustable", "screwdriver", "paintbrush",
        "paintbrush.pointed", "pencil", "pencil.and.ruler", "ruler", "scissors", "cube", "cube.fill", "shippingbox",
        "gearshape", "gearshape.2", "puzzlepiece", "puzzlepiece.extension", "building.2", "building.columns", "house",
        "storefront",
        // Code and devices
        "chevron.left.forwardslash.chevron.right", "curlybraces", "terminal", "server.rack", "cpu", "memorychip",
        "externaldrive", "network", "antenna.radiowaves.left.and.right", "wifi", "cloud", "cloud.fill", "icloud", "lock",
        "lock.shield", "key", "shield", "ladybug", "ant", "flowchart", "point.3.connected.trianglepath.dotted",
        "square.stack.3d.up", "app.badge", "iphone", "ipad", "laptopcomputer", "desktopcomputer", "display", "macwindow",
        "applewatch", "gamecontroller", "keyboard", "printer", "camera", "photo", "film", "music.note", "mic",
        "headphones", "speaker.wave.2",
        // People and talking
        "person", "person.2", "person.3", "person.crop.circle", "bubble.left.and.bubble.right", "message", "envelope",
        "phone", "megaphone", "bell", "hand.raised", "hand.thumbsup", "heart", "heart.fill", "figure.walk", "figure.run",
        "graduationcap", "book", "books.vertical", "newspaper", "text.book.closed",
        // Money and selling
        "cart", "bag", "creditcard", "banknote", "sterlingsign.circle", "dollarsign.circle", "eurosign.circle", "percent",
        // Travel and places
        "airplane", "car", "bus", "tram", "bicycle", "ferry", "map", "mappin.and.ellipse", "globe",
        "globe.europe.africa", "location", "signpost.right", "suitcase", "bed.double", "fork.knife", "cup.and.saucer",
        // Nature and science
        "leaf", "leaf.fill", "tree", "mountain.2", "sun.max", "moon", "moon.stars", "sparkles", "bolt", "bolt.fill",
        "flame", "drop", "snowflake", "atom", "flask", "testtube.2", "pills", "cross.case", "stethoscope", "pawprint",
        "fish", "bird", "tortoise", "hare",
        // Shapes and marks
        "circle", "square", "triangle", "diamond", "hexagon", "seal", "rosette", "crown", "trophy", "medal", "gift",
        "balloon", "party.popper", "paperplane", "paperplane.fill", "infinity",
    ]

    /// The symbols among `names` that match a search, in their order: every word of it in a name ("cloud fill" finds
    /// "cloud.fill"). First comes the symbol the search names, when it is one (`isSymbol`) and not among them, so any
    /// symbol can be had by its name.
    public static func matching(_ search: String, in names: [String] = all, isSymbol: (String) -> Bool) -> [String] {
        let words = search.lowercased().split { $0 == " " || $0 == "." }.map(String.init)
        guard !words.isEmpty else { return names }
        let found = names.filter { name in words.allSatisfy { name.contains($0) } }
        let typed = words.joined(separator: ".")
        if !found.contains(typed), isName(typed), isSymbol(typed) { return [typed] + found }
        return found
    }

    /// The shape the server takes: words of lower-case letters and digits joined by dots, at most 80 characters.
    public static func isName(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 80 else { return false }
        return text.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { word in
            !word.isEmpty && word.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
        }
    }
}
