import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The chat's pinned items, under its milestones in the metadata panel:
/// messages, notes, artefacts and links kept to hand. Everything here also
/// appears behind the title bar's Pin icon.
///
/// In a chat that is someone else's the list is the chat's: links and notes are
/// the owner's, and a member unpins only the messages they pinned. The page's
/// `ShortcutsSection` is the web twin. Docs: chatShortcuts.md.
/// Leaf wrapper so `SessionMetadataPanel` reflects live chat-bubble and popover pin
/// edits from `ChatPinsStore` without observing the store at the panel root.
@available(iOS 16.0, macOS 13.0, *)
struct SessionPinnedSectionBridge: View {
    let chatId: String
    let fallbackShortcuts: [AgentBridge.ChatShortcut]
    @ObservedObject var pins: ChatPinsStore
    @Binding var isExpanded: Bool
    let patch: ([String: Any]) -> Void
    var canEditLinks = true
    var canUnpin: (AgentBridge.ChatShortcut) -> Bool = { _ in true }
    var onJump: (AgentBridge.MessageAnchor) -> Void = { _ in }
    var onOpenArtefact: ((String) -> Void)? = nil

    var body: some View {
        let live = pins.chatId == chatId ? pins.items : fallbackShortcuts
        SessionShortcutsSection(
            shortcuts: live,
            isExpanded: $isExpanded,
            patch: patch,
            canEditLinks: canEditLinks,
            canUnpin: canUnpin,
            onJump: onJump,
            onOpenArtefact: onOpenArtefact
        )
    }
}

@available(iOS 16.0, macOS 13.0, *)
struct SessionShortcutsSection: View {
    private enum AddMode: String, CaseIterable {
        case link = "Link"
        case note = "Text note"
    }

    let shortcuts: [AgentBridge.ChatShortcut]
    @Binding var isExpanded: Bool
    let patch: ([String: Any]) -> Void
    /// False in a chat that is someone else's.
    var canEditLinks = true
    var canUnpin: (AgentBridge.ChatShortcut) -> Bool = { _ in true }
    var onJump: (AgentBridge.MessageAnchor) -> Void = { _ in }
    var onOpenArtefact: ((String) -> Void)? = nil

    @Environment(\.openURL) private var openURL
    @State private var adding = false
    @State private var addMode: AddMode = .link
    @State private var title = ""
    @State private var address = ""
    @State private var noteBody = ""
    @State private var expandedIds: Set<String> = []
    @State private var renamingId: String? = nil
    @State private var renameDraft = ""
    @State private var copiedId: String? = nil

    private static let maxTitle = ChatPinsStore.maxTitleLength
    private static let maxExcerpt = ChatPinsStore.maxExcerptLength

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                content
            }
        }
        .modifier(GlassPanelBackground())
        .uiKitIdentifier("SessionMetadataPanel.shortcuts")
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Image(systemName: "chevron.right")
                .font(.ripulIcon(.caption2, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .animation(.easeInOut(duration: 0.2), value: isExpanded)
            Text("Pinned")
                .font(.ripul(.subheadline, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
                .textCase(.uppercase)
            if !shortcuts.isEmpty {
                Text("\(shortcuts.count)")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textTertiary))
            }
            Spacer()
            if !adding && canEditLinks {
                Button {
                    title = ""
                    address = ""
                    noteBody = ""
                    adding = true
                    isExpanded = true
                } label: {
                    Image(systemName: "plus")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 32, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a pin")
                .uiKitIdentifier("SessionMetadataPanel.shortcuts.add")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        VStack(spacing: 0) {
            if adding {
                draftFields
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            if shortcuts.isEmpty && !adding {
                Text("Nothing pinned yet. Tap any chat message to pin it here, or add a link or text note.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textTertiary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            ForEach(Array(shortcuts.enumerated()), id: \.element.id) { index, shortcut in
                if index > 0 {
                    Divider().padding(.leading, 16)
                }
                shortcutRow(shortcut)
            }
        }
        .padding(.bottom, 8)
    }

    private var draftFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(AddMode.allCases, id: \.self) { mode in
                    let selected = addMode == mode
                    Button { addMode = mode } label: {
                        Text(mode.rawValue)
                            .font(.ripul(.caption2, weight: .semibold))
                            .foregroundStyle(selected ? .ripul(.accent) : .ripul(.textSecondary))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                selected ? AnyShapeStyle(Color.ripul(.accent).opacity(0.16)) : AnyShapeStyle(.fill.tertiary),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.ripul(.subheadline))
                .onChange(of: title) { _, value in
                    if value.count > Self.maxTitle { title = String(value.prefix(Self.maxTitle)) }
                }
                .uiKitIdentifier("SessionMetadataPanel.shortcuts.title")
            HStack(alignment: addMode == .note ? .bottom : .center, spacing: 4) {
                if addMode == .link {
                    TextField("https://", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .font(.ripul(.subheadline))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .submitLabel(.done)
                        .onSubmit(save)
                        .uiKitIdentifier("SessionMetadataPanel.shortcuts.url")
                } else {
                    TextField("Write text to keep pinned…", text: $noteBody, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.ripul(.subheadline))
                        .lineLimit(2...5)
                        .onChange(of: noteBody) { _, value in
                            if value.count > Self.maxExcerpt { noteBody = String(value.prefix(Self.maxExcerpt)) }
                        }
                        .uiKitIdentifier("SessionMetadataPanel.shortcuts.note")
                }
                Button {
                    adding = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel")
                Button(action: save) {
                    Image(systemName: "checkmark")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.info))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .disabled(!canSaveDraft)
                .accessibilityLabel("Save")
                .uiKitIdentifier("SessionMetadataPanel.shortcuts.save")
            }
        }
    }

    // MARK: - A shortcut

    private func open(_ shortcut: AgentBridge.ChatShortcut) {
        if let anchor = shortcut.anchor { onJump(anchor); return }
        if let artefactId = shortcut.artefactId, let onOpenArtefact { onOpenArtefact(artefactId); return }
        if !RipulSecureConnection.open(shortcut.url) { openURL(shortcut.url) }
    }

    @ViewBuilder
    private func shortcutRow(_ shortcut: AgentBridge.ChatShortcut) -> some View {
        if shortcut.isTextPin {
            textPinRow(shortcut)
        } else {
            linkRow(shortcut)
        }
    }

    private func label(_ shortcut: AgentBridge.ChatShortcut) -> some View {
        HStack(spacing: 10) {
            Image(systemName: shortcut.symbol)
                .font(.ripulIcon(.subheadline))
                .foregroundStyle(shortcut.isArtefact || shortcut.isTextPin ? .ripul(.info) : .ripul(.textSecondary))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(shortcut.title).ripulText()
                    .font(.ripul(.subheadline, weight: .semibold))
                    .lineLimit(1)
                Text(shortcut.subtitle)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func textPinRow(_ shortcut: AgentBridge.ChatShortcut) -> some View {
        let isRenaming = renamingId == shortcut.id
        let isExpanded = expandedIds.contains(shortcut.id)
        let isCopied = copiedId == shortcut.id
        let hasPreview = shortcut.hasReadableExcerpt

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if isRenaming {
                    renameField(for: shortcut)
                } else {
                    Button {
                        if hasPreview {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if isExpanded { expandedIds.remove(shortcut.id) } else { expandedIds.insert(shortcut.id) }
                            }
                        } else if shortcut.isMessage {
                            open(shortcut)
                        }
                    } label: {
                        label(shortcut)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(shortcut.isMessage ? "Jumps to or expands the message" : "Expands the note")
                    .uiKitIdentifier("SessionMetadataPanel.pinnedMessageRow")

                    if shortcut.isMessage {
                        Button { open(shortcut) } label: {
                            Image(systemName: "arrow.down.to.line")
                                .font(.ripulIcon(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.accent))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Jump to message")
                    }

                    Button {
                        copyText(shortcut.excerpt ?? shortcut.title, for: shortcut.id)
                    } label: {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.ripulIcon(.caption))
                            .foregroundStyle(isCopied ? .ripul(.success) : .ripul(.textTertiary))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy text")
                }
            }

            if hasPreview, let excerpt = shortcut.excerpt, !isRenaming {
                Text(excerpt)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(isExpanded ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 30)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if isExpanded { expandedIds.remove(shortcut.id) } else { expandedIds.insert(shortcut.id) }
                        }
                    }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .contextMenu { MenuIcons {
            if shortcut.isMessage {
                Button { open(shortcut) } label: {
                    Label("Jump to Message", systemImage: "arrow.down.to.line")
                }
            }
            Button { copyText(shortcut.excerpt ?? shortcut.title, for: shortcut.id) } label: {
                Label("Copy Text", systemImage: "doc.on.doc")
            }
            if canEditLinks {
                Button {
                    renamingId = shortcut.id
                    renameDraft = shortcut.title
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
            if canUnpin(shortcut) {
                Divider()
                Button(role: .destructive) {
                    patch(["removeShortcutId": shortcut.id])
                } label: {
                    Label("Unpin", systemImage: "pin.slash")
                }
            }
        }}
    }

    private func linkRow(_ shortcut: AgentBridge.ChatShortcut) -> some View {
        let isRenaming = renamingId == shortcut.id
        let isCopied = copiedId == shortcut.id

        return HStack(spacing: 4) {
            if isRenaming {
                renameField(for: shortcut)
            } else {
                Button { open(shortcut) } label: { label(shortcut) }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("SessionMetadataPanel.shortcutRow")
                Button {
                    copyText(shortcut.url.absoluteString, for: shortcut.id)
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(isCopied ? .ripul(.success) : .ripul(.textTertiary))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy link")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .contextMenu { MenuIcons {
            Button { open(shortcut) } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            Button { copyText(shortcut.url.absoluteString, for: shortcut.id) } label: {
                Label("Copy Link", systemImage: "doc.on.doc")
            }
            if canEditLinks {
                Button {
                    renamingId = shortcut.id
                    renameDraft = shortcut.title
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Divider()
                Button(role: .destructive) {
                    patch(["removeShortcutId": shortcut.id])
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }}
    }

    private func renameField(for shortcut: AgentBridge.ChatShortcut) -> some View {
        HStack(spacing: 4) {
            TextField("Title", text: $renameDraft)
                .textFieldStyle(.roundedBorder)
                .font(.ripul(.subheadline))
                .onChange(of: renameDraft) { _, value in
                    if value.count > Self.maxTitle { renameDraft = String(value.prefix(Self.maxTitle)) }
                }
                .submitLabel(.done)
                .onSubmit { saveRename(shortcut.id) }
            Button { saveRename(shortcut.id) } label: {
                Image(systemName: "checkmark")
                    .font(.ripulIcon(.caption))
                    .foregroundStyle(.ripul(.info))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            Button { renamingId = nil } label: {
                Image(systemName: "xmark")
                    .font(.ripulIcon(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Actions

    private var cleanTitle: String {
        String(title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(Self.maxTitle))
    }

    private var cleanNote: String {
        ChatPinsStore.cleanPinExcerpt(from: noteBody)
    }

    private var canSaveDraft: Bool {
        guard !cleanTitle.isEmpty else { return false }
        switch addMode {
        case .link: return Self.typedURL(address) != nil
        case .note: return !cleanNote.isEmpty
        }
    }

    /// An address as typed: a bare host gains https. Nil when it is not a web address.
    static func typedURL(_ value: String) -> URL? {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = raw.lowercased()
        let full = lower.hasPrefix("http://") || lower.hasPrefix("https://") ? raw : "https://" + raw
        guard let url = URL(string: full), let host = url.host, host.contains(".") else { return nil }
        return url
    }

    private func save() {
        defer { adding = false }
        guard !cleanTitle.isEmpty else { return }
        let id = ChatPinsStore.newShortcutId()
        switch addMode {
        case .link:
            guard let url = Self.typedURL(address) else { return }
            patch(["addShortcut": [
                "id": id,
                "title": cleanTitle,
                "url": url.absoluteString,
                "kind": "url",
                "key": true,
                "author": "person",
            ]])
        case .note:
            guard !cleanNote.isEmpty else { return }
            patch(["addShortcut": [
                "id": id,
                "title": cleanTitle,
                "kind": "note",
                "excerpt": cleanNote,
                "key": true,
                "author": "person",
            ]])
        }
    }

    private func saveRename(_ id: String) {
        let cleaned = String(renameDraft.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(Self.maxTitle))
        renamingId = nil
        guard !cleaned.isEmpty else { return }
        patch(["updateShortcut": ["id": id, "title": cleaned, "byPerson": true]])
    }

    private func copyText(_ text: String, for id: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        copiedId = id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if copiedId == id { copiedId = nil }
        }
    }
}
