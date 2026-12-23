import Foundation

/// Projects, second slice (Peter, 23 November 2026: "Brief, areas and a screen"): a project's definition, its brief
/// (the goal, the person's own words, what done means, the standing rules), its areas (labels inside it, each with a
/// lead chat) and its chats, read and changed through /v1/projects (projects.ts). The screens are in
/// ProjectScreens.swift.

public struct ProjectArea: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    /// The chat that leads the area.
    public var leadChatId: String? = nil
    /// How many of the project's chats carry it.
    public let chats: Int
}

public struct ProjectChat: Codable, Equatable, Identifiable, Sendable {
    public let chatId: String
    public var areaId: String? = nil
    public let addedAt: Double
    /// The name the server keeps for the chat (from a spawn or an app's chat list, migration 0124), or else the title
    /// its last question carried; the app's own list knows better.
    public var title: String? = nil
    /// How it came in: an agent asked to ("agent:<chat>"), or the agent that started it ("started-by:<chat>"); nil for a person.
    public var addedBy: String? = nil
    public var id: String { chatId }
    /// The chat whose agent started this one, when it joined that way.
    public var startedBy: String? {
        guard let addedBy, addedBy.hasPrefix("started-by:") else { return nil }
        return String(addedBy.dropFirst("started-by:".count))
    }
}

/// An agent one of the project's chats started outside it, and the reason that chat's agent gave (projects.ts
/// `joinStartedAgent`; Peter, 24 November 2026: never quietly).
public struct ProjectOutsideStart: Codable, Equatable, Identifiable, Sendable {
    public let chatId: String
    public let parentChatId: String
    public let reason: String
    public let at: Double
    /// The names the chat and its starter go by, as the server keeps them (migration 0124), for a list that does not
    /// hold them.
    public var title: String? = nil
    public var parentTitle: String? = nil
    public var id: String { chatId }
}

/// One of a project's people (D13 in Projects, Peter, 25 November 2026: "Team and members"): its owner, or a member of
/// the team it belongs to, who reads its records and artefacts (D4).
public struct ProjectPerson: Codable, Equatable, Identifiable, Sendable {
    public let userId: String
    public let name: String
    /// "owner" or "member".
    public let role: String
    /// A member's part in the team: "owner", "admin" or "member".
    public var teamRole: String? = nil
    public var id: String { userId }

    /// What the People section says of them.
    public var roleLabel: String {
        if role == "owner" { return "Owner" }
        switch teamRole {
        case "owner": return "Team owner"
        case "admin": return "Team admin"
        default: return "Team member"
        }
    }
}

/// A team this account is in, for choosing a project's (GET /v1/my-teams).
public struct ProjectTeamChoice: Decodable, Equatable, Identifiable, Sendable {
    public let teamId: String
    public let teamName: String
    public var id: String { teamId }
}

public struct ProjectDefinition: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public var goal: String? = nil
    /// The person's own words, kept as they were said.
    public var words: String? = nil
    /// What done means.
    public var doneWhen: String? = nil
    /// Standing rules: what agents may do without asking.
    public let rules: [String]
    /// Every agent a project chat starts joins it, with no opting out (nil from a server before 24 November 2026).
    public var keepsStartedAgents: Bool? = nil
    /// The chat that coordinates it (D12 in Projects, Peter, 25 November 2026: "Start Coordinator"), and the name the
    /// server keeps for it.
    public var coordinatorChatId: String? = nil
    public var coordinatorTitle: String? = nil
    /// The team it belongs to (D13), whose members read it.
    public var teamId: String? = nil
    public var teamName: String? = nil
    /// The reader's part: "owner", or "member" of its team (nil from an older server: the owner).
    public var role: String? = nil
    /// Its owner, then its team's members.
    public var people: [ProjectPerson]? = nil
    /// Its picture: the SF Symbol its owner chose, or the artefact chosen as its lead (neither: its newest artefact).
    public var icon: String? = nil
    public var leadArtefactId: String? = nil
    public let createdAt: Double
    public let updatedAt: Double
    public let areas: [ProjectArea]
    public let chats: [ProjectChat]
    /// The newest agents its chats started outside it, with the reasons.
    public var outsideStarts: [ProjectOutsideStart]? = nil
    public let decisions: Int
    public let questions: Int
    public var bugs: Int? = nil

    /// Read as a member of its team: its owner alone changes it.
    public var isMember: Bool { role == "member" }
}

/// A chat a chat started, by the id the server keeps it under, with its starter's: what a joining chat brings (D9 in
/// Projects).
public struct ProjectFamilyMember: Encodable, Equatable, Sendable {
    public let chatId: String
    public let parentChatId: String
    /// The name it goes by in this device's chat list, kept by the server for devices whose lists do not hold it.
    public let title: String?

    public init(chatId: String, parentChatId: String, title: String? = nil) {
        self.chatId = chatId
        self.parentChatId = parentChatId
        self.title = title
    }
}

/// A chat's name as this device's chat list gives it, for the server to keep (migration 0124).
public struct ProjectChatName: Encodable, Equatable, Sendable {
    public let chatId: String
    public let title: String

    public init(chatId: String, title: String) {
        self.chatId = chatId
        self.title = title
    }
}

/// One of this account's artefacts, to link to a project by hand (GET /v1/artefacts).
public struct ProjectArtefactChoice: Decodable, Equatable, Identifiable, Sendable {
    public struct Access: Decodable, Equatable, Sendable { public var manage: Bool? = nil }
    public let id: String
    public let title: String
    public var access: Access? = nil
    /// The account manages it, so it can be linked.
    public var canLink: Bool { access?.manage == true }
}

/// The project and area a chat is in.
public struct ChatProjectRef: Codable, Equatable, Sendable {
    public struct Named: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
    }
    public var project: Named? = nil
    public var area: Named? = nil
}

/// A change to a project's name or brief; a field left nil is kept, an empty one cleared.
public struct ProjectPatch: Encodable, Equatable, Sendable {
    public var name: String? = nil
    public var goal: String? = nil
    public var words: String? = nil
    public var doneWhen: String? = nil
    public var rules: [String]? = nil
    public var keepsStartedAgents: Bool? = nil
    /// The team it belongs to (D13): one of the owner's, or "" for none.
    public var teamId: String? = nil
    /// Its picture: an SF Symbol's name, or one of its artefacts as its lead, never both; "" for both goes back to its
    /// newest artefact.
    public var icon: String? = nil
    public var leadArtefactId: String? = nil
    public init(name: String? = nil, goal: String? = nil, words: String? = nil, doneWhen: String? = nil, rules: [String]? = nil,
                keepsStartedAgents: Bool? = nil, teamId: String? = nil, icon: String? = nil, leadArtefactId: String? = nil) {
        self.name = name
        self.goal = goal
        self.words = words
        self.doneWhen = doneWhen
        self.rules = rules
        self.keepsStartedAgents = keepsStartedAgents
        self.teamId = teamId
        self.icon = icon
        self.leadArtefactId = leadArtefactId
    }
}

extension PendingQuestionStore {
    /// A project's definition; nil when it could not be read.
    public func projectDefinition(_ projectId: String) async -> ProjectDefinition? {
        guard let token = historyToken() else { return nil }
        guard let (status, data) = await Self.projectsCall("projects/\(Self.pathPart(projectId))", token: token), status == 200 else { return nil }
        return Self.decodeDefinitionReply(data)?.project
    }

    /// Make a project, on purpose (the plan's decision 5): a name and its goal.
    public func makeProject(name: String, goal: String?) async -> Result<ProjectSummary, ProjectRequestError> {
        struct Body: Encodable, Sendable { let name: String; let goal: String? }
        let reply = await send("projects", method: "POST", body: Body(name: name, goal: goal))
        return reply.flatMap { data in
            Self.decodeMadeReply(data).map { .success($0.project) } ?? .failure(Self.unreadable)
        }
    }

    public func updateProject(_ projectId: String, _ patch: ProjectPatch) async -> Result<ProjectDefinition, ProjectRequestError> {
        let reply = await send("projects/\(Self.pathPart(projectId))", method: "PATCH", body: patch)
        return reply.flatMap { data in
            Self.decodeDefinitionReply(data).map { .success($0.project) } ?? .failure(Self.unreadable)
        }
    }

    public func addArea(_ projectId: String, name: String, leadChatId: String?) async -> Result<Void, ProjectRequestError> {
        struct Body: Encodable, Sendable { let name: String; let leadChatId: String? }
        return await send("projects/\(Self.pathPart(projectId))/areas", method: "POST", body: Body(name: name, leadChatId: leadChatId)).map { _ in () }
    }

    /// Rename an area or change its lead chat ("" clears the lead).
    public func updateArea(_ projectId: String, areaId: String, name: String?, leadChatId: String?) async -> Result<Void, ProjectRequestError> {
        struct Body: Encodable, Sendable { let name: String?; let leadChatId: String? }
        return await send("projects/\(Self.pathPart(projectId))/areas/\(Self.pathPart(areaId))", method: "PATCH",
                          body: Body(name: name, leadChatId: leadChatId)).map { _ in () }
    }

    public func removeArea(_ projectId: String, areaId: String) async -> Result<Void, ProjectRequestError> {
        await send("projects/\(Self.pathPart(projectId))/areas/\(Self.pathPart(areaId))", method: "DELETE", body: nil as String?).map { _ in () }
    }

    /// Put a chat in a project, with one of its areas or none. A chat is in one project at a time.
    public func addChat(_ chatId: String, to projectId: String, areaId: String?,
                        family: [ProjectFamilyMember] = [], title: String? = nil) async -> Result<Void, ProjectRequestError> {
        struct Body: Encodable, Sendable {
            let chatId: String; let areaId: String?; let family: [ProjectFamilyMember]?; let title: String?
        }
        let body = Body(chatId: chatId, areaId: areaId, family: family.isEmpty ? nil : family, title: title)
        return await send("projects/\(Self.pathPart(projectId))/chats", method: "POST", body: body).map { _ in () }
    }

    /// Bring the chats a chat already in the project started, and theirs, into it (D9 in Projects, Peter, 24 November
    /// 2026: "Family joins with it"), leaving its own place as it is. Answers how many joined, or nil when it failed.
    public func bringFamily(of chatId: String, in projectId: String, family: [ProjectFamilyMember],
                            title: String? = nil) async -> Int? {
        struct Body: Encodable, Sendable { let family: [ProjectFamilyMember]; let title: String? }
        struct Reply: Decodable, Sendable { let familyJoined: Int }
        let path = "projects/\(Self.pathPart(projectId))/chats/\(Self.pathPart(chatId))/family"
        guard case .success(let data) = await send(path, method: "POST", body: Body(family: family, title: title)) else { return nil }
        return await Task.detached(priority: .utility) { try? JSONDecoder().decode(Reply.self, from: data) }.value?.familyJoined
    }

    /// The names this device's chat list gives a project's chats, kept by the server for devices whose lists do not hold
    /// them (Peter, 25 November 2026: "What is going on here, 'a chat'"). Answers how many it kept, or nil when it failed.
    public func nameChats(_ names: [ProjectChatName], in projectId: String) async -> Int? {
        struct Body: Encodable, Sendable { let names: [ProjectChatName] }
        struct Reply: Decodable, Sendable { let named: Int }
        guard !names.isEmpty else { return 0 }
        guard case .success(let data) = await send("projects/\(Self.pathPart(projectId))/names", method: "POST",
                                                   body: Body(names: names)) else { return nil }
        return await Task.detached(priority: .utility) { try? JSONDecoder().decode(Reply.self, from: data) }.value?.named
    }

    /// Name a chat the project's coordinator (D12): one this app has just started for it. It joins the project, and one
    /// named before stays a chat of it.
    public func setCoordinator(_ chatId: String, title: String?, in projectId: String) async -> Result<Void, ProjectRequestError> {
        struct Body: Encodable, Sendable { let chatId: String; let title: String? }
        return await send("projects/\(Self.pathPart(projectId))/coordinator", method: "POST",
                          body: Body(chatId: chatId, title: title)).map { _ in () }
    }

    /// The questions filed under a project, as this account reads them (D13: a member of its team reads its owner's),
    /// a page at a time; nil when they could not be read.
    public func projectQuestions(_ projectId: String, filter: QuestionHistoryFilter, before: Double? = nil) async -> QuestionHistoryPage? {
        guard let token = historyToken() else { return nil }
        var query: [URLQueryItem] = []
        if let state = filter.state { query.append(URLQueryItem(name: "state", value: state)) }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty { query.append(URLQueryItem(name: "q", value: String(search.prefix(200)))) }
        if let before { query.append(URLQueryItem(name: "before", value: String(Int64(before)))) }
        guard let (status, data) = await Self.projectsCall("projects/\(Self.pathPart(projectId))/questions", query: query, token: token),
              status == 200 else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.decodeQuestionHistory(data) }.value
    }

    /// The teams this account is in, for choosing a project's (D13); nil when they could not be read.
    public func myTeams() async -> [ProjectTeamChoice]? {
        guard let token = historyToken() else { return nil }
        guard let (status, data) = await Self.projectsCall("my-teams", token: token), status == 200 else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.decodeMyTeams(data) }.value
    }

    /// Link an artefact to a project by hand (Peter, 25 November 2026: "How do I link an artefact"): one this account
    /// manages, whoever made it and whenever. It leaves any other project it was in.
    public func linkArtefact(_ artefactId: String, to projectId: String) async -> Result<Void, ProjectRequestError> {
        struct Body: Encodable, Sendable { let artefactId: String }
        return await send("projects/\(Self.pathPart(projectId))/artefacts", method: "POST", body: Body(artefactId: artefactId)).map { _ in () }
    }

    /// Take an artefact out of a project: it is in none until it is linked again.
    public func unlinkArtefact(_ artefactId: String, from projectId: String) async -> Result<Void, ProjectRequestError> {
        await send("projects/\(Self.pathPart(projectId))/artefacts/\(Self.pathPart(artefactId))", method: "DELETE",
                   body: nil as String?).map { _ in () }
    }

    /// The project an artefact is in; nil when it could not be read.
    public func artefactProject(_ artefactId: String) async -> ChatProjectRef? {
        guard let token = historyToken() else { return nil }
        guard let (status, data) = await Self.projectsCall("projects/for-artefact/\(Self.pathPart(artefactId))", token: token),
              status == 200 else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.decodeChatProject(data) }.value
    }

    /// The artefacts this account manages, newest first, to link one to a project; nil when they could not be read.
    public func linkableArtefacts(search: String = "") async -> [ProjectArtefactChoice]? {
        guard let token = historyToken() else { return nil }
        var query = [URLQueryItem(name: "offset", value: "0")]
        let wanted = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wanted.isEmpty { query.append(URLQueryItem(name: "search", value: String(wanted.prefix(200)))) }
        guard let (status, data) = await Self.projectsCall("artefacts", query: query, token: token), status == 200 else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.decodeLinkableArtefacts(data) }.value
    }

    /// Scaffold a live cms/v1 Triage Board from this project's active bugs, open calls, observations, and builds.
    public func createProjectTriageBoard(_ projectId: String, title: String? = nil) async -> Result<String, ProjectRequestError> {
        struct Body: Encodable, Sendable { let title: String? }
        switch await send("projects/\(Self.pathPart(projectId))/triage-board", method: "POST", body: Body(title: title)) {
        case .failure(let error):
            return .failure(error)
        case .success(let data):
            let id = await Task.detached(priority: .userInitiated) { Self.decodeTriageBoardId(data) }.value
            if let id, !id.isEmpty { return .success(id) }
            return .failure(Self.unreadable)
        }
    }

    /// Take a chat out of its project; its questions keep the project they were filed under.
    public func removeChat(_ chatId: String, from projectId: String) async -> Result<Void, ProjectRequestError> {
        await send("projects/\(Self.pathPart(projectId))/chats/\(Self.pathPart(chatId))", method: "DELETE", body: nil as String?).map { _ in () }
    }

    /// The project and area a chat is in; nil when it could not be read.
    public func chatProject(_ chatId: String) async -> ChatProjectRef? {
        guard let token = historyToken() else { return nil }
        guard let (status, data) = await Self.projectsCall("projects/for-chat/\(Self.pathPart(chatId))", token: token), status == 200 else { return nil }
        return Self.decodeChatProject(data)
    }

    private func send<Body: Encodable & Sendable>(_ path: String, method: String, body: Body?) async -> Result<Data, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to change projects.")) }
        guard let (status, data) = await Self.projectsSend(path, method: method, body: body, token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if status == 200 { return .success(data) }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "That could not be saved. Try again."))
    }

    private static let unreadable = ProjectRequestError(message: "The reply could not be read. Try again.")

    nonisolated static func pathPart(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? value
    }

    /// Encodes the body away from the main thread, then calls.
    nonisolated static func projectsSend<Body: Encodable & Sendable>(_ path: String, method: String, body: Body?,
                                                                     token: String) async -> (Int, Data)? {
        let data = body.flatMap { try? JSONEncoder().encode($0) }
        return await projectsCall(path, method: method, body: data, token: token)
    }

    struct DefinitionReply: Decodable { let project: ProjectDefinition }
    struct MadeReply: Decodable { let project: ProjectSummary }

    nonisolated static func decodeDefinitionReply(_ data: Data) -> DefinitionReply? {
        try? JSONDecoder().decode(DefinitionReply.self, from: data)
    }

    nonisolated static func decodeMadeReply(_ data: Data) -> MadeReply? {
        try? JSONDecoder().decode(MadeReply.self, from: data)
    }

    nonisolated static func decodeChatProject(_ data: Data) -> ChatProjectRef? {
        try? JSONDecoder().decode(ChatProjectRef.self, from: data)
    }

    struct MyTeamsReply: Decodable { let memberships: [ProjectTeamChoice] }
    struct ArtefactsReply: Decodable { let artefacts: [ProjectArtefactChoice] }
    struct TriageBoardReply: Decodable {
        struct CreatedArtefact: Decodable { let id: String }
        let artefact: CreatedArtefact
    }

    nonisolated static func decodeTriageBoardId(_ data: Data) -> String? {
        (try? JSONDecoder().decode(TriageBoardReply.self, from: data))?.artefact.id
    }

    /// The artefacts in a page of the account's list that it manages.
    nonisolated static func decodeLinkableArtefacts(_ data: Data) -> [ProjectArtefactChoice]? {
        (try? JSONDecoder().decode(ArtefactsReply.self, from: data))?.artefacts.filter(\.canLink)
    }

    nonisolated static func decodeMyTeams(_ data: Data) -> [ProjectTeamChoice]? {
        (try? JSONDecoder().decode(MyTeamsReply.self, from: data))?.memberships
    }
}
