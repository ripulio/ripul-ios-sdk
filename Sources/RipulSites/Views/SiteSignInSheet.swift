#if os(iOS)
import AuthenticationServices
import SwiftUI
import RipulCmsUI

/// Signing in at one of a site's websites, for the phones to show what that person sees. The form is the
/// one the site describes, step by step, as its own website asks it.
struct SiteSignInSheet: View {
    let door: SiteDoor
    @ObservedObject var signIn: CmsAccountSignIn
    let signedIn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var web
    @State private var answers: [String: String] = [:]
    @State private var typed = ""
    /// The button was pressed, so what is missing may be said.
    @State private var hasTried = false
    @State private var mayResend = true
    @FocusState private var focus: String?

    var body: some View {
        NavigationStack {
            Form {
                switch signIn.challenge {
                case .ask(let message, let choices): question(message, choices)
                case .prompt(let prompt): self.prompt(prompt)
                case nil: first
                }
            }
            .ripulThemedList()
            .navigationTitle(signIn.form.title ?? "Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .disabled(signIn.isBusy)
        }
        // Put away in the middle of being answered, it could sign somebody in with nothing to say so.
        .interactiveDismissDisabled(signIn.isBusy)
        .onAppear { focus = signIn.form.fields.first?.name }
        .onDisappear { signIn.startAgain() }
        .onChange(of: signIn.challenge) { _, next in
            hasTried = false
            typed = ""
            if case .prompt(let prompt) = next { focus = prompt.field.name }
        }
        .onChange(of: signIn.session) { _, session in
            guard session != nil else { return }
            dismiss()
            signedIn()
        }
        .task(id: signIn.resendAt) {
            guard let at = signIn.resendAt, at > .now else { mayResend = true; return }
            mayResend = false
            try? await Task.sleep(for: .seconds(at.timeIntervalSinceNow))
            if !Task.isCancelled { mayResend = true }
        }
        .accessibilityIdentifier("Sites.signIn")
    }

    // MARK: - Its steps

    @ViewBuilder private var first: some View {
        let asks = !signIn.form.fields.isEmpty, visits = signIn.form.providers?.isEmpty == false
        if asks {
            Section {
                ForEach(signIn.form.fields) { field in
                    input(field, Binding(get: { answers[field.name] ?? "" }, set: { answers[field.name] = $0 }), submit: start)
                }
                button(signIn.form.submitLabel ?? "Sign in", start)
            } footer: { RipulSectionFooter { notes(says: !visits) { trouble } } }
                .ripulThemedListRows()
        }
        if visits {
            Section {
                button("Continue at \(door.name)") { visit(inPrivate: false) }.accessibilityIdentifier("Sites.signIn.visit")
                button("Continue in Private") { visit(inPrivate: true) }.accessibilityIdentifier("Sites.signIn.private")
            } footer: {
                RipulSectionFooter {
                    notes(says: true) {
                        if !asks { trouble }
                        Text(verbatim: Self.howItOpens)
                    }
                }
            }
            .ripulThemedListRows()
        }
    }

    /// The browser's account outlives the session here, and whoever borrows a device should know. On a Mac the private
    /// window is asked of the person's own browser, and only Safari is known to keep to it.
    private static let howItOpens: String = {
        let how = "Its own sign-in opens here, as in a browser, and then you come straight back. Continue uses this device's browser: an account signed in to there, such as Google, stays signed in, even after you sign out here. For somebody else's account, use Continue in Private, and"
        #if targetEnvironment(macCatalyst)
        return how + " Safari keeps nothing of it."
        #else
        return how + " the browser keeps nothing of it."
        #endif
    }()

    private func notes<Notes: View>(says: Bool, @ViewBuilder _ notes: () -> Notes) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            notes()
            if says {
                Text("This signs in to \(door.name) itself. The phones then show that person's own data, and what you press while using the app really happens. Some services keep one sign-in at a time, so it may sign the person out elsewhere.")
            }
        }
    }

    /// On the site's own page. Google and Apple sign in to one website, and nowhere else.
    ///
    /// With the device's own browser, whoever it is signed in to Google as is a tap away. In private, whoever signs in
    /// leaves nothing in that browser: for looking at the site as somebody else.
    private func visit(inPrivate: Bool) {
        guard let visit = signIn.visit(from: Self.scheme) else { return }
        Task {
            // Closed without signing in, there is nothing to say.
            guard let back = try? await web.authenticate(using: visit.url, callbackURLScheme: visit.scheme, preferredBrowserSession: inPrivate ? .ephemeral : .shared) else { return }
            await signIn.finish(visit, with: back)
        }
    }

    /// This app's own address: Ripul's, or its second copy's.
    static let scheme: String = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.first { $0.hasPrefix("ripul") } ?? "ripul"
    }()

    private func question(_ message: String, _ choices: [CmsAccountSignInChallenge.Choice]) -> some View {
        Section {
            Text(verbatim: message).foregroundStyle(.ripul(.text))
            ForEach(choices) { choice in button(choice.label) { Task { await signIn.answer(choice.value) } } }
        } footer: { RipulSectionFooter { trouble } }
            .ripulThemedListRows()
    }

    private func prompt(_ prompt: CmsAccountSignInChallenge.Prompt) -> some View {
        func answer() {
            hasTried = true
            guard prompt.field.problem(with: typed) == nil else { return }
            Task { await signIn.answer(typed) }
        }
        return Section {
            input(prompt.field, $typed, submit: answer)
            button(prompt.submitLabel ?? signIn.form.submitLabel ?? "Continue", answer)
            HStack {
                Button(prompt.resendLabel ?? "Resend code") { Task { await signIn.resend() } }.disabled(!mayResend)
                if !mayResend, let at = signIn.resendAt, at > .now {
                    Text(timerInterval: Date.now...at, countsDown: true).monospacedDigit().foregroundStyle(.ripul(.textSecondary))
                }
                Spacer()
                Button("Start Again") { signIn.startAgain() }
            }
            .buttonStyle(.borderless)
            .font(.ripul(SiteText.label))
        } header: {
            RipulSectionHeader { Text(verbatim: prompt.message).textCase(nil) }
        } footer: { RipulSectionFooter { trouble } }
            .ripulThemedListRows()
    }

    // MARK: - Their parts

    private func start() {
        hasTried = true
        guard signIn.form.fields.allSatisfy({ $0.problem(with: answers[$0.name] ?? "") == nil }) else { return }
        Task { await signIn.start(answers) }
    }

    @ViewBuilder private var trouble: some View {
        if let problem = signIn.problem {
            Text(verbatim: problem).foregroundStyle(.ripul(.danger)).accessibilityIdentifier("Sites.signIn.problem")
        }
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(verbatim: title).font(.ripul(SiteText.row, weight: .semibold))
                if signIn.isBusy { Spacer(); ProgressView() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func input(_ field: CmsAccountSignInForm.Field, _ text: Binding<String>, submit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: field.label).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
            Group {
                if field.type == "password" { SecureField(field.placeholder ?? "", text: text) } else { TextField(field.placeholder ?? "", text: text) }
            }
            .keyboardType(keyboard(for: field))
            .textContentType(content(of: field))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: field.name)
            .submitLabel(.go)
            .onSubmit(submit)
            .accessibilityIdentifier("Sites.signIn.\(field.name)")
            if hasTried, let problem = field.problem(with: text.wrappedValue) {
                Text(verbatim: problem).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.danger))
            } else if let help = field.helperText {
                Text(verbatim: help).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
            }
        }
    }

    private func keyboard(for field: CmsAccountSignInForm.Field) -> UIKeyboardType {
        switch field.type {
        case "email": .emailAddress
        case "tel": .phonePad
        default: field.isDigits ? .numberPad : .default
        }
    }

    private func content(of field: CmsAccountSignInForm.Field) -> UITextContentType? {
        switch field.type {
        case "email": .username
        case "tel": .telephoneNumber
        case "password": .password
        default: field.isDigits ? .oneTimeCode : nil
        }
    }
}
#endif
