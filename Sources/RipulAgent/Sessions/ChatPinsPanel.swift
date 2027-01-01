import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Title Bar Pin Button

/// Compact Pin icon button inside the chat's title lozenge, replacing the wide
/// "Shortcuts" word pill. Observes `ChatPinsStore` as a leaf view so pinning a
/// message updates the badge immediately without re-rendering `RipulAgentScreen`.
@available(iOS 15.0, macOS 13.0, *)
struct ChatPinsTitleButton: View {
    let chatId: String?
    @ObservedObject var pins: ChatPinsStore
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        let count = pins.items(for: chatId).count
        let hasPins = count > 0
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: hasPins ? "pin.fill" : "pin")
                    .font(.ripulIcon(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(25))
                if hasPins {
                    Text("\(count)")
                        .font(.ripul(.caption2, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(hasPins || isOpen ? .ripul(.accent) : .ripul(.textSecondary))
            .padding(.horizontal, hasPins ? 8 : 7)
            .padding(.vertical, 5)
            .background(
                isOpen
                    ? AnyShapeStyle(Color.ripul(.accent).opacity(0.22))
                    : (hasPins ? AnyShapeStyle(Color.ripul(.accent).opacity(0.12)) : AnyShapeStyle(Color.clear)),
                in: Capsule()
            )
            // Full pill height takes the tap without growing horizontally.
            .frame(minWidth: 32, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hasPins ? "Show pinned items (\(count))" : "Show pinned items")
        .accessibilityLabel(hasPins ? "Pinned (\(count))" : "Pinned")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .uiKitIdentifier("RipulAgentScreen.chatTitleMorphLozenge.shortcuts")
        .padding(.trailing, 4)
    }
}

// MARK: - Dedicated Pins Popover Panel

/// Redesigned Pins panel presented from the title bar's Pin icon.
///
/// Shows a dedicated "Pinned" header with `+ Add` (Link or Text note), automatic
/// type filters, and a scrollable list of all pinned messages, notes, artefacts
/// and links (no 3-item cap). Pinned text panels show a readable multi-line
/// preview that expands inline on tap, plus a Jump button, Copy, Rename and Unpin.
@available(iOS 16.0, macOS 14.0, *)
struct ChatPinsPanel: View {
    private enum Filter: String, CaseIterable {
        case all = "All"
        case text = "Messages"
        case links = "Links"
    }

    private enum AddMode: String, CaseIterable {
        case link = "Link"
        case note = "Text note"
    }

    let chatId: String
    @ObservedObject var pins: ChatPinsStore
    let bridge: AgentBridge
    let onOpenShortcut: (AgentBridge.ChatShortcut) -> Void
    let onClose: () -> Void

    @State private var filter: Filter = .all
    @State private var expandedIds: Set<String> = []
    @State private var adding = false
    @State private var addMode: AddMode = .link
    @State private var draftTitle = ""
    @State private var draftURL = ""
    @State private var draftNote = ""
    @State private var renamingId: String? = nil
    @State private var renameDraft = ""
    @State private var copiedId: String? = nil

    private var allItems: [AgentBridge.ChatShortcut] { pins.items(for: chatId) }
    private var textItems: [AgentBridge.ChatShortcut] { allItems.filter(\.isTextPin) }
    private var linkItems: [AgentBridge.ChatShortcut] { allItems.filter { !$0.isTextPin } }
    private var showFilters: Bool { (!textItems.isEmpty && !linkItems.isEmpty) || allItems.count > 4 }
    private var canEditLinks: Bool { pins.canEditLinks(for: chatId) }

    private var visibleItems: [AgentBridge.ChatShortcut] {
        guard showFilters else { return allItems }
        switch filter {
        case .all: return allItems
        case .text: return textItems
        case .links: return linkItems
        }
    }

    private var cleanDraftTitle: String {
        String(draftTitle.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(ChatPinsStore.maxTitleLength))
    }

    private var cleanDraftNote: String {
        ChatPinsStore.cleanPinExcerpt(from: draftNote)
    }

    private var canSaveDraft: Bool {
        guard !cleanDraftTitle.isEmpty else { return false }
        switch addMode {
        case .link: return SessionShortcutsSection.typedURL(draftURL) != nil
        case .note: return !cleanDraftNote.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            if adding {
                addComposer
            }
            if showFilters {
                filterBar
            }
            Divider()
            if allItems.isEmpty && !adding {
                emptyState
            } else if visibleItems.isEmpty {
                Text("No items in this filter.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(visibleItems) { item in
                            if item.isTextPin {
                                textPinCard(item)
                            } else {
                                linkPinCard(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .ripulHideScrollEdgeEffects()
                .frame(maxHeight: 380)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dismissesKeyboardOnTapAway()
        .uiKitIdentifier("ChatPinsPanel.root")
        .onAppear {
            Task { await pins.load(chatId: chatId, using: bridge) }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "pin.fill")
                .font(.ripulIcon(size: 13, weight: .semibold))
                .foregroundStyle(.ripul(.accent))
                .rotationEffect(.degrees(25))
            Text("Pinned")
                .font(.ripul(.headline, weight: .semibold))
                .foregroundStyle(.ripul(.text))
            if !allItems.isEmpty {
                Text("\(allItems.count)")
                    .font(.ripul(.caption2, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.ripul(.accent))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.ripul(.accent).opacity(0.14), in: Capsule())
            }
            Spacer(minLength: 8)
            if canEditLinks && !adding {
                Button {
                    draftTitle = ""
                    draftURL = ""
                    draftNote = ""
                    withAnimation(.easeInOut(duration: 0.16)) { adding = true }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.ripulIcon(size: 10, weight: .bold))
                            .ripulEvenIcon()
                        Text("Add")
                            .font(.ripul(.caption, weight: .semibold))
                    }
                    .foregroundStyle(.ripul(.accent))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28) // as tall as the round close button beside it
                    .background(Color.ripul(.accent).opacity(0.14), in: Capsule())
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a pin")
                .uiKitIdentifier("ChatPinsPanel.add")
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.ripulIcon(size: 11, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(width: 28, height: 28)
                    .background(.fill.tertiary, in: Circle())
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close pinned panel")
            .uiKitIdentifier("RipulAgentScreen.chatTitleMorphLozenge.closeTitle")
        }
    }

    // MARK: - Inline + Add Composer

    private var addComposer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(AddMode.allCases, id: \.self) { mode in
                    let selected = addMode == mode
                    Button {
                        addMode = mode
                    } label: {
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
                Spacer(minLength: 0)
            }

            TextField("Title", text: $draftTitle)
                .textFieldStyle(.roundedBorder)
                .font(.ripul(.subheadline))
                .onChange(of: draftTitle) { _, value in
                    if value.count > ChatPinsStore.maxTitleLength {
                        draftTitle = String(value.prefix(ChatPinsStore.maxTitleLength))
                    }
                }
                .uiKitIdentifier("ChatPinsPanel.draft.title")

            if addMode == .link {
                TextField("https://", text: $draftURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.ripul(.subheadline))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .submitLabel(.done)
                    .onSubmit(saveDraft)
                    .uiKitIdentifier("ChatPinsPanel.draft.url")
            } else {
                TextField("Write text to keep pinned…", text: $draftNote, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.ripul(.subheadline))
                    .lineLimit(2...5)
                    .onChange(of: draftNote) { _, value in
                        if value.count > ChatPinsStore.maxExcerptLength {
                            draftNote = String(value.prefix(ChatPinsStore.maxExcerptLength))
                        }
                    }
                    .uiKitIdentifier("ChatPinsPanel.draft.note")
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") {
                    withAnimation(.easeInOut(duration: 0.16)) { adding = false }
                }
                .font(.ripul(.caption, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
                .buttonStyle(.plain)

                Button(action: saveDraft) {
                    Text("Pin")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(canSaveDraft ? .ripul(.accent) : .ripul(.textTertiary))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            canSaveDraft ? AnyShapeStyle(Color.ripul(.accent).opacity(0.18)) : AnyShapeStyle(.fill.tertiary),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSaveDraft)
                .uiKitIdentifier("ChatPinsPanel.draft.save")
            }
        }
        .padding(10)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Filters

    private var filterBar: some View {
        HStack(spacing: 6) {
            filterChip(.all, count: allItems.count)
            filterChip(.text, count: textItems.count)
            filterChip(.links, count: linkItems.count)
            Spacer(minLength: 0)
        }
    }

    private func filterChip(_ tab: Filter, count: Int) -> some View {
        let selected = filter == tab
        return Button {
            filter = tab
        } label: {
            Text("\(tab.rawValue) (\(count))")
                .font(.ripul(.caption2, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .ripul(.accent) : .ripul(.textSecondary))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    selected ? AnyShapeStyle(Color.ripul(.accent).opacity(0.16)) : AnyShapeStyle(.fill.tertiary),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .uiKitIdentifier("ChatPinsPanel.filter.\(tab.rawValue.lowercased())")
    }

    // MARK: - Empty State

    private var emptyState: some View {
        Text("Nothing pinned yet. Tap any chat message to pin it here, or tap Add to save a link or text note.")
            .font(.ripul(.caption))
            .foregroundStyle(.ripul(.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .uiKitIdentifier("ChatPinsPanel.empty")
    }

    // MARK: - Pinned Text Panel / Note Card

    private func textPinCard(_ item: AgentBridge.ChatShortcut) -> some View {
        let hydrated = ChatPinsStore.fullText(for: item, in: bridge.nativeChat)
        let showPreview = hydrated != nil && (item.isNote || item.hasReadableExcerpt || (hydrated!.count > item.title.count + 4))
        let isExpanded = expandedIds.contains(item.id)
        let isRenaming = renamingId == item.id
        let isCopied = copiedId == item.id
        let byline = [item.subtitle as String?, item.relativeAge]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: item.symbol)
                    .font(.ripulIcon(size: 12, weight: .semibold))
                    .foregroundStyle(.ripul(.accent))
                    .frame(width: 16, alignment: .center)
                    .padding(.top, 2)

                if isRenaming {
                    renameField(for: item)
                } else {
                    Text(item.title)
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if item.isMessage && !isRenaming {
                    Button {
                        onOpenShortcut(item)
                    } label: {
                        HStack(spacing: 3) {
                            Text("Jump")
                                .font(.ripul(.caption2, weight: .semibold))
                            Image(systemName: "arrow.down.to.line")
                                .font(.ripulIcon(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(.ripul(.accent))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.ripul(.accent).opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to message")
                    .uiKitIdentifier("ChatPinsPanel.message.jump")
                }
            }

            if showPreview, let preview = hydrated {
                Text(preview)
                    .font(.ripul(.caption2))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(isExpanded ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .uiKitIdentifier("ChatPinsPanel.item.excerpt")
            }

            HStack(spacing: 6) {
                Text(byline)
                    .font(.ripul(.caption2))
                    .foregroundStyle(.ripul(.textTertiary))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showPreview {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if isExpanded { expandedIds.remove(item.id) } else { expandedIds.insert(item.id) }
                        }
                    } label: {
                        Text(isExpanded ? "Less" : "Read")
                            .font(.ripul(.caption2, weight: .medium))
                            .foregroundStyle(.ripul(.accent))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    copyText(hydrated ?? item.title, for: item.id)
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.ripulIcon(size: 11, weight: .medium))
                        .foregroundStyle(isCopied ? .ripul(.success) : .ripul(.textSecondary))
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy text")

                if canEditLinks && !isRenaming {
                    Button {
                        renamingId = item.id
                        renameDraft = item.title
                    } label: {
                        Image(systemName: "pencil")
                            .font(.ripulIcon(size: 11, weight: .medium))
                            .foregroundStyle(.ripul(.textSecondary))
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename")
                }

                if pins.canUnpin(item) {
                    Button {
                        unpin(item)
                    } label: {
                        Image(systemName: "pin.slash")
                            .font(.ripulIcon(size: 11, weight: .medium))
                            .foregroundStyle(.ripul(.textSecondary))
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Unpin")
                    .uiKitIdentifier("ChatPinsPanel.item.unpin")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            guard !isRenaming else { return }
            if showPreview {
                withAnimation(.easeInOut(duration: 0.16)) {
                    if isExpanded { expandedIds.remove(item.id) } else { expandedIds.insert(item.id) }
                }
            } else if item.isMessage {
                onOpenShortcut(item)
            }
        }
        .contextMenu { MenuIcons {
            if item.isMessage {
                Button { onOpenShortcut(item) } label: {
                    Label("Jump to Message", systemImage: "arrow.down.to.line")
                }
            }
            Button { copyText(hydrated ?? item.title, for: item.id) } label: {
                Label("Copy Text", systemImage: "doc.on.doc")
            }
            if canEditLinks {
                Button {
                    renamingId = item.id
                    renameDraft = item.title
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
            if pins.canUnpin(item) {
                Divider()
                Button(role: .destructive) { unpin(item) } label: {
                    Label("Unpin", systemImage: "pin.slash")
                }
            }
        }}
        .uiKitIdentifier(item.isMessage ? "ChatPinsPanel.message" : "ChatPinsPanel.note")
    }

    // MARK: - Artefact / Link Card

    private func linkPinCard(_ item: AgentBridge.ChatShortcut) -> some View {
        let isRenaming = renamingId == item.id
        let isCopied = copiedId == item.id

        return HStack(spacing: 8) {
            if isRenaming {
                renameField(for: item)
            } else {
                Button {
                    onOpenShortcut(item)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.ripulIcon(size: 13, weight: .semibold))
                            .foregroundStyle(item.isArtefact ? .ripul(.accent) : .ripul(.textSecondary))
                            .frame(width: 18, alignment: .center)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.ripul(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(1)
                            Text(item.subtitle)
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.up.right")
                            .font(.ripulIcon(size: 10, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    copyText(item.url.absoluteString, for: item.id)
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.ripulIcon(size: 11, weight: .medium))
                        .foregroundStyle(isCopied ? .ripul(.success) : .ripul(.textSecondary))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy link")

                if canEditLinks {
                    RipulMenu {
                        Button { onOpenShortcut(item) } label: {
                            Label("Open", systemImage: "arrow.up.right.square")
                        }
                        Button { copyText(item.url.absoluteString, for: item.id) } label: {
                            Label("Copy Link", systemImage: "doc.on.doc")
                        }
                        Button {
                            renamingId = item.id
                            renameDraft = item.title
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Divider()
                        Button(role: .destructive) { unpin(item) } label: {
                            Label("Unpin", systemImage: "pin.slash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.ripulIcon(size: 11, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More actions")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu { MenuIcons {
            Button { onOpenShortcut(item) } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            Button { copyText(item.url.absoluteString, for: item.id) } label: {
                Label("Copy Link", systemImage: "doc.on.doc")
            }
            if canEditLinks {
                Button {
                    renamingId = item.id
                    renameDraft = item.title
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Divider()
                Button(role: .destructive) { unpin(item) } label: {
                    Label("Unpin", systemImage: "pin.slash")
                }
            }
        }}
        .uiKitIdentifier("ChatPinsPanel.link")
    }

    // MARK: - Inline Rename Field

    private func renameField(for item: AgentBridge.ChatShortcut) -> some View {
        HStack(spacing: 4) {
            TextField("Title", text: $renameDraft)
                .textFieldStyle(.roundedBorder)
                .font(.ripul(.caption))
                .onChange(of: renameDraft) { _, value in
                    if value.count > ChatPinsStore.maxTitleLength {
                        renameDraft = String(value.prefix(ChatPinsStore.maxTitleLength))
                    }
                }
                .submitLabel(.done)
                .onSubmit { saveRename(item.id) }
            Button { saveRename(item.id) } label: {
                Image(systemName: "checkmark")
                    .font(.ripulIcon(size: 11, weight: .semibold))
                    .foregroundStyle(.ripul(.accent))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            Button { renamingId = nil } label: {
                Image(systemName: "xmark")
                    .font(.ripulIcon(size: 11, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Actions

    private func saveDraft() {
        let title = cleanDraftTitle
        guard !title.isEmpty else { return }
        let id = ChatPinsStore.newShortcutId()
        var add: [String: Any]
        switch addMode {
        case .link:
            guard let url = SessionShortcutsSection.typedURL(draftURL) else { return }
            add = [
                "id": id,
                "title": title,
                "url": url.absoluteString,
                "kind": "url",
                "key": true,
                "author": "person",
            ]
        case .note:
            let excerpt = cleanDraftNote
            guard !excerpt.isEmpty else { return }
            add = [
                "id": id,
                "title": title,
                "kind": "note",
                "excerpt": excerpt,
                "key": true,
                "author": "person",
            ]
        }
        withAnimation(.easeInOut(duration: 0.16)) { adding = false }
        draftTitle = ""
        draftURL = ""
        draftNote = ""
        Task { await pins.patch(chatId: chatId, patch: ["addShortcut": add], using: bridge) }
    }

    private func saveRename(_ id: String) {
        let title = String(renameDraft.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(ChatPinsStore.maxTitleLength))
        renamingId = nil
        guard !title.isEmpty else { return }
        Task {
            await pins.patch(chatId: chatId, patch: ["updateShortcut": ["id": id, "title": title, "byPerson": true]], using: bridge)
        }
    }

    private func unpin(_ item: AgentBridge.ChatShortcut) {
        Task { await pins.patch(chatId: chatId, patch: ["removeShortcutId": item.id], using: bridge) }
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
