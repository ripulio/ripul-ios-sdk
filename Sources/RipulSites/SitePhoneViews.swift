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

    init(phone: SitePhone, workspace: SiteWorkspace) {
        (self.phone, self.workspace) = (phone, workspace)
        _showing = ObservedObject(wrappedValue: workspace.showing)
    }

    var body: some View {
        let run = showing.run
        CmsAppView(cmsId: run.feed.cmsId, clientConfig: run.config, controller: phone.controller,
                   initialPageSlug: run.id == 0 ? phone.firstPageSlug : workspace.page(phone.pageId)?.slug ?? phone.firstPageSlug,
                   feed: run.feed, places: phone.places, theme: theme)
            .id(run.id)
            .overlay { if showing.asks { SitePhoneSignIn(workspace: workspace, showing: showing).transition(.opacity) } }
            .animation(.default, value: showing.asks)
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

/// What stands over a phone on the desk: its page, its model, and a way to put it away.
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
            RipulMenu {
                ForEach(workspace.pages) { page in
                    Button(page.title, systemImage: page.id == phone.pageId ? "checkmark" : page.symbol ?? "doc") {
                        phone.controller.open(pageSlug: page.slug)
                        workspace.activeID = phone.id
                    }
                }
            } label: {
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

/// The models, turning, and light or dark.
struct SitePhoneSizeMenu: View {
    @ObservedObject var phone: SitePhone
    let workspace: SiteWorkspace

    var body: some View {
        Section { // theme-exempt: a menu's groups, not a list's
            ForEach(RipulPhone.all) { model in
                let isThis = phone.setup.phone == model && phone.setup.custom == nil
                Button("\(model.name), \(Int(model.width)) × \(Int(model.height))", systemImage: isThis ? "checkmark" : "iphone") {
                    phone.setup = RipulPhoneSetup(phone: model, isTurned: phone.setup.isTurned)
                }
            }
        }
        Section { // theme-exempt: a menu's groups, not a list's
            Button("Turn", systemImage: "rotate.right") { phone.setup = phone.setup.turned() }
            Button(phone.isDark == true ? "Show in Light" : "Show in Dark", systemImage: phone.isDark == true ? "sun.max" : "moon") {
                phone.isDark = phone.isDark == true ? false : true
            }
        }
        if let page = workspace.page(phone.pageId) {
            Section { // theme-exempt: a menu's groups, not a list's
                Button("Another Phone With This Page", systemImage: "plus.rectangle.on.rectangle") { workspace.open(page, on: phone.setup) }
                Button("This Page on Every Size", systemImage: "rectangle.split.3x1") { workspace.openEverySize(of: page) }
            }
        }
    }
}

extension RipulPhoneSetup {
    /// "17" or "430 × 900": the model's name while it is its own size.
    var label: String {
        custom == nil ? phone.name.replacingOccurrences(of: "iPhone ", with: "") + (isTurned ? ", turned" : "")
            : "\(Int(size.width)) × \(Int(size.height))"
    }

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
