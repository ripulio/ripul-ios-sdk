import SwiftUI
import RipulAgentCore
import RipulCmsUI
import RipulThemeKit
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Composer prompt insertion environment hook

// MARK: - Inline `finding` card for Native Chat (twin of PureFindingView.tsx)

package struct CmsFindingBadges: View {
    package let severity: String?
    package let category: String?

    package var body: some View {
        if severity == nil && category == nil {
            Text("FINDING")
                .font(.ripul(.caption2, weight: .semibold))
                .kerning(0.5)
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.eyebrow")
        } else {
            HStack(spacing: 6) {
                if let severity {
                    let color = Self.severityColor(severity)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(color)
                            .frame(width: 6.5, height: 6.5)
                        Text(Self.severityLabel(severity))
                            .font(.ripul(.caption2, weight: .semibold))
                            .foregroundStyle(color)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(color.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 1))
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.severity")
                }

                if let category {
                    Text(Self.categoryLabel(category))
                        .font(.ripul(.caption2, weight: .medium))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.ripul(.surfaceSunken), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                        .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.category")
                }
            }
        }
    }

    static func severityColor(_ severity: String) -> Color {
        switch severity {
        case "critical": return Color.ripul(.danger)
        case "high": return Color.ripul(.warning)
        case "medium", "info": return Color.ripul(.info)
        default: return Color.ripul(.textSecondary)
        }
    }

    static func severityLabel(_ severity: String) -> String {
        switch severity {
        case "critical": return "Critical"
        case "high": return "High"
        case "medium": return "Medium"
        case "low": return "Low"
        case "info": return "Info"
        default: return severity.capitalized
        }
    }

    static func categoryLabel(_ category: String) -> String {
        switch category {
        case "bug": return "Bug"
        case "performance": return "Performance"
        case "security": return "Security"
        case "enhancement": return "Enhancement"
        case "tech-debt": return "Tech debt"
        case "ux": return "UX"
        case "docs": return "Docs"
        case "tests": return "Tests"
        case "architecture": return "Architecture"
        case "analysis": return "Analysis"
        default: return category.capitalized
        }
    }

    package init(severity: String?, category: String?) {
        self.severity = severity
        self.category = category
    }
}

/// Pure, runtime-free progressive-disclosure finding card for inline `cms-block` messages.
package struct CmsFindingView: View {
    package let finding: CmsChatFindingBlock
    package var hideBadges: Bool = false

    @Environment(\.nativeChatInsertPrompt) private var insertPrompt
    @NativeRowState("cmsBlock.finding.expanded") private var storedExpanded: Bool? = nil
    @State private var addedNextStep = false
    @State private var addedResetTask: Task<Void, Never>? = nil

    private var isExpanded: Bool {
        storedExpanded ?? (finding.defaultExpanded ?? false)
    }

    private var fileCount: Int {
        finding.files?.count ?? 0
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hideBadges {
                CmsFindingBadges(severity: finding.severity, category: finding.category)
            }

            Text(finding.headline)
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.text))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.headline")

            Text(finding.summary)
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.summary")

            if let nextStep = finding.nextStep, !nextStep.isEmpty {
                if let insertPrompt {
                    let accentRole: RipulColorRole = addedNextStep ? .success : .accent
                    Button {
                        insertPrompt(nextStep)
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        withAnimation(.easeInOut(duration: 0.16)) {
                            addedNextStep = true
                        }
                        addedResetTask?.cancel()
                        addedResetTask = Task {
                            try? await Task.sleep(for: .milliseconds(1600))
                            guard !Task.isCancelled else { return }
                            withAnimation(.easeInOut(duration: 0.16)) {
                                addedNextStep = false
                            }
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.ripulIcon(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(accentRole))
                                .padding(.top, 2)
                            Text("\(Text("Next step: ").fontWeight(.semibold))\(nextStep)")
                                .font(.ripul(.footnote))
                                .foregroundStyle(.ripul(.text))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 3) {
                                if addedNextStep {
                                    Image(systemName: "checkmark")
                                        .font(.ripulIcon(.caption2, weight: .bold))
                                }
                                Text(addedNextStep ? "Added" : "Add")
                                    .font(.ripul(.caption2, weight: .semibold))
                            }
                            .foregroundStyle(.ripul(accentRole))
                            .padding(.top, 1)
                            .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.nextStepAction")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color.ripul(accentRole).opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.ripul(accentRole).opacity(0.24), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add next step to composer: \(nextStep)")
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.nextStep")
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.ripul(.separator))
                            .frame(width: 2.5)
                        Text("\(Text("Next step: ").fontWeight(.semibold).foregroundStyle(.ripul(.text)))\(nextStep)")
                            .font(.ripul(.footnote))
                            .foregroundStyle(.ripul(.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.nextStep")
                }
            }

            Divider()
                .padding(.top, 2)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    storedExpanded = !isExpanded
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down")
                        .font(.ripulIcon(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    Text("Technical details")
                        .font(.ripul(.footnote, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    if fileCount > 0 {
                        Text("· \(fileCount) \(fileCount == 1 ? "file" : "files")")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textTertiary))
                    }
                    Spacer(minLength: 4)
                    Text(isExpanded ? "Hide" : "Show")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textTertiary))
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Hide technical details" : "Show technical details")
            .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.toggleDetail")

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    NativeChatMarkdownBody(content: finding.detail, selectable: true)
                        .equatable()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.detail")

                    if let files = finding.files, !files.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                                Text(file)
                                    .font(.ripul(.caption, family: .code))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Color.ripul(.surfaceSunken),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.ripul(.separator), lineWidth: 1)
                                    )
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .textSelection(.enabled)
                        .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.files")
                    }
                }
                .padding(.top, 2)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.finding.detailSection")
            }
        }
        .onDisappear {
            addedResetTask?.cancel()
            addedResetTask = nil
        }
    }

    package init(finding: CmsChatFindingBlock, hideBadges: Bool = false) {
        self.finding = finding
        self.hideBadges = hideBadges
    }
}
