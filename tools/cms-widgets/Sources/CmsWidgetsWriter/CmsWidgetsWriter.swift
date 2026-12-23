import Foundation
import RipulAgent

/// The Swift an app's widget extension needs for a site's widgets. Apple reads which widgets there
/// are, and each one's name, kind, sizes and settings, from the build. The rest of a widget is live,
/// and here only as the gallery shows it and for before the app has been opened.
public struct CmsWidgetsWriter {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Where the extension finds the App Group it shares with the app.
    public enum AppGroup {
        case id(String)
        /// A key of the extension's Info.plist, for a group that differs between builds.
        case infoKey(String)
    }

    private struct Widget {
        let type: String
        let json: [String: CmsJSON]
        let read: CmsWidgetDeclaration
        var name: String { json.string("name") ?? read.slug }
    }

    /// One settings type, and the widgets that have it: an old app's one setting may serve several.
    private struct Settings {
        let type: String
        let options: [[String: CmsJSON]]
        var widgets: [Widget]
    }

    private let site: String
    private let widgets: [Widget]
    private let look: CmsWidgetLook

    /// - Parameters:
    ///   - data: The site, as `/v1/site-key/validate` answers it or as the CMS keeps it.
    ///   - style: The app's `UIUserInterfaceStyle`, when it has only one.
    public init(site data: Data, style: String? = nil) throws {
        guard var root = try JSONDecoder().decode(CmsJSON.self, from: data).objectValue else { throw Failure("That isn't a site.") }
        root = root.object("config") ?? root.object("definition") ?? root
        let definition = root.object("cms") ?? root
        guard let id = root.string("cmsDefinitionId") ?? definition.string("id") else { throw Failure("That isn't a site: it has no id.") }
        site = id
        let theme = try definition["theme"].map { try JSONDecoder().decode(CmsPortalThemeConfig.self, from: JSONEncoder().encode($0)) }
        look = CmsWidgetLook(theme: theme, style: style)
        widgets = try (definition["widgets"]?.arrayValue ?? []).map { json in
            guard let read = CmsWidgetDeclaration(json), let object = json.objectValue else { throw Failure("A widget of the site has no slug.") }
            return Widget(type: Self.camel(read.slug) + (read.control == nil ? "Widget" : "Control"), json: object, read: read)
        }
        if widgets.isEmpty { throw Failure("\(id) has no widgets (set_widget makes one).") }
        if let twice = Dictionary(grouping: widgets, by: \.type).first(where: { $0.value.count > 1 }) {
            throw Failure("Two widgets would both be \(twice.key): \(twice.value.map(\.read.slug).joined(separator: ", ")).")
        }
    }

    public func swift(appGroup: AppGroup) throws -> String {
        let settings = try settings()
        func entry(_ widget: Widget) -> String {
            if let control = widget.read.control { return "\(control.isToggle ? "CmsControlToggle" : "CmsControlButton")<\(widget.type)>()" }
            guard let own = settings.first(where: { $0.widgets.contains { $0.type == widget.type } }) else { return "CmsWidget<\(widget.type)>()" }
            return "CmsEditableWidget<\(widget.type), \(own.type)>()"
        }
        let group: String
        switch appGroup {
        case .id(let id): group = Self.literal(id)
        case .infoKey(let key): group = "Bundle.main.object(forInfoDictionaryKey: \(Self.literal(key))) as? String ?? \"\""
        }
        // A widget bundle takes one `if`, and Control Center's buttons need iOS 18.
        let controls = widgets.filter { $0.read.control != nil }, others = widgets.filter { $0.read.control == nil }
        var entries = others.map { "        " + entry($0) }
        if !controls.isEmpty { entries += ["        if #available(iOS 18.0, *) {"] + controls.map { "            " + entry($0) } + ["        }"] }
        var parts = ["""
        // Written by ripul-ios-sdk/tools/cms-widgets from the site \(site). Don't edit it: change the
        // widget on the site, and run the tool again before a release. Apple reads each widget's name,
        // kind, sizes and settings from here; the rest of a widget is live, and here only for the
        // gallery and until the app is opened.
        \(settings.isEmpty ? "" : "import AppIntents\n")import RipulWidgets
        import SwiftUI
        import WidgetKit

        /// Every one of them: put `CmsSiteWidgets().body` in the extension's own bundle.
        struct CmsSiteWidgets: WidgetBundle {
            var body: some Widget {
        \(entries.joined(separator: "\n"))
            }
        }

        private let siteID = \(Self.literal(site))
        private let sharedGroup = \(group)
        /// The site's colours and font when this was written.
        private let look = \(try Self.raw(Self.json(lookJSON)))
        """]
        if !controls.isEmpty { parts.append("@available(iOS 18.0, *)\nextension \(Self.press): CmsControlPress {}") }
        parts += try widgets.map(kind)
        parts += settings.map(Self.source)
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// The name of the file `controls` is.
    public static let controlsFile = "CmsSiteControls.swift"
    private static let press = "CmsSiteControlPress"

    /// A press on one of the site's Control Center buttons, for both the app and its widget extension.
    /// nil for a site with none.
    public var controls: String? {
        guard widgets.contains(where: { $0.read.control != nil }) else { return nil }
        return """
        // Written by ripul-ios-sdk/tools/cms-widgets from the site \(site). Don't edit it. This file goes in
        // both the app and its widget extension: for a press on a Control Center button iOS opens the
        // app and runs this there, and only when the app has it too.
        import AppIntents
        import RipulCmsCore

        @available(iOS 18.0, *)
        struct \(Self.press): SetValueIntent {
            static let title: LocalizedStringResource = "Open"
            static let openAppWhenRun = true
            /// For the buttons only: it isn't offered in Shortcuts.
            static let isDiscoverable = false

            @Parameter(title: "On") var value: Bool
            @Parameter(title: "Link") var link: String

            @MainActor func perform() async throws -> some IntentResult {
                if let url = URL(string: link) { CmsWidgetLink.open(url) }
                return .result()
            }
        }

        """
    }

    /// The lines Apple reads from the build, to tell whether an app needs a new one: a file without
    /// its look and its widgets' declarations.
    public static func fixed(_ swift: String) -> String {
        swift.replacingOccurrences(of: ##"(?s)(let (?:look|bundled) = )(#+)""".*?"""\2"##, with: "$1…", options: .regularExpression)
    }

    // MARK: Each widget

    private var lookJSON: CmsJSON {
        func object(_ colours: [String: String]) -> CmsJSON { .object(colours.mapValues { .string($0) }) }
        var out: [String: CmsJSON] = ["light": object(look.light)]
        if look.dark != look.light { out["dark"] = object(look.dark) }
        if let fonts = look.fonts { out["fonts"] = object(fonts) }
        return .object(out)
    }

    private static let sizes = ["small": ".systemSmall", "medium": ".systemMedium", "large": ".systemLarge"]

    private func kind(_ widget: Widget) throws -> String {
        let families = ["small", "medium", "large"].filter { widget.read.layouts[$0] != nil }.compactMap { Self.sizes[$0] }
        let isControl = widget.read.control != nil
        if isControl != families.isEmpty { throw Failure("\(widget.read.slug) needs a layout for a size a widget comes in, or a control, not both.") }
        // A line for each part, and each size's layout, so a change is easy to see.
        let order = ["slug", "kind", "data", "options", "layouts", "control", "states", "open", "colors", "sample"]
        let lines = try order.compactMap { key -> String? in
            guard let value = widget.json[key] else { return nil }
            guard ["layouts", "states"].contains(key), let object = value.objectValue else { return "  \"\(key)\": \(try Self.json(value))" }
            let inner = try object.sorted { $0.key < $1.key }.map { "    \"\($0.key)\": \(try Self.json($0.value))" }
            return "  \"\(key)\": {\n\(inner.joined(separator: ",\n"))\n  }"
        }
        let body = "{\n" + lines.joined(separator: ",\n") + ",\n  \"look\": \u{1}\n}"
        return """
        \(isControl ? "@available(iOS 18.0, *)\n" : "")enum \(widget.type): \(isControl ? "CmsControlKind" : "CmsWidgetKind") {
            \(isControl ? "typealias Press = \(Self.press)\n    " : "")static let site = siteID, appGroup = sharedGroup
            static let kind = \(Self.literal(widget.read.kind)), slug = \(Self.literal(widget.read.slug))
            static let name: LocalizedStringResource = \(Self.literal(widget.name))
            static let about: LocalizedStringResource = \(Self.literal(widget.json.string("description") ?? ""))
            \(isControl ? "" : "static let families: [WidgetFamily] = [\(families.joined(separator: ", "))]\n    ")static let bundled = \(try Self.raw(body, look: true))
        }
        """
    }

    // MARK: Settings

    private func settings() throws -> [Settings] {
        var found: [Settings] = []
        for widget in widgets where !widget.read.options.isEmpty && widget.read.control == nil {
            let options = (widget.json["options"]?.arrayValue ?? []).compactMap(\.objectValue)
            // Only what Apple reads makes two settings different.
            func shown(_ list: [[String: CmsJSON]]) -> [[CmsJSON?]] { list.map { [$0["id"], $0["label"], $0["replaces"]] } }
            if let i = found.firstIndex(where: { shown($0.options) == shown(options) }) {
                found[i].widgets.append(widget)
                continue
            }
            let intents = Set(options.compactMap { $0.object("replaces")?.string("intent") })
            if intents.count > 1 { throw Failure("\(widget.read.slug)'s settings replace two different intents (\(intents.sorted().joined(separator: ", "))): one widget has one.") }
            var type = options.map { Self.camel($0.string("id") ?? "") }.joined() + "Settings"
            if found.contains(where: { $0.type == type }) { type = Self.camel(widget.read.slug) + type }
            found.append(Settings(type: type, options: options, widgets: [widget]))
        }
        return found
    }

    private static func source(_ settings: Settings) -> String {
        struct Choice { let id, label, parameter, type: String }
        let base = String(settings.type.dropLast("Settings".count))
        let choices = settings.options.map { option -> Choice in
            let id = option.string("id") ?? ""
            let parameter = option.object("replaces")?.string("parameter") ?? camel(id, first: false)
            return Choice(id: id, label: option.string("label") ?? id, parameter: parameter, type: (settings.options.count > 1 ? base + camel(id) : base) + "Choice")
        }
        let old = settings.options.lazy.compactMap { $0.object("replaces")?.string("intent") }.first
        let intent = """
        /// Edit Widget on \(settings.widgets.map(\.name).joined(separator: " and ")).
        struct \(settings.type): CmsWidgetSettings\(old == nil ? "" : ", CustomIntentMigratedAppIntent") {
        \(old.map { "    /// The setting of the app this one replaces: iOS finds a placed widget's choice by it and the parameter's name.\n    static let intentClassName = \(literal($0))\n" } ?? "")\
            static let title: LocalizedStringResource = \(literal(choices.map(\.label).joined(separator: ", ")))

        \(choices.map { "    @Parameter(title: \(literal($0.label))) var \($0.parameter): \($0.type)?" }.joined(separator: "\n"))

            var picks: [String: String] {
                [\(choices.map { "\(literal($0.id)): \($0.parameter)?.id" }.joined(separator: ", "))].compactMapValues { $0 }
            }
        }
        """
        return ([intent] + choices.map { choice in
            """
            struct \(choice.type): AppEntity {
                static let typeDisplayRepresentation = TypeDisplayRepresentation(name: \(literal(choice.label)))
                static let defaultQuery = \(choice.type)s()

                let id: String
                let name: String
                var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\\(name)") }
            }

            /// What the app last left to choose from.
            struct \(choice.type)s: EntityQuery {
                private var all: [\(choice.type)] {
                    var seen = Set<String>()
                    return (\(settings.widgets.map { "\($0.type).choices(\(literal(choice.id)))" }.joined(separator: " + ")))
                        .filter { seen.insert($0.id).inserted }
                        .map { \(choice.type)(id: $0.id, name: $0.title) }
                }

                /// One the app hasn't left yet is still the person's choice.
                func entities(for ids: [String]) async throws -> [\(choice.type)] {
                    let all = all
                    return ids.map { id in all.first { $0.id == id } ?? \(choice.type)(id: id, name: "") }
                }

                func suggestedEntities() async throws -> [\(choice.type)] { all }
            }
            """
        }).joined(separator: "\n\n")
    }

    // MARK: Swift's words

    /// `next_shift` is NextShift.
    static func camel(_ text: String, first upper: Bool = true) -> String {
        let words = text.split { !$0.isLetter && !$0.isNumber }
        let joined = words.enumerated().map { i, word in (i > 0 || upper ? word.prefix(1).uppercased() : word.prefix(1).lowercased()) + word.dropFirst() }.joined()
        return joined.first?.isNumber == true ? "_" + joined : joined
    }

    static func literal(_ text: String) -> String {
        var out = "\""
        for c in text.unicodeScalars {
            switch c {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            default: out.unicodeScalars.append(c)
            }
        }
        return out + "\""
    }

    private static func json(_ value: CmsJSON) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// JSON as a raw string, with enough # that nothing in it ends or fills it. `\u{1}` is where the look goes.
    private static func raw(_ json: String, look: Bool = false) throws -> String {
        var hashes = "#"
        while json.contains("\\" + hashes) { hashes += "#" }
        let text = look ? json.replacingOccurrences(of: "\u{1}", with: "\\\(hashes)(look)") : json
        return "\(hashes)\"\"\"\n\(text)\n\"\"\"\(hashes)"
    }
}
