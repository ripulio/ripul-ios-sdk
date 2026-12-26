import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// One of a site's own apps (`portalConfig.apps`): where people get it, and the
/// oldest version that still works with the site. Twin of `cmsSiteApps.ts`;
/// `cmsSiteApps.cases.json` holds the three renderers equal.
///
/// A site changes the moment it is published; an app changes when somebody
/// updates it. An app older than its entry says shows `CmsAppUpdateView` in
/// place of the site until it is. Any other app the site opens in, Ripul's own
/// included, is not in the list and takes no notice.
public struct CmsSiteApp: Equatable, Sendable {
    /// Its App Store page, or an install page. Only an https address is one.
    public var store: URL?
    /// What an older one says, in the site's own words, in place of the usual ones.
    public var updateMessage: String?
    /// The app that is running is older than the site still works with.
    public var tooOld = false

    /// The app that is running: which one it is, and which version of it.
    public struct Running: Equatable, Sendable {
        public var platform: String
        public var app: String
        public var version: String?
        public var build: String?

        public init(platform: String = "ios", app: String, version: String?, build: String?) {
            self.platform = platform
            self.app = app
            self.version = version
            self.build = build
        }

        /// This one, from its Info.plist.
        public static let this = Running(
            app: Bundle.main.bundleIdentifier ?? "",
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: numbered(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String))

        /// A simulator's build straight from Xcode is number 1, whatever is in it: it can't say how old it is, and
        /// "Update" would shut its developer out.
        private static func numbered(_ build: String?) -> String? {
            #if targetEnvironment(simulator)
            return build == "1" ? nil : build
            #else
            return build
            #endif
        }
    }

    /// The site's entry for the app that is running, or nil in one that isn't the site's own.
    static func running(_ apps: CmsJSON?, _ running: Running = .this) -> CmsSiteApp? {
        guard let place = place(apps, running), let entry = apps?.arrayValue?[place].objectValue else { return nil }
        return CmsSiteApp(store: entry.string("store").flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil },
                          updateMessage: entry.string("updateMessage").flatMap { $0.isEmpty ? nil : $0 },
                          tooOld: isTooOld(entry, running))
    }

    /// The place of this app's entry in the list.
    static func place(_ apps: CmsJSON?, _ running: Running) -> Int? {
        apps?.arrayValue?.firstIndex { item in
            guard let entry = item.objectValue else { return false }
            return entry.string("platform") == running.platform && entry.string("app")?.lowercased() == running.app.lowercased()
        }
    }

    /// One that doesn't know its own version may go on, and so may one whose entry can't be read: a slip in the site
    /// must not shut everybody out.
    private static func isTooOld(_ entry: [String: CmsJSON], _ running: Running) -> Bool {
        func compared(_ mine: String?, _ key: String) -> Int? {
            guard let oldest = entry.string(key), !oldest.isEmpty else { return 0 }
            return compare(mine, oldest)
        }
        guard let version = compared(running.version, "oldestVersion"), version <= 0 else { return false }
        return version < 0 || (compared(running.build, "oldestBuild") ?? 0) < 0
    }

    /// Below zero when `a` is older than `b`, nil when either isn't a version. A part that isn't there is 0: 4.1 is 4.1.0.
    static func compare(_ a: String?, _ b: String?) -> Int? {
        guard let left = numbers(a), let right = numbers(b) else { return nil }
        for i in 0..<max(left.count, right.count) {
            let (l, r) = (i < left.count ? left[i] : 0, i < right.count ? right[i] : 0)
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    /// The numbers of a version, or nil for one that has none. "4.1-beta" is 4.1.
    private static func numbers(_ version: String?) -> [Int]? {
        guard let version else { return nil }
        let lead = version.drop(while: \.isWhitespace).prefix { $0 == "." || ("0"..."9").contains($0) }
        let parts = lead.split(separator: ".", omittingEmptySubsequences: false).prefix { !$0.isEmpty }.map { Int($0) }
        return parts.isEmpty || parts.contains(nil) ? nil : parts.compactMap { $0 }
    }
}

#if canImport(UIKit)
extension CmsSiteApp {
    /// The running app's icon, as on the Home Screen.
    static let icon: UIImage? = {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return (primary?["CFBundleIconFiles"] as? [String])?.last.flatMap(UIImage.init(named:))
    }()
}
#endif
