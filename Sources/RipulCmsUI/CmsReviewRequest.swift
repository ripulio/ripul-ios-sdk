import Foundation
#if os(iOS)
import StoreKit
import UIKit
#endif

/// `askForReview`: the iPhone's own "rate this app" question at a good moment, once whatever else follows the save is
/// done. On a mutation's `action.after`, and on a command that ends a record's review (`pendingReview.save`).
///
/// Only in one of the site's own apps (`portalConfig.apps`): a site opened in any other app must not ask people to
/// rate that one. Only once the app has been on the phone for `afterDays` days, 7 unless the site says otherwise
/// (App Store rule 5.6.3 wants no asking on a first visit). And only where `when`, a path into `{ result }`, is
/// true, for a server that says when the moment is good. iOS shows it three times a year at most, whatever is asked.
struct CmsReviewRequest: Equatable {
    var afterDays = 7

    init?(_ setting: CmsJSON?, result: CmsJSON?, app: CmsSiteApp?) {
        guard app != nil, let request = setting?.objectValue else { return nil }
        if let when = request.string("when"), !when.isEmpty {
            guard CmsMutationAfter.value(.object(["result": result ?? .null]), when) == .bool(true) else { return nil }
        }
        if let days = request.double("afterDays"), days >= 0 { afterDays = Int(days) }
    }

    /// Whether an app put on the phone at `installed` has been there long enough. One that doesn't know has not.
    func isDue(installed: Date?, now: Date = Date()) -> Bool {
        guard let installed else { return false }
        return now.timeIntervalSince(installed) >= Double(afterDays) * 86_400
    }

    @MainActor
    func ask() {
        #if os(iOS)
        Task { @MainActor in
            guard isDue(installed: await Self.installed()) else { return }
            // What closes or opens after the save goes first. With something still open after that the moment has gone; there
            // will be another.
            try? await Task.sleep(for: .seconds(1.5))
            guard await CmsMoment.comes(within: 3), let scene = CmsMoment.scene else { return }
            AppStore.requestReview(in: scene)
        }
        #endif
    }

    /// When the app was put on this phone: its folder is made then, and kept through every update.
    private static func installed() async -> Date? {
        await Task.detached(priority: .utility) {
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            return try? folder?.resourceValues(forKeys: [.creationDateKey]).creationDate
        }.value
    }
}

/// Whether something may come up by itself now: the app is in front, with nothing open over its pages.
@MainActor
enum CmsMoment {
    #if os(iOS)
    static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    }
    static var isQuiet: Bool { scene.map { !$0.windows.contains { $0.rootViewController?.presentedViewController != nil } } ?? false }
    #else
    static let isQuiet = true
    #endif

    /// Waits for that, and says whether it came within the time given. The form a save came from can still be sliding away,
    /// longer on a slow phone, and iOS tells nobody when it has gone. So this looks again, a few times, for that long only.
    static func comes(within limit: TimeInterval, isQuiet: @MainActor () -> Bool = { CmsMoment.isQuiet }) async -> Bool {
        let end = Date().addingTimeInterval(limit)
        while !isQuiet() {
            guard Date() < end, !Task.isCancelled else { return false }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return true
    }
}
