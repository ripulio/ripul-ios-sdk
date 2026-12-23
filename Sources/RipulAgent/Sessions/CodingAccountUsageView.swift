import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The plan an account is on, as a small pill. Shown beside the account's name.
public struct CodingAccountPlanBadge: View {
    let name: String

    public init?(usage: CodingAccountUsage?, plan: String?) {
        let raw = [usage?.plan, plan].compactMap { $0 }.first { $0.lowercased().contains("max_") } ?? usage?.plan ?? plan
        guard let name = CodingAccountUsage.planName(raw) else { return nil }
        self.name = name
    }

    public var body: some View {
        let base = Text(name)
            .font(.ripul(.caption2, weight: .medium))
            .foregroundStyle(.ripul(.textSecondary))
            .padding(.horizontal, 6).padding(.vertical, 2)
        #if canImport(UIKit)
        base
            .background(CapsulePillSurface(color: .ripul(.textSecondary).opacity(0.12)))
            .fixedSize()
        #else
        base
            .background(.ripul(.textSecondary).opacity(0.12), in: Capsule())
            .fixedSize()
        #endif
    }
}

/// What an account row offers at its trailing edge.
enum CodingAccountRowAction {
    case busy
    case signIn(String, () -> Void)
    case active
    case switchTo(() -> Void)
}

/// One coding account, as both the Claude and Codex sections draw it: who it
/// is, its plan, what can be done with it, and its usage beneath.
struct CodingAccountRow: View {
    let name: String
    var detail: String? = nil
    let isActive: Bool
    let usage: CodingAccountUsage?
    var plan: String? = nil
    var showsUsage = true
    let action: CodingAccountRowAction
    var disabled = false
    /// Prefix for the action buttons' identifiers (`.signIn`, `.switch`).
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "person.crop.circle")
                    .font(.ripul(.title3))
                    .foregroundStyle(isActive ? Color.accentColor : Color.ripul(.textSecondary))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name).font(.ripul(.body, weight: isActive ? .semibold : .regular))
                            .foregroundStyle(.ripul(.text)).lineLimit(1).truncationMode(.middle)
                        CodingAccountPlanBadge(usage: usage, plan: plan)
                    }
                    if let detail, detail != name {
                        Text(detail).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                accessory
            }
            if showsUsage {
                CodingAccountUsageView(usage: usage, plan: plan, showsPlan: false)
                    .padding(.leading, 36)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var accessory: some View {
        switch action {
        case .busy:
            ProgressView()
        case .signIn(let title, let perform):
            Button(title, action: perform)
                .ripulProminentButtonStyle().controlSize(.small).disabled(disabled)
                .uiKitIdentifier("\(identifier).signIn")
        case .active:
            Text("Active").font(.ripul(.caption, weight: .medium)).foregroundStyle(Color.accentColor)
        case .switchTo(let perform):
            Button("Switch", action: perform)
                .buttonStyle(.bordered).controlSize(.small).disabled(disabled)
                .uiKitIdentifier("\(identifier).switch")
        }
    }
}

/// On a wide Catalyst or Mac window the rows would stretch edge to edge,
/// leaving a usage label and its percentage a screen apart.
struct CodingAccountsListWidth: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { proxy in
            // Keep the system's grouped Settings insets on phones and narrow
            // windows. A zero override makes the account cards touch the edges.
            content.contentMargins(.horizontal, proxy.size.width > 720 ? (proxy.size.width - 680) / 2 : nil, for: .scrollContent)
        }
    }
}

/// Shared by the Claude and Codex account rows, including inactive accounts.
///
/// When the host could not refresh an account (`usage.error`), the windows it
/// still carries are the last ones it read, possibly weeks old. They are not
/// drawn: an old 93% bar reads exactly like a live one.
public struct CodingAccountUsageView: View {
    let usage: CodingAccountUsage?
    var plan: String? = nil
    /// False when the row shows the plan itself, beside the account's name.
    var showsPlan = true

    public init(usage: CodingAccountUsage?, plan: String? = nil, showsPlan: Bool = true) {
        self.usage = usage
        self.plan = plan
        self.showsPlan = showsPlan
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date.timeIntervalSince1970
            VStack(alignment: .leading, spacing: 8) {
                if showsPlan, let badge = CodingAccountPlanBadge(usage: usage, plan: plan) { badge }
                if usage?.error == nil {
                    ForEach(usage?.windows ?? []) { window in windowRow(window, now: now) }
                    if let summary = usage?.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .monospacedDigit()
                    }
                }
                if let line = statusLine(now: now) {
                    Text(line).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                }
            }
        }
        .foregroundStyle(.ripul(.text))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    private func windowRow(_ window: CodingAccountUsage.Window, now: Double) -> some View {
        let used = min(100, max(0, window.usedPercent))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(window.label) · \(Text("\(used, specifier: "%.0f")% used").monospacedDigit())")
                Spacer(minLength: 8)
                if let reset = window.resetsAt, reset > now {
                    Text("Resets \(Date(timeIntervalSince1970: reset).formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .font(.ripul(.caption))
            // Drawn without GeometryReader or Shape layers on UIKit so rows do not
            // invalidate layout or trigger PathFiller rasterisation while scrolling.
            #if canImport(UIKit)
            UsageProgressBarView(fraction: used / 100, tint: barColour(used))
                .frame(height: 6)
                .accessibilityLabel(window.label)
                .accessibilityValue(Text("\(used, specifier: "%.0f") percent used"))
            #else
            // Drawn rather than a ProgressView: Mac Catalyst draws its bar in
            // the accent colour whatever tint it is given.
            Capsule()
                .fill(Color.ripul(.textSecondary).opacity(0.18))
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(barColour(used)).frame(width: max(4, proxy.size.width * used / 100))
                    }
                }
                .frame(height: 6)
                .accessibilityLabel(window.label)
                .accessibilityValue(Text("\(used, specifier: "%.0f") percent used"))
            #endif
        }
    }

    private func barColour(_ used: Double) -> Color {
        used >= 95 ? .ripul(.danger) : used >= 80 ? .ripul(.warning) : .accentColor
    }

    private func statusLine(now: Double) -> String? {
        let updated = usage?.updatedAt
        if let message = usage?.error {
            guard let updated else { return message }
            return "Usage not checked for \(age(now - updated))"
        }
        if usage?.windows.isEmpty != false {
            if let summary = usage?.summary, !summary.isEmpty {
                if let updated, now - updated > 120 { return "Last checked \(age(now - updated)) ago" }
                return nil
            }
            return updated == nil ? "Usage unavailable" : "No usage limits reported"
        }
        if let updated, now - updated > 120 { return "Last checked \(age(now - updated)) ago" }
        return nil
    }

    private func age(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = [.day, .hour, .minute]
        return formatter.string(from: max(60, seconds)) ?? "a while"
    }
}

#if canImport(UIKit)
/// CALayer-backed capsule fill that avoids `ColorShapeLayer` path rasterisation
/// and SwiftUI `ImageLayer` backing-store VRAM allocations.
struct CapsulePillSurface: UIViewRepresentable {
    let color: Color

    func makeUIView(context: Context) -> PillView {
        let view = PillView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.insetsLayoutMarginsFromSafeArea = false
        return view
    }

    func updateUIView(_ view: PillView, context: Context) {
        view.apply(color: UIColor(color))
    }

    final class PillView: UIView {
        private var dynamicColor: UIColor = .clear

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerCurve = .continuous
            layer.masksToBounds = false
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.refreshColor()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func apply(color: UIColor) {
            dynamicColor = color
            refreshColor()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let radius = bounds.height / 2
            if layer.cornerRadius != radius { layer.cornerRadius = radius }
        }

        private func refreshColor() {
            layer.backgroundColor = dynamicColor.resolvedColor(with: traitCollection).cgColor
        }
    }
}

/// Pure CALayer usage bar eliminating `GeometryReader` and `Capsule` shapes in account rows.
private struct UsageProgressBarView: UIViewRepresentable {
    let fraction: Double
    let tint: Color

    func makeUIView(context: Context) -> BarView {
        let view = BarView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: BarView, context: Context) {
        view.apply(fraction: fraction, tint: UIColor(tint))
    }

    final class BarView: UIView {
        private let fillLayer = CALayer()
        private let trackColor = UIColor.ripul(.textSecondary).withAlphaComponent(0.18)
        private var tintColorValue: UIColor = .ripul(.info)
        private var fraction: CGFloat = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerCurve = .continuous
            layer.cornerRadius = 3
            layer.masksToBounds = false
            fillLayer.cornerCurve = .continuous
            fillLayer.cornerRadius = 3
            layer.addSublayer(fillLayer)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.refreshColors()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func apply(fraction: Double, tint: UIColor) {
            let clamped = CGFloat(min(1, max(0, fraction)))
            let changed = abs(self.fraction - clamped) > 0.0005
            self.fraction = clamped
            self.tintColorValue = tint
            refreshColors()
            if changed { setNeedsLayout() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0 else { return }
            let fillWidth = max(4, bounds.width * fraction)
            let target = CGRect(x: 0, y: 0, width: min(bounds.width, fillWidth), height: bounds.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.frame = target
            CATransaction.commit()
        }

        private func refreshColors() {
            layer.backgroundColor = trackColor.resolvedColor(with: traitCollection).cgColor
            fillLayer.backgroundColor = tintColorValue.resolvedColor(with: traitCollection).cgColor
        }
    }
}
#endif
