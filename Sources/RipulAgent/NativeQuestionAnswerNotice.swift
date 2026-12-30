import SwiftUI

/// Structured payload for late question answers and approval/sharing resumes
/// (`notifications/questionAnswerNotice.ts` -> `nativeChatMessageForwarder.ts`).
///
/// Mirrors `NativeTrainyardNotice`: replaces the raw LLM resume prose
/// ("The answer to your earlier question ... Carry on with what you were doing.")
/// with a compact, scannable Quote-over-Answer card that matches Ripul's native
/// `ReplyQuote` and `NativeEdgeCutIn` design language.
public struct NativeQuestionAnswerNotice: Equatable {
    public enum Kind: String, Equatable {
        case question
        case approval
        case share
    }

    public enum Outcome: String, Equatable {
        case answered
        case approved
        case denied
        case shared
    }

    public struct Decision: Equatable {
        public let level: String
        public let label: String
        public let title: String?

        public init(level: String, label: String, title: String? = nil) {
            self.level = level
            self.label = label
            self.title = title
        }

        public init?(dict: [String: Any]) {
            guard let level = Self.nonEmpty(dict["level"]),
                  let label = Self.nonEmpty(dict["label"]) else { return nil }
            self.level = level
            self.label = label
            self.title = Self.nonEmpty(dict["title"])
        }

        private static func nonEmpty(_ raw: Any?) -> String? {
            guard let s = raw as? String else { return nil }
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    public let kind: Kind
    public let outcome: Outcome
    public let responseKey: String?
    public let header: String?
    public let question: String
    public let answer: String
    public let answers: [String]
    public let answerDescription: String?
    public let answeredBy: String?
    public let answeredByUserId: String?
    public let answeredByAvatarUrl: String?
    public let showAnsweredBy: Bool
    public let decision: Decision?

    public init(
        kind: Kind,
        outcome: Outcome,
        responseKey: String? = nil,
        header: String? = nil,
        question: String,
        answer: String,
        answers: [String] = [],
        answerDescription: String? = nil,
        answeredBy: String? = nil,
        answeredByUserId: String? = nil,
        answeredByAvatarUrl: String? = nil,
        showAnsweredBy: Bool = false,
        decision: Decision? = nil
    ) {
        self.kind = kind
        self.outcome = outcome
        self.responseKey = responseKey
        self.header = header
        self.question = question
        self.answer = answer
        self.answers = answers
        self.answerDescription = answerDescription
        self.answeredBy = answeredBy
        self.answeredByUserId = answeredByUserId
        self.answeredByAvatarUrl = answeredByAvatarUrl
        self.showAnsweredBy = showAnsweredBy
        self.decision = decision
    }

    public init?(dict: [String: Any]) {
        guard let kindStr = dict["kind"] as? String,
              let kind = Kind(rawValue: kindStr),
              let outcomeStr = dict["outcome"] as? String,
              let outcome = Outcome(rawValue: outcomeStr),
              let answer = Self.nonEmpty(dict["answer"]) else {
            return nil
        }
        self.kind = kind
        self.outcome = outcome
        self.responseKey = Self.nonEmpty(dict["responseKey"])
        self.header = Self.nonEmpty(dict["header"])
        self.question = (dict["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.answer = answer
        let rawAnswers = (dict["answers"] as? [Any])?.compactMap { Self.nonEmpty($0) } ?? []
        self.answers = rawAnswers.count >= 2 ? rawAnswers : []
        self.answerDescription = Self.nonEmpty(dict["answerDescription"])
        self.answeredBy = Self.nonEmpty(dict["answeredBy"])
        self.answeredByUserId = Self.nonEmpty(dict["answeredByUserId"])
        self.answeredByAvatarUrl = Self.nonEmpty(dict["answeredByAvatarUrl"])
        self.showAnsweredBy = dict["showAnsweredBy"] as? Bool ?? false
        self.decision = (dict["decision"] as? [String: Any]).flatMap(Decision.init(dict:))
    }

    private static func nonEmpty(_ raw: Any?) -> String? {
        guard let s = raw as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var tabLabel: String {
        switch kind {
        case .question: return "Answer"
        case .approval: return "Approval"
        case .share: return "Shared"
        }
    }

    public var tabSymbol: String {
        switch kind {
        case .question: return "checkmark.bubble.fill"
        case .approval: return outcome == .denied ? "xmark.shield.fill" : "checkmark.shield.fill"
        case .share: return "rectangle.on.rectangle.angled"
        }
    }

    public var heroSymbol: String {
        switch outcome {
        case .denied: return "xmark"
        case .approved: return "checkmark.shield.fill"
        case .shared, .answered: return "checkmark"
        }
    }

    public var accentColor: Color {
        switch outcome {
        case .approved: return Color.ripul(.success)
        case .denied: return Color.ripul(.danger)
        case .shared, .answered: return NativeChatNoticeSender.answer.tintColor
        }
    }

    public var quoteEyebrow: String {
        if let header, !header.isEmpty {
            return kind == .question ? "\(header) · Question" : header
        }
        switch kind {
        case .question: return "Question"
        case .approval: return "Approval request"
        case .share: return "Sharing request"
        }
    }

    public var isLongQuestion: Bool {
        question.count > 115 || question.contains("\n")
    }

    public var showsAttribution: Bool {
        showAnsweredBy && answeredBy != nil
    }

    public struct StatusBadge: Equatable {
        public let label: String
        public let symbol: String?
        public let isDecision: Bool
    }

    public var statusBadge: StatusBadge? {
        if let decision {
            return StatusBadge(label: decision.label, symbol: "arrow.triangle.branch", isDecision: true)
        }
        switch outcome {
        case .approved: return StatusBadge(label: "Approved", symbol: nil, isDecision: false)
        case .denied: return StatusBadge(label: "Denied", symbol: nil, isDecision: false)
        case .shared: return StatusBadge(label: "Shared", symbol: nil, isDecision: false)
        case .answered: return nil
        }
    }

    public var showsMetaRow: Bool {
        showsAttribution || statusBadge != nil
    }
}

/// Native Quote-over-Answer card for late question answers and approval/sharing resumes.
///
/// Uses non-clipping `.background(..., in: cardShape)` + `.overlay(cardShape.strokeBorder(...))`
/// to avoid Core Animation offscreen rounded-clip passes during chat scrolling.
@available(iOS 17.0, macOS 14.0, *)
struct NativeQuestionAnswerNoticeCard: View {
    let notice: NativeQuestionAnswerNotice
    let deliveryStatus: String?
    let isHighlighted: Bool
    var cornerRadius: CGFloat = 10
    var hasTopSenderTab: Bool = false
    let onJumpToQuestion: (String) -> Void
    let onToggleToolbar: (CGPoint) -> Void

    @NativeRowState("questionAnswer.questionExpanded") private var questionExpanded = false

    private var borderStroke: Color {
        isHighlighted ? Color.ripul(.info) : Color.ripul(.separator)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    private var trimmedDeliveryStatus: String? {
        guard let raw = deliveryStatus?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                if !notice.question.isEmpty {
                    quotedQuestionSection
                }

                answerHeroSection
                    .contentShape(Rectangle())
                    .nativeRowTap { onToggleToolbar($0) }

                if notice.showsMetaRow {
                    metaRowSection
                        .contentShape(Rectangle())
                        .nativeRowTap { onToggleToolbar($0) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, hasTopSenderTab ? 15 : 11)
            .padding(.bottom, 11)

            if let status = trimmedDeliveryStatus {
                Rectangle()
                    .fill(Color.ripul(.separator).opacity(0.65))
                    .frame(height: 1)
                deliveryFooter(status)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: cardShape)
        .overlay(cardShape.strokeBorder(borderStroke, lineWidth: isHighlighted ? 2 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeQuestionAnswerNotice.card")
    }

    // MARK: - Quoted Question

    private var quotedQuestionSection: some View {
        let headerAndBody = VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                Text(notice.quoteEyebrow)
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(notice.accentColor)
                    .lineLimit(1)
                    .accessibilityIdentifier("NativeQuestionAnswerNotice.eyebrow")

                Spacer(minLength: 4)

                if notice.responseKey != nil {
                    HStack(spacing: 2) {
                        Text("Jump")
                        Image(systemName: "arrow.up.right")
                            .font(.ripulIcon(size: 9, weight: .semibold))
                    }
                    .font(.ripul(.caption2, weight: .medium))
                    .foregroundStyle(.ripul(.textSecondary))
                    .fixedSize()
                    .accessibilityIdentifier("NativeQuestionAnswerNotice.jump")
                }
            }

            Text(QuestionCardMarkdown.inlineAttributed(notice.question))
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
                .multilineTextAlignment(.leading)
                .lineLimit(questionExpanded ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("NativeQuestionAnswerNotice.question")
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        return HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(notice.accentColor)
                .frame(width: 3)
                .padding(.vertical, 4)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 4) {
                if let key = notice.responseKey {
                    headerAndBody
                        .contentShape(Rectangle())
                        .onTapGesture { onJumpToQuestion(key) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Jumps to the original question card")
                        .accessibilityIdentifier("NativeQuestionAnswerNotice.quote.\(key)")
                } else {
                    headerAndBody
                        .contentShape(Rectangle())
                        .nativeRowTap { onToggleToolbar($0) }
                        .accessibilityIdentifier("NativeQuestionAnswerNotice.quote")
                }

                if notice.isLongQuestion {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            questionExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(questionExpanded ? "Show less" : "Show full question")
                            Image(systemName: questionExpanded ? "chevron.up" : "chevron.down")
                                .font(.ripulIcon(size: 9, weight: .semibold))
                        }
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(notice.accentColor)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("NativeQuestionAnswerNotice.expandQuestion")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            notice.accentColor.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    // MARK: - Hero Answer

    private var answerHeroSection: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: notice.heroSymbol)
                .font(.ripulIcon(size: 11, weight: .bold))
                .foregroundStyle(notice.accentColor)
                .frame(width: 22, height: 22)
                .background(notice.accentColor.opacity(0.16), in: Circle())
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                if notice.answers.count >= 2 {
                    NativeJobMetaFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(Array(notice.answers.enumerated()), id: \.offset) { _, choice in
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark")
                                    .font(.ripulIcon(size: 10, weight: .bold))
                                    .foregroundStyle(notice.accentColor)
                                Text(choice)
                                    .font(.ripul(.footnote, weight: .semibold))
                                    .foregroundStyle(.ripul(.text))
                                    .lineLimit(2)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(notice.accentColor.opacity(0.14), in: Capsule())
                            .overlay(Capsule().strokeBorder(notice.accentColor.opacity(0.3), lineWidth: 1))
                            .accessibilityIdentifier("NativeQuestionAnswerNotice.answerPill")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("NativeQuestionAnswerNotice.answerPills")
                } else {
                    Text(notice.answer)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("NativeQuestionAnswerNotice.answer")

                    if let description = notice.answerDescription {
                        Text(QuestionCardMarkdown.inlineAttributed(description))
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("NativeQuestionAnswerNotice.answerDescription")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Attribution & Decision / Outcome Badge

    private var metaRowSection: some View {
        HStack(alignment: .center, spacing: 8) {
            if notice.showsAttribution, let name = notice.answeredBy {
                HStack(spacing: 6) {
                    RipulAvatarView(
                        name: name,
                        avatarUrl: notice.answeredByAvatarUrl,
                        identity: notice.answeredByUserId ?? name,
                        size: 18
                    )
                    Text(name)
                        .font(.ripul(.caption, weight: .medium))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                }
                .accessibilityIdentifier("NativeQuestionAnswerNotice.answeredBy")
            }

            Spacer(minLength: 4)

            if let badge = notice.statusBadge {
                let badgeTint: Color = badge.isDecision ? Color.ripul(.accent) : notice.accentColor
                HStack(spacing: 4) {
                    if let symbol = badge.symbol {
                        Image(systemName: symbol)
                            .font(.ripulIcon(size: 10, weight: .semibold))
                    }
                    Text(badge.label)
                        .font(.ripul(.caption2, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(badgeTint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(badgeTint.opacity(0.14), in: Capsule())
                .fixedSize()
                .accessibilityIdentifier("NativeQuestionAnswerNotice.badge")
            }
        }
    }

    // MARK: - Delivery Footer

    private func deliveryFooter(_ status: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "clock")
                .font(.ripulIcon(size: 11, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
            Text(status)
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.text).opacity(0.025))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("NativeQuestionAnswerNotice.deliveryFooter")
    }
}
