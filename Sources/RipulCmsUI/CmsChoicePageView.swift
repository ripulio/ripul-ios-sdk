import SwiftUI

/// Two ordinary pushes on the form's stack. Selecting the current option
/// opens it too. Neither push changes the form while the user is browsing.
struct CmsChoicePageView: View {
    @ObservedObject var runtime: CmsRuntime
    let page: CmsChoicePage
    let draft: CmsChoicePage.Draft
    let style: CmsMasthead.Style
    let saved: (CmsChoicePage.Draft) -> Void

    var body: some View {
        let theme = runtime.theme
        List(page.selector.options?.choices ?? [], id: \.value) { option in
            NavigationLink {
                CmsChoiceDetailView(runtime: runtime, page: page, style: style, option: option,
                                    draft: page.editing(option, from: draft), saved: saved)
                    .environmentObject(runtime)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(option.label ?? option.value)
                        .font(theme.font(size: 17, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    if let line = option.description {
                        Text(line)
                            .font(theme.font(size: 15, weight: .regular))
                            .foregroundStyle(theme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(theme.paper))
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        #if os(iOS)
        .listRowSpacing(12)
        #endif
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .modifier(CmsMastheadChrome(style: style, theme: theme, title: page.spec.title, subtitle: page.spec.subtitle))
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CmsNavigationBack(runtime: runtime, joinsTitle: style.leadingTitle,
                                    words: style.lightStatusBar ? theme.color(role: style.text) : nil))
        #endif
    }
}

private struct CmsChoiceDetailView: View {
    @ObservedObject var runtime: CmsRuntime
    let page: CmsChoicePage
    let style: CmsMasthead.Style
    let option: CmsColumnChoice
    @State var draft: CmsChoicePage.Draft
    let saved: (CmsChoicePage.Draft) -> Void

    @State private var saving = false
    @State private var error: String?
    @State private var attempted = false

    var body: some View {
        let theme = runtime.theme
        let check = page.validated(draft)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(option.label ?? option.value).foregroundStyle(theme.accent)
                    if let description = option.description {
                        Text(description).cmsLettered(theme, .formSmallPrint).foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                    }
                }
                .padding(.vertical, 10)
                ForEach(Array(page.visible(draft).dropFirst())) { field in
                    editor(field)
                    if attempted, check.missing.contains(field.name) {
                        Text(CmsActionForm.missing(field.displayLabel)).cmsLettered(theme, .formError).foregroundStyle(theme.formError(theme.error))
                    }
                }
                if let line = page.text(draft, explanation: true) {
                    Text(line).cmsLettered(theme, .formSmallPrint).foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                }
                if let error {
                    Text(error).cmsLettered(theme, .formError).foregroundStyle(theme.formError(theme.error))
                } else if attempted, let issue = check.errors.first {
                    Text(issue.message).cmsLettered(theme, .formError).foregroundStyle(theme.formError(theme.error))
                }
                HStack {
                    Spacer()
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            attempted = true
                            guard check.ready else { return }
                            save(check)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .tint(theme.primary)
                    }
                }
                .padding(.vertical, 10)
            }
            .listRowBackground(theme.paper)
        }
        .disabled(saving)
        .cmsInteractiveDismissDisabled(saving)
        .modifier(CmsMastheadChrome(style: style, theme: theme, title: page.spec.title,
                                    subtitle: page.selector.displayLabel, listTopMargin: 20))
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CmsNavigationBack(runtime: runtime, joinsTitle: style.leadingTitle,
                                    words: style.lightStatusBar ? theme.color(role: style.text) : nil, busy: saving))
        #endif
    }

    @ViewBuilder private func editor(_ field: CmsActionInputDef) -> some View {
        let name = field.name
        if CmsActionForm.control(for: field) == .date {
            DatePicker(field.displayLabel, selection: Binding(get: {
                if case .date(let value?) = draft[name] { return value }
                return Date()
            }, set: { draft[name] = .date($0); error = nil }), displayedComponents: .date)
        } else {
            CmsRecordChoicePicker(runtime: runtime, input: field, label: field.displayLabel,
                                  selection: Binding(get: {
                if case .text(let value) = draft[name] { return value }
                return ""
            }, set: { draft[name] = .text($0); error = nil }),
                                  formValues: CmsActionForm.showValues(page.inputs, draft: draft),
                                  labelFor: { $0 })
            .tint(runtime.theme.accent)
        }
    }

    private func save(_ check: CmsActionForm.Validation) {
        guard !saving else { return }
        saving = true
        error = nil
        let params = CmsActionForm.typedParams(page.saveInputs, values: check.values)
        Task {
            switch await runtime.runMutation(page.spec.mutationSlug, params: params) {
            case .done(_, let message):
                runtime.showNotice(message)
                saved(draft)
            case .failed(let reason):
                saving = false
                error = reason
            }
        }
    }
}
