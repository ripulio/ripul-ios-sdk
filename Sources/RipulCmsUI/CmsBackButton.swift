#if os(iOS)
import SwiftUI
import UIKit

private struct CmsBackArrowKey: EnvironmentKey {
    static let defaultValue: Image? = nil
}

private struct CmsLeadingBackKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

private struct CmsTrailingCloseKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    /// A page's own Close at the end of its title's row, where there is no way back but out: one of several to go through.
    var cmsTrailingClose: AnyView? {
        get { self[CmsTrailingCloseKey.self] }
        set { self[CmsTrailingCloseKey.self] = newValue }
    }

    var cmsLeadingBack: AnyView? {
        get { self[CmsLeadingBackKey.self] }
        set { self[CmsLeadingBackKey.self] = newValue }
    }

    var cmsBackArrow: Image? {
        get { self[CmsBackArrowKey.self] }
        set { self[CmsBackArrowKey.self] = newValue }
    }
}

public extension View {
    /// Provide an alternative to iOS Back for this host's CMS stacks.
    /// The deviceSetting block offers it alongside the native button.
    func cmsBackArrow(_ image: Image) -> some View {
        environment(\.cmsBackArrow, image)
    }
}

/// Stored separately from form presentation, sample contents and account data.
struct CmsBackButtonSetting: View {
    let props: [String: CmsJSON]
    let theme: CmsPortalTheme
    private let site: CmsPortalThemeConfig?
    @Environment(\.cmsBackArrow) private var image
    @StoredDefault private var stored: String

    init(runtime: CmsRuntime, props: [String: CmsJSON]) {
        self.props = props
        theme = runtime.theme
        site = runtime.themeConfig
        _stored = StoredDefault(wrappedValue: "", CmsMasthead.BackStyle.key(runtime.cmsId))
    }

    var body: some View {
        // Nothing to choose where the site has chosen for everybody.
        if image != nil, site?.backButton == nil || site?.backButton?.objectValue?.bool("viewerChoice") == true {
            let label = props.string("label") ?? "Back button"
            VStack(alignment: .leading, spacing: 10) {
                Text(label).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink)
                CmsSystemSegments(theme: theme, label: label, options: [
                    CmsFormChoice(value: CmsMasthead.BackStyle.native.rawValue, label: props.string("nativeLabel") ?? "iOS native", row: [:]),
                    CmsFormChoice(value: CmsMasthead.BackStyle.arrow.rawValue, label: props.string("arrowLabel") ?? "Arrow", row: [:]),
                ], selection: Binding(get: { CmsMasthead.BackStyle.of(site, viewer: stored).rawValue }, set: { stored = $0 }))
                .cmsInspectorID("Cms.deviceSetting.backButtonStyle")
            }
            .cmsSettingCard(theme)
        }
    }
}

/// Keep the navigation safe area constant on compact displays during scroll.
private struct CmsStableNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27, *) {
            content.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            content
        }
    }
}

private extension View {
    @ViewBuilder func cmsHideBarForInlineBack(_ joined: Bool) -> some View {
        if joined { toolbar(.hidden, for: .navigationBar) } else { self }
    }
}

private extension View {
    /// In this colour, or in the one it had.
    @ViewBuilder func cmsTinted(_ color: Color?) -> some View {
        if let color { tint(color) } else { self }
    }
}

/// Back in the page's own band: the app's arrow, or iOS's in its place.
struct CmsBandArrow: View {
    let image: Image?
    var identifier = "Cms.masthead.backArrow"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let image { image.renderingMode(.template).resizable().scaledToFit().flipsForRightToLeftLayoutDirection(true).frame(width: 16, height: 16) }
                else { Image(systemName: "arrow.backward").font(.headline.bold()) }
            }
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
        .cmsInspectorID(identifier)
    }
}

extension ToolbarContent {
    /// Words alone in a bar, where iOS 26 puts glass behind them: a screen in the site's own look has none round its Back either.
    @ToolbarContentBuilder func cmsBare(_ isBare: Bool) -> some ToolbarContent {
        if #available(iOS 26, macOS 26, *) { sharedBackgroundVisibility(isBare ? .hidden : .automatic) } else { self }
    }
}

/// Applies only to pushed destinations. A form's discard guard wins in both styles.
struct CmsNavigationBack: ViewModifier {
    /// Whether the system's Back is a bare arrow in the app's tint, and not on glass of its own.
    static var isBare: Bool { if #available(iOS 26, *) { false } else { true } }

    @Environment(\.dynamicTypeSize) private var typeSize
    let joinsTitle: Bool
    let pushed: Bool
    /// The colour of the words on a dark band behind the bar.
    let words: Color?
    /// The same from iOS 26 too, for a Back of our own where the system's would be: that one takes the bar's colour by itself, and a button
    /// of ours the app's tint, which can't be seen on the band.
    private let band: Color?
    let busy: Bool
    let confirm: (() -> Void)?
    /// What the arrow does on a page its own view pushed by state, such as a form's step. Before iOS 26 `dismiss` showed the step
    /// before and then pushed this one again (seen on iOS 18.3, 24 December 2026); the edge swipe never did.
    let back: (() -> Void)?
    @State private var dismiss = CmsDismissal()
    private let site: CmsPortalThemeConfig?
    @Environment(\.cmsBackArrow) private var image
    @StoredDefault private var stored: String

    init(runtime: CmsRuntime, pushed: Bool = true, joinsTitle: Bool = false, words: Color? = nil, busy: Bool = false,
         confirm: (() -> Void)? = nil, back: (() -> Void)? = nil) {
        self.pushed = pushed
        self.words = Self.isBare ? words : nil
        band = words
        self.joinsTitle = joinsTitle
        self.busy = busy
        self.confirm = confirm
        self.back = back
        site = runtime.themeConfig
        _stored = StoredDefault(wrappedValue: "", CmsMasthead.BackStyle.key(runtime.cmsId))
    }

    /// The app's own arrow, where it was chosen.
    private var own: Image? { CmsMasthead.BackStyle.of(site, viewer: stored) == .arrow ? image : nil }
    private var arrow: Image? { own ?? (words == nil ? nil : Image(systemName: "chevron.backward")) }

    func body(content: Content) -> some View {
        if pushed {
            let joined = joinsTitle && own != nil && !typeSize.isAccessibilitySize
            content
                .cmsDismisses(dismiss)
                .environment(\.cmsLeadingBack, joined ? arrow.map { AnyView(button($0)) } : nil)
                .modifier(CmsStableNavigationBar())
                .navigationBarBackButtonHidden((arrow != nil && !joined) || busy || confirm != nil)
                // One view either way. A form that shows Save once something is changed has its bar back then, and with a view for each the
                // page was made again at the first key: the keyboard went, and where it had been scrolled to (1 January 2027).
                .toolbar(joined ? .hidden : .automatic, for: .navigationBar)
                .toolbar {
                    if let arrow, !joined {
                        if #available(iOS 26, *) {
                            ToolbarItem(placement: .topBarLeading) { button(arrow).modifier(place) }
                                .sharedBackgroundVisibility(.hidden)
                        } else {
                            ToolbarItem(placement: .topBarLeading) { button(arrow).modifier(place) }
                        }
                    } else if let confirm, arrow == nil {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(action: confirm) { Label("Back", systemImage: "chevron.backward") }
                                .disabled(busy)
                                .cmsTinted(band)
                                .cmsInspectorID("Cms.recordForm.back")
                        }
                    }
                }
                .background {
                    if arrow != nil && !busy && confirm == nil {
                        CmsBackSwipe().frame(width: 0, height: 0)
                    }
                }
        } else {
            content
        }
    }

    /// The app's own arrow is as far from the side on every page, whether the system's bar holds it or the page's own band does.
    private var place: CmsArrowPlace { CmsArrowPlace(edge: own == nil ? nil : CGFloat(CmsMasthead.style(site, named: nil).padding)) }

    private func button(_ arrow: Image) -> some View {
        Button {
            if let confirm { confirm() } else if let back { back() } else { dismiss() }
        } label: {
            if own == nil {
                // As the system draws it, but from the bar's margin: the system's own stands a little further out, where a bar's item takes
                // no touch, so a tap on the arrow itself did nothing.
                arrow.imageScale(.large).fontWeight(.semibold)
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            } else {
                arrow.renderingMode(.template).resizable().scaledToFit()
                    .flipsForRightToLeftLayoutDirection(true)
                    .frame(width: 16, height: 16)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(words.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
        .accessibilityLabel("Back")
        .disabled(busy)
        .cmsInspectorID("Cms.masthead.backArrow")
    }
}

/// Close on one of several to go through. Where a site has its title beside its own back arrow, this stands in the title's row as that
/// arrow does, with the system's bar out of the way, so the page is as high as any other. Elsewhere it is a button of that bar.
struct CmsTitleRowClose: ViewModifier {
    let shown: Bool
    let joinsTitle: Bool
    let words: Color?
    let busy: Bool
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.cmsBackArrow) private var image
    @StoredDefault private var stored: String
    private let site: CmsPortalThemeConfig?

    init(runtime: CmsRuntime, shown: Bool, joinsTitle: Bool, words: Color?, busy: Bool, close: @escaping () -> Void) {
        (self.shown, self.joinsTitle, self.words, self.busy, self.close) = (shown, joinsTitle, words, busy, close)
        site = runtime.themeConfig
        _stored = StoredDefault(wrappedValue: "", CmsMasthead.BackStyle.key(runtime.cmsId))
    }

    func body(content: Content) -> some View {
        let joined = shown && joinsTitle && image != nil && CmsMasthead.BackStyle.of(site, viewer: stored) == .arrow && !typeSize.isAccessibilitySize
        content
            .environment(\.cmsTrailingClose, joined ? AnyView(cross) : nil)
            .cmsHideBarForInlineBack(joined)
            .toolbar {
                if shown, !joined {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action: close) { Label("Close", systemImage: "xmark") }
                            .disabled(busy)
                            .cmsOnBand(words)
                            .cmsInspectorID("Cms.recordForm.review.close")
                    }
                }
            }
    }

    private var cross: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(words.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
        .accessibilityLabel("Close")
        .disabled(busy)
        .cmsInspectorID("Cms.recordForm.review.close")
    }
}

/// The system's bar keeps its items a margin of its own from the side, wider where a phone has the clock in a corner. This takes the
/// arrow's picture to `edge` from there, by as much of the margin as is over.
private struct CmsArrowPlace: ViewModifier {
    let edge: CGFloat?
    @State private var side: CGFloat?
    @Environment(\.layoutDirection) private var direction

    func body(content: Content) -> some View {
        let over = edge.flatMap { edge in side.map { min(max($0 + CmsMastheadBand.arrowInset - edge, 0), 16) } } ?? 0
        content
            .offset(x: direction == .leftToRight ? -over : 0)
            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minX }) { side = $0 }
    }
}

/// Hiding the stock control also disables iOS's interactive edge pop.
/// Borrow the stack's own recognizer only while an unguarded arrow page is on top.
private struct CmsBackSwipe: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Owner { Owner() }
    func updateUIViewController(_ controller: Owner, context: Context) { controller.install() }
    static func dismantleUIViewController(_ controller: Owner, coordinator: ()) { controller.restore() }

    final class Owner: UIViewController, UIGestureRecognizerDelegate {
        private weak var recognizer: UIGestureRecognizer?
        private weak var contentPop: UIGestureRecognizer?
        private weak var contentDelegate: UIGestureRecognizerDelegate?
        private var contentEnabled = false
        private weak var previous: UIGestureRecognizerDelegate?
        private var wasEnabled = false

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // SwiftUI applies the hidden-Back preference as the push completes.
            DispatchQueue.main.async { [weak self] in self?.install() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            install()
        }

        func install() {
            guard let nav = navigationController, nav.viewControllers.count > 1,
                  let top = nav.topViewController, view.window != nil,
                  view.isDescendant(of: top.view),
                  let pop = nav.interactivePopGestureRecognizer else { return }
            guard pop.state == .possible else { return }
            if #available(iOS 26, *), let pan = nav.interactiveContentPopGestureRecognizer, pan.state == .possible {
                if pan.delegate !== self {
                    contentPop = pan
                    contentDelegate = pan.delegate
                    contentEnabled = pan.isEnabled
                    pan.delegate = self
                }
                if !pan.isEnabled { pan.isEnabled = true }
            }
            if pop.delegate === self {
                if !pop.isEnabled { pop.isEnabled = true }
                return
            }
            recognizer = pop
            previous = pop.delegate
            wasEnabled = pop.isEnabled
            pop.delegate = self
            pop.isEnabled = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            // Disabling a recognizer mid-swipe would cancel its own transition.
            if ![recognizer, contentPop].contains(where: { $0?.state == .began || $0?.state == .changed }) { restore() }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func restore() {
            if let recognizer, recognizer.delegate === self {
                recognizer.delegate = previous
                recognizer.isEnabled = wasEnabled
            }
            if let contentPop, contentPop.delegate === self {
                contentPop.delegate = contentDelegate
                contentPop.isEnabled = contentEnabled
            }
            contentPop = nil
            contentDelegate = nil
            recognizer = nil
            previous = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === recognizer && other is UIPanGestureRecognizer && other.view is UIScrollView
        }

        // On compact displays an edge drag may reach the content recognizer.
        // Leave pans inside lists, charts and selectors to those controls.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === contentPop, let host = gestureRecognizer.view else { return true }
            let x = touch.location(in: host).x
            return (host.effectiveUserInterfaceLayoutDirection == .rightToLeft
                    ? host.bounds.maxX - x : x - host.bounds.minX) <= 24
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === contentPop, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: view)
                let direction: CGFloat = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
                guard direction * velocity.x > abs(velocity.y) else { return false }
            }
            guard let nav = navigationController, nav.viewControllers.count > 1,
                  nav.transitionCoordinator == nil, let top = nav.topViewController else { return false }
            return viewIfLoaded?.isDescendant(of: top.view) == true
        }
    }
}
#endif
