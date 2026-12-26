import SwiftUI

/// Picks the destination chat (or top level) that one or more chats are moved to.
///
/// Any chat can hold others: one used as a container for a piece of work has
/// its notes and tags like any chat, and the chats moved into it move, fold
/// and archive with it as the chats an agent started do.
@available(iOS 26.0, macOS 26.0, *)
package struct PutUnderSheet: View {
    let sessions: [UnifiedSession]
    /// The chats the selection can move into: none of the chats being moved,
    /// and nothing that is under any of them.
    let candidates: [UnifiedSession]
    /// Offered when at least one chat being moved currently sits under another,
    /// so single and bulk Move To can also move chats back out to top level.
    var onMoveToTopLevel: (() -> Void)? = nil
    let onPick: (UnifiedSession) -> Void

    package init(
        sessions: [UnifiedSession],
        candidates: [UnifiedSession],
        onMoveToTopLevel: (() -> Void)? = nil,
        onPick: @escaping (UnifiedSession) -> Void
    ) {
        self.sessions = sessions
        self.candidates = candidates
        self.onMoveToTopLevel = onMoveToTopLevel
        self.onPick = onPick
    }

    init(
        session: UnifiedSession,
        candidates: [UnifiedSession],
        onMoveToTopLevel: (() -> Void)? = nil,
        onPick: @escaping (UnifiedSession) -> Void
    ) {
        self.init(sessions: [session], candidates: candidates, onMoveToTopLevel: onMoveToTopLevel, onPick: onPick)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var matching: [UnifiedSession] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return candidates }
        return candidates.filter {
            $0.title.lowercased().contains(query) || ($0.projectName?.lowercased().contains(query) ?? false)
        }
    }

    private var showsTopLevel: Bool {
        guard onMoveToTopLevel != nil else { return false }
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty || "top level".contains(query)
    }

    private var headerTitle: String {
        if sessions.count == 1, let only = sessions.first {
            return "Move “\(only.title)” to"
        }
        return "Move \(sessions.count) sessions to"
    }

    private var emptyMessage: String {
        if candidates.isEmpty {
            return sessions.count == 1
                ? "There is no other chat to move it to."
                : "There is no other chat to move them to."
        }
        return "No chat matches “\(searchText)”."
    }

    /// Where a chat is, to tell two of the same name apart: its Mac and its folder.
    private func detail(_ chat: UnifiedSession) -> String {
        [chat.machineName, chat.projectName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    package var body: some View {
        NavigationStack {
            List {
                if showsTopLevel, let onMoveToTopLevel {
                    Section {
                        Button {
                            onMoveToTopLevel()
                            dismiss()
                        } label: {
                            Label("Top Level", systemImage: "arrow.up.left")
                                .font(.ripul(.body))
                                .foregroundStyle(.ripul(.text))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("PutUnderSheet.topLevel")
                    }.ripulThemedListRows()
                }
                Section {
                    ForEach(matching) { chat in
                        Button {
                            onPick(chat)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chat.title)
                                    .font(.ripul(.body))
                                    .foregroundStyle(.ripul(.text))
                                    .lineLimit(1)
                                    .uiKitIdentifier("PutUnderSheet.chat.title")
                                let where_ = detail(chat)
                                if !where_.isEmpty {
                                    Text(where_)
                                        .font(.ripul(.caption))
                                        .foregroundStyle(.ripul(.textSecondary))
                                        .lineLimit(1)
                                        .uiKitIdentifier("PutUnderSheet.chat.detail")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("PutUnderSheet.chat")
                    }
                } header: {
                    Text(headerTitle)
                        .uiKitIdentifier("PutUnderSheet.header")
                } footer: {
                    if matching.isEmpty && !showsTopLevel {
                        Text(emptyMessage)
                            .uiKitIdentifier("PutUnderSheet.empty")
                    }
                }.ripulThemedListRows()
            }.ripulThemedList()
            .searchable(text: $searchText, prompt: "Search chats")
            .navigationTitle("Move To")
            .toolbar { ScreenHelpToolbar(key: "agent") }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .uiKitIdentifier("PutUnderSheet.cancel")
                }
            }
        }
        .uiKitIdentifier("PutUnderSheet")
    }
}
