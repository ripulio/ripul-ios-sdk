#if os(iOS)
import Combine
import SwiftUI
import UIKit
import RipulAgent

/// The site on one phone: the whole app, opened at the phone's page.
struct SitePhoneScreen: View {
    let phone: SitePhone
    let workspace: SiteWorkspace
    @ObservedObject private var showing: SiteShowing
    @State private var theme: CmsPortalThemeConfig?
    @State private var trying: Task<Void, Never>?
    @State private var look: CmsColorMode?

    init(phone: SitePhone, workspace: SiteWorkspace) {
        (self.phone, self.workspace) = (phone, workspace)
        _look = State(initialValue: phone.look)
        _showing = ObservedObject(wrappedValue: workspace.showing)
    }

    var body: some View {
        let run = showing.run
        CmsAppView(cmsId: run.feed.cmsId, clientConfig: run.config, controller: phone.controller,
                   initialPageSlug: run.id == 0 ? phone.firstPageSlug : workspace.page(phone.pageId)?.slug ?? phone.firstPageSlug,
                   feed: run.feed, places: phone.places, theme: theme)
            .id(run.id)
            // Not there to be pressed while it asks who it is: a touch goes straight to a page at rest, past whatever SwiftUI
            // draws over it (`CoastScrollTouchFastPath`), and the buttons over this one never heard theirs.
            .allowsHitTesting(!showing.asks)
            .overlay { if showing.asks { SitePhoneSignIn(workspace: workspace, showing: showing).transition(.opacity) } }
            .animation(.default, value: showing.asks)
            .environment(\.cmsPhoneColorMode, CmsPhoneColorMode(chosen: look, choose: { [weak phone] in phone?.look = $0 }, wear: { [weak phone] in phone?.worn = $0 }))
            .onReceive(phone.$look.removeDuplicates()) { look = $0 }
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
        #if !targetEnvironment(macCatalyst)
        Section { // theme-exempt: a menu's groups, not a list's
            Button("New Page…", systemImage: "plus") { workspace.sheet = .newPage }
            Button("All Pages…", systemImage: "doc.on.doc") { workspace.lists = .pages }
        }
        #endif
    }
}

#if targetEnvironment(macCatalyst)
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
            .accessibilityIdentifier("Sites.phone.page")
    }

    private var sizeMenu: some View {
            RipulMenu { SitePhoneSizeMenu(phone: phone, workspace: workspace) } label: {
                Text(verbatim: phone.setup.label)
                    .font(.ripul(SiteText.small))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .contentShape(Rectangle())
            }
            .modifier(SitePlainMenu())
            .fixedSize()
            .accessibilityIdentifier("Sites.phone.size")
    }

    private var close: some View {
            Button("Close", systemImage: "xmark") { workspace.close(phone) }
                .labelStyle(.iconOnly)
                .font(.ripul(SiteText.small))
                .foregroundStyle(.ripul(.textTertiary))
                .buttonStyle(.plain)
                .accessibilityIdentifier("Sites.phone.close")
    }
}
#else
/// Over a phone on an iPhone's own screen: which page it is on, and which iPhone it is. Each is the app's glass button,
/// the size of a finger.
struct SitePhoneButtons: View {
    static let height: CGFloat = 44
    @ObservedObject var phone: SitePhone
    @ObservedObject var workspace: SiteWorkspace
    /// Side by side there is less room, and the model goes by its number.
    let isShort: Bool

    var body: some View {
        RipulGlassCluster(spacing: 8) {
            RipulMenu { SitePhonePageMenu(phone: phone, workspace: workspace) } label: { label(workspace.page(phone.pageId)?.title ?? "Page") }
                .accessibilityLabel("Page: \(workspace.page(phone.pageId)?.title ?? "")")
                .accessibilityIdentifier("Sites.phone.page")
            RipulMenu {
                SitePhoneSizeMenu(phone: phone, workspace: workspace)
                if workspace.phones.count > 1 { Button("Remove This Phone", systemImage: "xmark") { withAnimation(.snappy) { workspace.close(phone) } } }
            } label: { label(isShort ? phone.setup.short : phone.setup.name) }
                // A long page name gives way to it.
                .fixedSize()
                .layoutPriority(1)
                .accessibilityLabel("Phone: \(phone.setup.name)")
                .accessibilityIdentifier("Sites.phone.size")
            if !isShort {
                Button { withAnimation(.snappy) { workspace.activeID = phone.id; workspace.isFilled = true } } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.text))
                        .frame(width: Self.height, height: Self.height)
                        .contentShape(Circle())
                        .ripulGlassCapsule()
                }
                .accessibilityLabel("Fill the Screen")
                .accessibilityIdentifier("Sites.phone.fill")
            }
        }
        .buttonStyle(.plain)
    }

    private func label(_ words: String) -> some View {
        HStack(spacing: isShort ? 4 : 6) {
            Text(verbatim: words).font(.ripul(isShort ? SiteText.small : SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1)
            Image(systemName: "chevron.down").font(.ripul(SiteText.tiny, weight: .semibold)).foregroundStyle(.ripul(.textSecondary))
        }
        .padding(.horizontal, isShort ? 11 : 16)
        .frame(height: Self.height)
        .contentShape(Capsule())
        .ripulGlassCapsule()
    }
}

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
            ForEach(RipulPhone.all) { model in Button(model.name, systemImage: "iphone") { add(model) } }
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

    /// With its size on a Mac, where a phone may be any. An iPhone's menu has no room for both on a line.
    private func title(of model: RipulPhone) -> String {
        #if targetEnvironment(macCatalyst)
        "\(model.name), \(Int(model.width)) × \(Int(model.height))"
        #else
        model.name
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private static let asThis: LocalizedStringKey = "Same as This Mac"
    #else
    private static let asThis: LocalizedStringKey = UIDevice.current.userInterfaceIdiom == .pad ? "Same as This iPad" : "Same as This iPhone"
    #endif

    private var theme: CmsPortalThemeConfig? { phone.places.runtime?.themeConfig }
    /// The one the phone is in: chosen on it, or what the site starts in.
    private var inUse: CmsColorMode { phone.look ?? theme?.mode.flatMap(CmsColorMode.init(rawValue:)) ?? .system }

    /// Light, dark, or as the device is.
    private func look(_ mode: CmsColorMode, _ name: LocalizedStringKey, _ symbol: String) -> some View {
        Button(name, systemImage: inUse == mode ? "checkmark" : symbol) { phone.look = mode }
    }

    var body: some View {
        Section { // theme-exempt: a menu's groups, not a list's
            ForEach(RipulPhone.all) { model in
                let isThis = phone.setup.phone == model && phone.setup.custom == nil
                Button(title(of: model), systemImage: isThis ? "checkmark" : "iphone") {
                    phone.setup = RipulPhoneSetup(phone: model, isTurned: phone.setup.isTurned)
                }
            }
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
    /// "Pro Max" for "iPhone 17 Pro Max": there is one of each.
    var short: String { label.replacingOccurrences(of: "17 Pro", with: "Pro") }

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
struct SitePhoneFrame: UIViewControllerRepresentable {
    @ObservedObject var phone: SitePhone
    let workspace: SiteWorkspace
    let scale: CGFloat

    func makeUIViewController(context: Context) -> Controller { Controller(phone: phone, workspace: workspace) }

    func updateUIViewController(_ controller: Controller, context: Context) { controller.show(phone.setup, isDark: phone.isDark, scale: scale) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Controller, context: Context) -> CGSize? {
        CGSize(width: phone.setup.size.width * scale, height: phone.setup.size.height * scale)
    }

    final class Controller: UIViewController {
        private let screen: UIHostingController<SitePhoneScreen>
        private let marks: SitePhoneMarks
        private let glass = UIView()
        private var setup = RipulPhoneSetup()
        private var scale: CGFloat = 1
        private var turning: AnyCancellable?
        private var marginsAreDue = false

        init(phone: SitePhone, workspace: SiteWorkspace) {
            screen = UIHostingController(rootView: SitePhoneScreen(phone: phone, workspace: workspace))
            marks = SitePhoneMarks(phone: phone, workspace: workspace)
            super.init(nibName: nil, bundle: nil)
            // Each tab makes a bar of its own, when it is first opened.
            turning = phone.$pageId.sink { [weak self] _ in self?.setMargins() }
            marks.pageMoved = { [weak self] in self?.setMargins() }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

        override func viewDidLoad() {
            super.viewDidLoad()
            glass.clipsToBounds = true
            glass.layer.cornerCurve = .continuous
            view.addSubview(glass)
            addChild(screen)
            screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            glass.addSubview(screen.view)
            screen.didMove(toParent: self)
            marks.attach(to: glass)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            glass.settleTabBars()
        }

        func show(_ setup: RipulPhoneSetup, isDark: Bool?, scale: CGFloat) {
            (self.setup, self.scale) = (setup, scale)
            screen.overrideUserInterfaceStyle = isDark.map { $0 ? .dark : .light } ?? .unspecified
            screen.traitOverrides[RipulPhoneTrait.self] = setup
            screen.traitOverrides.horizontalSizeClass = setup.isCompactWidth ? .compact : .regular
            screen.traitOverrides.verticalSizeClass = setup.isCompactHeight ? .compact : .regular
            viewIfLoaded?.setNeedsLayout()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            glass.transform = .identity
            glass.bounds = CGRect(origin: .zero, size: setup.size)
            glass.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            glass.transform = CGAffineTransform(scaleX: scale, y: scale)
            glass.layer.cornerRadius = setup.phone.corner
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
                    if let bar = (controller as? UINavigationController)?.navigationBar, bar.directionalLayoutMargins.leading != margin {
                        bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin)
                    }
                    controller.children.forEach(look)
                }
                look(screen)
            }
        }
    }
}
#endif
