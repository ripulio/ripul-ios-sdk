import MarkdownUI
import SwiftUI

/// Generic record discussion/comments block (`type: "comments"`): renders a
/// chronological thread from `querySlug` (with Markdown bodies and compact audit
/// rows) and an optional inline or sticky-bottom composer wired to `mutationSlug`.
struct CmsCommentsBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsBlockHidden) private var blockHidden

    @State private var composerText = ""
    @State private var sending = false
    @State private var sendError: String?

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var querySlug: String { props.string("querySlug") ?? "" }
    private var bodyColumn: String { props.string("bodyColumn") ?? "body" }
    private var authorColumn: String { props.string("authorColumn") ?? "authorName" }
    private var timestampColumn: String { props.string("timestampColumn") ?? "createdAt" }
    private var kindColumn: String { props.string("kindColumn") ?? "kind" }
    private var agentColumn: String { props.string("agentColumn") ?? "" }
    private var unifiedCard: Bool { props.string("style") == "card" }
    private var showCount: Bool { props.bool("showCount") == true }
    private var stickyComposer: Bool { props.string("composerPlacement") == "stickyBottom" }
    private var mutationSlug: String? {
        props.string("mutationSlug").flatMap { $0.isEmpty ? nil : $0 }
    }
    private var bodyParam: String { props.string("bodyParam") ?? "body" }
    private var placeholder: String { props.string("placeholder") ?? "Write a comment…" }
    private var emptyMessage: String { props.string("emptyMessage") ?? "No comments yet." }
    private var sourceQuerySlug: String? {
        props.string("sourceQuerySlug").flatMap { $0.isEmpty ? nil : $0 }
    }

    private var rows: [[String: CmsJSON]] {
        guard !querySlug.isEmpty, case .ok(let res) = runtime.state(for: querySlug) else { return [] }
        return res.rows
    }

    private var isLoading: Bool {
        guard !querySlug.isEmpty else { return false }
        if case .loading = runtime.state(for: querySlug) { return true }
        return false
    }

    private var resolvedTitle: String? {
        guard let title = props.string("title"), !title.isEmpty else { return nil }
        return showCount ? "\(title) (\(rows.count))" : title
    }

    var body: some View {
        Group {
            if blockHidden {
                EmptyView()
            } else if unifiedCard {
                unifiedCardBody
            } else {
                defaultBody
            }
        }
        .onAppear {
            if !querySlug.isEmpty {
                runtime.ensureLoaded(querySlug)
            }
        }
        .cmsInspectorID("Cms.comments")
    }

    private var unifiedCardBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                if let resolvedTitle {
                    Text(resolvedTitle)
                        .font(runtime.theme.font(size: 12, weight: .semibold))
                        .foregroundStyle(runtime.theme.textSecondary)
                }

                if isLoading && rows.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading comments…")
                            .font(runtime.theme.font(size: 15, weight: .regular))
                            .foregroundStyle(runtime.theme.textSecondary)
                    }
                    .padding(.vertical, 6)
                } else if rows.isEmpty {
                    Text(emptyMessage)
                        .font(runtime.theme.font(size: 15, weight: .regular))
                        .foregroundStyle(runtime.theme.textSecondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                            if idx > 0 { Divider() }
                            unifiedCommentRow(row)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if let mutationSlug, !stickyComposer {
                composerView(mutationSlug: mutationSlug)
            }
        }
    }

    private var defaultBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let resolvedTitle {
                Text(resolvedTitle)
                    .font(runtime.theme.font(.headline, weight: .semibold))
            }

            if isLoading && rows.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading comments…")
                        .font(runtime.theme.font(.subheadline))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if rows.isEmpty {
                Text(emptyMessage)
                    .font(runtime.theme.font(.subheadline))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        commentRow(row)
                    }
                }
            }

            if let mutationSlug, !stickyComposer {
                composerView(mutationSlug: mutationSlug)
            }
        }
    }

    @ViewBuilder
    private func unifiedCommentRow(_ row: [String: CmsJSON]) -> some View {
        let text = row[bodyColumn].map { CmsCards.text($0) } ?? ""
        let author = row[authorColumn].map { CmsCards.text($0) } ?? ""
        let when = row[timestampColumn].map { CmsCards.text($0) } ?? ""
        let kind = (row[kindColumn].map { CmsCards.text($0) } ?? "comment").lowercased()
        let isAudit = !kind.isEmpty && kind != "comment"
        let isAgent = !agentColumn.isEmpty && (row[agentColumn].map { CmsCards.text($0) } ?? "").lowercased() == "agent"

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(author.isEmpty ? "Comment" : author)
                    .font(runtime.theme.font(size: 12, weight: .semibold))
                    .foregroundStyle(runtime.theme.textPrimary)
                if isAgent {
                    Text("Agent")
                        .font(runtime.theme.font(size: 11, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(runtime.theme.info.opacity(0.14), in: Capsule())
                        .foregroundStyle(runtime.theme.info)
                }
                Spacer(minLength: 4)
                if !when.isEmpty {
                    Text(CmsCommentsFormatting.shortTime(when))
                        .font(runtime.theme.font(size: 12, weight: .regular))
                        .foregroundStyle(runtime.theme.textSecondary.opacity(0.75))
                }
            }
            if isAudit {
                Text(text)
                    .font(runtime.theme.font(size: 12, weight: .regular))
                    .foregroundStyle(runtime.theme.textSecondary)
                    .italic()
            } else {
                markdownBody(text)
            }
        }
    }

    @ViewBuilder
    private func markdownBody(_ text: String) -> some View {
        #if os(iOS)
        if runtime.themeSource == .host, #available(iOS 26.0, *) {
            CmsHostMarkdownText(text: text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Markdown(text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        #else
        Markdown(text)
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
    }

    @ViewBuilder
    private func commentRow(_ row: [String: CmsJSON]) -> some View {
        let text = row[bodyColumn].map { CmsCards.text($0) } ?? ""
        let author = row[authorColumn].map { CmsCards.text($0) } ?? ""
        let when = row[timestampColumn].map { CmsCards.text($0) } ?? ""
        let kind = (row[kindColumn].map { CmsCards.text($0) } ?? "comment").lowercased()
        let isAudit = !kind.isEmpty && kind != "comment"

        if isAudit {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.caption2)
                    .foregroundStyle(runtime.theme.textSecondary)
                Text(author.isEmpty ? text : "\(author) · \(text)")
                    .font(runtime.theme.font(.caption))
                    .foregroundStyle(runtime.theme.textSecondary)
                Spacer(minLength: 4)
                if !when.isEmpty {
                    Text(CmsCommentsFormatting.shortTime(when))
                        .font(runtime.theme.font(.caption2))
                        .foregroundStyle(runtime.theme.textSecondary.opacity(0.75))
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(runtime.theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            let displayAuthor = author.isEmpty ? "Comment" : author
            let initial = String(displayAuthor.prefix(1)).uppercased()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(initial)
                        .font(runtime.theme.font(.caption2, weight: .bold))
                        .foregroundStyle(runtime.theme.primary)
                        .frame(width: 22, height: 22)
                        .background(runtime.theme.primary.opacity(0.14), in: Circle())
                    Text(displayAuthor)
                        .font(runtime.theme.font(.caption, weight: .semibold))
                        .foregroundStyle(runtime.theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !when.isEmpty {
                        Text(CmsCommentsFormatting.shortTime(when))
                            .font(runtime.theme.font(.caption2))
                            .foregroundStyle(runtime.theme.textSecondary)
                    }
                }
                markdownBody(text)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(runtime.theme.divider.opacity(0.55), lineWidth: 0.5)
            )
        }
    }

    private func composerView(mutationSlug: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let sendError {
                Text(sendError)
                    .font(runtime.theme.font(.caption))
                    .foregroundStyle(runtime.theme.error)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $composerText, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(runtime.theme.divider.opacity(0.75), lineWidth: 0.75)
                    )
                    .disabled(sending)

                Button {
                    submitComment(mutationSlug: mutationSlug)
                } label: {
                    if sending {
                        ProgressView()
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(
                                composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? runtime.theme.textSecondary.opacity(0.35)
                                    : runtime.theme.primary
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(sending || composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send comment")
            }
        }
    }

    private func submitComment(mutationSlug: String) {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sending else { return }
        sending = true
        sendError = nil
        let params = CmsCommentsFormatting.buildParams(
            body: trimmed,
            bodyParam: bodyParam,
            paramMap: props.object("paramMap"),
            row: sourceQuerySlug.flatMap { runtime.recordRow(for: $0) } ?? [:]
        )
        Task {
            let outcome = await runtime.runMutationResult(mutationSlug, params: params)
            await MainActor.run {
                sending = false
                switch outcome {
                case .success:
                    composerText = ""
                    if !querySlug.isEmpty { runtime.invalidate(querySlug) }
                case .failure(let refusal):
                    sendError = refusal.message
                }
            }
        }
    }
}

/// Sticky bottom comment composer hosted by `CmsPageBody` when a visible
/// `comments` block sets `composerPlacement: "stickyBottom"`. Mirrors native
/// detail comment bars (floats cleanly above a host bottom tab bar or docks flush).
struct CmsCommentsStickyComposerView: View {
    let block: CmsBlock
    let bottomClearance: CGFloat
    @EnvironmentObject private var runtime: CmsRuntime

    @State private var text = ""
    @State private var sending = false
    @State private var sendError: String?

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var querySlug: String { props.string("querySlug") ?? "" }
    private var mutationSlug: String { props.string("mutationSlug") ?? "" }
    private var bodyParam: String { props.string("bodyParam") ?? "body" }
    private var placeholder: String { props.string("placeholder") ?? "Add a comment…" }
    private var sourceQuerySlug: String? {
        props.string("sourceQuerySlug").flatMap { $0.isEmpty ? nil : $0 }
    }
    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Group {
            if bottomClearance > 0 {
                composerInner
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(runtime.theme.divider, lineWidth: 1)
                    )
                    .frame(maxWidth: 860)
                    .padding(.horizontal, 12)
                    .padding(.bottom, bottomClearance)
            } else {
                composerInner
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .top) { Divider() }
                    .background(runtime.theme.paper)
            }
        }
        .cmsInspectorID("Cms.comments.stickyComposer")
    }

    private var composerInner: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let sendError {
                Text(sendError)
                    .font(runtime.theme.font(size: 12, weight: .regular))
                    .foregroundStyle(runtime.theme.error)
            }
            HStack(spacing: 8) {
                TextField(placeholder, text: $text, axis: .vertical)
                    .font(runtime.theme.font(size: 16, weight: .regular))
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(runtime.theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disabled(sending)
                Button(action: send) {
                    if sending {
                        ProgressView()
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(canSend ? runtime.theme.primary : runtime.theme.textSecondary.opacity(0.35))
                    }
                }
                .buttonStyle(.plain)
                .disabled(sending || !canSend)
                .accessibilityLabel("Send Comment")
            }
        }
    }

    private func send() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !mutationSlug.isEmpty, !sending else { return }
        sending = true
        sendError = nil
        let params = CmsCommentsFormatting.buildParams(
            body: trimmed,
            bodyParam: bodyParam,
            paramMap: props.object("paramMap"),
            row: sourceQuerySlug.flatMap { runtime.recordRow(for: $0) } ?? [:]
        )
        Task {
            let outcome = await runtime.runMutationResult(mutationSlug, params: params)
            await MainActor.run {
                sending = false
                switch outcome {
                case .success:
                    text = ""
                    if !querySlug.isEmpty { runtime.invalidate(querySlug) }
                case .failure(let refusal):
                    sendError = refusal.message
                }
            }
        }
    }
}

enum CmsCommentsFormatting {
    static func buildParams(
        body: String,
        bodyParam: String,
        paramMap: [String: CmsJSON]?,
        row: [String: CmsJSON]
    ) -> [String: CmsJSON] {
        var params: [String: CmsJSON] = [bodyParam: CmsParameterKinds.typedParam(body, type: "string")]
        if let paramMap {
            for (k, v) in paramMap {
                let raw = CmsCards.text(v)
                if raw.hasPrefix("{"), raw.hasSuffix("}") {
                    let col = String(raw.dropFirst().dropLast())
                    if let resolved = row[col] {
                        params[k] = CmsParameterKinds.typedParam(CmsCards.text(resolved), type: "string")
                    }
                } else if !raw.isEmpty {
                    params[k] = CmsParameterKinds.typedParam(raw, type: "string")
                }
            }
        }
        return params
    }

    static func shortTime(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let date: Date?
        if let num = Double(trimmed), num > 0 {
            date = Date(timeIntervalSince1970: num > 1_000_000_000_000 ? num / 1000.0 : num)
        } else {
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            date = parser.date(from: trimmed) ?? ISO8601DateFormatter().date(from: trimmed)
        }
        guard let date else { return trimmed }
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        return rel.localizedString(for: date, relativeTo: Date())
    }
}
