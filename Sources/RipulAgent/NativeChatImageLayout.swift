import Combine
import SwiftUI

// MARK: - Inline Image Layout Preferences & Metrics

/// User-selectable default preference for multi-image assistant/tool bubbles.
public enum NativeChatImageLayoutPreference: String, CaseIterable, Equatable, Sendable {
    case auto
    case grid
    case carousel
    case list

    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .grid: return "Grid"
        case .carousel: return "Carousel"
        case .list: return "List"
        }
    }
}

/// Concrete inline presentation mode for a multi-image bubble.
public enum NativeChatImageDisplayMode: String, CaseIterable, Equatable, Sendable {
    case grid
    case carousel
    case list

    public var label: String {
        switch self {
        case .grid: return "Grid"
        case .carousel: return "Carousel"
        case .list: return "List"
        }
    }

    public var systemImage: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .carousel: return "rectangle.split.3x1"
        case .list: return "rectangle.grid.1x2"
        }
    }

    public var asPreference: NativeChatImageLayoutPreference {
        switch self {
        case .grid: return .grid
        case .carousel: return .carousel
        case .list: return .list
        }
    }
}

/// Global user preference for multi-image inline bubbles, persisted in UserDefaults.
/// Publishes changes via a lightweight subject so only bubbles with 2+ images observe it.
@MainActor
public final class NativeChatImageLayoutSettings {
    public static let shared = NativeChatImageLayoutSettings()
    static let defaultsKey = "ripul.nativeChat.imageLayoutPreference"

    public let changed = PassthroughSubject<Void, Never>()

    public var defaultPreference: NativeChatImageLayoutPreference {
        get {
            guard let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
                  let parsed = NativeChatImageLayoutPreference(rawValue: raw) else {
                return .auto
            }
            return parsed
        }
        set {
            guard newValue != defaultPreference else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.defaultsKey)
            changed.send()
        }
    }

    private init() {}
}

/// Pure, unit-testable layout math for inline multi-image chat bubbles.
/// All functions are deterministic from saved image dimensions + container width
/// so rows reserve accurate height upfront and never jump while scrolling.
enum NativeChatImageLayoutMetrics {
    static let wideColumnThreshold: CGFloat = 460
    static let threeColumnThreshold: CGFloat = 720
    static let singleMaxWidth: CGFloat = 640
    static let singleMaxHeight: CGFloat = 440
    static let gridMaxRowHeight: CGFloat = 340
    static let gridMinRowHeight: CGFloat = 110
    static let carouselMaxHeight: CGFloat = 340
    static let tileSpacing: CGFloat = 8

    /// Aspect ratio (width / height) for an attachment, falling back to square when unknown.
    static func aspectRatio(for size: CGSize?) -> CGFloat {
        guard let size, size.width > 0, size.height > 0 else { return 1.0 }
        return min(max(size.width / size.height, 0.25), 4.0)
    }

    /// Resolve concrete display mode given user preference, image dimensions, and available width.
    static func resolvedMode(
        preference: NativeChatImageLayoutPreference,
        sizes: [CGSize?],
        containerWidth: CGFloat
    ) -> NativeChatImageDisplayMode {
        guard sizes.count >= 2 else { return .list }
        switch preference {
        case .grid: return .grid
        case .carousel: return .carousel
        case .list: return .list
        case .auto:
            let effectiveWidth = containerWidth > 0 ? containerWidth : 340
            if effectiveWidth >= wideColumnThreshold {
                // Wide screens (iPad, Mac, unfolded foldable): side-by-side grid makes best use of width.
                return .grid
            }
            if sizes.count == 2 {
                // On phones, portrait/square pairs compare best side-by-side; wide landscape pairs
                // stay legible in a peeking horizontal carousel instead of shrinking to tiny strips.
                let maxAspect = sizes.map { aspectRatio(for: $0) }.max() ?? 1.0
                return maxAspect <= 1.25 ? .grid : .carousel
            }
            // 3+ images on a narrow phone: bounded-height peeking carousel keeps every frame uncropped.
            return .carousel
        }
    }

    /// Proportional size for a single image (or full-width List item) without upscaling.
    static func singleImageSize(natural: CGSize?, containerWidth: CGFloat) -> CGSize {
        let maxW = max(160, min(containerWidth > 0 ? containerWidth : 340, singleMaxWidth))
        let maxH = singleMaxHeight
        guard let natural, natural.width > 0, natural.height > 0 else {
            return CGSize(width: min(maxW, 240), height: min(maxH, 320))
        }
        let scale = min(1.0, min(maxW / natural.width, maxH / natural.height))
        return CGSize(
            width: max(1, round(natural.width * scale)),
            height: max(1, round(natural.height * scale))
        )
    }

    /// Column count for Grid mode given item count and available width.
    static func gridColumnCount(count: Int, containerWidth: CGFloat) -> Int {
        guard count > 1 else { return 1 }
        if containerWidth >= threeColumnThreshold && count >= 3 {
            return min(3, count)
        }
        return 2
    }

    /// Partition indices into rows for Grid mode.
    static func gridRows(count: Int, containerWidth: CGFloat) -> [[Int]] {
        guard count > 0 else { return [] }
        let cols = gridColumnCount(count: count, containerWidth: containerWidth)
        var rows: [[Int]] = []
        var idx = 0
        while idx < count {
            let end = min(count, idx + cols)
            rows.append(Array(idx..<end))
            idx = end
        }
        return rows
    }

    /// Compute uncropped, matched-height tile sizes for one Grid row.
    /// Every image preserves its natural aspect ratio with aligned top & bottom edges.
    static func gridRowSizes(
        naturalSizes: [CGSize?],
        containerWidth: CGFloat,
        spacing: CGFloat = tileSpacing
    ) -> [CGSize] {
        guard !naturalSizes.isEmpty else { return [] }
        let width = max(180, containerWidth > 0 ? containerWidth : 340)
        if naturalSizes.count == 1 {
            // Trailing lone tile in an odd-count grid: fill cleanly up to row cap.
            let single = singleImageSize(natural: naturalSizes[0], containerWidth: width)
            let cappedH = min(single.height, gridMaxRowHeight)
            let ratio = aspectRatio(for: naturalSizes[0])
            let w = min(width, round(cappedH * ratio))
            return [CGSize(width: max(72, w), height: max(gridMinRowHeight, round(w / ratio)))]
        }

        let ratios = naturalSizes.map { aspectRatio(for: $0) }
        let ratioSum = ratios.reduce(0, +)
        let availableW = max(120, width - spacing * CGFloat(naturalSizes.count - 1))
        let justifiedH = availableW / max(ratioSum, 0.25)
        let sharedH = min(gridMaxRowHeight, max(gridMinRowHeight, justifiedH))

        let rawWidths = ratios.map { round(sharedH * $0) }
        let minTileWidth: CGFloat = 76

        // If extreme aspect-ratio mismatch would squeeze one tile below readable width,
        // fall back to equal-width columns with proportional uncropped fit inside a shared box height.
        if let smallest = rawWidths.min(), smallest < minTileWidth {
            let equalW = floor(availableW / CGFloat(naturalSizes.count))
            let naturalHeights = ratios.map { min(gridMaxRowHeight, round(equalW / $0)) }
            let boxH = max(gridMinRowHeight, min(gridMaxRowHeight, naturalHeights.max() ?? 180))
            return naturalSizes.map { size in
                let r = aspectRatio(for: size)
                let scale = min(equalW / max(1, r), boxH)
                return CGSize(width: max(60, round(scale * r)), height: max(60, round(scale)))
            }
        }

        // Scale down uniformly if total width exceeded availableW due to minRowHeight clamp.
        let totalW = rawWidths.reduce(0, +)
        let fitScale = totalW > availableW ? (availableW / totalW) : 1.0
        let finalH = max(60, round(sharedH * fitScale))
        return ratios.map { r in
            CGSize(width: max(60, round(finalH * r)), height: finalH)
        }
    }

    /// Compute card size for Carousel mode so the next card visibly peeks on the trailing edge.
    static func carouselCardSize(
        natural: CGSize?,
        containerWidth: CGFloat,
        count: Int
    ) -> CGSize {
        let width = max(220, containerWidth > 0 ? containerWidth : 340)
        let ratio = aspectRatio(for: natural)
        let peekMargin: CGFloat = count > 1 ? min(54, max(36, width * 0.13)) : 0

        if ratio < 0.9 {
            // Portrait phone screenshots: show ~1.6 cards so you can visually compare while swiping.
            let maxCardW = min(width * 0.60, 240)
            let maxCardH = carouselMaxHeight
            let hFromW = maxCardW / ratio
            if hFromW <= maxCardH {
                return CGSize(width: max(120, round(maxCardW)), height: max(140, round(hFromW)))
            } else {
                let w = round(maxCardH * ratio)
                return CGSize(width: max(120, w), height: maxCardH)
            }
        } else {
            // Landscape / square screenshots: wide readable card with clear peek of the next card.
            let maxCardW = min(max(180, width - peekMargin), 480)
            let maxCardH: CGFloat = 310
            let hFromW = maxCardW / ratio
            if hFromW <= maxCardH {
                return CGSize(width: round(maxCardW), height: max(120, round(hFromW)))
            } else {
                return CGSize(width: max(140, round(maxCardH * ratio)), height: maxCardH)
            }
        }
    }

    /// Short human-readable dimensions string (e.g. "1320×2868").
    static func dimensionLabel(for attachment: NativeChatImageAttachment, fallback: CGSize?) -> String? {
        if let w = attachment.width, let h = attachment.height, w > 0, h > 0 {
            return "\(w)×\(h)"
        }
        if let fallback, fallback.width > 0, fallback.height > 0 {
            return "\(Int(round(fallback.width)))×\(Int(round(fallback.height)))"
        }
        return nil
    }
}

// MARK: - Inline Assistant Images View

@available(iOS 16.0, macOS 14.0, *)
struct NativeAssistantImagesView: View {
    let attachments: [NativeChatImageAttachment]
    let onZoomImage: ([NativeChatImageAttachment], Int) -> Void
    var onOpenCompare: (([NativeChatImageAttachment], Int) -> Void)? = nil

    /// Per-bubble layout override persisted across `NativeChatList` cell reuse.
    /// Empty string means follow the user's global preference (`Auto` by default).
    @NativeRowState("assistant.imageLayoutOverride") private var rowLayoutOverride: String = ""
    @State private var containerWidth: CGFloat = 340
    @State private var settingsRevision: Int = 0
    @State private var sizeRevision: Int = 0
    @State private var activeCarouselId: String? = nil

    private let preloader = NativeChatImagePreloader.shared

    private var activePreference: NativeChatImageLayoutPreference {
        if !rowLayoutOverride.isEmpty,
           let override = NativeChatImageLayoutPreference(rawValue: rowLayoutOverride) {
            return override
        }
        return NativeChatImageLayoutSettings.shared.defaultPreference
    }

    private var attachmentSizes: [CGSize?] {
        let _ = sizeRevision
        return attachments.map { resolvedNaturalSize(for: $0) }
    }

    private var displayMode: NativeChatImageDisplayMode {
        let _ = settingsRevision
        return NativeChatImageLayoutMetrics.resolvedMode(
            preference: activePreference,
            sizes: attachmentSizes,
            containerWidth: containerWidth
        )
    }

    private var carouselCurrentIndex: Int {
        guard let activeCarouselId,
              let idx = attachments.firstIndex(where: { $0.id == activeCarouselId }) else {
            return 0
        }
        return idx
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if attachments.count >= 2 {
                multiImageHeader
            }

            switch displayMode {
            case .grid:
                gridContent
            case .carousel:
                carouselContent
            case .list:
                listContent
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            guard newWidth > 40, abs(newWidth - containerWidth) > 2 else { return }
            containerWidth = newWidth
        }
        .onReceive(NativeChatImageLayoutSettings.shared.changed) { _ in
            guard attachments.count >= 2 else { return }
            settingsRevision &+= 1
        }
        .onReceive(preloader.keyLoaded) { loadedKey in
            guard attachments.contains(where: { preloader.cacheKey(for: $0) == loadedKey && ($0.width == nil || $0.height == nil) }) else {
                return
            }
            sizeRevision &+= 1
        }
    }

    // MARK: Compact Header Bar (2+ images only)

    private var multiImageHeader: some View {
        HStack(spacing: 8) {
            RipulHUDReadout(
                displayMode == .carousel
                    ? "\(min(carouselCurrentIndex + 1, attachments.count)) / \(attachments.count)"
                    : "\(attachments.count) images",
                surface: .plain
            )
            .accessibilityIdentifier("NativeChat.images.count")

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                if let onOpenCompare {
                    RipulGlassActionButton(
                        "Compare",
                        systemImage: "arrow.left.arrow.right",
                        size: .inline,
                        liveGlass: false
                    ) {
                        onOpenCompare(attachments, carouselCurrentIndex)
                    }
                    .accessibilityLabel("Compare images")
                    .accessibilityIdentifier("NativeChat.images.compare")
                }

                layoutModeSwitcher
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.images.header")
    }

    private var layoutModeSwitcher: some View {
        let binding = Binding<NativeChatImageDisplayMode>(
            get: { displayMode },
            set: { next in
                withAnimation(.easeInOut(duration: 0.18)) {
                    rowLayoutOverride = next.rawValue
                }
            }
        )
        return RipulGlassSegmentedControl(
            selection: binding,
            segments: NativeChatImageDisplayMode.allCases.map { mode in
                .init(
                    option: mode,
                    title: nil,
                    systemImage: mode.systemImage,
                    accessibilityLabel: "\(mode.label) layout",
                    accessibilityIdentifier: "NativeChat.images.layout.\(mode.rawValue)"
                )
            },
            size: .inline,
            liveGlass: false
        )
        .contextMenu {
            Button {
                NativeChatImageLayoutSettings.shared.defaultPreference = displayMode.asPreference
                rowLayoutOverride = ""
            } label: {
                Label("Set \(displayMode.label) as default", systemImage: "checkmark.circle")
            }
            if NativeChatImageLayoutSettings.shared.defaultPreference != .auto || !rowLayoutOverride.isEmpty {
                Button {
                    NativeChatImageLayoutSettings.shared.defaultPreference = .auto
                    rowLayoutOverride = ""
                } label: {
                    Label("Reset default to Auto", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    // MARK: Grid Mode (Uncropped Matched-Height Rows)

    private var gridContent: some View {
        let rows = NativeChatImageLayoutMetrics.gridRows(
            count: attachments.count,
            containerWidth: containerWidth
        )
        return VStack(alignment: .leading, spacing: NativeChatImageLayoutMetrics.tileSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, rowIndices in
                let rowSizes = NativeChatImageLayoutMetrics.gridRowSizes(
                    naturalSizes: rowIndices.map { attachmentSizes[$0] },
                    containerWidth: containerWidth
                )
                HStack(alignment: .top, spacing: NativeChatImageLayoutMetrics.tileSpacing) {
                    ForEach(Array(rowIndices.enumerated()), id: \.element) { pos, index in
                        let img = attachments[index]
                        let tileSize = pos < rowSizes.count ? rowSizes[pos] : CGSize(width: 150, height: 200)
                        imageTileButton(attachment: img, index: index, targetSize: tileSize, showCompactCaption: tileSize.width >= 115)
                    }
                }
            }
        }
    }

    // MARK: Carousel Mode (Horizontal Peeking Strip)

    private var carouselContent: some View {
        Group {
            if #available(iOS 17.0, macOS 14.0, *) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: NativeChatImageLayoutMetrics.tileSpacing) {
                        ForEach(Array(attachments.enumerated()), id: \.element.id) { index, img in
                            let cardSize = NativeChatImageLayoutMetrics.carouselCardSize(
                                natural: attachmentSizes[index],
                                containerWidth: containerWidth,
                                count: attachments.count
                            )
                            imageTileButton(attachment: img, index: index, targetSize: cardSize, showCompactCaption: true)
                                .id(img.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $activeCarouselId)
                .ripulHideInlineCarouselEdgeEffects()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: NativeChatImageLayoutMetrics.tileSpacing) {
                        ForEach(Array(attachments.enumerated()), id: \.element.id) { index, img in
                            let cardSize = NativeChatImageLayoutMetrics.carouselCardSize(
                                natural: attachmentSizes[index],
                                containerWidth: containerWidth,
                                count: attachments.count
                            )
                            imageTileButton(attachment: img, index: index, targetSize: cardSize, showCompactCaption: true)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("NativeChat.images.carousel")
    }

    // MARK: List Mode (Full-Width Proportional Stack)

    private var listContent: some View {
        VStack(alignment: .leading, spacing: NativeChatImageLayoutMetrics.tileSpacing) {
            ForEach(Array(attachments.enumerated()), id: \.element.id) { index, img in
                let target = NativeChatImageLayoutMetrics.singleImageSize(
                    natural: attachmentSizes[index],
                    containerWidth: containerWidth
                )
                imageTileButton(
                    attachment: img,
                    index: index,
                    targetSize: target,
                    showCompactCaption: attachments.count >= 2
                )
            }
        }
    }

    // MARK: Tile Renderer

    private func imageTileButton(
        attachment: NativeChatImageAttachment,
        index: Int,
        targetSize: CGSize,
        showCompactCaption: Bool
    ) -> some View {
        Button {
            onZoomImage(attachments, index)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                NativeChatProportionalImage(attachment: attachment, explicitSize: targetSize)

                if showCompactCaption, let caption = tileCaption(for: attachment, natural: attachmentSizes[index]) {
                    Text(caption)
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.textTertiary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: targetSize.width, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.name ?? "Attached image")
    }

    private func tileCaption(for attachment: NativeChatImageAttachment, natural: CGSize?) -> String? {
        let name = attachment.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let dims = NativeChatImageLayoutMetrics.dimensionLabel(for: attachment, fallback: natural)
        switch (name?.isEmpty == false ? name : nil, dims) {
        case let (n?, d?): return "\(n) · \(d)"
        case let (n?, nil): return n
        case let (nil, d?): return d
        case (nil, nil): return nil
        }
    }

    private func resolvedNaturalSize(for attachment: NativeChatImageAttachment) -> CGSize? {
        if let w = attachment.width, let h = attachment.height, w > 0, h > 0 {
            return CGSize(width: CGFloat(w), height: CGFloat(h))
        }
        if let known = preloader.knownSize(for: attachment), known.width > 0, known.height > 0 {
            return known
        }
        if let img = preloader.cachedImage(for: attachment), img.size.width > 0, img.size.height > 0 {
            return img.size
        }
        return nil
    }
}

@available(iOS 16.0, macOS 14.0, *)
private extension View {
    @ViewBuilder
    func ripulHideInlineCarouselEdgeEffects() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatProportionalImage: View {
    let attachment: NativeChatImageAttachment
    var explicitSize: CGSize? = nil
    private let preloader = NativeChatImagePreloader.shared
    @State private var loadedRevision: Int = 0

    var body: some View {
        let _ = loadedRevision
        let key = preloader.cacheKey(for: attachment)
        imageContent
            // scroll-ok: single attachment image frame
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.ripul(.separator), lineWidth: 1)
            )
            .onAppear {
                if preloader.cachedImage(for: attachment) != nil {
                    loadedRevision &+= 1
                }
            }
            .onReceive(preloader.keyLoaded) { loadedKey in
                if loadedKey == key {
                    loadedRevision &+= 1
                }
            }
    }

    private var reservedDimensions: CGSize {
        if let explicitSize, explicitSize.width > 0, explicitSize.height > 0 {
            return explicitSize
        }
        if let w = attachment.width, let h = attachment.height, w > 0, h > 0 {
            return NativeChatImageLayoutMetrics.singleImageSize(
                natural: CGSize(width: CGFloat(w), height: CGFloat(h)),
                containerWidth: 340
            )
        }
        if let known = preloader.knownSize(for: attachment), known.width > 0, known.height > 0 {
            return NativeChatImageLayoutMetrics.singleImageSize(natural: known, containerWidth: 340)
        }
        if let img = preloader.cachedImage(for: attachment), img.size.width > 0, img.size.height > 0 {
            return NativeChatImageLayoutMetrics.singleImageSize(natural: img.size, containerWidth: 340)
        }
        return CGSize(width: 193, height: 320)
    }

    @ViewBuilder
    private var imageContent: some View {
        let size = reservedDimensions
        if let img = preloader.cachedImage(for: attachment) {
            #if os(iOS)
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
            #elseif os(macOS)
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
            #endif
        } else {
            ZStack {
                Color.ripul(.text).opacity(0.06)
                RenderServerSpinner(size: 20)
            }
            .frame(width: size.width, height: size.height)
        }
    }
}
