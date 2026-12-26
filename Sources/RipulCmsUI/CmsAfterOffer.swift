import Foundation
import RipulCmsCore

/// `offer`: the paywall opened by the site itself, not by a tap, once whatever else follows a save is done. After every few
/// records, say. On a mutation's `action.after`, and on a command that ends a record's review (`pendingReview.save`).
///
/// The site's server says when (`when`, a path into `{ result }`), and its `offering` for this placement how often at most
/// (`CmsSubscriptions.mayShowItself`). `CmsSelling.offerItself` has the rest.
struct CmsAfterOffer: Equatable {
    var placement = "in_app"
    var source = ""
    /// Somebody who has this already is never shown it. Unset is somebody whose plan opens everything.
    var unless = CmsSubscriptions.everything
    /// The mutation that tells the server it was shown.
    var seen: String?

    /// Nil where there is none, or the moment isn't now.
    init?(_ setting: CmsJSON?, result: CmsJSON?) {
        guard let o = setting?.objectValue else { return nil }
        func said(_ key: String) -> String? { o.string(key).flatMap { $0.isEmpty ? nil : $0 } }
        if let when = said("when") {
            guard CmsMutationAfter.value(.object(["result": result ?? .null]), when) == .bool(true) else { return nil }
        }
        placement = said("placement") ?? placement
        source = said("source") ?? source
        unless = said("unless") ?? unless
        seen = said("seen")
    }
}

extension CmsRuntime {
    /// The last thing after a save, and one thing at most: the paywall where the site offers it now, or else the question
    /// about the app.
    func endWith(_ offer: CmsAfterOffer?, _ review: CmsReviewRequest?) {
        guard let offer, let selling else { review?.ask(); return }
        selling.offerItself(offer) { review?.ask() }
    }
}
