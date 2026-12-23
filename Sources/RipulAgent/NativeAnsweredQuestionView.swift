import SwiftUI

/// A completed question is a readable record. Its original controls are context,
/// not disabled inputs, and its disclosure survives chat row recycling.
@available(iOS 16.0, macOS 14.0, *)
struct NativeAnsweredQuestionView<AdditionalContext: View>: View {
    let ask: NativeAskUser
    let messageId: String
    @ViewBuilder let additionalContext: () -> AdditionalContext

    @NativeRowState("question.showOriginal") private var showOriginal = false

    var body: some View {
        let answer = ask.answerSummary
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                let headerTitle = ask.answeredBy.flatMap { $0.isEmpty ? nil : "Answered by \($0)" }
                    ?? (ask.isPermission ? (ask.permissionStatus ?? "Answered") : "Answered")
                Label(headerTitle, systemImage: "checkmark.circle.fill")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.success))
                Spacer(minLength: 0)
                if ask.multiSelect, !answer.options.isEmpty {
                    Text(answer.options.count == ask.options.count
                         ? "All \(answer.options.count) selected"
                         : "\(answer.options.count) of \(ask.options.count) selected")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .accessibilityIdentifier("NativeChat.askUser.answered.\(messageId)")

            if let recipients = ask.recipients, !recipients.isEmpty {
                Label("Asked of \(ListFormatter.localizedString(byJoining: recipients))", systemImage: "person.fill")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .accessibilityIdentifier("NativeChat.askUser.askedOf.\(messageId)")
            }

            // Keep a short question visible for answers such as Yes/No. The full
            // Markdown question remains available in the disclosure below.
            if !ask.question.isEmpty {
                Text(QuestionCardMarkdown.previewAttributed(ask.question))
                    .font(.ripul(.subheadline, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(2)
            }

            if ask.passwordInput {
                Label("Private answer sent", systemImage: "lock.fill")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
            } else {
                ForEach(answer.options) { option in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.ripulIcon(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.success))
                            .accessibilityHidden(true)
                        Text(option.label)
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.text))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Selected: \(option.label)")
                    .accessibilityIdentifier("NativeChat.askUser.answerOption.\(option.id)")
                }
                if let text = answer.text {
                    Text(text)
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.text))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("NativeChat.askUser.answerText.\(messageId)")
                }
            }

            Divider()
            DisclosureGroup(isExpanded: $showOriginal) {
                VStack(alignment: .leading, spacing: 10) {
                    if !ask.question.isEmpty {
                        NativeChatMarkdownBody(content: ask.question)
                            .equatable()
                            .nativeChatRowStateScope("originalQuestion")
                    }
                    ForEach(ask.options) { option in
                        originalOption(option, selected: answer.options.contains { $0.id == option.id })
                    }
                    additionalContext()
                }
                .padding(.top, 8)
            } label: {
                Text("Original question & options")
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("NativeChat.askUser.original.\(messageId)")
        }
    }

    private func originalOption(_ option: NativeAskUser.Option, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: selected ? "checkmark" : "minus")
                .font(.ripulIcon(.caption, weight: .semibold))
                .foregroundStyle(selected ? Color.ripul(.success) : Color.ripul(.textSecondary))
                .padding(.top, 3)
                .accessibilityLabel(selected ? "Selected" : "Not selected")
            VStack(alignment: .leading, spacing: 4) {
                Text(option.label)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
                if let description = option.description, !description.isEmpty {
                    Text(QuestionCardMarkdown.inlineAttributed(description))
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                if let image = option.image, image.hasPrefix("https://") {
                    NativeChatChoiceImage(source: image)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
