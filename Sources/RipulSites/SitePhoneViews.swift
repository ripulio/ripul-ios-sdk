#if os(iOS)
import Combine
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI

/// The site on one phone: the whole app, opened at the phone's page.
struct SitePhoneScreen: View {
    let phone: SitePhone
    let workspace: SiteWorkspace
    @ObservedObject private var showing: SiteShowing
    @State private var theme: CmsPortalThemeConfig?
    @State private var trying: Task<Void, Never>?
    @State private var look: CmsColorMode?
    @State private var platform: CmsThemePlatform

    init(phone: SitePhone, workspace: SiteWorkspace) {
        (self.phone, self.workspace) = (phone, workspace)
        _look = State(initialValue: phone.look)
        _platform = State(initialValue: phone.platform)
        _showing = ObservedObject(wrappedValue: workspace.showing)
    }

    /// Host actions the Sites preview shell handles for any site running on a phone:
    /// an in-app `signOut` button (e.g. `open: { host: "signOut" }` or `userAccount`/`trialBanner` sign-out)
    /// signs out of the active site door and returns the phones to the sign-in screen.
    private var hostActions: [String: @MainActor () -> Void] {
        guard !showing.doors.isEmpty else { return [:] }
        return ["signOut": { [weak showing, weak phone] in
            guard let showing, let phone, !SitePhoneSync.isFollowing(phone) else { return }
            if let door = showing.door {
                Task { await showing.signOut(of: door) }
            } else {
                showing.ask()
            }
        }]
    }

    var body: some View {
        let run = showing.run
        CmsAppView(cmsId: run.feed.cmsId, clientConfig: run.config, hostActions: hostActions, controller: phone.controller,
                   initialPageSlug: run.id == 0 ? phone.firstPageSlug : workspace.page(phone.pageId)?.slug ?? phone.firstPageSlug,
                   feed: run.feed, places: phone.places, theme: theme)
            .id(run.id)
            #if !targetEnvironment(macCatalyst)
            .modifier(RipulPhoneLayerPlace(phone.layer))
            .onChange(of: run.id) { phone.layer.clear() }
            #endif
            // Its touches are found as in an app of its own.
            .environment(\.touchShortcut, false)
            // Not there to be pressed while it asks who it is.
            .allowsHitTesting(!showing.asks)
            .overlay { if showing.asks { SitePhoneSignIn(workspace: workspace, showing: showing).transition(.opacity) } }
            .animation(.default, value: showing.asks)
            // One that only does as another does calls nobody, and opens no other app.
            .transformEnvironment(\.openURL) { [weak phone] open in
                let own = open
                open = OpenURLAction { url in
                    if let phone, SitePhoneSync.isFollowing(phone) { return .handled }
                    own(url)
                    return .handled
                }
            }
            .environment(\.cmsPhoneColorMode, CmsPhoneColorMode(chosen: look, choose: { [weak phone] in phone?.look = $0 }, wear: { [weak phone] in phone?.worn = $0 }))
            .onReceive(phone.$look.removeDuplicates()) { look = $0 }
            .environment(\.cmsThemePlatform, platform)
            .onReceive(phone.$platform.removeDuplicates()) { platform = $0 }
            // Only its theme: a phone being moved or resized is not the site changing.
            .onReceive(phone.$theme.removeDuplicates()) { json in
                trying?.cancel()
                guard let json else { theme = nil; return }
                trying = Task {
                    let next = await SiteSnapshots.themes.theme(json)
                    if !Task.isCancelled { theme = next }
                }
            }
    }
}

#if targetEnvironment(macCatalyst)
/// The site's pages, to put one on a phone.
private struct SitePhonePageMenu: View {
    @ObservedObject var phone: SitePhone
    let workspace: SiteWorkspace

    var body: some View {
        ForEach(workspace.pages) { page in
            Button(page.title, systemImage: page.id == phone.pageId ? "checkmark" : page.symbol ?? "doc") {
                phone.controller.open(pageSlug: page.slug)
                workspace.activeID = phone.id
            }
        }
    }
}

/// What stands over a phone on a Mac's desk: its page, its model, and a way to put it away.
struct SitePhoneTitle: View {
    @ObservedObject var phone: SitePhone
    @ObservedObject var workspace: SiteWorkspace

    private var page: SiteWorkspace.Page? { workspace.page(phone.pageId) }
    private var isActive: Bool { workspace.active?.id == phone.id }

    var body: some View {
        // At a distance there is room for the page's name alone.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                pageMenu(isFixed: true)
                sizeMenu
                Spacer(minLength: 0)
                close
            }
            HStack(spacing: 4) {
                pageMenu(isFixed: false)
                Spacer(minLength: 0)
                close
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pageMenu(isFixed: Bool) -> some View {
            RipulMenu { SitePhonePageMenu(phone: phone, workspace: workspace) } label: {
                HStack(spacing: 3) {
                    Text(page?.title ?? "Page")
                        .font(.ripul(SiteText.label, weight: .semibold))
                        .foregroundStyle(isActive ? .ripul(.text) : .ripul(.textSecondary))
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary))
                }
                .contentShape(Rectangle())
            }
            .modifier(SitePlainMenu())
            .fixedSize(horizontal: isFixed, vertical: false)
            .help("Switch page on this phone")
            .accessibilityIdentifier("Sites.phone.page")
    }

    private var sizeMenu: some View {
            RipulMenu { SitePhoneSizeMenu(phone: phone, workspace: workspace) } label: {
                Text(verbatim: phone.setup.label + (phone.platform == .ios ? "" : ", \(SiteThemeFonts.title(phone.platform))"))
                    .font(.ripul(SiteText.small))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .contentShape(Rectangle())
            }
            .modifier(SitePlainMenu())
            .fixedSize()
            .help("Phone model, orientation, appearance, or open another phone")
            .accessibilityIdentifier("Sites.phone.size")
    }

    private var close: some View {
            Button("Close", systemImage: "xmark") { workspace.close(phone) }
                .labelStyle(.iconOnly)
                .font(.ripul(SiteText.small))
                .foregroundStyle(.ripul(.textTertiary))
                .buttonStyle(.plain)
                .help("Close this phone")
                .accessibilityIdentifier("Sites.phone.close")
    }
}
#else
/// On a phone's corner while several stand side by side, as on Safari's tabs: this one goes.
struct SitePhoneRemover: View {
    @ObservedObject var phone: SitePhone
    let workspace: SiteWorkspace

    var body: some View {
        Button { withAnimation(.snappy) { workspace.close(phone) } } label: {
            Image(systemName: "xmark").font(.ripul(.footnote, weight: .bold)).foregroundStyle(.ripul(.text))
                .frame(width: 30, height: 30)
                .ripulGlassCapsule()
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // It lies over the page, which would take its taps from it.
        .background { SiteAppSolid() }
        .accessibilityLabel("Remove \(phone.setup.name)")
        .accessibilityIdentifier("Sites.phone.remove")
    }
}

/// At the end of the phones that stand side by side: one more, on the page in hand. Which page it shows and which iPhone
/// it is are changed over it, as on the others.
struct SitePhoneAdder: View {
    @ObservedObject var workspace: SiteWorkspace
    let height: CGFloat

    var body: some View {
        RipulMenu {
            SitePhoneChoices { add($0) }
        } label: {
            VStack(spacing: 12) {
                // Not glass: iOS spreads a menu's over all of what is pressed.
                Image(systemName: "plus").font(.ripul(.title2, weight: .semibold)).frame(width: 56, height: 56).background(Color.ripul(.surface), in: .circle)
                Text("Add Phone").font(.ripul(SiteText.label, weight: .semibold))
            }
            .foregroundStyle(.ripul(.text))
            .frame(width: 132, height: height)
            .background { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.ripul(.textQuaternary), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add Phone")
        .accessibilityIdentifier("Sites.phone.add")
    }

    private func add(_ model: RipulPhone) {
        guard let page = workspace.page(workspace.active?.pageId) ?? workspace.pages.first else { return }
        withAnimation(.snappy) { _ = workspace.open(page, on: RipulPhoneSetup(phone: model)) }
    }
}
#endif

/// The models, turning, and light or dark.
struct SitePhoneSizeMenu: View {
    @ObservedObject var phone: SitePhone
    let workspace: SiteWorkspace

    #if targetEnvironment(macCatalyst)
    private static let asThis: LocalizedStringKey = "Same as This Mac"
    #else
    private static let asThis: LocalizedStringKey = UIDevice.current.userInterfaceIdiom == .pad ? "Same as This iPad" : "Same as This iPhone"
    #endif

    private var theme: CmsPortalThemeConfig? { phone.places.runtime?.themeConfig }
    /// The one the phone is in: chosen on it, or what the site starts in.
    private var inUse: CmsColorMode { phone.look ?? theme?.mode.flatMap(CmsColorMode.init(rawValue:)) ?? .system }

    /// The site as it is lettered on another device.
    private func fonts(_ platform: CmsThemePlatform, _ name: LocalizedStringKey) -> some View {
        Button(name, systemImage: phone.platform == platform ? "checkmark" : SiteThemeFonts.symbol(platform).sf) { phone.platform = platform }
    }

    /// Light, dark, or as the device is.
    private func look(_ mode: CmsColorMode, _ name: LocalizedStringKey, _ symbol: String) -> some View {
        Button(name, systemImage: inUse == mode ? "checkmark" : symbol) { phone.look = mode }
    }

    var body: some View {
        Section { // theme-exempt: a menu's groups, not a list's
            SitePhoneChoices(chosen: phone.setup.custom == nil ? phone.setup.phone : nil) { phone.setup = RipulPhoneSetup(phone: $0, isTurned: phone.setup.isTurned) }
        }
        Section { // theme-exempt: a menu's groups, not a list's
            Button("Turn", systemImage: "rotate.right") { phone.setup = phone.setup.turned() }
        }
        Section { // theme-exempt: a menu's groups, not a list's
            if let theme, !theme.letsPeopleChooseMode, let forced = theme.forcedColorScheme {
                // Whatever is chosen here, the site would not follow it.
                Button(forced == .dark ? "Always Dark, by the Site's Theme" : "Always Light, by the Site's Theme", systemImage: forced == .dark ? "moon" : "sun.max") {}.disabled(true)
            } else {
                look(.system, Self.asThis, "circle.lefthalf.filled")
                look(.light, "Light", "sun.max")
                look(.dark, "Dark", "moon")
            }
        }
        Section { // theme-exempt: a menu's groups, not a list's
            fonts(.ios, "iPhone’s Fonts")
            fonts(.android, "Android’s Fonts")
            fonts(.web, "The Web’s Fonts")
        }
        #if targetEnvironment(macCatalyst)
        if let page = workspace.page(phone.pageId) {
            Section { // theme-exempt: a menu's groups, not a list's
                Button("Another Phone With This Page", systemImage: "plus.rectangle.on.rectangle") { workspace.open(page, on: phone.setup) }
                Button("This Page on Every Size", systemImage: "rectangle.split.3x1") { workspace.openEverySize(of: page) }
            }
        }
        #endif
    }
}

extension RipulPhoneSetup {
    /// "iPhone 17" or "430 × 900": the model's name while it is its own size.
    var name: String { custom == nil ? phone.name + (isTurned ? ", turned" : "") : "\(Int(size.width)) × \(Int(size.height))" }
    /// "17" for "iPhone 17".
    var label: String { name.replacingOccurrences(of: "iPhone ", with: "") }

    func turned() -> RipulPhoneSetup {
        var next = self
        next.isTurned.toggle()
        next.custom = custom.map { CGSize(width: $0.height, height: $0.width) }
        return next
    }
}

/// A phone inside the page around it, drawn at `scale`: how the iPhone app shows one. The Mac's
/// stands on the desk as a window (`SiteDesk`), because there only a window gets iOS's own pop-ups;
/// on an iPhone everything is iOS's already, and what a page opens uses the real screen.
///
/// The phone has one screen, which goes from its desk to the window over the app and back (`SitePhoneFloat`), with the app on
/// it as it was.
struct SitePhoneFrame: UIViewControllerRepresentable {
    @ObservedObject var phone: SitePhone
    let workspace: SiteWorkspace
    let scale: CGFloat
    /// This is the window over the app, and not the desk.
    var floats = false

    func makeUIViewController(context: Context) -> Place { Place() }

    func updateUIViewController(_ place: Place, context: Context) {
        // Both can be there for a moment: the screen is with the one the phone is meant to be in.
        guard phone.isFloating == floats else { return }
        let screen = Self.screen(of: phone, in: workspace)
        place.take(screen)
        screen.show(phone.setup, isDark: phone.isDark, scale: scale)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Place, context: Context) -> CGSize? {
        CGSize(width: phone.setup.size.width * scale, height: phone.setup.size.height * scale)
    }

    static func screen(of phone: SitePhone, in workspace: SiteWorkspace) -> Controller {
        if let screen = phone.screen as? Controller { return screen }
        let screen = Controller(phone: phone, workspace: workspace)
        phone.screen = screen
        return screen
    }

    /// Where the phone's screen is shown, for as long as it is there.
    final class Place: UIViewController {
        private var screen: Controller?

        func take(_ screen: Controller) {
            self.screen = screen
            if viewIfLoaded?.window != nil { hold() }
        }

        /// Not before this is on screen itself. Then the phone goes from one place in the window to another, and the app on it
        /// never hears of it: out of the window for a moment, its page put itself away, and stayed away.
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            hold()
        }

        private func hold() {
            guard let screen, screen.parent !== self else { return }
            if screen.parent != nil {
                screen.willMove(toParent: nil)
                screen.removeFromParent()
            }
            // The view first: UIKit won't have a child whose view is still in another's.
            screen.view.frame = view.bounds
            screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(screen.view)
            addChild(screen)
            screen.didMove(toParent: self)
        }
    }

    final class Controller: UIViewController {
        private let screen: UIHostingController<SitePhoneScreen>
        private let marks: SitePhoneMarks
        private let glass = RipulPhoneGlass()
        private let duo = SiteDuoMarks()
        private var setup = RipulPhoneSetup()
        private var scale: CGFloat = 1
        private struct Asked: Equatable { let setup: RipulPhoneSetup, isDark: Bool?, scale: CGFloat }
        private var shown: Asked?
        private var turning: AnyCancellable?
        private var marginsAreDue = false

        init(phone: SitePhone, workspace: SiteWorkspace) {
            screen = UIHostingController(rootView: SitePhoneScreen(phone: phone, workspace: workspace))
            marks = SitePhoneMarks(phone: phone, workspace: workspace)
            super.init(nibName: nil, bundle: nil)
            phone.layer.glass = glass
            // Each tab makes a bar of its own, when it is first opened.
            turning = phone.$pageId.sink { [weak self] _ in self?.setMargins() }
            marks.pageMoved = { [weak self] in self?.setMargins() }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

        override func viewDidLoad() {
            super.viewDidLoad()
            glass.clipsToBounds = true
            glass.layer.cornerCurve = .continuous
            glass.accessibilityIdentifier = "Sites.phone.screen"
            glass.app = screen
            view.addSubview(glass)
            // What every phone is told alike comes to the stand, and the screen on it has over that what is its own: its size, and
            // light or dark when it was asked to be.
            let stand = UIViewController()
            put(stand, in: glass, of: self)
            #if !targetEnvironment(macCatalyst)
            SitePhoneGround.Ground.current?.holds(stand)
            #endif
            put(screen, in: stand.view, of: stand)
            glass.addSubview(duo)
            marks.attach(to: glass)
        }

        private func put(_ child: UIViewController, in view: UIView, of parent: UIViewController) {
            parent.addChild(child)
            child.view.frame = view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(child.view)
            child.didMove(toParent: parent)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            glass.settleTabBars()
        }

        /// Moved about over the app it goes in under the clock and out again, and has the same room all the while.
        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            #if DEBUG
            SiteCounts.insets += 1
            #endif
            view.setNeedsLayout()
        }

        func show(_ setup: RipulPhoneSetup, isDark: Bool?, scale: CGFloat) {
            // Told again whenever anything about the desk changes, and each time it laid out the whole app on it.
            let asked = Asked(setup: setup, isDark: isDark, scale: scale)
            guard asked != shown else { return }
            shown = asked
            (self.setup, self.scale) = (setup, scale)
            screen.overrideUserInterfaceStyle = isDark.map { $0 ? .dark : .light } ?? .unspecified
            screen.traitOverrides[RipulPhoneTrait.self] = setup
            screen.traitOverrides.horizontalSizeClass = setup.isCompactWidth ? .compact : .regular
            screen.traitOverrides.verticalSizeClass = setup.isCompactHeight ? .compact : .regular
            viewIfLoaded?.setNeedsLayout()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            #if DEBUG
            SiteCounts.layouts += 1
            #endif
            // By the room it has, which grows and shrinks a frame at a time: by the scale it was to have in the end, it stood
            // small in the middle of a black slab until the slab had come down to it.
            let scale = view.bounds.width > 0 ? view.bounds.width / setup.size.width : self.scale
            glass.transform = .identity
            glass.bounds = CGRect(origin: .zero, size: setup.size)
            glass.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            glass.transform = CGAffineTransform(scaleX: scale, y: scale)
            glass.layer.cornerRadius = setup.phone.corner
            duo.show(setup)
            // The phone's own safe area, whatever of the real one reaches this far.
            let have = view.safeAreaInsets, want = setup.insets
            let more = UIEdgeInsets(top: want.top - have.top, left: want.left - have.left, bottom: want.bottom - have.bottom, right: want.right - have.right)
            if screen.additionalSafeAreaInsets != more { screen.additionalSafeAreaInsets = more }
            setMargins()
        }

        /// iOS gives a page side margins by how close it is to the real screen's edge. This phone stands
        /// in from it, so its bars would have none, and a page's title would touch the phone's side.
        private func setMargins() {
            guard !marginsAreDue else { return }
            marginsAreDue = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                marginsAreDue = false
                let margin = setup.margin
                func look(_ controller: UIViewController) {
                    if controller is UITabBarController || controller is UINavigationController { keepEdges(in: controller) }
                    if let bar = (controller as? UINavigationController)?.navigationBar, bar.directionalLayoutMargins.leading != margin {
                        bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin)
                    }
                    controller.children.forEach(look)
                }
                look(screen)
                duo.isLight = screen.cmsHasLightClock
            }
        }

        /// On an iPhone Duo iOS keeps a page's side free for the clock and the bars that stand there, by the device it runs
        /// on and not by this phone, which has neither: a page came out 84 points narrower than its phone. A tab bar does it
        /// to its pages, and a navigation bar again to the ones in it.
        private func keepEdges(in bars: UIViewController) {
            let own = screen.view.safeAreaInsets
            for page in bars.children where page.viewIfLoaded?.window != nil {
                let left = page.view.safeAreaInsets.left - own.left, right = page.view.safeAreaInsets.right - own.right
                guard abs(left) > 0.5 || abs(right) > 0.5 else { continue }
                page.additionalSafeAreaInsets.left -= left
                page.additionalSafeAreaInsets.right -= right
            }
        }
    }
}

#if DEBUG
/// What the phones were made to do, for a test to ask.
@MainActor
enum SiteCounts {
    /// Times a phone was laid out where it stands, and times its app was given other margins.
    static var layouts = 0, insets = 0
}
#endif
#endif
