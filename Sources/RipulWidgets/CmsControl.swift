#if canImport(WidgetKit) && os(iOS)
import AppIntents
import SwiftUI
import WidgetKit

// A site's Control Center buttons (a widget with a `control`), which can also go on the
// Lock Screen and the Action button. iOS draws them, from a title, a line and a symbol.

/// A press on one of them. The host has its own, in both its app and its widget extension
/// (tools/cms-widgets writes it): iOS opens the app and runs it there, and only when the app
/// has it too.
@available(iOS 18.0, *)
public protocol CmsControlPress: SetValueIntent where ValueType == Bool {
    init()
    /// What the app is to open, for `CmsWidgetLink.open`. Empty only opens the app.
    var link: String { get set }
}

@available(iOS 18.0, *)
public protocol CmsControlKind: CmsWidgetKind {
    associatedtype Press: CmsControlPress
}

@available(iOS 18.0, *)
public extension CmsControlKind {
    static var families: [WidgetFamily] { [] }

    internal static func title(_ face: CmsControlFace) -> String { face.title.isEmpty ? String(localized: name) : face.title }

    internal static func press(_ shown: CmsShownControl) -> Press {
        var press = Press()
        // iOS sets it for a toggle. It would ask the person for a button's.
        press.value = !shown.face.isOn
        press.link = shown.link?.absoluteString ?? ""
        return press
    }
}

struct CmsShownControl {
    var face: CmsControlFace
    var link: URL?
}

/// One that is lit while something is on: a shift, a timer.
@available(iOS 18.0, *)
public struct CmsControlToggle<Kind: CmsControlKind>: ControlWidget {
    public init() {}

    public var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Kind.kind, provider: CmsControlProvider<Kind>()) { shown in
            ControlWidgetToggle(Kind.title(shown.face), isOn: shown.face.isOn, action: Kind.press(shown)) { _ in CmsControlLabel(face: shown.face) }
        }
        .displayName(Kind.name)
        .description(Kind.about)
    }
}

@available(iOS 18.0, *)
public struct CmsControlButton<Kind: CmsControlKind>: ControlWidget {
    public init() {}

    public var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Kind.kind, provider: CmsControlProvider<Kind>()) { shown in
            ControlWidgetButton(Kind.title(shown.face), action: Kind.press(shown)) { _ in CmsControlLabel(face: shown.face) }
        }
        .displayName(Kind.name)
        .description(Kind.about)
    }
}

@available(iOS 18.0, *)
struct CmsControlProvider<Kind: CmsControlKind>: ControlValueProvider {
    var previewValue: CmsShownControl { CmsWidgetEntries<Kind>.sampleControl() }

    /// iOS asks when the app says it has changed, and after a press. Nothing asks by the clock.
    func currentValue() async throws -> CmsShownControl { await CmsWidgetEntries<Kind>.control() }
}

private struct CmsControlLabel: View {
    let face: CmsControlFace

    var body: some View {
        if let asset = face.asset {
            Label(face.text, image: asset)
        } else {
            Label(face.text, systemImage: face.symbol ?? "app")
        }
    }
}
#endif
