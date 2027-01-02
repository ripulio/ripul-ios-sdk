import RipulCmsCore
import SwiftUI

/// A layout of the CMS's own nodes (`stack`, `text`, `image`, `overlay`…) on a screen of the app's own, such as one before anybody has signed in. The site
/// says how it looks. The app says what is in its slots (`values`), and does what a tap on it asks for: `open: { host: <name> }` goes to the runtime's
/// `hostActions`, or to its `onHostAction`. With no site open there are no queries to read and no pages to go to, and the theme is the runtime's (`useTheme`).
public struct CmsLayoutView: View {
    private let layout: CmsJSON
    private let values: [String: CmsJSON]
    private let runtime: CmsRuntime
    @Environment(\.openURL) private var openURL

    public init(_ layout: CmsJSON, values: [String: CmsJSON] = [:], runtime: CmsRuntime) {
        self.layout = layout
        self.values = values
        self.runtime = runtime
    }

    public var body: some View {
        CmsPrimitiveTree(tree: layout, row: values) { action, row in
            CmsItemActionRunner().perform(action, label: "", row: row, query: nil, runtime: runtime, openURL: { openURL($0) })
        }
        .environmentObject(runtime)
    }
}
