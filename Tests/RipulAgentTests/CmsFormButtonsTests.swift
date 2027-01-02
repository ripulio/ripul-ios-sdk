import SwiftUI
import XCTest
import RipulCmsCore
@testable import RipulCmsUI

/// Forms of every arrangement are drawn whole. Where a form's buttons go depends on what is on its cards, and what is on them on where the buttons go:
/// a question that went round in a circle closed the app as such a form opened (SDK 0.10.50, raised cards holding Save over a link that ends it all).
@MainActor
final class CmsFormButtonsTests: XCTestCase {
    private let ending = #"{"link":{"title":"Close the account","look":"destructive","open":{"page":"goodbye"}}}"#

    private func drawn(_ form: String) throws -> CGFloat {
        let mutation = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"""
        {"slug":"save","name":"Save","action":{"enabled":true,"operation":"custom",
         "inputs":[{"name":"name","type":"string","label":"Name"},{"name":"post","type":"boolean","label":"Post"}],"form":\#(form)}}
        """#.utf8))
        let runtime = CmsRuntime(cmsId: "sample", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        let page = CmsRecordFormSheet(runtime: runtime, mutation: mutation, inputs: mutation.action?.inputs ?? [], values: [:], onSave: { _ in nil },
                                      presentation: .page)
        #if os(macOS)
        let host = NSHostingView(rootView: page.environmentObject(runtime).frame(width: 390, height: 700))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
        #else
        return UIHostingController(rootView: page.environmentObject(runtime)).sizeThatFits(in: CGSize(width: 390, height: 700)).height
        #endif
    }

    func testEveryPlaceForTheButtonsWithEveryEnding() throws {
        let sections = [#"[{"items":["name"]},{"items":[\#(ending)]}]"#, #"[{"items":["name","post",\#(ending)]}]"#, #"[{"items":["name"]}]"#, #"[{"items":[\#(ending)]}]"#]
        for style in [#""style":"cards","sectionStyle":"raised""#, #""style":"singleCard""#, #""style":"singleCard","sectionStyle":"panels""#, #""style":"numberedCards""#] {
            for place in ["inCard", "inline", "pinned"] {
                for section in sections {
                    XCTAssertGreaterThan(try drawn(#"{"presentation":"page",\#(style),"stepButtonPlacement":"\#(place)","sections":\#(section)}"#), 100, "\(style) \(place) \(section)")
                }
            }
        }
    }
}
