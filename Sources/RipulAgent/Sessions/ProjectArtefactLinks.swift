#if os(iOS)
import SwiftUI

/// Linking an artefact to a project by hand (Peter, 25 November 2026: "How do I link an artefact", then "Build it"). An
/// artefact joins a project by itself when an agent in one of its chats makes or copies it; these link any artefact the
/// person manages, older ones included: from its page, choose its project; from a project's Progress tab, add one. An
/// artefact is in one project at a time, and Take Out leaves it in none.

/// An artefact's project, chosen from its page: the person's own projects, the one it is in ticked, and Take Out.
public struct ArtefactProjectSheet: View {
    let artefactId: String
    let title: String
    let done: () -> Void
    @State private var projects: [ProjectSummary]?
    @State private var current: ChatProjectRef.Named?
    @State private var failed = false
    @State private var working = false
    @State private var problem: String?

    public init(artefactId: String, title: String, done: @escaping () -> Void) {
        self.artefactId = artefactId
        self.title = title
        self.done = done
    }

    public var body: some View {
        NavigationStack {
            List {
                if let projects {
                    Section {
                        if projects.isEmpty {
                            Text("No projects yet. Make one on the Projects screen.")
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        ForEach(projects) { project in
                            Button { Task { await link(project) } } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name)
                                            .font(.ripul(.body))
                                            .foregroundStyle(.ripul(.text))
                                        if let goal = project.goal {
                                            Text(goal)
                                                .font(.ripul(.caption))
                                                .foregroundStyle(.ripul(.textSecondary))
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    if project.id == current?.id {
                                        Image(systemName: "checkmark")
                                            .font(.ripulIcon(.body, weight: .semibold))
                                            .foregroundStyle(.tint)
                                            .accessibilityLabel("In this project")
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(working)
                            .uiKitIdentifier("ArtefactProject.project")
                        }
                    } header: {
                        RipulSectionHeader { Text("Projects") }
                    } footer: {
                        RipulSectionFooter { Text("It shows in the project's Progress. An artefact is in one project at a time: choosing another moves it.") }
                    }
                    .ripulThemedListRows()
                    if let current {
                        Section {
                            Button(role: .destructive) { Task { await takeOut(current) } } label: {
                                Label("Take Out of \(current.name)", systemImage: "minus.circle")
                            }
                            .disabled(working)
                            .uiKitIdentifier("ArtefactProject.takeOut")
                        }
                        .ripulThemedListRows()
                    }
                } else if failed {
                    Section {
                        Label("Your projects could not be read.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                        Button("Try Again") { Task { await load() } }
                    }
                    .ripulThemedListRows()
                } else {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                        .ripulThemedListRows()
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done)
                        .uiKitIdentifier("ArtefactProject.done")
                }
            }
            .task { await load() }
        }
        .uiKitIdentifier("ArtefactProject")
    }

    private func load() async {
        async let read = PendingQuestionStore.shared.projects()
        async let place = PendingQuestionStore.shared.artefactProject(artefactId)
        let (list, ref) = await (read, place)
        guard let list else { failed = projects == nil; return }
        failed = false
        // Only the person's own: a team's project someone else owns is read, not added to.
        projects = list.filter { !$0.isMember }
        current = ref?.project
    }

    private func link(_ project: ProjectSummary) async {
        guard project.id != current?.id, !working else { return }
        working = true
        defer { working = false }
        switch await PendingQuestionStore.shared.linkArtefact(artefactId, to: project.id) {
        case .success:
            problem = nil
            current = ChatProjectRef.Named(id: project.id, name: project.name)
        case .failure(let error):
            problem = error.message
        }
    }

    private func takeOut(_ project: ChatProjectRef.Named) async {
        guard !working else { return }
        working = true
        defer { working = false }
        switch await PendingQuestionStore.shared.unlinkArtefact(artefactId, from: project.id) {
        case .success:
            problem = nil
            current = nil
        case .failure(let error):
            problem = error.message
        }
    }
}

/// One of the person's artefacts added to a project, from its Progress tab: the ones they manage, newest first, found
/// by a search. One in another project moves here.
package struct AddArtefactSheet: View {
    package let projectId: String
    /// The artefacts already listed in the project.
    package let inProject: Set<String>
    /// Whether one was added.
    let done: (Bool) -> Void
    @State private var artefacts: [ProjectArtefactChoice]?
    @State private var search = ""
    @State private var failed = false
    @State private var adding: String?
    @State private var problem: String?

    package var body: some View {
        NavigationStack {
            List {
                if let artefacts {
                    Section {
                        if artefacts.isEmpty {
                            Text(search.isEmpty ? "You have no artefacts to add." : "No artefact of yours matches.")
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        ForEach(artefacts) { artefact in
                            let already = inProject.contains(artefact.id)
                            Button { Task { await add(artefact) } } label: {
                                HStack(spacing: 10) {
                                    Label(artefact.title, systemImage: "square.stack.3d.up")
                                        .font(.ripul(.body))
                                        .foregroundStyle(.ripul(.text))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if adding == artefact.id {
                                        ProgressView()
                                    } else if already {
                                        Text("In this project")
                                            .font(.ripul(.caption))
                                            .foregroundStyle(.ripul(.textSecondary))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(already || adding != nil)
                            .uiKitIdentifier("AddArtefact.artefact")
                        }
                    } footer: {
                        RipulSectionFooter { Text("An artefact is in one project at a time: one in another project moves here.") }
                    }
                    .ripulThemedListRows()
                } else if failed {
                    Section {
                        Label("Your artefacts could not be read.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                        Button("Try Again") { Task { await load() } }
                    }
                    .ripulThemedListRows()
                } else {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                        .ripulThemedListRows()
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .searchable(text: $search, prompt: "Search your artefacts")
            .navigationTitle("Add Artefact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { done(false) }
                        .uiKitIdentifier("AddArtefact.cancel")
                }
            }
            // Read when it opens, and again as the search settles: a search read once typing pauses.
            .task(id: search) {
                if !search.isEmpty {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                }
                await load()
            }
        }
        .uiKitIdentifier("AddArtefact")
    }

    private func load() async {
        guard let read = await PendingQuestionStore.shared.linkableArtefacts(search: search) else { failed = artefacts == nil; return }
        failed = false
        if read != artefacts { artefacts = read }
    }

    private func add(_ artefact: ProjectArtefactChoice) async {
        guard adding == nil else { return }
        adding = artefact.id
        defer { adding = nil }
        switch await PendingQuestionStore.shared.linkArtefact(artefact.id, to: projectId) {
        case .success:
            problem = nil
            done(true)
        case .failure(let error):
            problem = error.message
        }
    }

    package init(projectId: String, inProject: Set<String>, done: @escaping (Bool) -> Void) {
        self.projectId = projectId
        self.inProject = inProject
        self.done = done
    }
}
#endif
