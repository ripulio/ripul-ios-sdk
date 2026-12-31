import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Unified structured metadata for all non-job Trainyard-to-agent notices
/// (trains, train waits/arrivals, requests, batches, pool leases, storage usage,
/// process reaper kills, and stall watchdog recoveries).
///
/// Decoded from `trainyardNotice` on incoming user-message rows (`nativeChatMessageForwarder.ts`),
/// rendered with the exact same visual language as `NativeTrainyardJobNoticeCard`.
public struct NativeTrainyardNotice: Equatable {
    public enum Kind: String, Equatable {
        case train
        case request
        case batch
        case lease
        case storage
        case process
        case watchdog
    }

    public enum Tone: String, Equatable {
        case success
        case danger
        case warning
        case info
        case neutral
    }

    public enum Symbol: String, Equatable {
        case shipped
        case failed
        case stopped
        case waiting
        case lease
        case storage
        case process
        case watchdog
        case archive
        case branch
    }

    public enum ChipIcon: String, Equatable {
        case clock
        case computer
        case branch
        case commit
        case memory
        case disk
        case queue
        case tag
        case folder
        case archive

        public var sfSymbol: String {
            switch self {
            case .clock: return "clock"
            case .computer: return "desktopcomputer"
            case .branch: return "arrow.triangle.branch"
            case .commit: return "number"
            case .memory: return "memorychip"
            case .disk: return "internaldrive"
            case .queue: return "list.bullet"
            case .tag: return "tag"
            case .folder: return "folder"
            case .archive: return "archivebox"
            }
        }
    }

    public struct Chip: Equatable, Identifiable {
        public let id: String
        public let label: String
        public let code: Bool
        public let icon: ChipIcon?

        public init(id: String? = nil, label: String, code: Bool = false, icon: ChipIcon? = nil) {
            self.id = id ?? "\(label)|\(code)|\(icon?.rawValue ?? "")"
            self.label = label
            self.code = code
            self.icon = icon
        }
    }

    public struct Item: Equatable, Identifiable {
        public let id: String
        public let title: String
        public let detail: String?
        public let value: String?
        public let code: String?
        public let copyValue: String?

        public init(
            id: String? = nil,
            title: String,
            detail: String? = nil,
            value: String? = nil,
            code: String? = nil,
            copyValue: String? = nil
        ) {
            self.id = id ?? "\(title)|\(value ?? "")|\(code ?? "")"
            self.title = title
            self.detail = detail
            self.value = value
            self.code = code
            self.copyValue = copyValue
        }
    }

    public struct DetailRow: Equatable, Identifiable {
        public let id: String
        public let label: String
        public let value: String
        public let code: Bool
        public let copyValue: String?

        public init(
            id: String? = nil,
            label: String,
            value: String,
            code: Bool = false,
            copyValue: String? = nil
        ) {
            self.id = id ?? "\(label)|\(value)"
            self.label = label
            self.value = value
            self.code = code
            self.copyValue = copyValue
        }
    }

    public struct OpenTarget: Equatable {
        public enum Kind: String, Equatable {
            case train
            case batch
            case job
        }

        public let kind: Kind
        public let machineId: String
        public let projectId: String?
        public let trainId: String?
        public let batchId: String?
        public let jobId: String?
        public let label: String

        public init?(
            kind: Kind,
            machineId: String,
            projectId: String? = nil,
            trainId: String? = nil,
            batchId: String? = nil,
            jobId: String? = nil,
            label: String
        ) {
            guard !machineId.isEmpty else { return nil }
            switch kind {
            case .train:
                guard let projectId, !projectId.isEmpty, let trainId, !trainId.isEmpty else { return nil }
            case .batch:
                guard let batchId, !batchId.isEmpty else { return nil }
            case .job:
                guard let jobId, !jobId.isEmpty else { return nil }
            }
            self.kind = kind
            self.machineId = machineId
            self.projectId = projectId
            self.trainId = trainId
            self.batchId = batchId
            self.jobId = jobId
            self.label = label
        }

        public var notificationUserInfo: [String: String] {
            var info: [String: String] = ["machineId": machineId]
            switch kind {
            case .train:
                if let projectId { info["projectId"] = projectId }
                if let trainId { info["trainId"] = trainId }
            case .batch:
                if let batchId { info["batchId"] = batchId }
            case .job:
                if let jobId { info["jobId"] = jobId }
            }
            return info
        }
    }

    public let kind: Kind
    public let noticeId: String
    public let title: String
    public let subtitle: String?
    public let badge: String
    public let tone: Tone
    public let symbol: Symbol
    public let chips: [Chip]
    public let summary: String?
    public let callout: String?
    public let itemsHeading: String?
    public let items: [Item]
    public let itemsDefaultExpanded: Bool
    public let details: [DetailRow]
    public let openTarget: OpenTarget?
    public let machineId: String?

    public init(
        kind: Kind,
        noticeId: String,
        title: String,
        subtitle: String? = nil,
        badge: String,
        tone: Tone,
        symbol: Symbol,
        chips: [Chip] = [],
        summary: String? = nil,
        callout: String? = nil,
        itemsHeading: String? = nil,
        items: [Item] = [],
        itemsDefaultExpanded: Bool = false,
        details: [DetailRow] = [],
        openTarget: OpenTarget? = nil,
        machineId: String? = nil
    ) {
        self.kind = kind
        self.noticeId = noticeId
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.tone = tone
        self.symbol = symbol
        self.chips = chips
        self.summary = summary
        self.callout = callout
        self.itemsHeading = itemsHeading
        self.items = items
        self.itemsDefaultExpanded = itemsDefaultExpanded
        self.details = details
        self.openTarget = openTarget
        self.machineId = machineId
    }

    public init?(dict: [String: Any]) {
        guard let rawKind = dict["kind"] as? String,
              let kind = Kind(rawValue: rawKind),
              let noticeId = Self.nonEmpty(dict["noticeId"]),
              let title = Self.nonEmpty(dict["title"]),
              let badge = Self.nonEmpty(dict["badge"]),
              let rawTone = dict["tone"] as? String,
              let tone = Tone(rawValue: rawTone),
              let rawSymbol = dict["symbol"] as? String,
              let symbol = Symbol(rawValue: rawSymbol) else {
            return nil
        }

        self.kind = kind
        self.noticeId = noticeId
        self.title = title
        self.subtitle = Self.nonEmpty(dict["subtitle"])
        self.badge = badge
        self.tone = tone
        self.symbol = symbol

        if let rawChips = dict["chips"] as? [[String: Any]] {
            self.chips = rawChips.enumerated().compactMap { idx, c in
                guard let label = Self.nonEmpty(c["label"]) else { return nil }
                let code = c["code"] as? Bool ?? false
                let icon = (c["icon"] as? String).flatMap(ChipIcon.init(rawValue:))
                return Chip(id: "\(idx):\(label)", label: label, code: code, icon: icon)
            }
        } else {
            self.chips = []
        }

        self.summary = Self.nonEmpty(dict["summary"])
        self.callout = Self.nonEmpty(dict["callout"])
        self.itemsHeading = Self.nonEmpty(dict["itemsHeading"])

        if let rawItems = dict["items"] as? [[String: Any]] {
            self.items = rawItems.enumerated().compactMap { idx, it in
                guard let itemTitle = Self.nonEmpty(it["title"]) else { return nil }
                return Item(
                    id: "\(idx):\(itemTitle)",
                    title: itemTitle,
                    detail: Self.nonEmpty(it["detail"]),
                    value: Self.nonEmpty(it["value"]),
                    code: Self.nonEmpty(it["code"]),
                    copyValue: Self.nonEmpty(it["copyValue"])
                )
            }
        } else {
            self.items = []
        }
        self.itemsDefaultExpanded = dict["itemsDefaultExpanded"] as? Bool ?? false

        if let rawDetails = dict["details"] as? [[String: Any]] {
            self.details = rawDetails.enumerated().compactMap { idx, d in
                guard let label = Self.nonEmpty(d["label"]),
                      let value = Self.nonEmpty(d["value"]) else { return nil }
                return DetailRow(
                    id: "\(idx):\(label)",
                    label: label,
                    value: value,
                    code: d["code"] as? Bool ?? false,
                    copyValue: Self.nonEmpty(d["copyValue"])
                )
            }
        } else {
            self.details = []
        }

        let machineId = Self.nonEmpty(dict["machineId"])
        self.machineId = machineId

        if let rawTarget = dict["openTarget"] as? [String: Any],
           let rawTargetKind = rawTarget["kind"] as? String,
           let targetKind = OpenTarget.Kind(rawValue: rawTargetKind),
           let targetMachine = Self.nonEmpty(rawTarget["machineId"]) ?? machineId {
            let defaultLabel: String = {
                switch targetKind {
                case .train: return "Open Train"
                case .batch: return "Open Batch"
                case .job: return "Open Job"
                }
            }()
            self.openTarget = OpenTarget(
                kind: targetKind,
                machineId: targetMachine,
                projectId: Self.nonEmpty(rawTarget["projectId"]),
                trainId: Self.nonEmpty(rawTarget["trainId"]),
                batchId: Self.nonEmpty(rawTarget["batchId"]),
                jobId: Self.nonEmpty(rawTarget["jobId"]),
                label: Self.nonEmpty(rawTarget["label"]) ?? defaultLabel
            )
        } else {
            self.openTarget = nil
        }
    }

    private static func nonEmpty(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var sfSymbol: String {
        switch symbol {
        case .shipped: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .stopped: return "stop.circle.fill"
        case .waiting: return "hourglass"
        case .lease: return "iphone.gen3"
        case .storage: return "internaldrive.fill"
        case .process: return "exclamationmark.triangle.fill"
        case .watchdog: return "shield.checkered"
        case .archive: return "archivebox.fill"
        case .branch: return "arrow.triangle.branch"
        }
    }

    public var toneColor: Color {
        switch tone {
        case .success: return .ripul(.success)
        case .danger: return .ripul(.danger)
        case .warning: return .ripul(.warning)
        case .info: return .ripul(.info)
        case .neutral: return .ripul(.textSecondary)
        }
    }

    public var hasDetails: Bool { !details.isEmpty }
    public var hasFooter: Bool { true }
}

/// Structured native SwiftUI card for all non-job Trainyard notices.
@available(iOS 17.0, macOS 14.0, *)
struct NativeTrainyardNoticeCard: View {
    let notice: NativeTrainyardNotice
    let isHighlighted: Bool
    var cornerRadius: CGFloat = 10
    var hasTopSenderTab: Bool = false
    let onToggleToolbar: (CGPoint) -> Void

    @NativeRowState("trainyardNotice.itemsExpanded") private var storedItemsExpanded: Bool? = nil
    @NativeRowState("trainyardNotice.detailsExpanded") private var detailsExpanded = false
    @State private var copiedKey: String? = nil

    private var isItemsExpanded: Bool {
        storedItemsExpanded ?? notice.itemsDefaultExpanded
    }

    private var borderStroke: Color {
        isHighlighted ? Color.ripul(.info) : Color.ripul(.separator)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summarySection
                .contentShape(Rectangle())
                .nativeRowTap { onToggleToolbar($0) }

            if !notice.items.isEmpty {
                divider
                itemsSection
            }

            if notice.hasFooter {
                divider
                footerBar
                if detailsExpanded && notice.hasDetails {
                    detailsSection
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: cardShape)
        .overlay(cardShape.strokeBorder(borderStroke, lineWidth: isHighlighted ? 2 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeTrainyardNotice.card.\(notice.noticeId)")
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.ripul(.separator).opacity(0.65))
            .frame(height: 1)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: notice.sfSymbol)
                    .font(.ripulIcon(size: 17, weight: .semibold))
                    .foregroundStyle(notice.toneColor)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("NativeTrainyardNotice.title")

                    if let subtitle = notice.subtitle {
                        Text(subtitle)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("NativeTrainyardNotice.subtitle")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(notice.badge)
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(notice.toneColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(notice.toneColor.opacity(0.14), in: Capsule())
                    .fixedSize()
                    .accessibilityIdentifier("NativeTrainyardNotice.badge")
            }

            if !notice.chips.isEmpty {
                NativeJobMetaFlowLayout(horizontalSpacing: 8, verticalSpacing: 5) {
                    ForEach(notice.chips) { chip in
                        chipView(chip)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let summary = notice.summary {
                Text(summary)
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("NativeTrainyardNotice.summary")
            }

            if let callout = notice.callout {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.ripulIcon(size: 12))
                        .foregroundStyle(notice.toneColor)
                        .padding(.top, 2)
                    Text(callout)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(notice.toneColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityIdentifier("NativeTrainyardNotice.callout")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, hasTopSenderTab ? 14 : 10)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func chipView(_ chip: NativeTrainyardNotice.Chip) -> some View {
        if chip.code {
            HStack(spacing: 3) {
                if let icon = chip.icon {
                    Image(systemName: icon.sfSymbol)
                        .font(.ripulIcon(size: 10))
                }
                Text(chip.label)
            }
            .font(.ripul(.caption2, family: .code))
            .foregroundStyle(.ripul(.textSecondary))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.ripul(.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            HStack(spacing: 3) {
                if let icon = chip.icon {
                    Image(systemName: icon.sfSymbol)
                        .font(.ripulIcon(size: 10))
                }
                Text(chip.label)
                    .monospacedDigit()
            }
            .font(.ripul(.caption))
            .foregroundStyle(.ripul(.textSecondary))
        }
    }

    private var itemsSection: some View {
        let count = notice.items.count
        let countLabel = "\(count) \(count == 1 ? "item" : "items")"

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    storedItemsExpanded = !isItemsExpanded
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                        .font(.ripulIcon(size: 11, weight: .medium))
                        .foregroundStyle(.ripul(.textSecondary))
                    Text(notice.itemsHeading ?? "Items")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    Text(countLabel)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .rotationEffect(.degrees(isItemsExpanded ? 180 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isItemsExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("NativeTrainyardNotice.itemsToggle")

            if isItemsExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(notice.items) { item in
                        itemRow(item)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .accessibilityIdentifier("NativeTrainyardNotice.items")
            }
        }
    }

    private func itemRow(_ item: NativeTrainyardNotice.Item) -> some View {
        let isCodeTitle = item.code == item.title
        let shownTitle = isCodeTitle ? NativeTrainyardJobNotice.shortenHomePath(item.title) : item.title
        let copyKey = "item:\(item.id)"

        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shownTitle)
                    .font(isCodeTitle ? .ripul(.caption, family: .code) : .ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = item.detail {
                    Text(detail)
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                if let code = item.code, code != item.title {
                    Text(NativeTrainyardJobNotice.shortenHomePath(code))
                        .font(.ripul(.caption2, family: .code))
                        .foregroundStyle(.ripul(.textSecondary))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let value = item.value {
                Text(value)
                    .font(.ripul(.caption2, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.ripul(.textSecondary))
                    .fixedSize()
            }

            if let copyValue = item.copyValue {
                copyButton(key: copyKey, value: copyValue, compact: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.ripul(.text).opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if notice.hasDetails {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        detailsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Details")
                            .font(.ripul(.caption, weight: .medium))
                            .foregroundStyle(.ripul(.textSecondary))
                        Image(systemName: "chevron.down")
                            .font(.ripulIcon(size: 10, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                            .rotationEffect(.degrees(detailsExpanded ? 180 : 0))
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(detailsExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("NativeTrainyardNotice.detailsToggle")
            }

            Spacer(minLength: 0)

            Button {
                notice.helpSection.open()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "questionmark.circle")
                        .font(.ripulIcon(size: 11, weight: .medium))
                    Text("Help")
                }
                .font(.ripul(.caption, weight: .medium))
                .foregroundStyle(.ripul(.accent))
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Help: \(notice.helpSection.label)")
            .accessibilityIdentifier("NativeTrainyardNotice.helpLink")

            if let target = notice.openTarget {
                Button {
                    NotificationCenter.default.post(
                        name: .ripulTrainRowOpened,
                        object: nil,
                        userInfo: target.notificationUserInfo
                    )
                } label: {
                    HStack(spacing: 4) {
                        Text(target.label)
                        Image(systemName: "arrow.up.forward.square")
                            .font(.ripulIcon(size: 11, weight: .medium))
                    }
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.accent))
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("NativeTrainyardNotice.openTarget")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notice.details) { row in
                let copyKey = "detail:\(row.id)"
                let shownValue = row.code ? NativeTrainyardJobNotice.shortenHomePath(row.value) : row.value
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label)
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                        Text(shownValue)
                            .font(row.code ? .ripul(.caption, family: .code) : .ripul(.caption))
                            .foregroundStyle(.ripul(.text))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if let copyValue = row.copyValue {
                        copyButton(key: copyKey, value: copyValue, compact: false)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .accessibilityIdentifier("NativeTrainyardNotice.details")
    }

    private func copyButton(key: String, value: String, compact: Bool) -> some View {
        let copied = copiedKey == key
        return Button {
            copyNoticeTextToClipboard(value)
            copiedKey = key
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copiedKey == key { copiedKey = nil }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.ripulIcon(size: 10))
                if !compact {
                    Text(copied ? "Copied" : "Copy")
                }
            }
            .font(.ripul(.caption2, weight: .medium))
            .foregroundStyle(.ripul(.textSecondary))
            .padding(.horizontal, compact ? 6 : 7)
            .padding(.vertical, 4)
            .background(Color.ripul(.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private func copyNoticeTextToClipboard(_ text: String) {
    #if os(iOS)
    UIPasteboard.general.string = text
    #elseif os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}
