import RipulCmsCore
import SwiftUI

/// The change beside a number: a pill in the colour of the news. On a filled tile it has the page's own ground, so the
/// colour still reads.
struct CmsKpiChangePill: View {
    let change: CmsKpiFigures.Change
    let theme: CmsPortalTheme
    var onFill = false

    var body: some View {
        let colour: Color = switch change.tone {
        case .good: theme.color(role: .success)
        case .bad: theme.color(role: .error)
        case .neutral: theme.textSecondary
        }
        Text(change.text)
            .font(theme.font(exactly: 12, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(colour)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background(onFill ? theme.paper : colour.opacity(0.14), in: Capsule())
            .cmsInspectorID("Cms.kpiStrip.change")
    }
}

/// A number with its change after it, or under it where the two don't fit on a line.
struct CmsKpiFigure<Number: View>: View {
    let change: CmsKpiFigures.Change?
    let theme: CmsPortalTheme
    let alignment: HorizontalAlignment
    var onFill = false
    @ViewBuilder let number: Number

    var body: some View {
        if let change {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    number.fixedSize()
                    CmsKpiChangePill(change: change, theme: theme, onFill: onFill).fixedSize()
                }
                VStack(alignment: alignment, spacing: 2) {
                    number
                    CmsKpiChangePill(change: change, theme: theme, onFill: onFill)
                }
            }
        } else {
            number
        }
    }
}

/// How close a number is to its goal: a bar, what the goal is, and the per cent.
struct CmsKpiGoalBar: View {
    let goal: CmsKpiFigures.Goal
    /// The figure it belongs to, for VoiceOver.
    let name: String
    let label: String
    let bar: Color
    let track: Color
    let words: Color
    let font: Font

    var body: some View {
        VStack(spacing: 3) {
            Capsule().fill(track)
                .overlay { Done(fraction: goal.fraction).fill(bar) }
                .frame(height: 6)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(goal.percent)%").fontWeight(.bold).monospacedDigit()
            }
            .font(font)
            .foregroundStyle(words)
        }
        .padding(.top, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(label)")
        .accessibilityValue("\(goal.percent)%")
        .cmsInspectorID("Cms.kpiStrip.goal")
    }

    /// The part of the bar that is done, from its start.
    private struct Done: Shape {
        let fraction: Double

        func path(in rect: CGRect) -> Path {
            let done = CGRect(x: rect.minX, y: rect.minY, width: rect.width * fraction, height: rect.height)
            return Path(roundedRect: done, cornerRadius: min(done.width, done.height) / 2)
        }
    }
}
