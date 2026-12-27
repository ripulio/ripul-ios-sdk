import SwiftUI
import RipulAgentCore
import RipulCmsUI

/// Native CMS block twins for Ripul's first-party platform blocks (`ripulBug`,
/// `ripulBugList`, `ripulQuestion`, `ripulDecision`, `ripulThread`, `htmlEmbed`),
/// registered in `CmsBlockRegistry` so they render natively inside any `CmsPageView`.

package struct CmsRipulBugBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let bugId = block.props.string("bugId") ?? "Bug"
        HStack(spacing: 8) {
            Image(systemName: "ladybug").foregroundStyle(.ripul(.accent))
            Text(bugId).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulBugListBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Live bugs"
        HStack(spacing: 8) {
            Image(systemName: "ladybug").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulQuestionBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Decision needed"
        let prompt = block.props.string("prompt") ?? ""
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.ripul(.headline))
            if !prompt.isEmpty {
                Text(prompt).font(.ripul(.subheadline)).foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulDecisionBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let num = block.props.double("decisionNumber").map { Int($0) }
        let title = block.props.string("title") ?? "Recorded decision"
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(.ripul(.success))
            if let num { Text("D\(num)").font(.ripul(.caption).weight(.bold)).foregroundStyle(.ripul(.success)) }
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.success).opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.success).opacity(0.35), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulThreadBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Discuss"
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsHtmlEmbedBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        CmsArtefactHtmlEmbedView(
            title: block.props.string("title"),
            caption: block.props.string("caption"),
            html: block.props.string("html") ?? "",
            height: CGFloat(block.props.double("height") ?? 320)
        )
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulChecklistBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Release checklist"
        HStack(spacing: 8) {
            Image(systemName: "checklist").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulComparisonBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Comparison"
        HStack(spacing: 8) {
            Image(systemName: "arrow.left.arrow.right").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulObservationBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let obsId = block.props.string("observationId") ?? "Observation"
        HStack(spacing: 8) {
            Image(systemName: "eye").foregroundStyle(.ripul(.accent))
            Text(obsId).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulObservationListBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Open observations"
        HStack(spacing: 8) {
            Image(systemName: "eye").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulBuildBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Recent builds"
        HStack(spacing: 8) {
            Image(systemName: "tram.fill").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulMetersBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Readiness meters"
        HStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.67percent").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}

package struct CmsRipulRegisterBlockView: View {
    package let block: CmsBlock
    package var body: some View {
        let title = block.props.string("title") ?? "Register"
        HStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle.portrait").foregroundStyle(.ripul(.accent))
            Text(title).font(.ripul(.subheadline).weight(.semibold))
            Spacer()
        }
        .padding(12)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.ripul(.separator), lineWidth: 1))
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}
