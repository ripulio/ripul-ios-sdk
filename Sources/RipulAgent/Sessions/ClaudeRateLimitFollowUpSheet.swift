import SwiftUI

/// Payload for presenting the post-switch rate-limit confirmation sheet.
struct ClaudeRateLimitFollowUpRequest: Identifiable, Equatable {
    let id = UUID()
    let machine: RemoteMachine
    let accountName: String
    let chats: [ClaudeRateLimitedChat]
}

/// Shown after a machine-wide Claude subscription switch when one or more recent
/// chats (last 24 hours) on that Mac stopped on a usage/rate limit. All found
/// chats start pre-selected so the user can carry them on in one tap or uncheck
/// any they want to leave alone.
struct ClaudeRateLimitFollowUpSheet: View {
    let request: ClaudeRateLimitFollowUpRequest
    let bridge: AgentBridge

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIds: Set<String>
    @State private var resuming = false
    @State private var outcome: ClaudeResumeRateLimitedInfo?
    @State private var error: String?

    init(request: ClaudeRateLimitFollowUpRequest, bridge: AgentBridge) {
        self.request = request
        self.bridge = bridge
        _selectedIds = State(initialValue: Set(request.chats.map(\.chatId)))
    }

    private var allSelected: Bool {
        selectedIds.count == request.chats.count
    }

    private var selectedOrderedIds: [String] {
        request.chats.map(\.chatId).filter { selectedIds.contains($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let outcome {
                    outcomeView(outcome)
                } else {
                    selectionView
                }
            }
            .ripulThemedList()
            .navigationTitle(outcome == nil ? "Resume stalled chats" : "Follow-up complete")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(outcome == nil ? "Not now" : "Done") { dismiss() }
                        .disabled(resuming)
                        .uiKitIdentifier("ClaudeRateLimitFollowUp.dismiss")
                }
                if outcome == nil && request.chats.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        Button(allSelected ? "Select none" : "Select all") {
                            if allSelected {
                                selectedIds.removeAll()
                            } else {
                                selectedIds = Set(request.chats.map(\.chatId))
                            }
                        }
                        .disabled(resuming)
                        .uiKitIdentifier("ClaudeRateLimitFollowUp.toggleAll")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 380)
        #endif
        .ripulSheet(.page, detents: [.medium, .large])
    }

    @ViewBuilder
    private var selectionView: some View {
        Section {
            ForEach(request.chats) { chat in
                chatRow(chat)
            }
        } header: {
            RipulSectionHeader {
                Text("\(request.machine.displayName) · \(request.accountName)")
            }
        } footer: {
            RipulSectionFooter {
                Text(summaryCopy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .ripulThemedListRows()

        if let error, !error.isEmpty {
            Section {
                Text(error)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.warning))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .ripulThemedListRows()
        }

        Section {
            Button {
                Task { await nudgeSelected() }
            } label: {
                HStack {
                    Spacer()
                    if resuming {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.trailing, 6)
                        Text("Nudging chats…")
                    } else {
                        Text(primaryActionLabel)
                            .font(.ripul(.body, weight: .semibold))
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .disabled(selectedIds.isEmpty || resuming)
            .uiKitIdentifier("ClaudeRateLimitFollowUp.resume")
        }
        .ripulThemedListRows()
    }

    @ViewBuilder
    private func chatRow(_ chat: ClaudeRateLimitedChat) -> some View {
        let isSelected = selectedIds.contains(chat.chatId)
        Button {
            if isSelected { selectedIds.remove(chat.chatId) }
            else { selectedIds.insert(chat.chatId) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.ripul(.title3))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.ripul(.textSecondary))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chat.title)
                        .font(.ripul(.body, weight: .medium))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(2)
                    Text(metadataLine(for: chat))
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(2)
                    Text(chat.reason)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.warning))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .disabled(resuming)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .uiKitIdentifier("ClaudeRateLimitFollowUp.chat.\(chat.chatId)")
    }

    @ViewBuilder
    private func outcomeView(_ result: ClaudeResumeRateLimitedInfo) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: result.resumed.isEmpty ? "info.circle.fill" : "checkmark.circle.fill")
                    .font(.ripul(.title2))
                    .foregroundStyle(result.resumed.isEmpty ? Color.ripul(.warning) : Color.ripul(.success))
                VStack(alignment: .leading, spacing: 3) {
                    Text(outcomeHeadline(result))
                        .font(.ripul(.body, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    Text("\(request.machine.displayName) · \(request.accountName)")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .padding(.vertical, 4)

            if !result.skipped.isEmpty {
                ForEach(result.skipped) { item in
                    outcomeDetailRow(item, badge: "Skipped")
                }
            }
            if !result.failed.isEmpty {
                ForEach(result.failed) { item in
                    outcomeDetailRow(item, badge: "Failed")
                }
            }
        }
        .ripulThemedListRows()
    }

    private func outcomeDetailRow(_ item: ClaudeResumeRateLimitedOutcome, badge: String) -> some View {
        let title = request.chats.first(where: { $0.chatId == item.chatId })?.title ?? item.chatId
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.ripul(.subheadline, weight: .medium)).lineLimit(1)
                Spacer()
                Text(badge).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
            }
            if let reason = item.reason, !reason.isEmpty {
                Text(reason).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
            }
        }
    }

    private var summaryCopy: String {
        let count = request.chats.count
        let noun = count == 1 ? "1 Claude chat" : "\(count) Claude chats"
        return "\(noun) on \(request.machine.displayName) stopped on a usage limit in the last 24 hours. Selected chats will be nudged to carry on under \(request.accountName), and any scheduled reset wakes for them will be cancelled."
    }

    private var primaryActionLabel: String {
        let count = selectedIds.count
        if count == 0 { return "Select chats to carry on" }
        return count == 1 ? "Carry on 1 chat" : "Carry on \(count) chats"
    }

    private func outcomeHeadline(_ result: ClaudeResumeRateLimitedInfo) -> String {
        let count = result.resumed.count
        if count == 0 {
            return result.failed.isEmpty ? "No chats needed nudging" : "Could not nudge selected chats"
        }
        return count == 1 ? "Nudged 1 chat to carry on" : "Nudged \(count) chats to carry on"
    }

    private func metadataLine(for chat: ClaudeRateLimitedChat) -> String {
        var parts: [String] = []
        if let project = chat.projectName, !project.isEmpty { parts.append(project) }
        if let branch = chat.gitBranch, !branch.isEmpty { parts.append(branch) }
        parts.append(relativeAge(from: chat.failedAt))
        if chat.scheduledWakeAt != nil {
            parts.append("Reset wake scheduled")
        }
        return parts.joined(separator: " · ")
    }

    private func relativeAge(from date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        return "\(hours)h ago"
    }

    private func nudgeSelected() async {
        let ids = selectedOrderedIds
        guard !ids.isEmpty, !resuming else { return }
        resuming = true
        error = nil
        let result = await bridge.resumeRateLimitedClaudeChats(machineId: request.machine.machineId, chatIds: ids)
        resuming = false
        if result.ok {
            outcome = result
        } else {
            error = result.error ?? "Could not nudge the selected chats."
        }
    }
}
