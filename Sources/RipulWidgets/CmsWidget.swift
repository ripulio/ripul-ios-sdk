@_exported import RipulCmsCore
#if canImport(WidgetKit) && os(iOS)
import AppIntents
import OSLog
import RipulCmsEngine
import SwiftUI
import WidgetKit

// A site's widgets in a host's widget extension (docs/plans/cms-ios-widgets.md):
//
//     enum NextShift: CmsWidgetKind {
//         static let site = "cms_…", appGroup = "group.com.example"
//         static let kind = "NextShift", slug = "next_shift"
//         static let name: LocalizedStringResource = "Next shift"
//         static let about: LocalizedStringResource = "Counts down to your next shift"
//         static let families: [WidgetFamily] = [.systemSmall, .systemMedium]
//         static let bundled = "…the declaration, for the gallery…"
//     }
//     @main struct Widgets: WidgetBundle { var body: some Widget { CmsWidget<NextShift>() } }

/// The part of a site's widget Apple reads from the app's build: which widgets
/// there are, what they are called and their sizes. Everything else comes from the site.
public protocol CmsWidgetKind {
    static var site: String { get }
    static var appGroup: String { get }
    static var kind: String { get }
    static var slug: String { get }
    static var name: LocalizedStringResource { get }
    static var about: LocalizedStringResource { get }
    static var families: [WidgetFamily] { get }
    /// The declaration as JSON, as it was when the app was built: the gallery's
    /// picture (its `sample`) and what shows before the app has been opened. Its
    /// `look` is the site's colours and font (`CmsWidgetLook`).
    static var bundled: String { get }
}

/// One of a site's widgets.
public struct CmsWidget<Kind: CmsWidgetKind>: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Kind.kind, provider: CmsWidgetProvider<Kind>()) { entry in
            CmsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(Text(Kind.name))
        .description(Text(Kind.about))
        .supportedFamilies(Kind.families)
        // The entry view puts them back, unless the layout sets its own.
        .contentMarginsDisabled()
    }
}

/// A widget's Edit settings: an intent in the host's extension, since Apple reads their
/// titles from the app's build. One entity parameter for each of the widget's `options`.
public protocol CmsWidgetSettings: WidgetConfigurationIntent {
    /// What the person chose, by option. One they haven't chosen is left out.
    var picks: [String: String] { get }
}

/// One of a site's widgets with settings of its own, such as which job it shows.
public struct CmsEditableWidget<Kind: CmsWidgetKind, Settings: CmsWidgetSettings>: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Kind.kind, intent: Settings.self, provider: CmsEditableWidgetProvider<Kind, Settings>()) { entry in
            CmsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(Text(Kind.name))
        .description(Text(Kind.about))
        .supportedFamilies(Kind.families)
        .contentMarginsDisabled()
    }
}

public extension CmsWidgetKind {
    /// What one of the widget's options offers now, for the entity behind its setting.
    /// Empty until the app has been opened with the widget on the Home Screen.
    static func choices(_ option: String) -> [(id: String, title: String)] {
        guard let snapshot = CmsWidgetStore(appGroup: appGroup, siteId: site)?.read(slug),
              let widget = CmsWidgetDeclaration(snapshot.declaration),
              let option = widget.options.first(where: { $0.id == option }) else { return [] }
        return widget.choices(option, in: snapshot.rows)
    }
}

struct CmsWidgetEntry: TimelineEntry {
    var date: Date
    var root: CmsPrimitive?
    var look: CmsWidgetLook
    /// What the app's links start with, and where a tap goes. nil only opens the app.
    var linkBase: String?
    var link: CmsWidgetLink?
}

/// Works out a widget's entries from what the app left.
struct CmsWidgetEntries<Kind: CmsWidgetKind> {
    private static var json: CmsJSON? { try? JSONDecoder().decode(CmsJSON.self, from: Data(Kind.bundled.utf8)) } // main-thread-ok: a few KB, in the extension
    private static var bundled: CmsWidgetDeclaration? { CmsWidgetDeclaration(json) }

    private static func latest(placed: Bool) async -> (snapshot: CmsWidgetSnapshot?, next: Date?) {
        await CmsWidgetRefresher.shared.latest(Kind.slug, placed: placed, appGroup: Kind.appGroup, siteId: Kind.site)
    }

    /// The site's own sample, for the gallery until someone has signed in.
    static func sample(_ family: WidgetFamily) -> CmsWidgetEntry {
        let now = Date()
        let snapshot = CmsWidgetStore(appGroup: Kind.appGroup, siteId: Kind.site)?.read(Kind.slug)
        let widget = snapshot.flatMap { CmsWidgetDeclaration($0.declaration) } ?? bundled
        let root = widget.flatMap {
            CmsWidgetTimeline.resolve($0, rows: $0.chosen([:], in: $0.sampleRows(now: now)), family: CmsWidgetFamily.name(family), at: now)
        }
        return CmsWidgetEntry(date: now, root: root, look: snapshot?.look ?? CmsWidgetLook(json))
    }

    // MARK: A Control Center button

    static func sampleControl() -> CmsShownControl {
        let now = Date()
        return CmsShownControl(face: bundled.flatMap { CmsWidgetTimeline.control($0, rows: $0.sampleRows(now: now), at: now) } ?? .blank)
    }

    /// What it shows now, and the address a press opens. With nobody signed in it is its last state,
    /// and a press only opens the app.
    static func control() async -> CmsShownControl {
        let snapshot = await latest(placed: true).snapshot
        let widget = snapshot.flatMap { CmsWidgetDeclaration($0.declaration) } ?? bundled
        let face = widget.flatMap { CmsWidgetTimeline.control($0, rows: snapshot?.rows ?? [:], at: Date()) } ?? .blank
        return CmsShownControl(face: face, link: snapshot?.linkBase.flatMap { face.link?.url(base: $0) })
    }

    private static func all(_ family: WidgetFamily, _ snapshot: CmsWidgetSnapshot?, picks: [String: String]) -> [CmsWidgetEntry] {
        let now = Date()
        guard let snapshot, let widget = CmsWidgetDeclaration(snapshot.declaration) else {
            // Never opened, or signed out.
            return [CmsWidgetEntry(date: now, root: CmsWidgetTimeline.resolve(bundled?.signedOut, at: now),
                                   look: CmsWidgetLook(json))]
        }
        let rows = widget.chosen(picks, in: snapshot.rows)
        return CmsWidgetTimeline.dates(widget, rows: rows, now: now).map { date in
            let family = CmsWidgetFamily.name(family), root = CmsWidgetTimeline.resolve(widget, rows: rows, family: family, at: date)
            return CmsWidgetEntry(date: date, root: root, look: snapshot.look, linkBase: snapshot.linkBase,
                                  link: CmsWidgetTimeline.link(widget, root: root, rows: rows, family: family, at: date))
        }
    }

    /// The gallery's picture is the person's own rows once they have signed in, and the site's sample before.
    static func snapshot(_ family: WidgetFamily, preview: Bool, picks: [String: String] = [:]) async -> CmsWidgetEntry {
        var had = CmsWidgetStore(appGroup: Kind.appGroup, siteId: Kind.site)?.read(Kind.slug)
        if preview, had == nil { had = await latest(placed: false).snapshot }
        return preview && had == nil ? sample(family) : all(family, had, picks: picks)[0]
    }

    static func timeline(_ family: WidgetFamily, picks: [String: String] = [:]) async -> Timeline<CmsWidgetEntry> {
        let (snapshot, next) = await latest(placed: true), entries = all(family, snapshot, picks: picks)
        let last = entries[entries.count - 1].date
        CmsWidgetMemory.log(Kind.slug, entries: entries.count)
        // Asked again when its rows are due, or when the last moment worked out has passed. The
        // app reloads it when it changes them. With none it looks again now and then: after the
        // phone restarts they can't be read until it is unlocked.
        let again = [next, entries.count > 1 ? last : nil, snapshot == nil ? Date().addingTimeInterval(3600) : nil].compactMap { $0 }.min()
        return Timeline(entries: entries, policy: again.map { .after($0) } ?? .never)
    }
}

struct CmsWidgetProvider<Kind: CmsWidgetKind>: TimelineProvider {
    private typealias Entries = CmsWidgetEntries<Kind>

    func placeholder(in context: Context) -> CmsWidgetEntry { Entries.sample(context.family) }

    func getSnapshot(in context: Context, completion: @escaping (CmsWidgetEntry) -> Void) {
        let family = context.family, preview = context.isPreview
        Task { completion(await Entries.snapshot(family, preview: preview)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CmsWidgetEntry>) -> Void) {
        let family = context.family
        Task { completion(await Entries.timeline(family)) }
    }
}

struct CmsEditableWidgetProvider<Kind: CmsWidgetKind, Settings: CmsWidgetSettings>: AppIntentTimelineProvider {
    private typealias Entries = CmsWidgetEntries<Kind>

    func placeholder(in context: Context) -> CmsWidgetEntry { Entries.sample(context.family) }

    func snapshot(for settings: Settings, in context: Context) async -> CmsWidgetEntry {
        await Entries.snapshot(context.family, preview: context.isPreview, picks: settings.picks)
    }

    func timeline(for settings: Settings, in context: Context) async -> Timeline<CmsWidgetEntry> {
        await Entries.timeline(context.family, picks: settings.picks)
    }
}

enum CmsWidgetFamily {
    static func name(_ family: WidgetFamily) -> String {
        switch family {
        case .systemSmall: return "small"
        case .systemMedium: return "medium"
        case .systemLarge: return "large"
        case .systemExtraLarge: return "extraLarge"
        case .accessoryRectangular: return "lockRectangular"
        case .accessoryCircular: return "lockCircular"
        case .accessoryInline: return "lockInline"
        default: return "medium"
        }
    }
}

/// The extension's memory after a timeline: iOS ends one that passes about 30 MB,
/// with nothing said, so what each load reaches is in the log.
enum CmsWidgetMemory {
    private static let logger = Logger(subsystem: "io.ripul.widgets", category: "timeline")

    static func log(_ slug: String, entries: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard read == KERN_SUCCESS else { return }
        let mb = { (bytes: Double) in String(format: "%.1f", bytes / 1_048_576) }
        logger.notice("""
        [CMS widget] \(slug, privacy: .public): \(entries) entries, \
        \(mb(Double(info.phys_footprint)), privacy: .public) MB, \
        peak \(mb(Double(info.ledger_phys_footprint_peak)), privacy: .public) MB
        """)
    }
}
#endif
