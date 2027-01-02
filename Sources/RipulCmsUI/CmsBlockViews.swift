import SwiftUI
import MarkdownUI

// Native twins of the starter block set. Each mirrors the props contract of
// its web counterpart in chrome-extension/src/cms/blocks/registry/ — same
// prop names, same binding semantics, idiomatic native presentation.

// MARK: - text

struct CmsTextBlockView: View {
    let block: CmsBlock
    var axis: Axis = .vertical
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.cmsViewportWidth) private var viewportWidth

    var body: some View {
        let raw = runtime.resolveString(block: block, propKey: "content") ?? ""
        let content = runtime.themeConfig?.typography?.smartQuotes == true ? CmsSiteText.typographicQuotes(raw) : raw
        let element = block.props.string("element") ?? "p"
        let style = CmsSiteText.resolve(typography: block.props.object("typography"), element: element,
                                        styles: runtime.themeConfig?.typography?.styles,
                                        viewport: viewportWidth)
        // Alignment from the block's typography, whichever way it draws.
        let align: Alignment = style?.align == "center" ? .center : style?.align == "right" || style?.align == "end" ? .trailing : .leading
        let textAlign: TextAlignment = align == .center ? .center : align == .trailing ? .trailing : .leading
        let fillsWidth = axis == .vertical || block.frame?.size == "fill"
        if let style, style.setsLettering {
            // The site's own text style for this element or variant (the web's siteTextStyle).
            let heading = Self.headingMetrics[element]
            Text(content)
                .modifier(CmsSiteTextModifier(style: style, fallbackSize: heading?.size ?? (element == "caption" ? 12 : 17),
                                              relativeTo: heading?.style ?? (element == "caption" ? .caption : .body),
                                              colour: runtime.textColor(style.color), theme: runtime.theme))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: align)
                .accessibilityAddTraits(heading != nil ? .isHeader : [])
        } else if let heading = Self.headingMetrics[element] {
            // Portal heading typography (theme v2): family / weight / tracking
            // apply to h1–h6 only, like the web's typography.h1…h6 overrides.
            // Dynamic Type sizing is kept — the family is relative to the
            // heading's text style.
            let theme = runtime.theme
            let weight = theme.headingWeight ?? heading.weight
            let font = theme.headingFont(size: heading.size, weight: weight, relativeTo: heading.style) ?? Font.system(heading.style).weight(weight)
            Text(content)
                .font(font)
                .tracking(CGFloat(theme.headingLetterSpacing ?? 0) * heading.size)
                .foregroundColor(typographyColor)
                .multilineTextAlignment(textAlign)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: align)
        } else {
            Text(content)
                .font(runtime.theme.font(element == "caption" ? .caption : .body))
                .foregroundColor(typographyColor)
                .multilineTextAlignment(textAlign)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: align)
        }
    }

    private var typographyColor: Color {
        runtime.textColor(block.props.object("typography")?.string("color"))
    }

    /// h1–h6 → native text style, its default point size (for em tracking and
    /// custom-family sizing) and default weight.
    private static let headingMetrics: [String: (style: Font.TextStyle, size: CGFloat, weight: Font.Weight)] = [
        "h1": (.largeTitle, 34, .bold),
        "h2": (.title, 28, .bold),
        "h3": (.title2, 22, .semibold),
        "h4": (.title3, 20, .semibold),
        "h5": (.headline, 17, .semibold),
        "h6": (.subheadline, 15, .semibold),
    ]
}

// MARK: - markdown

struct CmsMarkdownBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.cmsViewportWidth) private var viewportWidth

    private var querySlug: String? {
        block.props.string("querySlug").flatMap { $0.isEmpty ? nil : $0 }
    }
    private var fallbackQuery: String? {
        block.props.string("fallbackQuery").flatMap { $0.isEmpty ? nil : $0 }
    }
    private var column: String? {
        block.props.string("column").flatMap { $0.isEmpty ? nil : $0 }
    }
    private var emptyText: String? {
        block.props.string("emptyText").flatMap { $0.isEmpty ? nil : $0 }
    }

    private var resolvedSource: String {
        if let querySlug, let column {
            let row = runtime.recordRow(for: querySlug, fallback: fallbackQuery)
            if let val = row?[column], val != .null {
                return val.displayString
            }
            return ""
        }
        return runtime.resolveString(block: block, propKey: "source") ?? ""
    }

    var body: some View {
        let source = resolvedSource
        Group {
            if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let emptyText {
                Text(emptyText)
                    .font(runtime.theme.font(size: 15, weight: .regular))
                    .foregroundStyle(runtime.theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if runtime.themeSource == .host, block.props.object("typography") == nil {
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    CmsHostMarkdownText(text: source)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Markdown(source)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                #else
                Markdown(source)
                    .frame(maxWidth: .infinity, alignment: .leading)
                #endif
            } else if let site = CmsSiteMarkdown(typography: block.props.object("typography"), config: runtime.themeConfig?.typography,
                                                 linkColour: block.props.string("linkColor"), viewport: viewportWidth) {
                // The site's text styles, as the web's MarkdownBlock lays them over its renderer.
                Markdown(source)
                    .markdownTheme(site.theme(colour: { runtime.color($0) }, fallback: runtime.theme.textPrimary, link: runtime.theme.part(.link), fonts: runtime.theme))
                    .multilineTextAlignment(site.alignment)
                    .frame(maxWidth: .infinity, alignment: site.frameAlignment)
            } else {
                Markdown(source)
                    .modifier(CmsSiteMarkdownFamily(face: runtime.theme.bodyFace))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: querySlug) {
            if let querySlug { runtime.ensureLoaded(querySlug) }
        }
    }
}

// MARK: - image

struct CmsImageBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.cmsViewportWidth) private var viewportWidth

    var body: some View {
        let src = CmsPictureAddress.address(.string(runtime.resolveString(block: block, propKey: "src") ?? ""))
        let caption = runtime.resolveString(block: block, propKey: "caption")
        let shape = block.props.string("shape") ?? "square"

        VStack(alignment: .leading, spacing: 6) {
            if let url = URL(string: src), !src.isEmpty {
                CmsRemoteImage(url: url, runtime: runtime) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: block.props.string("fit") == "cover" ? .fill : .fit)
                    case .failure:
                        Image(systemName: "photo")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    default:
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
                .clipShape(imageShape(shape))
            }
            if let caption, !caption.isEmpty {
                let style = captionStyle
                Text(caption)
                    .modifier(CmsSiteTextModifier(style: style, fallbackSize: 12, relativeTo: .caption,
                                                  colour: runtime.color(style.color) ?? runtime.theme.textSecondary, theme: runtime.theme))
                    .frame(maxWidth: .infinity, alignment: style.align == "center" ? .center : style.align == "right" ? .trailing : .leading)
                    .padding(.top, 8)
            }
        }
    }

    /// The web: the caption style, the block's captionTypography over it.
    private var captionStyle: CmsSiteText {
        var typography = block.props.object("captionTypography") ?? [:]
        if typography["variant"] == nil { typography["variant"] = .string("caption") }
        return CmsSiteText.resolve(typography: typography, element: "caption",
                                   styles: runtime.themeConfig?.typography?.styles,
                                   viewport: viewportWidth) ?? CmsSiteText()
    }

    private func imageShape(_ shape: String) -> CmsAnyShape {
        switch shape {
        case "circle": return CmsAnyShape(Circle())
        case "rounded": return CmsAnyShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        default: return CmsAnyShape(Rectangle())
        }
    }
}

/// Type-erased Shape — SwiftUI.AnyShape ships in iOS 16; the SDK targets iOS 15.
struct CmsAnyShape: Shape {
    private let makePath: @Sendable (CGRect) -> Path

    init<S: Shape>(_ shape: S) {
        makePath = { rect in shape.path(in: rect) }
    }

    func path(in rect: CGRect) -> Path {
        makePath(rect)
    }
}

// MARK: - divider

struct CmsDividerBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    var body: some View {
        let label = runtime.resolveString(block: block, propKey: "label")
        if let label, !label.isEmpty {
            HStack(spacing: 12) {
                line
                Text(label)
                    .font(runtime.theme.font(.caption))
                    .foregroundColor(.secondary)
                    .fixedSize()
                line
            }
        } else {
            Divider()
        }
    }

    private var line: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.3))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - section (container block with optional heading)

/// A section's heading as a layout of its own (`headerLayout`): it reads its row, and `folded` of a section that folds, and all of it is what
/// is pressed, less what has a tap of its own. It brings its own room over and under it.
private struct CmsSectionOwnHeading: View {
    let id: String
    let layout: CmsJSON
    let row: [String: CmsJSON]?
    /// Nil for a section that doesn't fold.
    let folded: Bool?
    let testId: String
    let fold: () -> Void

    var body: some View {
        let given = (row ?? [:]).merging(folded.map { ["folded": .bool($0)] } ?? [:]) { $1 }
        let drawn = CmsLayoutBlockView(block: CmsBlock(id: id + ".heading", type: "layout", props: ["root": layout]), suppliedRow: given)
        if let folded {
            Button(action: fold) { drawn.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(folded ? "Folded" : "Open")
                .accessibilityHint(folded ? "Shows this section" : "Folds this section away")
                .uiKitIdentifier("\(testId).fold")
        } else {
            drawn.accessibilityAddTraits(.isHeader)
        }
    }
}

struct CmsSectionBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.cmsInDrawer) private var inDrawer
    @Environment(\.cmsBlockHidden) private var blockHidden
    @Environment(\.cmsPanelFollowsTopCorners) private var panelFollowsTopCorners
    @Environment(\.cmsSettingOnCard) private var onCard
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.cmsInsideSectionScrollHost) private var insideSectionScrollHost
    #endif

    /// `textAlign` (left, center, right), as the web's section sets it.
    private var align: (stack: HorizontalAlignment, frame: Alignment, text: TextAlignment) {
        switch block.props.string("textAlign") {
        case "center": return (.center, .center, .center)
        case "right": return (.trailing, .trailing, .trailing)
        default: return (.leading, .leading, .leading)
        }
    }

    private func headerRow() -> [String: CmsJSON]? {
        guard let slug = block.props.string("headerQuery"), !slug.isEmpty else { return nil }
        if case .ok(let res) = runtime.state(for: slug), let first = res.rows.first { return first }
        return runtime.selectedRow(slug)
    }

    private func interpolate(_ text: String?, row: [String: CmsJSON]?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        guard let row, text.contains("{") else { return text }
        let filled = CmsPrimitives.fill(text) { col, _ in
            CmsPrimitives.text(CmsPrimitives.rowValue(row, col))
        }
        return (filled?.isEmpty == false) ? filled : nil
    }

    var body: some View {
        let headerQuery = block.props.string("headerQuery")
        let row = headerRow()
        let rawHeading = runtime.resolveString(block: block, propKey: "heading")
        let heading = interpolate(rawHeading, row: row)
        let headerMeta = interpolate(block.props.string("headerMeta"), row: row)
        let footer = interpolate(block.props.string("footer"), row: row)
        let isGroupedHeading = block.props.string("headingStyle") == "grouped"
        let rawAction = block.props.object("headerAction")
        let resolvedAction: [String: CmsJSON]? = {
            guard var act = rawAction else { return nil }
            if let lbl = act.string("label"), let filled = interpolate(lbl, row: row) {
                act["label"] = .string(filled)
            }
            return act
        }()
        let stepper = block.props.object("headerStepper")
        let collapsible = block.props.bool("collapsible") == true
        let sectionKey = block.props.string("sectionKey") ?? block.slug ?? block.id
        let customTestId = block.props.string("testId").flatMap { $0.isEmpty ? nil : $0 }
        let defaultCollapsed = block.props.bool("defaultCollapsed") == true
        let folded = collapsible && !runtime.isDesignMode && runtime.isSectionFolded(sectionKey, defaultCollapsed: defaultCollapsed)
        let isPanel = block.props.string("surface") == "panel"
        let fillHeight = block.props.bool("fillHeight") == true
        let align = align

        let fold = {
            #if os(iOS)
            if insideSectionScrollHost {
                runtime.toggleSectionFold(sectionKey, defaultCollapsed: defaultCollapsed)
                return
            }
            #endif
            withAnimation(.snappy(duration: 0.28)) {
                runtime.toggleSectionFold(sectionKey, defaultCollapsed: defaultCollapsed)
            }
        }
        let ownHeading = block.props["headerLayout"].flatMap { $0.objectValue == nil ? nil : $0 }

        let sectionStack = VStack(alignment: align.stack, spacing: isPanel || ownHeading != nil ? 0 : (isGroupedHeading ? 6 : 12)) {
            if let ownHeading {
                CmsSectionOwnHeading(id: block.id, layout: ownHeading, row: row, folded: collapsible ? folded : nil,
                                     testId: customTestId ?? "CmsSection.\(sectionKey)", fold: fold)
            } else if heading != nil || resolvedAction != nil || headerMeta != nil || stepper != nil {
                // Beside a button, a heading in very large text would be broken in the middle of a word.
                let stacked = typeSize.isAccessibilitySize && heading != nil && resolvedAction != nil
                let line = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
                line {
                    if let heading {
                        if collapsible {
                            Button(action: fold) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(heading)
                                        .font(runtime.theme.words(isGroupedHeading ? .subheadline : inDrawer ? .headline : .title3, weight: .semibold))
                                        .foregroundStyle(isGroupedHeading ? AnyShapeStyle(.ripul(.textSecondary)) : AnyShapeStyle(runtime.theme.ink))
                                    Image(systemName: "chevron.down")
                                        .font(.ripulIcon(.footnote, weight: .semibold))
                                        .foregroundStyle(.ripul(.textTertiary))
                                        .rotationEffect(.degrees(folded ? -90 : 0))
                                        .animation(.smooth(duration: 0.30), value: folded)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityValue(folded ? "Folded" : "Open")
                            .accessibilityHint(folded ? "Shows this section" : "Folds this section away")
                            .uiKitIdentifier(customTestId.map { "\($0).fold" } ?? "CmsSection.\(sectionKey).fold")
                        } else {
                            Text(heading)
                                .font(runtime.theme.words(isGroupedHeading ? .subheadline : inDrawer ? .headline : .title3, weight: .semibold))
                                .foregroundStyle(isGroupedHeading ? AnyShapeStyle(.ripul(.textSecondary)) : AnyShapeStyle(runtime.theme.ink))
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    if !stacked { Spacer(minLength: 8) }
                    if let headerMeta {
                        Text(headerMeta)
                            .font(runtime.theme.words(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    if let stepper {
                        Group {
                            if !folded {
                                stepperView(stepper)
                                    .transition(.opacity)
                            }
                        }
                        .animation(.easeOut(duration: 0.18), value: folded)
                    }
                    // `headerAction`: a button in the heading's row, in the
                    // action button's fields (`look`: pill, else plain words).
                    if let resolvedAction {
                        CmsActionButtonBlockView(block: .action(id: block.id + ".headerAction", props: resolvedAction),
                                                 chrome: resolvedAction.string("look") == "pill" ? .pill : .plain)
                    }
                }
                .padding(.horizontal, isGroupedHeading ? 16 : (collapsible ? 4 : 0))
            }
            if !folded, !blockHidden, let children = block.children {
                CmsBlockContainerView(container: children, defaultGap: isPanel ? 0 : 16)
                    .environment(\.cmsSettingOnCard, onCard || isPanel || CmsPortalTheme.isPaper(block.presentationFrame?.background))
            }
            if !folded, !blockHidden, let footer {
                Text(footer)
                    .font(runtime.theme.words(.footnote))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, isGroupedHeading ? 16 : 4)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: fillHeight ? .top : align.frame)
        .multilineTextAlignment(align.text)
        .padding(CmsCss.insets(block.props.string("contentPadding")) ?? EdgeInsets())
        .frame(maxWidth: CmsCss.points(block.props.string("contentMaxWidth")) ?? .infinity)
        .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: fillHeight ? .top : .center)

        Group {
            if isPanel {
                sectionStack
                    .padding(.bottom, 8)
                    .modifier(CmsSectionPanelBackground(
                        followsTopCorners: panelFollowsTopCorners,
                        followsBottomCorners: fillHeight,
                        fallbackColor: runtime.theme.paper,
                        isHostTheme: runtime.themeSource == .host
                    ))
                    .environment(\.glassPanelMayDrawBehind, true)
            } else {
                sectionStack
            }
        }
        .task(id: headerQuery) {
            if let q = headerQuery, !q.isEmpty { runtime.ensureLoaded(q) }
        }
        .task(id: stepper?.string("querySlug")) {
            if let q = stepper?.string("querySlug"), !q.isEmpty { runtime.ensureLoaded(q) }
        }
        .accessibilityElement(children: .contain)
        .uiKitIdentifier(customTestId ?? "CmsSection.\(sectionKey)")
    }

    @ViewBuilder
    private func stepperView(_ spec: [String: CmsJSON]) -> some View {
        let qSlug = spec.string("querySlug") ?? ""
        let col = spec.string("column") ?? ""
        let minVal = Int(spec.double("min") ?? 1)
        let maxVal = Int(spec.double("max") ?? 10)
        let hostAction = spec.string("hostAction") ?? ""
        let accessibilityLabel = spec.string("label") ?? "Count"
        let current: Int = {
            if case .ok(let res) = runtime.state(for: qSlug),
               let v = res.rows.first.flatMap({ CmsPrimitives.rowValue($0, col) })?.doubleValue {
                return Int(v.rounded())
            }
            return minVal
        }()
        HStack(spacing: 0) {
            Button {
                let next = max(minVal, current - 1)
                runtime.invokeHostAction(hostAction, params: ["delta": .number(-1), "value": .number(Double(next))])
            } label: {
                Image(systemName: "minus")
                    .font(.ripulIcon(size: 13, weight: .semibold))
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .disabled(current <= minVal)
            .foregroundStyle(current <= minVal ? Color.ripul(.textTertiary) : runtime.theme.ink)
            Rectangle()
                .fill(Color.ripul(.separator))
                .frame(width: 1, height: 16)
            Button {
                let next = min(maxVal, current + 1)
                runtime.invokeHostAction(hostAction, params: ["delta": .number(1), "value": .number(Double(next))])
            } label: {
                Image(systemName: "plus")
                    .font(.ripulIcon(size: 13, weight: .semibold))
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .disabled(current >= maxVal)
            .foregroundStyle(current >= maxVal ? Color.ripul(.textTertiary) : runtime.theme.ink)
        }
        .buttonStyle(.plain)
        .background(CmsRoundedSurface(color: runtime.theme.paper, cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue("\(current)")
    }
}

// MARK: - section panel surface

private struct CmsSectionPanelBackground: ViewModifier {
    let followsTopCorners: Bool
    let followsBottomCorners: Bool
    let fallbackColor: Color
    let isHostTheme: Bool

    func body(content: Content) -> some View {
        if isHostTheme {
            content.modifier(GlassPanelBackground(
                followsContainerTopCorners: followsTopCorners,
                followsContainerBottomCorners: followsBottomCorners
            ))
        } else {
            content.background(CmsRoundedSurface(color: fallbackColor, cornerRadius: 16))
        }
    }
}

// MARK: - container (pure layout block)

struct CmsContainerBlockView: View {
    let block: CmsBlock

    private var defaultGap: CGFloat {
        switch block.props.string("gap") {
        case "none": return 0
        case "xs": return 4
        case "sm": return 8
        case "md": return 16
        case "lg": return 24
        default: return 8
        }
    }

    var body: some View {
        if let children = block.children {
            CmsBlockContainerView(container: children, defaultGap: defaultGap)
        }
    }
}
