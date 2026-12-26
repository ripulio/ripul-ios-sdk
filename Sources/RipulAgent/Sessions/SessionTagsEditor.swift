import SwiftUI

/// Add / remove tags for a session. Presented as a sheet from the session-row
/// context menu. Hands the final, normalized tag list back via `onSave`, which
/// persists it through `AgentBridge.setSessionTags`.
@available(iOS 26.0, macOS 26.0, *)
public struct SessionTagsEditor: View {
    let session: UnifiedSession
    /// Tags the user has used before, most-recent first — offered as a picker.
    let suggestions: [String]
    let onSave: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tags: [String]
    @State private var draft: String = ""
    @FocusState private var inputFocused: Bool

    /// Mirror the server-side limits so we never send over-cap data.
    private let maxTags = 20
    private let maxTagLength = 40
    /// Cap the picker so it never floods the sheet.
    private let maxSuggestions = 12

    /// Machine-written plan link tags: never shown as chips, never deletable
    /// here, and re-attached FIRST on save so the tag cap drops a user label
    /// rather than silently unlinking the session's plan.
    private let hiddenTags: [String]

    public init(session: UnifiedSession, suggestions: [String] = [], onSave: @escaping ([String]) -> Void) {
        self.session = session
        self.suggestions = suggestions
        self.onSave = onSave
        self.hiddenTags = session.tags.filter { SessionTagVisibility.isInternal($0) }
        _tags = State(initialValue: SessionTagVisibility.userTags(session.tags))
    }

    private var atLimit: Bool { tags.count + hiddenTags.count >= maxTags }

    private var canAdd: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !atLimit
    }

    /// Recent tags not already on this session, filtered by the current draft.
    private var filteredSuggestions: [String] {
        let existing = Set(tags.map { $0.lowercased() })
        let query = draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return suggestions
            .filter { tag in
                !existing.contains(tag.lowercased())
                    && (query.isEmpty || tag.lowercased().contains(query))
            }
            .prefix(maxSuggestions)
            .map { $0 }
    }

    /// Append a tag chosen from the picker (deduped, respecting the cap).
    private func addSuggested(_ tag: String) {
        guard !atLimit else { return }
        if !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            tags.append(tag)
        }
        draft = ""
    }

    /// Trim, cap length, dedupe case-insensitively, then append.
    private func commitDraft() {
        let trimmed = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTagLength))
        draft = ""
        guard !trimmed.isEmpty, !atLimit else { return }
        if !tags.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            tags.append(trimmed)
        }
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Tags") {
                    if tags.isEmpty {
                        Text("No tags yet.")
                            .foregroundStyle(.ripul(.textSecondary))
                            .uiKitIdentifier("SessionTagsEditor.empty")
                    } else {
                        ForEach(tags, id: \.self) { tag in
                            HStack {
                                TagLozenge(text: tag)
                                Spacer()
                            }
                            .uiKitIdentifier("SessionTagsEditor.tagRow")
                        }
                        .onDelete { offsets in tags.remove(atOffsets: offsets) }
                    }
                }.ripulThemedListRows()

                Section {
                    HStack(spacing: 8) {
                        TextField("Add a tag", text: $draft)
                            .focused($inputFocused)
                            .submitLabel(.done)
                            .onSubmit { commitDraft() }
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .uiKitIdentifier("SessionTagsEditor.input")
                        Button {
                            commitDraft()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.ripulIcon(.title3))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(canAdd ? Color.accentColor : Color.ripul(.textSecondary))
                        .disabled(!canAdd)
                        .uiKitIdentifier("SessionTagsEditor.addButton")
                    }
                } footer: { RipulSectionFooter {
                    if atLimit {
                        Text("Tag limit reached (\(maxTags)).")
                    } else {
                        Text(session.title)
                            .lineLimit(1)
                    }
                } }.ripulThemedListRows()

                if !filteredSuggestions.isEmpty {
                    Section(themed: "Recent Tags") {
                        ForEach(filteredSuggestions, id: \.self) { tag in
                            Button {
                                addSuggested(tag)
                            } label: {
                                HStack {
                                    TagLozenge(text: tag)
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .uiKitIdentifier("SessionTagsEditor.suggestionRow")
                        }
                    }.ripulThemedListRows()
                }
            }.ripulThemedList()
            .navigationTitle("Tags")
            .toolbar { ScreenHelpToolbar(key: "agent") }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .uiKitIdentifier("SessionTagsEditor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        commitDraft()
                        onSave(hiddenTags + tags)
                    }
                    .uiKitIdentifier("SessionTagsEditor.save")
                }
            }
        }
        .ripulSheet(.page, detents: [.medium, .large])
        .onAppear { inputFocused = true }
    }
}

/// Add tags to several sessions at once, or take a tag off all of them.
///
/// The chips start as the tags every selected session already has. A tag added
/// here is added to every session; a common tag removed here is removed from
/// every session. Tags only some of the sessions have are left alone.
@available(iOS 26.0, macOS 26.0, *)
package struct BatchSessionTagsEditor: View {
    let sessions: [UnifiedSession]
    /// Tags the user has used before, most-recent first — offered as a picker.
    let suggestions: [String]
    /// `(added, removed)` — the caller merges these into each session's own tags.
    let onSave: (_ added: [String], _ removed: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tags: [String]
    @State private var draft: String = ""
    @FocusState private var inputFocused: Bool

    /// Mirror the server-side limits so we never send over-cap data.
    private let maxTags = 20
    private let maxTagLength = 40
    /// Cap the picker so it never floods the sheet.
    private let maxSuggestions = 12

    /// The tags every selected session had when the sheet opened.
    private let commonTags: [String]

    package init(sessions: [UnifiedSession], suggestions: [String] = [], onSave: @escaping ([String], [String]) -> Void) {
        self.sessions = sessions
        self.suggestions = suggestions
        self.onSave = onSave
        let common = Self.commonUserTags(in: sessions)
        self.commonTags = common
        _tags = State(initialValue: common)
    }

    /// User tags present on every session, in the first session's order,
    /// deduped case-insensitively.
    static func commonUserTags(in sessions: [UnifiedSession]) -> [String] {
        guard let first = sessions.first else { return [] }
        var seen = Set<String>()
        var common = SessionTagVisibility.userTags(first.tags).filter { seen.insert($0.lowercased()).inserted }
        for session in sessions.dropFirst() {
            let keys = Set(SessionTagVisibility.userTags(session.tags).map { $0.lowercased() })
            common.removeAll { !keys.contains($0.lowercased()) }
        }
        return common
    }

    /// Merge a batch edit into one session's tags: keep machine-written
    /// internal tags, drop the removed common ones, append the added ones,
    /// and cap the total the way the single-session editor does.
    static func mergedTags(existing: [String], added: [String], removed: [String], maxTags: Int = 20) -> [String] {
        let hidden = existing.filter { SessionTagVisibility.isInternal($0) }
        var user = SessionTagVisibility.userTags(existing)
        user.removeAll { tag in removed.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }
        for tag in added where !user.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            user.append(tag)
        }
        return hidden + Array(user.prefix(max(0, maxTags - hidden.count)))
    }

    private var atLimit: Bool { tags.count >= maxTags }

    private var canAdd: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !atLimit
    }

    /// Recent tags not already in the list, filtered by the current draft.
    private var filteredSuggestions: [String] {
        let existing = Set(tags.map { $0.lowercased() })
        let query = draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return suggestions
            .filter { tag in
                !existing.contains(tag.lowercased())
                    && (query.isEmpty || tag.lowercased().contains(query))
            }
            .prefix(maxSuggestions)
            .map { $0 }
    }

    /// Append a tag chosen from the picker (deduped, respecting the cap).
    private func addSuggested(_ tag: String) {
        guard !atLimit else { return }
        if !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            tags.append(tag)
        }
        draft = ""
    }

    /// Trim, cap length, dedupe case-insensitively, then append.
    private func commitDraft() {
        let trimmed = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTagLength))
        draft = ""
        guard !trimmed.isEmpty, !atLimit else { return }
        if !tags.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            tags.append(trimmed)
        }
    }

    private func save() {
        commitDraft()
        let current = Set(tags.map { $0.lowercased() })
        let commonKeys = Set(commonTags.map { $0.lowercased() })
        let removed = commonTags.filter { !current.contains($0.lowercased()) }
        let added = tags.filter { !commonKeys.contains($0.lowercased()) }
        onSave(added, removed)
    }

    package var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Tags") {
                    if tags.isEmpty {
                        Text("No tags on all selected chats.")
                            .foregroundStyle(.ripul(.textSecondary))
                            .uiKitIdentifier("BatchSessionTagsEditor.empty")
                    } else {
                        ForEach(tags, id: \.self) { tag in
                            HStack {
                                TagLozenge(text: tag)
                                Spacer()
                            }
                            .uiKitIdentifier("BatchSessionTagsEditor.tagRow")
                        }
                        .onDelete { offsets in tags.remove(atOffsets: offsets) }
                    }
                }.ripulThemedListRows()

                Section {
                    HStack(spacing: 8) {
                        TextField("Add a tag", text: $draft)
                            .focused($inputFocused)
                            .submitLabel(.done)
                            .onSubmit { commitDraft() }
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .uiKitIdentifier("BatchSessionTagsEditor.input")
                        Button {
                            commitDraft()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.ripulIcon(.title3))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(canAdd ? Color.accentColor : Color.ripul(.textSecondary))
                        .disabled(!canAdd)
                        .uiKitIdentifier("BatchSessionTagsEditor.addButton")
                    }
                } footer: {
                    RipulSectionFooter {
                        if atLimit {
                            Text("Tag limit reached (\(maxTags)).")
                        } else {
                            Text("\(sessions.count) chats selected. Tags here go on all of them; removing one takes it off all.")
                        }
                    }
                }.ripulThemedListRows()

                if !filteredSuggestions.isEmpty {
                    Section(themed: "Recent Tags") {
                        ForEach(filteredSuggestions, id: \.self) { tag in
                            Button {
                                addSuggested(tag)
                            } label: {
                                HStack {
                                    TagLozenge(text: tag)
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .uiKitIdentifier("BatchSessionTagsEditor.suggestionRow")
                        }
                    }.ripulThemedListRows()
                }
            }.ripulThemedList()
            .navigationTitle("Tags")
            .toolbar { ScreenHelpToolbar(key: "agent") }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .uiKitIdentifier("BatchSessionTagsEditor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .uiKitIdentifier("BatchSessionTagsEditor.save")
                }
            }
        }
        .ripulSheet(.page, detents: [.medium, .large])
        .onAppear { inputFocused = true }
    }
}
