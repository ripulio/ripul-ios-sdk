import Foundation
import RipulAgentCore

/// Where a block sits in the Add picker, and its symbol. The web's own icons are web
/// components, so these are the apps'. A block missing from the table goes on the last
/// shelf with a plain symbol: a new one still shows the day it is added.
public enum SiteBlockShelf: String, CaseIterable, Identifiable, Sendable {
    case words, lists, forms, filters, layout, navigation, numbers, time, actions, people, ripul, work, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .words: "Words and pictures"
        case .lists: "Lists and cards"
        case .forms: "Forms and records"
        case .filters: "Search and filters"
        case .layout: "Layout"
        case .navigation: "Navigation"
        case .numbers: "Numbers and charts"
        case .time: "Calendars and time"
        case .actions: "Buttons and messages"
        case .people: "Accounts and billing"
        case .ripul: "Ripul"
        case .work: "Bookings, rotas and files"
        case .other: "More"
        }
    }
}

public enum SiteBlockLooks {
    public static func symbol(_ type: String) -> String { looks[type]?.symbol ?? "square.dashed" }
    public static func shelf(_ type: String) -> SiteBlockShelf { looks[type]?.shelf ?? .other }
    static var types: [String] { Array(looks.keys) }

    /// One of the things a block of this type is made of: a card, unless there is more to say.
    static func symbol(ofItemIn type: String, isForEachRow: Bool = false) -> String {
        switch type {
        case "gallery": "photo"
        case "kpiStrip": "number"
        case "linkList", "menuGrid", "navContribution", "sidebarNav", "tabBar", "topNav": "link"
        default: isForEachRow ? "rectangle.stack" : "rectangle"
        }
    }

    /// A group of settings, by the first of these words its name has in it.
    static func symbol(ofGroup name: String) -> String {
        let name = name.lowercased()
        return groups.first { $0.words.contains(where: name.contains) }?.symbol ?? "slider.horizontal.3"
    }

    private static let groups: [(words: [String], symbol: String)] = [
        (["what it does"], "hand.tap"),
        (["how it looks"], "paintbrush"),
        (["what it shows"], "eye"),
        (["data", "binding", "param", "query", "output"], "cylinder.split.1x2"),
        (["typography"], "textformat.size"),
        (["style", "appearance", "color", "brand", "decoration"], "paintbrush"),
        (["layout"], "rectangle.3.group"),
        (["frame", "size", "unit"], "arrow.up.left.and.arrow.down.right"),
        (["pay", "account", "price"], "creditcard"),
        (["label", "copy", "word", "heading", "message", "terminology", "tagline"], "character.cursor.ibeam"),
        (["filter", "sort", "search"], "line.3.horizontal.decrease"),
        (["column", "cell", "grid", "row", "group", "pivot"], "tablecells"),
        (["header", "bar", "nav", "shell"], "rectangle.topthird.inset.filled"),
        (["agent", "ask", "mention", "report"], "sparkles"),
        (["photo", "logo", "avatar", "background", "hero", "banner"], "photo"),
        (["link"], "link"),
        (["map", "location"], "map"),
        (["button", "action", "completion", "after"], "hand.tap"),
        (["field"], "list.bullet.rectangle"),
        (["item", "card", "panel", "section", "view", "series", "flow", "detail", "tab", "slide", "list", "step", "choice"], "square.stack"),
        (["week", "daily", "date", "time", "axes"], "calendar"),
        (["native"], "iphone"),
        (["export", "share"], "square.and.arrow.up"),
        (["display"], "eye"),
    ]

    private struct Look { let symbol: String, shelf: SiteBlockShelf }

    private static let looks: [String: Look] = {
        var out: [String: Look] = [:]
        for shelf in SiteBlockShelf.allCases {
            for line in blocks(on: shelf).split(whereSeparator: \.isNewline) {
                let words = line.split(separator: " ").map(String.init)
                if words.count == 2 { out[words[0]] = Look(symbol: words[1], shelf: shelf) }
            }
        }
        return out
    }()

    /// Each block on a shelf and its symbol. Text, not a dictionary of pairs: the compiler
    /// takes minutes over one of those this long.
    private static func blocks(on shelf: SiteBlockShelf) -> String {
        switch shelf {
        case .words: """
            text textformat
            markdown text.alignleft
            image photo
            gallery photo.stack
            hero sparkles.rectangle.stack
            htmlEmbed chevron.left.forwardslash.chevron.right
            qrCode qrcode
            divider minus
            featurePanel star.square
            artefact square.stack.3d.up
            """
        case .lists: """
            richList list.bullet.rectangle
            cards rectangle.grid.1x2
            map mappin.and.ellipse
            recordCards rectangle.stack
            agGrid tablecells
            queryTable tablecells.badge.ellipsis
            linkList list.dash
            feed newspaper
            menuGrid square.grid.3x3
            virtualGrid square.grid.4x3.fill
            offerGrid tag
            actionList checklist
            columnDefs list.bullet.indent
            """
        case .forms: """
            recordForm square.and.pencil
            fieldGrid rectangle.split.2x2
            detailHeader rectangle.topthird.inset.filled
            recordNavigator arrow.left.arrow.right.square
            comments text.bubble
            leadForm envelope.open
            csvImport square.and.arrow.down.on.square
            textEntry character.cursor.ibeam
            """
        case .filters: """
            filterBar line.3.horizontal.decrease
            filterScope line.3.horizontal.decrease.circle
            filterPills capsule
            filterMenu line.3.horizontal.decrease.circle.fill
            searchInput magnifyingglass
            listSelector checklist.unchecked
            dropdown chevron.up.chevron.down.square
            selectionMenu checkmark.square
            gridViewSwitcher rectangle.split.3x1
            datePredicateSelector calendar.badge.clock
            parameterSetter equal.square
            condition arrow.triangle.branch
            """
        case .layout: """
            section rectangle
            container square.on.square
            layout square.3.layers.3d
            modal rectangle.center.inset.filled
            accordion rectangle.expand.vertical
            tab rectangle.topthird.inset.filled
            pageTabs rectangle.split.3x1.fill
            slot rectangle.dashed
            component puzzlepiece
            hostSlot app.dashed
            """
        case .navigation: """
            tabBar dock.rectangle
            topNav menubar.rectangle
            sidebarNav sidebar.left
            masthead rectangle.portrait.topthird.inset.filled
            pageOutlet rectangle.inset.filled
            navContribution plus.rectangle.on.rectangle
            siteFooter rectangle.bottomthird.inset.filled
            workspaceCard building.2
            stepProgress point.3.connected.trianglepath.dotted
            """
        case .numbers: """
            kpiStrip number.square
            scorecard gauge.with.dots.needle.67percent
            chart chart.bar
            agCharts chart.xyaxis.line
            varianceImpact chart.line.uptrend.xyaxis
            reportLibrary doc.text.magnifyingglass
            trailMap map
            """
        case .time: """
            simpleCalendar calendar
            calendar calendar.day.timeline.left
            availabilityCalendar calendar.badge.checkmark
            resourceTimeline chart.bar.xaxis
            elapsedTimer timer
            """
        case .actions: """
            actionButton button.horizontal.top.press
            banner megaphone
            shareMessage square.and.arrow.up
            notificationCentre bell
            agentChat bubble.left.and.text.bubble.right
            onboarding hand.wave
            reconciliationConversations bubble.left.and.bubble.right
            deviceSetting switch.2
            """
        case .people: """
            authForm person.badge.key
            auth key
            userAccount person.crop.circle
            checkout creditcard
            planSummary doc.plaintext
            billingOverview banknote
            billingFreeTime gift
            trialBanner hourglass
            noCardSignUp link.badge.plus
            firstPayCycle calendar.badge.plus
            activityThreads person.2.wave.2
            """
        case .ripul: """
            ripulBug ladybug
            ripulBugList ladybug.fill
            bugForm exclamationmark.bubble
            ripulBuild tram.fill
            ripulChecklist checklist.checked
            ripulComparison rectangle.split.2x1
            ripulDecision signpost.right
            ripulMeters gauge.with.dots.needle.67percent
            ripulObservation binoculars
            ripulObservationList binoculars.fill
            ripulQuestion questionmark.bubble
            ripulRegister list.bullet.rectangle.portrait
            ripulThread text.bubble.fill
            mobileDashboard iphone
            """
        case .work: """
            guestBookings suitcase
            websiteBookings bed.double
            extraNights moon.stars
            holidayAdd beach.umbrella
            rotaBuilder person.3.sequence
            rotaTeam person.3
            uploadReminders bell.badge
            fileLibrary folder
            documents doc.on.doc
            document arrow.down.doc
            """
        case .other: ""
        }
    }
}
