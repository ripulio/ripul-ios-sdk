import Foundation

/// What the renderer gives the modules beneath it (`RipulParts`).
@objc(RipulCmsUIPart)
final class RipulCmsUIPart: NSObject, RipulPart {
    static func fillHooks() {
        RipulUIHooks.cmsCapabilities.fill(CmsBlockRegistry.capabilities)
    }
}
