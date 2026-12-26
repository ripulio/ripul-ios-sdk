import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A project's team (D13 in Projects, Peter, 25 November 2026: "Team and members"): what the server sends of a project
/// its team's members read, its people, and how its owner puts it in a team.
final class ProjectTeamTests: XCTestCase {
    func testAMembersCardSaysWhoseItIs() throws {
        let projects = try JSONDecoder().decode([ProjectSummary].self, from: Data("""
        [{"id":"prj_own","name":"Projects","createdAt":1,"decisions":12,"chats":2,"role":"owner"},
         {"id":"prj_team","name":"Wac 3.1","createdAt":2,"decisions":63,"chats":47,"role":"member","teamId":"team_wac",
          "teamName":"Wac team","ownerId":"user_peter","ownerName":"Peter Maude"},
         {"id":"prj_old","name":"Before teams","createdAt":3,"decisions":0,"chats":0}]
        """.utf8))
        XCTAssertEqual(projects.map(\.isMember), [false, true, false], "No role from an older server: the reader's own")
        XCTAssertEqual(projects[1].teamName, "Wac team")
        XCTAssertEqual(projects[1].ownerName, "Peter Maude")
    }

    func testItsPeopleAndTheirParts() throws {
        let definition = try JSONDecoder().decode(ProjectDefinition.self, from: Data("""
        {"id":"prj","name":"Wac 3.1","rules":[],"createdAt":1,"updatedAt":2,"areas":[],"chats":[],"decisions":0,"questions":0,
         "teamId":"team_wac","teamName":"Wac team","role":"member","people":[
          {"userId":"user_peter","name":"Peter Maude","role":"owner"},
          {"userId":"user_g","name":"Sam Rivers","role":"member","teamRole":"admin"},
          {"userId":"user_e","name":"Eden Heath","role":"member","teamRole":"member"},
          {"userId":"user_x","name":"Someone","role":"member","teamRole":"owner"}]}
        """.utf8))
        XCTAssertTrue(definition.isMember)
        XCTAssertEqual(definition.teamName, "Wac team")
        XCTAssertEqual(definition.people?.map(\.roleLabel), ["Owner", "Team admin", "Team member", "Team owner"])
        let older = try JSONDecoder().decode(ProjectDefinition.self, from: Data("""
        {"id":"prj","name":"Projects","rules":[],"createdAt":1,"updatedAt":2,"areas":[],"chats":[],"decisions":0,"questions":0}
        """.utf8))
        XCTAssertFalse(older.isMember, "A server before 25 November 2026 sends no role: the owner's")
        XCTAssertNil(older.people)
    }

    func testItsOwnerPutsItInATeamOrNone() throws {
        func body(_ patch: ProjectPatch) throws -> [String: String] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: String])
        }
        XCTAssertEqual(try body(ProjectPatch(teamId: "team_wac")), ["teamId": "team_wac"])
        XCTAssertEqual(try body(ProjectPatch(teamId: "")), ["teamId": ""], "None is an empty id, which the server clears")
        XCTAssertEqual(try body(ProjectPatch(goal: "Ship it")), ["goal": "Ship it"], "No team key unless one is chosen")
    }

    func testTheTeamsItCanBePutIn() {
        let teams = PendingQuestionStore.decodeMyTeams(Data("""
        {"memberships":[{"orgId":"default","teamId":"team_wac","teamName":"Wac team","role":"admin"}]}
        """.utf8))
        XCTAssertEqual(teams, [ProjectTeamChoice(teamId: "team_wac", teamName: "Wac team")])
        XCTAssertNil(PendingQuestionStore.decodeMyTeams(Data("{}".utf8)))
    }
}
