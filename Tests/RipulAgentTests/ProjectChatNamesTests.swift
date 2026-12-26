import XCTest
@testable import RipulAgentCore

/// The names a project's chats go by (Peter, 25 November 2026: "What is going on here, 'a chat'"): what the server sends
/// for chats this device's list does not hold, and what the app sends it for the chats its list does.
final class ProjectChatNamesTests: XCTestCase {
    func testAChatStartedOutsideCarriesTheNamesItAndItsStarterGoBy() throws {
        let definition = try JSONDecoder().decode(ProjectDefinition.self, from: Data("""
        {"id":"prj","name":"Wac 3.1","rules":[],"createdAt":1,"updatedAt":2,"areas":[],"decisions":0,"questions":0,
         "chats":[{"chatId":"room","addedAt":1,"title":"3.1 Project"},{"chatId":"cli_quiet","addedAt":2}],
         "outsideStarts":[{"chatId":"cli_investigator","parentChatId":"cli_coordinator","reason":"Ripul's own bug","at":3,
           "title":"Investigating stuck messages","parentTitle":"3.1 coordinator"},
          {"chatId":"cli_older","parentChatId":"cli_coordinator","reason":"Before names were kept","at":2}]}
        """.utf8))
        XCTAssertEqual(definition.chats.map(\.title), ["3.1 Project", nil])
        XCTAssertEqual(definition.outsideStarts?.first?.title, "Investigating stuck messages")
        XCTAssertEqual(definition.outsideStarts?.first?.parentTitle, "3.1 coordinator")
        XCTAssertNil(definition.outsideStarts?.last?.title, "A server before 25 November 2026 sends none")
    }

    func testTheAppSendsTheNamesItsListGives() throws {
        let member = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ProjectFamilyMember(chatId: "cli_child", parentChatId: "room", title: "Release notes"))) as? [String: String]
        XCTAssertEqual(member, ["chatId": "cli_child", "parentChatId": "room", "title": "Release notes"])
        let unnamed = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ProjectFamilyMember(chatId: "cli_child", parentChatId: "room"))) as? [String: String]
        XCTAssertEqual(unnamed, ["chatId": "cli_child", "parentChatId": "room"], "No name, no key")
        let name = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ProjectChatName(chatId: "room", title: "3.1 Project"))) as? [String: String]
        XCTAssertEqual(name, ["chatId": "room", "title": "3.1 Project"])
    }
}
