import Foundation
// Live Activities are the iPhone's: Mac Catalyst has none (ActivityAttributes is unavailable there).
#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import SwiftUI
import WidgetKit
#endif

/// A running record on the Lock Screen and in the Dynamic Island: a CMS
/// site's shift, visit or job that counts up while it runs (WAC's Live
/// Activity after WAC in). The SDK's runtime starts, updates and ends it from
/// the site's `action.after.activity` (CmsRunningActivitySync in RipulAgent);
/// a host app's widget extension draws it with `CmsRunningActivityWidget`.
///
/// A library of its own, with no dependencies, so a widget extension links
/// this and not the whole agent stack.
public struct CmsRunningActivityState: Codable, Hashable, Sendable {
    /// The time the timer counts from: the start plus finished pauses while
    /// running, or the pause's own start while paused (as the elapsedTimer block).
    public var timerStart: Date
    public var paused: Bool
    /// "Worked", "On break": over the timer.
    public var label: String
    public var subtitle: String?
    /// The moment the time stands still at while it is paused, where it is to say the time so far and not the pause's own.
    public var heldAt: Date?

    public init(timerStart: Date, paused: Bool, label: String, subtitle: String?, heldAt: Date? = nil) {
        self.timerStart = timerStart
        self.paused = paused
        self.label = label
        self.subtitle = subtitle
        self.heldAt = heldAt
    }
}

/// A press in the activity as the Dynamic Island opens out: it leads to a page of the app, as a tap on the rest does, and
/// what it says is done there.
public struct CmsRunningActivityButton: Codable, Hashable, Sendable {
    public var label: String
    public var url: String
    /// Only while it is paused (true) or while it runs (false); nil for both.
    public var paused: Bool?

    public init(label: String, url: String, paused: Bool? = nil) {
        self.label = label
        self.url = url
        self.paused = paused
    }

    /// As many as there is room for, of those that go with how it stands. The first has the site's colour.
    public static func shown(_ all: [Self]?, paused: Bool) -> [Self] {
        Array((all ?? []).filter { $0.paused == nil || $0.paused == paused }.prefix(3))
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
public struct CmsRunningActivityAttributes: ActivityAttributes {
    public typealias ContentState = CmsRunningActivityState

    /// The site and the query whose row this is, and the row's key.
    public var siteId: String
    public var query: String
    public var recordKey: String
    public var title: String
    /// The site's primary colour, as #RRGGBB.
    public var accentHex: String?
    /// Opened when the activity is tapped (the host app's link to the record's page).
    public var url: String?
    /// Under it in the Dynamic Island.
    public var buttons: [CmsRunningActivityButton]?

    public init(siteId: String, query: String, recordKey: String, title: String, accentHex: String?, url: String?, buttons: [CmsRunningActivityButton]? = nil) {
        self.siteId = siteId
        self.query = query
        self.recordKey = recordKey
        self.title = title
        self.accentHex = accentHex
        self.url = url
        self.buttons = buttons
    }
}

/// The ready-made widget: a host's widget extension lists it in its bundle.
///
///     @main struct Widgets: WidgetBundle {
///         var body: some Widget { CmsRunningActivityWidget() }
///     }
public struct CmsRunningActivityWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: CmsRunningActivityAttributes.self) { context in
            CmsRunningActivityLockScreen(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(nil)
                .widgetURL(context.attributes.url.flatMap(URL.init(string:)))
        } dynamicIsland: { context in
            let accent = Color(cmsHex: context.attributes.accentHex) ?? .accentColor
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.label).font(.caption).foregroundStyle(.secondary)
                        Text(context.attributes.title).font(.headline).lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CmsRunningActivityTimer(state: context.state)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(context.state.paused ? Color.orange : accent) // theme-exempt: the site's colour, and the system's pause colour, in a widget
                        .frame(maxWidth: 110, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let subtitle = context.state.subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 4)
                        }
                        CmsRunningActivityButtons(buttons: CmsRunningActivityButton.shown(context.attributes.buttons, paused: context.state.paused), accent: accent)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.paused ? "pause.circle.fill" : "timer")
                    .foregroundStyle(context.state.paused ? Color.orange : accent) // theme-exempt: the site's colour in a widget
            } compactTrailing: {
                CmsRunningActivityTimer(state: context.state)
                    .font(.caption.monospacedDigit())
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: context.state.paused ? "pause.circle.fill" : "timer")
                    .foregroundStyle(context.state.paused ? Color.orange : accent) // theme-exempt: the site's colour in a widget
            }
            .widgetURL(context.attributes.url.flatMap(URL.init(string:)))
            .keylineTint(accent)
        }
    }
}

/// The presses side by side, the first in the site's colour.
struct CmsRunningActivityButtons: View {
    let buttons: [CmsRunningActivityButton]
    let accent: Color

    var body: some View {
        if !buttons.isEmpty {
            HStack(spacing: 8) {
                ForEach(Array(buttons.enumerated()), id: \.offset) { place, button in
                    if let url = URL(string: button.url) {
                        Link(destination: url) {
                            Text(button.label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(Color.white) // theme-exempt: on the island, which is black whatever the theme
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .padding(.horizontal, 8)
                                .background(place == 0 ? accent : Color.white.opacity(0.2), in: Capsule()) // theme-exempt: as above
                        }
                    }
                }
            }
        }
    }
}

/// The time since `timerStart`, ticked by the system: the app never wakes for it.
public struct CmsRunningActivityTimer: View {
    let state: CmsRunningActivityState
    public init(state: CmsRunningActivityState) { self.state = state }

    public var body: some View {
        Text(timerInterval: state.timerStart...state.timerStart.addingTimeInterval(7 * 24 * 3600), pauseTime: state.heldAt.map { max($0, state.timerStart) },
             countsDown: false, showsHours: true)
            .multilineTextAlignment(.trailing)
    }
}

/// The Lock Screen's banner: the label and title on the left, the time on the right.
public struct CmsRunningActivityLockScreen: View {
    let attributes: CmsRunningActivityAttributes
    let state: CmsRunningActivityState

    public init(attributes: CmsRunningActivityAttributes, state: CmsRunningActivityState) {
        self.attributes = attributes
        self.state = state
    }

    public var body: some View {
        let accent = Color(cmsHex: attributes.accentHex) ?? .accentColor
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: state.paused ? "pause.circle.fill" : "timer")
                .font(.title2)
                .foregroundStyle(state.paused ? Color.orange : accent) // theme-exempt: the site's colour in a widget
            VStack(alignment: .leading, spacing: 2) {
                Text(state.label).font(.caption).foregroundStyle(.secondary)
                Text(attributes.title).font(.headline).lineLimit(1)
                if let subtitle = state.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            CmsRunningActivityTimer(state: state)
                .font(.title.weight(.semibold).monospacedDigit())
                .frame(maxWidth: 140, alignment: .trailing)
        }
        .padding(16)
    }
}

extension Color {
    /// #RRGGBB or RRGGBB.
    init?(cmsHex: String?) {
        guard var s = cmsHex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self = Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255) // theme-exempt: the site's own colour, carried into a widget
    }
}
#endif
