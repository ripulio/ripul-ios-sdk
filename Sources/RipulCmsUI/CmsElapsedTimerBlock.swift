import SwiftUI

/// The `elapsedTimer` block natively (CmsElapsedTimer.swift has the rules): a
/// live time counting up from a column of a query's or view's first row,
/// ticking once a second while it shows (`TimelineView`; nothing ticks when
/// there is no row). WAC's running-shift timer is one configuration of it.
struct CmsElapsedTimerBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    private var timer: CmsElapsedTimer { CmsElapsedTimer(runtime.resolvedProps(for: block)) }

    private var row: [String: CmsJSON]? {
        guard let slug = timer.querySlug, case .ok(let result) = runtime.state(for: slug) else { return nil }
        return result.rows.first
    }

    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    private func ink(_ timer: CmsElapsedTimer) -> Color? {
        guard let value = timer.foreground else { return nil }
        if value == "onFill" { return .white } // theme-exempt: ink on a coloured fill
        if let role = CmsPaletteRole(rawValue: value) { return runtime.theme.color(role: role) }
        return runtime.theme.resolve(value)
    }

    /// What the figures are drawn in: the font their colour's name asks for (`color.<name>` with a `font`), else the site's own.
    private func figures(_ timer: CmsElapsedTimer) -> Font {
        let theme = runtime.theme, size = timer.fontSize * scale
        let weight: Font.Weight = switch timer.weight {
        case .book: .light
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
        guard let face = theme.face(of: timer.foreground.flatMap { theme.ownLettering[$0] }) ?? theme.bodyFace else {
            return .system(size: size, weight: weight)
        }
        if timer.weight == .book, let book = face.book { return .custom(book, fixedSize: size * face.scale) }
        return face.font(exactly: size, weight: weight)
    }

    /// Figures have nothing under their line, so the room a font keeps there for letters that do is part of the gap to what
    /// follows. The larger the figures, the more of it there is.
    static func drop(under size: CGFloat) -> CGFloat { size / 8 }

    @State private var lastForeground = Date.distantPast

    /// The query's state: a failure or a first load is not "nothing running".
    private var queryState: CmsRuntime.QueryState? { timer.querySlug.map { runtime.state(for: $0) } }

    var body: some View {
        let timer = self.timer
        let row = self.row
        Group {
            if case .error? = queryState {
                // A failed check: say so, with Try again, never emptyText ("You're not WAC'd in").
                VStack(spacing: 8) {
                    Text("Couldn’t check just now.")
                        .font(runtime.theme.words(.body))
                        .foregroundStyle(.ripul(.textSecondary))
                    Button("Try again") { if let slug = timer.querySlug { runtime.invalidate(slug) } }
                        .buttonStyle(.bordered)
                        .cmsInspectorID("Cms.elapsedTimer.retry")
                }
            } else if row == nil, !isLoaded {
                // Still loading for the first time: no empty text yet.
                Color.clear.frame(height: 96)
            } else if row != nil, timer.ticks {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    face(timer.state(row: row, now: context.date), timer: timer)
                }
            } else {
                face(timer.state(row: nil, now: .now), timer: timer)
            }
        }
        .frame(maxWidth: .infinity, alignment: timer.centred ? .center : .leading)
        .padding(.vertical, 8)
        .onAppear { if let slug = timer.querySlug { runtime.ensureLoaded(slug) } }
        #if os(iOS)
        // A shift started elsewhere shows when the app comes back, as WAC's app re-reads on foreground.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard let slug = timer.querySlug, Date().timeIntervalSince(lastForeground) >= CmsElapsedTimer.foregroundRefetch else { return }
            lastForeground = Date()
            runtime.invalidate(slug)
        }
        #endif
        .cmsInspectorID("Cms.elapsedTimer")
    }

    private var isLoaded: Bool {
        if case .ok? = queryState { return true }
        return timer.querySlug == nil
    }

    @ViewBuilder
    private func face(_ s: CmsElapsedTimer.State, timer: CmsElapsedTimer) -> some View {
        let centred = timer.centred
        let color = ink(timer).map { AnyShapeStyle($0) }
        VStack(alignment: centred ? .center : .leading, spacing: 2) {
            if s.mode == .empty {
                Text(s.label)
                    .font(runtime.theme.words(.body))
                    .foregroundStyle(.ripul(.textSecondary))
            } else {
                if !s.label.isEmpty {
                    Text(s.label.uppercased())
                        .font(runtime.theme.words(.caption, weight: .semibold))
                        .foregroundStyle(color ?? (s.mode == .paused ? AnyShapeStyle(runtime.theme.color(role: .accent)) : AnyShapeStyle(.ripul(.textSecondary))))
                }
                Text(s.main)
                    .font(figures(timer).monospacedDigit())
                    .foregroundStyle(color ?? AnyShapeStyle(runtime.theme.ink))
                    .lineLimit(1)
                    .minimumScaleFactor(0.2)
                    .contentTransition(.numericText())
                    .padding(.bottom, s.sub.isEmpty ? 0 : -Self.drop(under: timer.fontSize * scale))
                if !s.sub.isEmpty {
                    Text(s.sub)
                        .font(runtime.theme.words(.subheadline).monospacedDigit())
                        .foregroundStyle(color ?? AnyShapeStyle(.ripul(.textSecondary)))
                }
            }
        }
        .multilineTextAlignment(centred ? .center : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
