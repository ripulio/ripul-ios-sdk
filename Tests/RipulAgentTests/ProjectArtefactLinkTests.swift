import XCTest
@testable import RipulAgentCore

/// Linking an artefact to a project by hand (Peter, 25 November 2026: "How do I link an artefact", then "Build it"):
/// which of the person's artefacts can be added, and what the server says of where one is.
final class ProjectArtefactLinkTests: XCTestCase {
    func testOnlyArtefactsThePersonManagesCanBeAdded() {
        let page = Data("""
        {"artefacts":[
          {"id":"art_mine","title":"Release checklist","owner":{"kind":"user","id":"u"},"latestRevision":3,"access":{"read":true,"manage":true}},
          {"id":"art_shared","title":"Shared with you","owner":{"kind":"team","id":"t"},"latestRevision":1,"access":{"read":true,"manage":false}},
          {"id":"art_old","title":"No access field","owner":{"kind":"user","id":"u"},"latestRevision":1}],
         "nextOffset":null}
        """.utf8)
        XCTAssertEqual(PendingQuestionStore.decodeLinkableArtefacts(page)?.map(\.id), ["art_mine"])
        XCTAssertNil(PendingQuestionStore.decodeLinkableArtefacts(Data("{}".utf8)))
    }

    func testWhereAnArtefactIs() {
        XCTAssertEqual(PendingQuestionStore.decodeChatProject(Data(#"{"project":{"id":"prj","name":"Wac 3.1"}}"#.utf8))?.project?.name, "Wac 3.1")
        XCTAssertNil(PendingQuestionStore.decodeChatProject(Data("{}".utf8))?.project, "In no project")
    }
}
