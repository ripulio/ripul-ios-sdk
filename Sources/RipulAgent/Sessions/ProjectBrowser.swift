#if os(iOS)
import SwiftUI
import UIKit

/// Shared project picture request & modal picker sheet used by the CMS-backed
/// Projects hub and Project Page (`RipulCmsProjectsView.swift`).

/// What a project's picture asks the host to draw: one of its artefacts' pictures, as the Artefacts screen draws it.
public struct ProjectPictureRequest: Hashable, Sendable {
    public let artefactId: String
    /// The revision its picture is taken of.
    public let revision: Int
    public let runtime: String?
    /// For a large card or a project's page: a sharper picture.
    public let large: Bool
}

// MARK: - Choosing a project's picture

/// A project's picture, chosen by its owner (Peter, 26 November 2026): its newest artefact, which it starts with, one of
/// its artefacts as its lead, or an SF Symbol, found by a search that also takes any symbol by its name.
@available(iOS 26.0, *)
package struct ProjectPictureSheet: View {
    package let project: ProjectSummary
    package let source: ProjectChatsSource?
    /// Whether the picture changed.
    let done: (Bool) -> Void
    @State private var artefacts: [ProjectRecord]?
    /// The offered symbols this system draws.
    @State private var symbols: [String] = []
    @State private var search = ""
    @State private var saving = false
    @State private var problem: String?

    /// The artefact its owner chose as its lead, if any.
    private var lead: String? { project.icon == nil && project.picture?.chosen == true ? project.picture?.artefactId : nil }

    package var body: some View {
        NavigationStack {
            List {
                artefactSection
                symbolSection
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
            .searchable(text: $search, prompt: "Search symbols")
            .navigationTitle("Picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { done(false) }
                        .uiKitIdentifier("ProjectPicture.cancel")
                }
            }
            .task {
                async let read = PendingQuestionStore.shared.projectArtefacts(project.id)
                async let drawn = Task.detached(priority: .userInitiated) {
                    ProjectSymbols.all.filter { UIImage(systemName: $0) != nil }
                }.value
                let (records, offered) = await (read, drawn)
                symbols = offered
                artefacts = (records?.artefacts ?? []).filter { !($0.detail?["runtime"] ?? "").hasPrefix("browser-extension") }
            }
        }
        .uiKitIdentifier("ProjectPicture")
    }

    private var artefactSection: some View {
        Section {
            choice(title: "Newest Artefact", line: "Follows the project's newest artefact.", chosen: project.icon == nil && lead == nil,
                   identifier: "ProjectPicture.newest") {
                save(ProjectPatch(icon: "", leadArtefactId: ""))
            } picture: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.ripulIcon(size: 20))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.tint.opacity(0.14))
            }
            if let artefacts {
                ForEach(artefacts, id: \.id) { record in
                    choice(title: record.title, line: nil, chosen: lead == record.id, identifier: "ProjectPicture.artefact") {
                        save(ProjectPatch(leadArtefactId: record.id))
                    } picture: {
                        if let draw = source?.picture {
                            draw(ProjectPictureRequest(artefactId: record.id, revision: record.detail?["revision"].flatMap(Int.init) ?? 1,
                                                       runtime: record.detail?["runtime"], large: false))
                        } else {
                            Image(systemName: "square.stack.3d.up")
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        } header: {
            RipulSectionHeader { Text("Artefact") }
        } footer: {
            RipulSectionFooter { Text("Its picture is the top of the artefact's page, as the Artefacts screen shows it.") }
        }
        .ripulThemedListRows()
    }

    private var symbolSection: some View {
        let shown = ProjectSymbols.matching(search, in: symbols) { UIImage(systemName: $0) != nil }
        return Section {
            if shown.isEmpty, !symbols.isEmpty {
                Text("No symbol matches. Type a symbol's own name, such as “hammer.fill”.")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                ForEach(shown, id: \.self) { name in
                    Button { save(ProjectPatch(icon: name)) } label: { symbolTile(name, chosen: project.icon == name) }
                        .buttonStyle(.plain)
                        .disabled(saving)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(project.icon == name ? .isSelected : [])
                        .uiKitIdentifier("ProjectPicture.symbol")
                }
            }
            .padding(.vertical, 6)
        } header: {
            RipulSectionHeader { Text("Symbol") }
        }
        .ripulThemedListRows()
    }

    @ViewBuilder
    private func symbolTile(_ name: String, chosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if chosen {
            Image(systemName: name)
                .font(.ripulIcon(size: 22))
                .foregroundStyle(.tint)
                .frame(width: 52, height: 52)
                .background(.tint.opacity(0.22), in: shape)
                .overlay { shape.strokeBorder(.tint, lineWidth: 2) }
        } else {
            Image(systemName: name)
                .font(.ripulIcon(size: 22))
                .foregroundStyle(.ripul(.text))
                .frame(width: 52, height: 52)
                .background(.ripul(.surfaceSunken), in: shape)
        }
    }

    private func choice<Picture: View>(title: String, line: String?, chosen: Bool, identifier: String, action: @escaping () -> Void,
                                       @ViewBuilder picture: () -> Picture) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                picture()
                    .frame(width: 44, height: 44)
                    // scroll-ok: single 44pt sheet choice thumbnail
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.ripul(.body))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(1)
                    if let line {
                        Text(line)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
                Spacer(minLength: 0)
                if chosen {
                    Image(systemName: "checkmark")
                        .font(.ripulIcon(.body, weight: .semibold))
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(saving)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .uiKitIdentifier(identifier)
    }

    private func save(_ patch: ProjectPatch) {
        guard !saving else { return }
        saving = true
        Task {
            let result = await PendingQuestionStore.shared.updateProject(project.id, patch)
            saving = false
            switch result {
            case .success:
                done(true)
            case .failure(let error):
                problem = error.message
            }
        }
    }

    package init(project: ProjectSummary, source: ProjectChatsSource?, done: @escaping (Bool) -> Void) {
        self.project = project
        self.source = source
        self.done = done
    }
}
#endif
