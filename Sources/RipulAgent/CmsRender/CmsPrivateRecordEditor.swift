import SwiftUI

/// These bindings only point at the live receipt. Never populate ordinary
/// inputs, render templates, register restoration or serialize a draft here.
struct CmsPrivateRecordEditor: View {
    @ObservedObject var editor: CmsPrivateRecord
    let title: String
    let close: (Bool) -> Void
    @Environment(\.scenePhase) private var scene
    @State private var error: CmsApiFailure?
    @State private var saving = false
    @State private var savingTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if editor.isClosed {
                    if error == nil && !saving { Text(CmsApiFailure.closed.localizedDescription) }
                } else if scene == .active {
                    ForEach(editor.fields) { field in control(field) }
                        .disabled(saving)
                }
            }
            Section {
                if let error {
                    Text(error.localizedDescription).foregroundStyle(.secondary)
                }
                if saving {
                    ProgressView("Saving")
                } else if !editor.isClosed {
                    Button("Save") { save() }.disabled(!editor.isChanged)
                }
                Button(editor.isClosed ? "Close" : "Cancel", role: .cancel) {
                    editor.dismiss()
                    close(false)
                }.disabled(saving)
            }
        }
        .privacySensitive()
        .cmsInteractiveDismissDisabled(saving)
        .onDisappear {
            editor.dismiss()
            savingTask?.cancel()
            savingTask = nil
        }
    }

    @ViewBuilder
    private func control(_ field: CmsPrivateReceipt.Field) -> some View {
        switch field.kind {
        case .boolean:
            if editor.value(field.id)?.boolValue == nil {
                RipulPicker(field.label, selection: Binding<Bool?>(
                    get: { editor.value(field.id)?.boolValue },
                    set: { editor.change(field.id, to: $0.map(CmsJSON.bool) ?? .null) }
                )) {
                    Text("Choose").tag(nil as Bool?)
                    Text("Yes").tag(true as Bool?)
                    Text("No").tag(false as Bool?)
                }.pickerStyle(.menu)
            } else {
                Toggle(field.label, isOn: Binding(get: { editor.value(field.id)?.boolValue ?? false },
                                                  set: { editor.change(field.id, to: .bool($0)) }))
            }
        case .choice:
            RipulPicker(field.label, selection: text(field)) {
                if !field.required || editor.value(field.id) == .null { Text("Choose").tag("") }
                ForEach(field.choices, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
        case .text, .decimal, .integer:
            VStack(alignment: .leading) {
                Text(field.label).font(.subheadline)
                SecureField(field.label, text: text(field))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(field.kind == .text ? .default : .numbersAndPunctuation)
                    #endif
            }
        }
    }

    private func text(_ field: CmsPrivateReceipt.Field) -> Binding<String> {
        Binding(get: {
            switch editor.value(field.id) {
            case .number(let number)?: return Int(exactly: number).map(String.init) ?? ""
            case .string(let text)?: return text
            default: return ""
            }
        }, set: { value in
            let text = field.kind == .decimal ? value.replacingOccurrences(of: ",", with: ".") : value
            editor.change(field.id, to: .string(text))
        })
    }

    private func save() {
        guard !saving, !editor.isClosed else { return }
        saving = true
        error = nil
        savingTask = Task { @MainActor in
            do {
                try await editor.save()
                if !Task.isCancelled { close(true) }
            } catch let failure {
                if !Task.isCancelled { error = failure as? CmsApiFailure ?? .unconfirmed }
            }
            saving = false
            savingTask = nil
        }
    }
}
