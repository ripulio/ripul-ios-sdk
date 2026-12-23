import Foundation

/// A site to preview, and how to open it: on a page, as the site's owner or as the visitor of one of
/// its keys.
public struct CmsPreviewTarget: Hashable, Sendable {
    public var cmsId: String
    public var siteName: String
    /// Empty for the site's landing page.
    public var pageSlug: String
    /// Nil for the landing page.
    public var pageTitle: String?
    /// A site key's publishable key; nil opens the site as its owner.
    public var visitorKey: String?

    public init(cmsId: String, siteName: String, pageSlug: String = "", pageTitle: String? = nil, visitorKey: String? = nil) {
        self.cmsId = cmsId
        self.siteName = siteName
        self.pageSlug = pageSlug
        self.pageTitle = pageTitle
        self.visitorKey = visitorKey
    }
}
