import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The gallery of images opened when a user taps any image in a chat message.
struct NativeChatImageGallery: Identifiable, Equatable {
    let id: UUID
    let attachments: [NativeChatImageAttachment]
    let initialIndex: Int

    init(attachments: [NativeChatImageAttachment], initialIndex: Int, id: UUID = UUID()) {
        self.id = id
        self.attachments = attachments
        self.initialIndex = attachments.isEmpty ? 0 : min(max(0, initialIndex), attachments.count - 1)
    }

    init(attachment: NativeChatImageAttachment, id: UUID = UUID()) {
        self.init(attachments: [attachment], initialIndex: 0, id: id)
    }
}

/// The sheet a tapped chat image opens. The image starts fitted inside the
/// sheet with its shape kept, centred. When the bubble has multiple images,
/// swiping left and right pages through all of them (and arrow keys / toolbar
/// buttons cycle on Catalyst and macOS). On iPhone, iPad and Catalyst each
/// picture pinches to zoom, pans once zoomed, and a double tap zooms in on that
/// point or back out to the fit. While it is zoomed a drag stays on the picture
/// rather than paging or closing the sheet. The Mac host shows fitted images.
@available(iOS 16.0, macOS 14.0, *)
struct NativeChatImageZoomSheet: View {
    let gallery: NativeChatImageGallery
    let onClose: () -> Void
    @State private var currentIndex: Int
    /// Held once read: the chat redraws the sheet as it streams, and a copy
    /// decoded again after the cache let the first go would fit it again.
    @State private var imagesByKey: [String: NativeChatImagePreloader.PlatformImage]
    @State private var isCurrentPageZoomed = false

    init(gallery: NativeChatImageGallery, onClose: @escaping () -> Void) {
        self.gallery = gallery
        self.onClose = onClose
        _currentIndex = State(initialValue: gallery.initialIndex)
        let preloader = NativeChatImagePreloader.shared
        var initialImages: [String: NativeChatImagePreloader.PlatformImage] = [:]
        for attachment in gallery.attachments {
            let key = preloader.cacheKey(for: attachment)
            if let cached = preloader.cachedImage(for: attachment) {
                initialImages[key] = cached
            }
        }
        _imagesByKey = State(initialValue: initialImages)
    }

    init(attachment: NativeChatImageAttachment, onClose: @escaping () -> Void) {
        self.init(gallery: NativeChatImageGallery(attachment: attachment), onClose: onClose)
    }

    private var hasMultiple: Bool { gallery.attachments.count > 1 }

    private var clampedIndex: Int {
        guard !gallery.attachments.isEmpty else { return 0 }
        return min(max(0, currentIndex), gallery.attachments.count - 1)
    }

    private var currentAttachment: NativeChatImageAttachment? {
        guard !gallery.attachments.isEmpty else { return nil }
        return gallery.attachments[clampedIndex]
    }

    private var canGoPrevious: Bool { clampedIndex > 0 }
    private var canGoNext: Bool { clampedIndex + 1 < gallery.attachments.count }

    private func goToPrevious() {
        guard canGoPrevious else { return }
        currentIndex = clampedIndex - 1
    }

    private func goToNext() {
        guard canGoNext else { return }
        currentIndex = clampedIndex + 1
    }

    private var counterLabel: String {
        "\(clampedIndex + 1) of \(gallery.attachments.count)"
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.ripul(system: .secondarySystemBackground))
                .navigationTitle(currentAttachment?.name ?? "Image")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #elseif os(macOS)
                .navigationSubtitle(hasMultiple ? counterLabel : "")
                #endif
                .toolbar {
                    #if os(iOS)
                    if hasMultiple {
                        ToolbarItem(placement: .principal) {
                            VStack(spacing: 1) {
                                if let name = currentAttachment?.name, !name.isEmpty {
                                    Text(name)
                                        .font(.ripul(.subheadline, weight: .semibold))
                                        .foregroundStyle(.ripul(.text))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(counterLabel)
                                        .font(.ripul(.caption2, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(.ripul(.textSecondary))
                                        .accessibilityIdentifier("NativeChat.imageViewer.counter")
                                } else {
                                    Text(counterLabel)
                                        .font(.ripul(.headline, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(.ripul(.text))
                                        .accessibilityIdentifier("NativeChat.imageViewer.counter")
                                }
                            }
                        }
                        #if targetEnvironment(macCatalyst)
                        ToolbarItemGroup(placement: .topBarLeading) {
                            previousNextButtons
                        }
                        #endif
                    }
                    #elseif os(macOS)
                    if hasMultiple {
                        ToolbarItemGroup(placement: .navigation) {
                            previousNextButtons
                        }
                    }
                    #endif
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose)
                            .accessibilityIdentifier("NativeChat.imageViewer.done")
                    }
                }
                #if os(iOS) && !targetEnvironment(macCatalyst)
                .background {
                    if hasMultiple {
                        // Hardware keyboard cycling on iPhone and iPad without cluttering the bar.
                        HStack(spacing: 0) {
                            Button(action: goToPrevious) { EmptyView() }
                                .keyboardShortcut(.leftArrow, modifiers: [])
                                .disabled(!canGoPrevious)
                            Button(action: goToNext) { EmptyView() }
                                .keyboardShortcut(.rightArrow, modifiers: [])
                                .disabled(!canGoNext)
                        }
                        .frame(width: 0, height: 0)
                        .opacity(0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                #endif
        }
        .onReceive(NativeChatImagePreloader.shared.keyLoaded) { key in
            // An image fetched by its URL can land after the sheet opened.
            let preloader = NativeChatImagePreloader.shared
            guard imagesByKey[key] == nil,
                  let attachment = gallery.attachments.first(where: { preloader.cacheKey(for: $0) == key }),
                  let loaded = preloader.cachedImage(for: attachment) else { return }
            imagesByKey[key] = loaded
        }
        .onChange(of: currentIndex) { _, _ in
            isCurrentPageZoomed = false
        }
    }

    @ViewBuilder
    private var previousNextButtons: some View {
        Button(action: goToPrevious) {
            Image(systemName: "chevron.left")
        }
        .disabled(!canGoPrevious)
        .keyboardShortcut(.leftArrow, modifiers: [])
        .accessibilityLabel("Previous image")
        .accessibilityIdentifier("NativeChat.imageViewer.previous")

        Button(action: goToNext) {
            Image(systemName: "chevron.right")
        }
        .disabled(!canGoNext)
        .keyboardShortcut(.rightArrow, modifiers: [])
        .accessibilityLabel("Next image")
        .accessibilityIdentifier("NativeChat.imageViewer.next")
    }

    @ViewBuilder
    private var content: some View {
        #if os(iOS)
        if hasMultiple {
            ZStack(alignment: .bottom) {
                NativeChatImagePager(
                    attachments: gallery.attachments,
                    imagesByKey: imagesByKey,
                    currentIndex: $currentIndex,
                    isCurrentPageZoomed: $isCurrentPageZoomed
                )
                // Down to the sheet's edge, as Photos goes; the top stays below the bar.
                .ignoresSafeArea(edges: .bottom)

                NativeChatPageControl(
                    numberOfPages: gallery.attachments.count,
                    currentPage: $currentIndex
                )
                .padding(.bottom, 8)
                .opacity(isCurrentPageZoomed ? 0 : 1)
                .allowsHitTesting(!isCurrentPageZoomed)
                .animation(.easeInOut(duration: 0.18), value: isCurrentPageZoomed)
            }
        } else if let attachment = currentAttachment {
            let key = NativeChatImagePreloader.shared.cacheKey(for: attachment)
            if let image = imagesByKey[key] {
                NativeChatZoomableImage(image: image, label: attachment.name ?? "Attached image")
                    // Down to the sheet's edge, as Photos goes; the top stays below the bar.
                    .ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView()
            }
        }
        #elseif os(macOS)
        if let attachment = currentAttachment {
            let key = NativeChatImagePreloader.shared.cacheKey(for: attachment)
            if let image = imagesByKey[key] {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding()
            } else {
                ProgressView()
            }
        }
        #endif
    }
}

#if os(iOS)
/// Public zoomable image surface (fit-to-bounds, double-tap and pinch up to 8x).
@available(iOS 16.0, *)
public struct RipulZoomableImage: View {
    public let image: UIImage
    public let label: String

    public init(image: UIImage, label: String) {
        self.image = image
        self.label = label
    }

    public var body: some View {
        NativeChatZoomableImage(image: image, label: label)
    }
}

@available(iOS 16.0, *)
struct NativeChatZoomableImage: UIViewRepresentable {
    let image: UIImage
    let label: String

    func makeUIView(context: Context) -> NativeChatZoomingImageView {
        NativeChatZoomingImageView()
    }

    func updateUIView(_ view: NativeChatZoomingImageView, context: Context) {
        view.show(image, label: label)
    }
}

@available(iOS 16.0, *)
private struct NativeChatPageControl: UIViewRepresentable {
    let numberOfPages: Int
    @Binding var currentPage: Int

    func makeCoordinator() -> Coordinator { Coordinator(currentPage: $currentPage) }

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.hidesForSinglePage = true
        control.allowsContinuousInteraction = true
        control.backgroundStyle = .prominent
        control.currentPageIndicatorTintColor = UIColor.ripul(.text)
        control.pageIndicatorTintColor = UIColor.ripul(.textSecondary).withAlphaComponent(0.45)
        control.accessibilityIdentifier = "NativeChat.imageViewer.pageControl"
        control.addTarget(context.coordinator, action: #selector(Coordinator.pageChanged(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        context.coordinator.currentPage = $currentPage
        if control.numberOfPages != numberOfPages {
            control.numberOfPages = numberOfPages
        }
        if control.currentPage != currentPage {
            control.currentPage = currentPage
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPageControl, context: Context) -> CGSize? {
        uiView.sizeThatFits(CGSize(
            width: proposal.width ?? .greatestFiniteMagnitude,
            height: proposal.height ?? .greatestFiniteMagnitude
        ))
    }

    final class Coordinator: NSObject {
        var currentPage: Binding<Int>
        init(currentPage: Binding<Int>) { self.currentPage = currentPage }

        @objc func pageChanged(_ sender: UIPageControl) {
            if currentPage.wrappedValue != sender.currentPage {
                currentPage.wrappedValue = sender.currentPage
            }
        }
    }
}

@available(iOS 16.0, *)
private struct NativeChatImagePager: UIViewRepresentable {
    let attachments: [NativeChatImageAttachment]
    let imagesByKey: [String: UIImage]
    @Binding var currentIndex: Int
    @Binding var isCurrentPageZoomed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(currentIndex: $currentIndex, isCurrentPageZoomed: $isCurrentPageZoomed)
    }

    func makeUIView(context: Context) -> NativeChatImagePagerContainer {
        let view = NativeChatImagePagerContainer()
        view.onPageChanged = { [weak coordinator = context.coordinator] index in
            coordinator?.pageChanged(to: index)
        }
        view.onZoomChanged = { [weak coordinator = context.coordinator] zoomed in
            coordinator?.zoomChanged(to: zoomed)
        }
        return view
    }

    func updateUIView(_ view: NativeChatImagePagerContainer, context: Context) {
        context.coordinator.currentIndex = $currentIndex
        context.coordinator.isCurrentPageZoomed = $isCurrentPageZoomed
        view.update(attachments: attachments, imagesByKey: imagesByKey, desiredIndex: currentIndex)
    }

    final class Coordinator {
        var currentIndex: Binding<Int>
        var isCurrentPageZoomed: Binding<Bool>

        init(currentIndex: Binding<Int>, isCurrentPageZoomed: Binding<Bool>) {
            self.currentIndex = currentIndex
            self.isCurrentPageZoomed = isCurrentPageZoomed
        }

        func pageChanged(to index: Int) {
            if currentIndex.wrappedValue != index {
                currentIndex.wrappedValue = index
            }
        }

        func zoomChanged(to zoomed: Bool) {
            if isCurrentPageZoomed.wrappedValue != zoomed {
                isCurrentPageZoomed.wrappedValue = zoomed
            }
        }
    }
}

/// Horizontal Photos-style paging container hosting a zooming scroll view per
/// visible page with inter-page spacing. Only the active page and its immediate
/// neighbours are mounted, and only the active page is exposed to accessibility.
/// While the active picture is zoomed, paging is paused so drags pan the picture
/// without flipping pages or dismissing the sheet; once back at fit, horizontal
/// swipes cycle through the bubble's images and a downward swipe closes the sheet.
@available(iOS 16.0, *)
final class NativeChatImagePagerContainer: UIView, UIScrollViewDelegate {
    private static let pageSpacing: CGFloat = 20

    private final class PageSlot: UIView {
        let zoomView = NativeChatZoomingImageView()
        let spinner = UIActivityIndicatorView(style: .medium)

        override init(frame: CGRect) {
            super.init(frame: frame)
            zoomView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            zoomView.frame = bounds
            addSubview(zoomView)

            spinner.hidesWhenStopped = true
            spinner.translatesAutoresizingMaskIntoConstraints = false
            addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func configure(image: UIImage?, label: String, onZoomChanged: @escaping (Bool) -> Void) {
            zoomView.onZoomChanged = onZoomChanged
            if let image {
                spinner.stopAnimating()
                zoomView.isHidden = false
                zoomView.show(image, label: label)
            } else {
                zoomView.isHidden = true
                spinner.startAnimating()
            }
        }
    }

    private let pagingScrollView = UIScrollView()
    private var attachments: [NativeChatImageAttachment] = []
    private var imagesByKey: [String: UIImage] = [:]
    private var pageSlots: [Int: PageSlot] = [:]
    private var currentIndex: Int = 0
    private var lastBoundsSize: CGSize = .zero
    private var hasPositionedInitialPage = false
    private var isLayingOut = false
    private var isUpdatingFromSwiftUI = false
    private var isProgrammaticScroll = false
    private var lastReportedZoomed = false

    var onPageChanged: ((Int) -> Void)?
    var onZoomChanged: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        pagingScrollView.delegate = self
        pagingScrollView.isPagingEnabled = true
        pagingScrollView.isDirectionalLockEnabled = true
        pagingScrollView.showsHorizontalScrollIndicator = false
        pagingScrollView.showsVerticalScrollIndicator = false
        pagingScrollView.contentInsetAdjustmentBehavior = .never
        pagingScrollView.alwaysBounceVertical = false
        pagingScrollView.accessibilityIdentifier = "NativeChat.imageViewer.pager"
        addSubview(pagingScrollView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var pageStride: CGFloat {
        bounds.width > 0 ? bounds.width + Self.pageSpacing : 0
    }

    private func clamped(_ index: Int) -> Int {
        guard !attachments.isEmpty else { return 0 }
        return min(max(0, index), attachments.count - 1)
    }

    private func image(at index: Int) -> UIImage? {
        guard attachments.indices.contains(index) else { return nil }
        let key = NativeChatImagePreloader.shared.cacheKey(for: attachments[index])
        return imagesByKey[key]
    }

    private func label(at index: Int) -> String {
        guard attachments.indices.contains(index) else { return "Attached image" }
        return attachments[index].name ?? "Attached image"
    }

    func update(attachments: [NativeChatImageAttachment], imagesByKey: [String: UIImage], desiredIndex: Int) {
        isUpdatingFromSwiftUI = true
        defer { isUpdatingFromSwiftUI = false }

        let attachmentsChanged = self.attachments != attachments
        self.attachments = attachments
        self.imagesByKey = imagesByKey

        let target = clamped(desiredIndex)
        if attachmentsChanged {
            for slot in pageSlots.values { slot.removeFromSuperview() }
            pageSlots.removeAll()
            currentIndex = target
            hasPositionedInitialPage = false
            lastBoundsSize = .zero
            pagingScrollView.alwaysBounceHorizontal = attachments.count > 1
            mountSlots(around: currentIndex)
            setNeedsLayout()
            return
        }

        pagingScrollView.alwaysBounceHorizontal = attachments.count > 1

        if target != currentIndex && !pagingScrollView.isDragging && !pagingScrollView.isDecelerating {
            let previousIndex = currentIndex
            currentIndex = target
            mountSlots(around: currentIndex)
            if hasPositionedInitialPage && pageStride > 0 {
                // Unzoom any previously active slot and scroll smoothly to the target page.
                pageSlots[previousIndex]?.zoomView.resetZoom()
                updateZoomStateForCurrentPage()
                let targetX = CGFloat(currentIndex) * pageStride
                if abs(pagingScrollView.contentOffset.x - targetX) > 0.5 {
                    isProgrammaticScroll = true
                    pagingScrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: true)
                } else {
                    finishPageSettle()
                }
            }
            updateAccessibilityVisibility()
        }

        // Refresh images for all mounted slots (a URL fetch may have finished).
        for (idx, slot) in pageSlots {
            configure(slot: slot, at: idx)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        isLayingOut = true
        defer { isLayingOut = false }

        let sizeChanged = bounds.size != lastBoundsSize
        if sizeChanged || !hasPositionedInitialPage {
            let stride = pageStride
            pagingScrollView.frame = CGRect(
                x: -Self.pageSpacing / 2,
                y: 0,
                width: stride,
                height: bounds.height
            )
            pagingScrollView.contentSize = CGSize(
                width: stride * CGFloat(max(1, attachments.count)),
                height: bounds.height
            )
            for (idx, slot) in pageSlots {
                slot.frame = frameForPage(at: idx)
            }
            pagingScrollView.contentOffset = CGPoint(x: CGFloat(currentIndex) * stride, y: 0)
            lastBoundsSize = bounds.size
            hasPositionedInitialPage = true
            updateAccessibilityVisibility()
            updateZoomStateForCurrentPage()
        }
    }

    private func frameForPage(at index: Int) -> CGRect {
        CGRect(
            x: CGFloat(index) * pageStride + Self.pageSpacing / 2,
            y: 0,
            width: bounds.width,
            height: bounds.height
        )
    }

    private func mountSlot(at index: Int) {
        guard attachments.indices.contains(index) else { return }
        if let existing = pageSlots[index] {
            if bounds.width > 0 && bounds.height > 0 {
                let expected = frameForPage(at: index)
                if existing.frame != expected { existing.frame = expected }
            }
            configure(slot: existing, at: index)
            return
        }
        let slot = PageSlot(frame: bounds.width > 0 ? frameForPage(at: index) : .zero)
        slot.accessibilityElementsHidden = (index != currentIndex)
        pagingScrollView.addSubview(slot)
        pageSlots[index] = slot
        configure(slot: slot, at: index)
    }

    private func configure(slot: PageSlot, at index: Int) {
        slot.configure(image: image(at: index), label: label(at: index)) { [weak self] zoomed in
            guard let self, index == self.currentIndex else { return }
            self.applyCurrentZoomedState(zoomed)
        }
    }

    private func mountSlots(around center: Int) {
        guard !attachments.isEmpty else { return }
        let low = max(0, center - 1)
        let high = min(attachments.count - 1, center + 1)
        for idx in low...high {
            mountSlot(at: idx)
        }
        updateAccessibilityVisibility()
    }

    private func pruneDistantSlots() {
        let low = max(0, currentIndex - 1)
        let high = min(attachments.count - 1, currentIndex + 1)
        let staleKeys = pageSlots.keys.filter { $0 < low || $0 > high }
        for key in staleKeys {
            pageSlots.removeValue(forKey: key)?.removeFromSuperview()
        }
    }

    private func updateAccessibilityVisibility() {
        for (idx, slot) in pageSlots {
            slot.accessibilityElementsHidden = (idx != currentIndex)
        }
    }

    private func updateZoomStateForCurrentPage() {
        let zoomed = pageSlots[currentIndex]?.zoomView.isZoomed ?? false
        applyCurrentZoomedState(zoomed)
    }

    private func applyCurrentZoomedState(_ zoomed: Bool) {
        pagingScrollView.isScrollEnabled = !zoomed && attachments.count > 1
        guard zoomed != lastReportedZoomed else { return }
        lastReportedZoomed = zoomed
        if isUpdatingFromSwiftUI || isLayingOut {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onZoomChanged?(self.lastReportedZoomed)
            }
        } else {
            onZoomChanged?(zoomed)
        }
    }

    private func notifyPageChanged(_ page: Int) {
        if isUpdatingFromSwiftUI || isLayingOut {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onPageChanged?(self.currentIndex)
            }
        } else {
            onPageChanged?(page)
        }
    }

    private func finishPageSettle() {
        isProgrammaticScroll = false
        guard pageStride > 0, !attachments.isEmpty else { return }
        let settled = clamped(Int(round(pagingScrollView.contentOffset.x / pageStride)))
        let changed = settled != currentIndex
        currentIndex = settled
        for (idx, slot) in pageSlots where idx != currentIndex {
            slot.zoomView.resetZoom()
        }
        mountSlots(around: currentIndex)
        pruneDistantSlots()
        updateAccessibilityVisibility()
        updateZoomStateForCurrentPage()
        if changed {
            notifyPageChanged(currentIndex)
        }
    }

    // MARK: UIScrollViewDelegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isLayingOut, pageStride > 0, !attachments.isEmpty else { return }
        let rawPage = scrollView.contentOffset.x / pageStride
        let left = clamped(Int(floor(rawPage)))
        let right = clamped(Int(ceil(rawPage)))
        mountSlot(at: left)
        if right != left { mountSlot(at: right) }

        if !isProgrammaticScroll {
            let nearest = clamped(Int(round(rawPage)))
            if nearest != currentIndex {
                currentIndex = nearest
                updateAccessibilityVisibility()
                notifyPageChanged(nearest)
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finishPageSettle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            finishPageSettle()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        finishPageSettle()
    }
}

/// UIKit's zooming scroll view, the one Photos is built on. The image is fitted
/// inside the bounds and centred; it zooms in to eight times that, or to a point
/// per pixel where that is further, and pans only along a dimension larger than
/// the bounds, so no edge of the picture leaves blank space. A fitted image stays
/// fitted through a rotation or a window resize.
final class NativeChatZoomingImageView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    /// The bounds the zoom limits were last worked out for.
    private var limitsSize = CGSize.zero
    private var lastReportedZoomed = false
    var onZoomChanged: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        accessibilityIdentifier = "NativeChat.imageViewer"
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        imageView.accessibilityIdentifier = "NativeChat.imageViewer.image"
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var isZoomed: Bool { limitsSize != .zero && zoomScale > minimumZoomScale * 1.001 }

    func show(_ image: UIImage, label: String) {
        imageView.accessibilityLabel = label
        guard imageView.image !== image else { return }
        // Unzoomed before the image view takes the new picture's size.
        minimumZoomScale = 1
        maximumZoomScale = 1
        zoomScale = 1
        imageView.image = image
        imageView.frame = CGRect(origin: .zero, size: image.size)
        contentSize = image.size
        limitsSize = .zero
        syncZoomState()
        setNeedsLayout()
    }

    func resetZoom() {
        guard limitsSize != .zero, minimumZoomScale > 0, isZoomed else { return }
        zoomScale = minimumZoomScale
        contentOffset = .zero
        centreImage()
        syncZoomState()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = imageView.image?.size, size.width > 0, size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return }
        if bounds.size != limitsSize {
            let wasFitted = limitsSize == .zero || !isZoomed
            limitsSize = bounds.size
            // A small image is enlarged to fit too.
            let fit = min(bounds.width / size.width, bounds.height / size.height)
            maximumZoomScale = max(fit * 8, 1)
            minimumZoomScale = fit
            if wasFitted || zoomScale < fit {
                zoomScale = fit
                contentOffset = .zero
            } else {
                contentOffset = CGPoint(
                    x: min(max(contentOffset.x, 0), max(0, contentSize.width - bounds.width)),
                    y: min(max(contentOffset.y, 0), max(0, contentSize.height - bounds.height))
                )
            }
            syncZoomState()
        }
        centreImage()
    }

    /// A dimension smaller than the bounds is centred; a larger one starts at
    /// the content's edge, so panning reaches both of its edges.
    private func centreImage() {
        let x = max(0, (bounds.width - contentSize.width) / 2)
        let y = max(0, (bounds.height - contentSize.height) / 2)
        imageView.center = CGPoint(x: contentSize.width / 2 + x, y: contentSize.height / 2 + y)
    }

    private func syncZoomState() {
        let zoomed = isZoomed
        // Zoomed, a drag in any direction is the picture's, as in Photos. Without
        // this, a downward drag along a dimension that still fits went to the
        // sheet and closed it. Fitted, the picture cannot scroll, so a swipe
        // down closes the sheet and horizontal swipes page through the bubble.
        alwaysBounceVertical = zoomed
        alwaysBounceHorizontal = zoomed
        if zoomed != lastReportedZoomed {
            lastReportedZoomed = zoomed
            onZoomChanged?(zoomed)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centreImage()
        syncZoomState()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        centreImage()
        syncZoomState()
    }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        guard let size = imageView.image?.size, size.width > 0, size.height > 0 else { return }
        if isZoomed {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        // In far enough to fill the bounds, and at least twice the fit.
        let fill = max(bounds.width / size.width, bounds.height / size.height)
        let scale = min(maximumZoomScale, max(fill, minimumZoomScale * 2))
        let point = tap.location(in: imageView)
        let centre = CGPoint(x: min(max(point.x, 0), size.width), y: min(max(point.y, 0), size.height))
        let width = bounds.width / scale
        let height = bounds.height / scale
        zoom(to: CGRect(x: centre.x - width / 2, y: centre.y - height / 2, width: width, height: height), animated: true)
    }
}
#endif
