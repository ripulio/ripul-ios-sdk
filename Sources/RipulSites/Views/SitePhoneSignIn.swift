#if os(iOS)
import SwiftUI
import RipulAgent

/// The phone's own screen while nobody is in: what the app asks first, asked where the app asks it.
///
/// An app's real sign-in is code of its own and no page of the site, so there is nothing to draw it from. This one is
/// Ripul's, and plain: the site's name on the site's colour. With the way in on the bar around the phone, the app only
/// said that it couldn't load (Peter, 23 December 2026: "why is it extrinsic to it, outside the screen?").
struct SitePhoneSignIn: View {
    let workspace: SiteWorkspace
    @ObservedObject var showing: SiteShowing
    @State private var theme = CmsPortalTheme(config: nil)

    private var name: String { workspace.editor.document.json.string("name") ?? "" }
    private var isWorking: Bool { showing.isChanging || showing.isAnswering }
    private var ground: Color { theme.color(role: .primary) } // theme-exempt: the site's own colour, on its own phone
    private var ink: Color { CmsCss.contrastText(on: ground) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(verbatim: name).font(.ripul(.largeTitle, weight: .bold)).multilineTextAlignment(.center)
            Text("Sign in to use the app with your own data.").font(.ripul(.body)).multilineTextAlignment(.center).opacity(0.85).padding(.top, 10)
            Spacer(minLength: 0)
            VStack(spacing: 14) {
                ForEach(showing.doors) { door in
                    Button { showing.wanted.send((door, false)) } label: { way(in: door) }.accessibilityIdentifier("Sites.phone.signIn.\(door.name)")
                }
                .disabled(isWorking)
                if let problem = showing.trouble { Text(verbatim: problem).font(.ripul(.footnote, weight: .semibold)).multilineTextAlignment(.center) }
                Button { showing.skip() } label: {
                    Text("Just edit the pages").font(.ripul(.callout, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("Sites.phone.justEdit")
                Text("What you press in the app really happens. Signing in uses this device's browser, and an account you sign in to there stays signed in.")
                    .font(.ripul(.caption)).multilineTextAlignment(.center).opacity(0.75)
            }
        }
        .buttonStyle(SitePressed())
        .foregroundStyle(ink)
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ground.ignoresSafeArea() }
        .task {
            guard let json = workspace.editor.document.json["theme"], let config = await SiteSnapshots.themes.theme(json) else { return }
            theme = CmsPortalTheme(config: config)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.phone.signIn")
    }

    private func way(in door: SiteDoor) -> some View {
        ZStack {
            Text(verbatim: door.wayIn(among: showing.doors.count)).opacity(isWorking ? 0 : 1)
            if isWorking { ProgressView().tint(ground) }
        }
        .font(.ripul(.body, weight: .semibold))
        .foregroundStyle(ground)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(ink, in: .capsule)
        .contentShape(Capsule())
    }
}

extension SiteDoor {
    /// What its button says: whose account it takes, or which website it is when there are several.
    func wayIn(among count: Int) -> String {
        guard count == 1 else { return "Sign in at \(name)" }
        guard form.fields.isEmpty, let providers = form.providers, providers.count == 1 else { return form.submitLabel ?? "Sign in" }
        return providers[0].label ?? "Continue with \(providers[0].id.capitalized)"
    }
}

/// Who is in, among a menu's other things: a way out, where no finger meant for something else lands on it.
struct SitePersonItems: View {
    @ObservedObject var showing: SiteShowing

    var body: some View {
        ForEach(showing.doors) { door in
            // Run out while the site is open, it is still shown until it is next asked for.
            if showing.held.contains(door.id) || showing.door == door {
                Section("Signed in at \(door.name)") { // theme-exempt: a menu's groups, not a list's
                    if showing.door != door {
                        Button("Show the Site as Them", systemImage: "person") { Task { await showing.look(through: door) } }
                    }
                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { Task { await showing.signOut(of: door) } }
                }
            } else {
                Section { // theme-exempt: a menu's groups, not a list's
                    Button("Sign In at \(door.name)…", systemImage: "person.badge.key") { showing.wanted.send((door, false)) }
                    if door.form.fields.isEmpty {
                        Button("Sign In in Private…", systemImage: "eye.slash") { showing.wanted.send((door, true)) }
                    }
                }
            }
        }
        .disabled(showing.isChanging)
    }
}
#endif
