#if os(iOS)
import SwiftUI

/// A short answer opposite its label. The choice's presentation is independent
/// of the surrounding form, so opening a field does not replace the page.
struct CmsFormValueRow: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    let tint: Color
    @Binding var selection: String
    /// Nil where none is given: the row says so, and a tap gives the usual one to change (`usual`).
    @Binding var date: Date?
    var usual: () -> Date = { Date() }
    @Binding var toggle: Bool
    let placeholder: String
    /// What a switch says when it is on, where that is more than On: the calendar a copy goes to.
    var on: String? = nil
    @State private var open = false
    @Environment(\.dynamicTypeSize) private var textSize

    private var options: [CmsColumnChoice] { input.options?.choices ?? [] }
    private var selected: CmsColumnChoice? { options.first { $0.value == selection } }
    private var symbols: Bool { input.choiceStyle == "symbolGrid" }

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 2) {
            layout {
                Text(input.displayLabel).font(theme.lettered(.formLabel, theme.font(.footnote))).cmsFormLabel(theme).fixedSize(horizontal: false, vertical: true)
                if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                control.cmsLettered(theme, .formValue)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            if let detail = input.detail, !detail.isEmpty {
                Text(detail).font(theme.lettered(.formHint, theme.font(.footnote))).foregroundStyle(theme.formHint(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            CmsFormLine(theme: theme)
        }
        .cmsInspectorID("Cms.recordForm.value." + input.name)
    }

    @ViewBuilder private var control: some View {
        switch CmsActionForm.control(for: input) {
        case .text:
            TextField(input.displayLabel, text: $selection, prompt: theme.formPrompt(placeholder) ?? Text(placeholder))
                .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                .frame(minHeight: 44)
        case .toggle:
            Button { toggle.toggle() } label: {
                // The picture is at the row's end, as on the rows beside it.
                HStack(spacing: 8) {
                    Text(toggle ? on ?? "On" : "Off")
                    Image(systemName: input.icon ?? (toggle ? "checkmark.circle" : "circle"))
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(input.displayLabel)
            .accessibilityValue(toggle ? on ?? "On" : "Off")
        case .dateTime:
            Button { if date == nil { date = usual() }; open = true } label: {
                HStack(spacing: 8) {
                    Text(date.map { CmsFormText.show(number: nil, moment: $0, format: input.asksTimeOnly ? "HH:mm" : "EEE d MMM, HH:mm") } ?? placeholder)
                        .minimumScaleFactor(0.78)
                    Image(systemName: input.icon ?? (input.asksTimeOnly ? "clock" : "calendar"))
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .cmsAnchoredPopover(isPresented: $open, tint: tint, popoverSize: CmsFloatingDatePicker.popoverSize) {
                CmsFloatingDatePicker(label: input.displayLabel, selection: Binding(get: { date ?? usual() }, set: { date = $0 }), lower: nil, dateOnly: false,
                                      timeOnly: input.asksTimeOnly, theme: theme, clear: input.isRequired ? nil : { date = nil; open = false }) {
                    open = false
                }
            }
        case .choice:
            choice
        default: EmptyView()
        }
    }

    @ViewBuilder private var choice: some View {
        let trigger = Button { open = true } label: {
            HStack(spacing: 8) {
                if symbols { Image(systemName: selected?.icon ?? placeholder) }
                else { Text(selected?.label ?? selected?.value ?? placeholder) }
                Image(systemName: input.icon ?? "chevron.down").font(.subheadline)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(input.displayLabel)
        .accessibilityValue(selected?.label ?? selected?.value ?? placeholder)
        if symbols {
            trigger.cmsSheet(isPresented: $open, size: .form) {
                VStack(spacing: 12) {
                    Text(input.detail ?? input.displayLabel).font(theme.font(.headline, weight: .semibold))
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 50))]) {
                            ForEach(options, id: \.value) { item in
                                Button { select(item.value) } label: {
                                    Image(systemName: item.icon ?? item.value)
                                        .frame(width: 50, height: 50)
                                        .background(tint.opacity(item.value == (selected?.value ?? placeholder) ? 0.27 : 0.08),
                                                    in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.label ?? item.value)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 24)
                .cmsSheetHeights([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        } else if input.choiceStyle == "actions" {
            trigger.ripulConfirmationDialog(input.displayLabel, isPresented: $open, titleVisibility: .visible) {
                if !input.isRequired { Button(placeholder) { select("") } }
                ForEach(options, id: \.value) { item in
                    Button(item.label ?? item.value) { select(item.value) }
                }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            trigger.cmsAnchoredPopover(isPresented: $open, tint: tint) {
                VStack(alignment: .leading, spacing: 0) {
                    if !input.isRequired { option(placeholder, value: "") }
                    ForEach(options, id: \.value) { item in
                        CmsFormLine(theme: theme)
                        option(item.label ?? item.value, value: item.value, detail: item.description, icon: item.icon)
                    }
                }
                .padding(.horizontal, 14)
                .frame(width: 300).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func option(_ label: String, value: String, detail: String? = nil, icon: String? = nil) -> some View {
        Button { select(value) } label: {
            HStack {
                if let icon { Image(systemName: icon).foregroundStyle(tint) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(theme.font(.body))
                    if let detail { Text(detail).font(theme.font(.footnote)).foregroundStyle(.secondary) }
                }
                Spacer()
                if selection == value { Image(systemName: "checkmark").foregroundStyle(tint) }
            }
            .frame(minHeight: 46).padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func select(_ value: String) {
        selection = value
        open = false
    }
}
#endif
