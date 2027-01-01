import SwiftUI

/// Host-provided sheets receive only the parameters declared on the card.
/// Bind the query refresh to dismissal, including a swipe down.
struct CmsCardSheet {
    let refreshing: [String]
    let content: @MainActor ([String: CmsJSON], CmsPortalTheme) -> AnyView

    struct Request: Identifiable {
        let id = UUID()
        let name: String
        let params: [String: CmsJSON]

        init(name: String, params: [String: CmsJSON], row: [String: CmsJSON]?) {
            self.name = name
            self.params = CmsCards.resolvedInputs(params, row: row)
        }
    }
}

private enum CardSheetsKey: EnvironmentKey {
    static let defaultValue: [String: CmsCardSheet] = [:]
}

private enum BadgeImagesKey: EnvironmentKey {
    static let defaultValue: [String: Image] = [:]
}

extension EnvironmentValues {
    var cmsCardSheets: [String: CmsCardSheet] {
        get { self[CardSheetsKey.self] }
        set { self[CardSheetsKey.self] = newValue }
    }

    /// The site's own colour for the symbol on a badge (`badge.icon`); nil for black or white, whichever is read on it.
    @Entry var cmsBadgeInk: Color?
    /// And how much of its round the symbol takes.
    @Entry var cmsBadgeScale: CGFloat = 0.6

    var cmsBadgeImages: [String: Image] {
        get { self[BadgeImagesKey.self] }
        set { self[BadgeImagesKey.self] = newValue }
    }
}

public extension View {
    /// A card with open.host equal to this name presents the registered sheet.
    /// Its open.params can bind a record ID with a column slot such as {id}.
    func cmsCardSheet<Sheet: View>(_ name: String, refreshing queries: [String] = [],
                                   @ViewBuilder content: @escaping @MainActor ([String: CmsJSON], CmsPortalTheme) -> Sheet) -> some View {
        transformEnvironment(\.cmsCardSheets) { sheets in
            sheets[name] = CmsCardSheet(refreshing: queries, content: { AnyView(content($0, $1)) })
        }
    }

    /// Opt a badge into local artwork by using its key in the icon column.
    /// Only supplied images are available. No file path or URL is interpreted.
    func cmsBadgeImages(_ images: [String: Image]) -> some View {
        environment(\.cmsBadgeImages, images)
    }
}
