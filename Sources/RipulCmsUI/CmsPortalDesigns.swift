import Foundation

/// Twin of `portalDesigns.ts`: alternative looks of one live site. A design
/// names a shell, a landing page and pages it swaps in; a swapped page shows
/// its replacement under the original's slug, so links and nav highlights
/// keep working. The first design is the default; the visitor's choice is
/// kept per site (the web keeps it in localStorage under the same key).
public struct CmsPortalDesign: Codable, Equatable {
    public var id: String
    public var label: String?
    public var shellPageId: String?
    public var landingPageId: String?
    public var pages: [String: String]?

    public init(id: String, label: String? = nil, shellPageId: String? = nil,
                landingPageId: String? = nil, pages: [String: String]? = nil) {
        self.id = id
        self.label = label
        self.shellPageId = shellPageId
        self.landingPageId = landingPageId
        self.pages = pages
    }
}

/// The slice of `portalConfig` the renderer reads.
public struct CmsPortalConfig: Codable, Equatable {
    public var designs: [CmsPortalDesign]?
    /// What the site calls its product, its assistant, clocking in and clocking out.
    public var words: CmsSiteWords?
    /// The site's own apps, and the oldest version of each that still works with it (`CmsSiteApp`).
    public var apps: CmsJSON?
    /// What an address opens in the site's own app (`CmsSiteLinks`).
    public var links: CmsJSON?
    /// Notifications at a person's own places (`CmsPlaceReminder`).
    public var placeReminders: CmsJSON?
    /// Notifications before something of a person's own (`CmsTimeReminder`).
    public var reminders: CmsJSON?
    /// What is copied into the person's own calendar (`CmsCalendarCopies`).
    public var calendarCopies: CmsJSON?
    /// What an app of the same name before this one left on the phone (`CmsEarlierApp`).
    public var earlierApp: CmsJSON?
    /// What the notifications its own server sends do (`CmsSiteNotifications`).
    public var notifications: CmsJSON?
    /// Saved actions the site runs by itself (`CmsAutoRun`).
    public var autoRuns: CmsJSON?
    /// What the site sells and how its server confirms it (`CmsSubscriptions`).
    public var subscriptions: CmsJSON?
    /// Client-side analytics, crash reporting, in-app messaging and attribution (`CmsSiteAnalytics`).
    public var analytics: CmsJSON?
    /// First-run CMS onboarding pages shown once per device before the app shell (`CmsSiteOnboarding`).
    public var onboarding: CmsJSON?

    private enum CodingKeys: String, CodingKey, CaseIterable { case designs, words, apps, links, placeReminders, reminders, calendarCopies, earlierApp, notifications, autoRuns, subscriptions, analytics, onboarding }

    /// The settings above by name: what the copy of a site a phone keeps has of them.
    static let read = Set(CodingKeys.allCases.map(\.rawValue))

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        designs = try? c.decodeIfPresent([CmsPortalDesign].self, forKey: .designs)
        words = try? c.decodeIfPresent(CmsSiteWords.self, forKey: .words)
        apps = try? c.decodeIfPresent(CmsJSON.self, forKey: .apps)
        links = try? c.decodeIfPresent(CmsJSON.self, forKey: .links)
        placeReminders = try? c.decodeIfPresent(CmsJSON.self, forKey: .placeReminders)
        reminders = try? c.decodeIfPresent(CmsJSON.self, forKey: .reminders)
        calendarCopies = try? c.decodeIfPresent(CmsJSON.self, forKey: .calendarCopies)
        earlierApp = try? c.decodeIfPresent(CmsJSON.self, forKey: .earlierApp)
        notifications = try? c.decodeIfPresent(CmsJSON.self, forKey: .notifications)
        autoRuns = try? c.decodeIfPresent(CmsJSON.self, forKey: .autoRuns)
        subscriptions = try? c.decodeIfPresent(CmsJSON.self, forKey: .subscriptions)
        analytics = try? c.decodeIfPresent(CmsJSON.self, forKey: .analytics)
        onboarding = try? c.decodeIfPresent(CmsJSON.self, forKey: .onboarding)
    }

    /// The portal's settings alone, out of a site's configuration that can't be read as a whole.
    static func read(from config: Data) -> CmsPortalConfig? {
        struct Site: Decodable { var portalConfig: CmsPortalConfig? }
        return (try? JSONDecoder().decode(Site.self, from: config))?.portalConfig // main-thread-ok: once, for a site that didn't open
    }
}

enum CmsPortalDesigns {
    static func storageKey(_ cmsId: String) -> String { "ripul.portalDesign:\(cmsId)" }

    /// The visitor's design: their last choice when it still exists, else the first.
    static func chosen(cmsId: String, designs: [CmsPortalDesign], defaults: UserDefaults = .standard) -> CmsPortalDesign? {
        guard !designs.isEmpty else { return nil }
        if let stored = defaults.string(forKey: storageKey(cmsId)),
           let match = designs.first(where: { $0.id == stored }) {
            return match
        }
        return designs[0]
    }

    struct Applied {
        var pages: [CmsPage]
        var shellPageId: String?
        var landingPageId: String?
    }

    /// `applyDesign`: swapped-in pages take the original's place and slug and
    /// leave their own; the design's shell replaces the site's shell wherever
    /// a page uses it, by default or by naming it.
    static func apply(pages: [CmsPage], shellPageId: String?, landingPageId: String?, design: CmsPortalDesign?) -> Applied {
        guard let design else { return Applied(pages: pages, shellPageId: shellPageId, landingPageId: landingPageId) }
        let swaps = design.pages ?? [:]
        let byId = Dictionary(pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let swappedIn = Set(swaps.values.filter { byId[$0] != nil })
        let designShell = design.shellPageId.flatMap { byId[$0] != nil ? $0 : nil }
        func reshell(_ page: CmsPage) -> CmsPage {
            guard let designShell, let siteShell = shellPageId, page.shellPageId == siteShell else { return page }
            var copy = page
            copy.shellPageId = designShell
            return copy
        }
        var out: [CmsPage] = []
        for page in pages {
            if let targetId = swaps[page.id], var target = byId[targetId] {
                target.slug = page.slug
                out.append(reshell(target))
            } else if !swappedIn.contains(page.id) {
                out.append(reshell(page))
            }
        }
        func mapId(_ id: String?) -> String? {
            guard let id else { return nil }
            if let swapped = swaps[id], byId[swapped] != nil { return swapped }
            return id
        }
        let landing = design.landingPageId.flatMap { byId[$0] != nil ? $0 : nil } ?? landingPageId
        return Applied(pages: out, shellPageId: designShell ?? shellPageId, landingPageId: mapId(landing))
    }
}
