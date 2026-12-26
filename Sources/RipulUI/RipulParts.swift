import Foundation

/// A module that gives something to the ones beneath it, which cannot import it.
///
/// The CMS renderer and Ripul's screens built with it stand above the chat and the shared controls
/// (docs/modules.md). What those show of the renderer comes through hooks, and a part fills in its
/// own. Nobody calls it: the first use of a hook looks for the parts this app is built with, so an
/// app has nothing to start, and one built without a part simply has none of it.
@objc package protocol RipulPart {
    static func fillHooks()
}

package enum RipulParts {
    /// The Objective-C names of the parts there can be. A Swift name would change with its module.
    private static let names = ["RipulCmsUIPart", "RipulCmsScreensPart", "RipulBuildsPart", "RipulSitesPart"]

    private static let found: Void = {
        for name in names { (NSClassFromString(name) as? any RipulPart.Type)?.fillHooks() }
    }()

    /// Before a hook is read. Every hook's own getter calls it.
    package static func ready() { _ = found }
}

/// A closure or value a part above fills in once, before anything reads it.
package final class RipulHook<Value>: @unchecked Sendable {
    private var held: Value?
    package init() {}
    package func fill(_ value: Value) { held = value }
    /// Nil in an app built without the part that fills it.
    package var value: Value? {
        RipulParts.ready()
        return held
    }
}

/// What the shared controls and services need of the CMS renderer.
package enum RipulUIHooks {
    /// What this app's renderer can draw, told to the server with a site key's check.
    package static let cmsCapabilities = RipulHook<[String]>()
}
