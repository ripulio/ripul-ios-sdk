import RipulAgentCore
import SwiftUI

/// Gives the Solutions screen its list of builds (`RipulParts`).
@objc(RipulBuildsPart)
final class RipulBuildsPart: NSObject, RipulPart {
    static func fillHooks() {
        RipulCmsHooks.builds.fill { app, baseURL, token in
            AnyView(RipulBuildsScreen(source: .ripulHosted(app: app), baseURL: baseURL, tokenProvider: token))
        }
    }
}
