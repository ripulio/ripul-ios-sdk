#if os(iOS)
import SwiftUI

/// `type: "rating"`: stars, hearts or numbers to tap. VoiceOver raises and lowers it as one.
struct CmsRatingField: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    @Binding var text: String
    @Environment(\.isEnabled) private var isEnabled

    private var spec: CmsRating { input.rating ?? CmsRating() }

    var body: some View {
        let steps = spec.steps, chosen = CmsRating.answer(text, steps: steps) ?? 0
        let words = CmsRating.words(chosen, steps: steps, labels: spec.labels ?? [])
        // Two rows of them before one is too narrow for a finger.
        let across = steps > 7 ? (steps + 1) / 2 : steps
        VStack(alignment: .leading, spacing: 4) {
            CmsAnswerLabel(theme: theme, input: input)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(stride(from: 1, through: steps, by: across)), id: \.self) { first in
                    HStack(spacing: 4) {
                        ForEach(first..<min(first + across, steps + 1), id: \.self) { step in
                            Button { pick(step, chosen) } label: { face(step, chosen) }.buttonStyle(.borderless)
                        }
                    }
                }
                Text(words ?? (isEnabled ? input.placeholder ?? "Tap to rate" : "Not rated"))
                    .font(theme.words(.footnote, weight: words == nil ? .regular : .semibold)).monospacedDigit()
                    .foregroundStyle(words == nil ? theme.formHint(theme.textSecondary) : theme.textPrimary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(input.displayLabel)
            .accessibilityValue(words ?? "Not rated")
            .accessibilityAdjustableAction { way in
                guard isEnabled else { return }
                switch way {
                case .increment: text = String(min(steps, chosen + 1))
                case .decrement: text = chosen > 1 ? String(chosen - 1) : spec.allowClear == true ? "" : String(max(1, chosen))
                @unknown default: break
                }
            }
            .cmsInspectorID("Cms.rating")
        }
        .sensoryFeedback(.selection, trigger: text)
    }

    @ViewBuilder
    private func face(_ step: Int, _ chosen: Int) -> some View {
        let lit = step <= chosen
        if spec.icon == "number" {
            Text(String(step)).font(theme.words(.callout, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(step == chosen ? theme.primaryContrast : theme.textPrimary)
                .frame(maxWidth: 52, minHeight: 44)
                .background(step == chosen ? theme.primary : lit ? theme.primary.opacity(0.14) : theme.surfaceMuted,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        } else {
            let name = spec.icon == "heart" ? "heart" : "star"
            Image(systemName: lit ? name + ".fill" : name).resizable().scaledToFit().frame(width: 28, height: 28)
                .foregroundStyle(lit ? (spec.icon == "heart" ? theme.error : theme.warning) : theme.textSecondary)
                .frame(maxWidth: 48, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private func pick(_ step: Int, _ chosen: Int) { text = step == chosen && spec.allowClear == true ? "" : String(step) }
}
#endif
