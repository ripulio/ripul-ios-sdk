import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Structured completion metadata for a Trainyard background job (`ripul-train job`).
///
/// Decoded from `trainyardJob` on incoming user-message rows (`nativeChatMessageForwarder.ts`),
/// allowing native chat to render a structured status card instead of a wall of console text.
public struct NativeTrainyardJobNotice: Equatable {
    public enum Outcome: String, Equatable {
        case succeeded
        case failed
        case stopped
        case unknown
        case waiting
        case overdue
        case silent
        case heavy
        case artifactReady = "artifact_ready"
    }

    public let jobId: String
    public let label: String
    public let why: String?
    public let outcome: Outcome
    public let summary: String?
    public let advice: String?
    public let artifactName: String?
    public let exitCode: Int?
    public let error: String?
    public let stoppedBy: String?
    public let startedAt: Date?
    public let endedAt: Date?
    public let durationMs: Double?
    public let cwd: String?
    public let command: String?
    public let logFile: String?
    public let ranOn: String?
    public let whereNote: String?
    public let logTail: String?
    public let logTruncated: Bool
    public let machineId: String?

    /// Timestamps before year 2000 (e.g. synthetic zero-based test values) are omitted as wall-clock times.
    private static let minWallClockMs: Double = 946_684_800_000

    public init(
        jobId: String,
        label: String,
        why: String? = nil,
        outcome: Outcome,
        summary: String? = nil,
        advice: String? = nil,
        artifactName: String? = nil,
        exitCode: Int? = nil,
        error: String? = nil,
        stoppedBy: String? = nil,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        durationMs: Double? = nil,
        cwd: String? = nil,
        command: String? = nil,
        logFile: String? = nil,
        ranOn: String? = nil,
        whereNote: String? = nil,
        logTail: String? = nil,
        logTruncated: Bool = false,
        machineId: String? = nil
    ) {
        self.jobId = jobId
        self.label = label
        self.why = why
        self.outcome = outcome
        self.summary = summary
        self.advice = advice
        self.artifactName = artifactName
        self.exitCode = exitCode
        self.error = error
        self.stoppedBy = stoppedBy
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationMs = durationMs
        self.cwd = cwd
        self.command = command
        self.logFile = logFile
        self.ranOn = ranOn
        self.whereNote = whereNote
        self.logTail = logTail
        self.logTruncated = logTruncated
        self.machineId = machineId
    }

    public init?(dict: [String: Any]) {
        guard (dict["kind"] as? String) == "job",
              let jobId = Self.nonEmpty(dict["jobId"]),
              let label = Self.nonEmpty(dict["label"]),
              let rawOutcome = dict["outcome"] as? String,
              let outcome = Outcome(rawValue: rawOutcome) else {
            return nil
        }
        self.jobId = jobId
        self.label = label
        self.why = Self.nonEmpty(dict["why"])
        self.outcome = outcome
        self.summary = Self.nonEmpty(dict["summary"])
        self.advice = Self.nonEmpty(dict["advice"])
        self.artifactName = Self.nonEmpty(dict["artifactName"])
        self.exitCode = Self.intValue(dict["exitCode"])
        self.error = Self.nonEmpty(dict["error"])
        self.stoppedBy = Self.nonEmpty(dict["stoppedBy"])
        self.startedAt = Self.dateValue(dict["startedAt"])
        self.endedAt = Self.dateValue(dict["endedAt"])
        self.durationMs = Self.doubleValue(dict["durationMs"])
        self.cwd = Self.nonEmpty(dict["cwd"])
        self.command = Self.nonEmpty(dict["command"])
        self.logFile = Self.nonEmpty(dict["logFile"])
        self.ranOn = Self.nonEmpty(dict["ranOn"])
        self.whereNote = Self.nonEmpty(dict["whereNote"])
        if let rawLog = dict["logTail"] as? String {
            let trimmed = rawLog.trimmingCharacters(in: CharacterSet.newlines)
            self.logTail = trimmed.isEmpty ? nil : rawLog
        } else {
            self.logTail = nil
        }
        self.logTruncated = dict["logTruncated"] as? Bool ?? false
        self.machineId = Self.nonEmpty(dict["machineId"])
    }

    private static func nonEmpty(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
        if let i = raw as? Int { return i }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite {
            return n.doubleValue
        }
        if let d = raw as? Double, d.isFinite { return d }
        if let i = raw as? Int { return Double(i) }
        return nil
    }

    private static func dateValue(_ raw: Any?) -> Date? {
        guard let ms = doubleValue(raw), ms >= minWallClockMs else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    public var symbol: String {
        switch outcome {
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .stopped: return "stop.circle.fill"
        case .waiting: return "hourglass"
        case .overdue: return "clock.badge.exclamationmark"
        case .silent: return "speaker.slash.fill"
        case .heavy: return "exclamationmark.triangle.fill"
        case .artifactReady: return "shippingbox.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    public var toneColor: Color {
        switch outcome {
        case .succeeded: return .ripul(.success)
        case .failed: return .ripul(.danger)
        case .stopped: return .ripul(.textSecondary)
        case .artifactReady: return .ripul(.info)
        case .waiting, .overdue, .silent, .heavy, .unknown: return .ripul(.warning)
        }
    }

    public var badgeLabel: String {
        switch outcome {
        case .succeeded: return "Succeeded"
        case .stopped: return "Stopped"
        case .failed:
            if let exitCode { return "Failed · exit \(exitCode)" }
            return "Failed"
        case .waiting: return "Waiting"
        case .overdue: return "Overdue"
        case .silent: return "Silent"
        case .heavy: return "High local load"
        case .artifactReady:
            if let artifactName { return "Ready · \(artifactName)" }
            return "Artifact ready"
        case .unknown: return "Ended"
        }
    }

    /// Compact duration matching Trainyard's daemon ("7m 57s", "1h 5m", "8s").
    public var durationText: String? {
        guard let durationMs, durationMs >= 0 else { return nil }
        let total = max(0, Int((durationMs / 1000).rounded()))
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes)m \(total % 60)s" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    public var timeRangeText: String? {
        let formatter = Self.clockFormatter
        if let startedAt, let endedAt {
            let s = formatter.string(from: startedAt)
            let e = formatter.string(from: endedAt)
            return s == e ? e : "\(s)–\(e)"
        }
        if let endedAt { return formatter.string(from: endedAt) }
        if let startedAt { return formatter.string(from: startedAt) }
        return nil
    }

    public var calloutText: String? {
        if let advice { return advice }
        if let whereNote { return whereNote }
        if outcome == .stopped, let stoppedBy { return "Stopped by \(stoppedBy)" }
        if outcome == .unknown, let error { return error }
        return nil
    }

    public var logLineCount: Int {
        guard let logTail, !logTail.isEmpty else { return 0 }
        return logTail.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    public var hasDetails: Bool {
        logFile != nil || cwd != nil || command != nil || startedAt != nil || endedAt != nil
    }

    public var defaultLogExpanded: Bool {
        outcome == .failed || outcome == .unknown
    }

    public var shortLogFile: String? {
        logFile.map(Self.shortenHomePath)
    }

    public var shortCwd: String? {
        cwd.map(Self.shortenHomePath)
    }

    public static func shortenHomePath(_ path: String) -> String {
        guard path.hasPrefix("/Users/") else { return path }
        let rest = path.dropFirst("/Users/".count)
        guard let slash = rest.firstIndex(of: "/") else { return "~" }
        return "~" + rest[slash...]
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let exactClockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func exactTimeText(_ date: Date) -> String {
        Self.exactClockFormatter.string(from: date)
    }
}

/// Cached wrapping flow layout for compact job metadata items (`sizeThatFits` is not repeated in `placeSubviews`).
@available(iOS 16.0, macOS 14.0, *)
struct NativeJobMetaFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 5

    struct Cache {
        var sizes: [CGSize] = []
        var positions: [CGPoint] = []
        var totalSize: CGSize = .zero
        var lastWidth: CGFloat = -1
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func compute(_ cache: inout Cache, width: CGFloat, subviews: Subviews) {
        let maxWidth = max(width, 80)
        if cache.lastWidth == maxWidth && cache.sizes.count == subviews.count { return }
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        cache.positions = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for size in cache.sizes {
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            cache.positions.append(CGPoint(x: x, y: y))
            x += size.width + horizontalSpacing
            widest = max(widest, min(x - horizontalSpacing, maxWidth))
            rowHeight = max(rowHeight, size.height)
        }
        cache.totalSize = CGSize(width: widest, height: y + rowHeight)
        cache.lastWidth = maxWidth
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        compute(&cache, width: proposal.width ?? 320, subviews: subviews)
        return cache.totalSize
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard !subviews.isEmpty else { return }
        let maxWidth = max(bounds.width, 80)
        if cache.lastWidth != maxWidth || cache.sizes.count != subviews.count {
            compute(&cache, width: bounds.width, subviews: subviews)
        }
        for (index, subview) in subviews.enumerated() where index < cache.positions.count {
            let pos = cache.positions[index]
            let size = cache.sizes[index]
            subview.place(
                at: CGPoint(x: bounds.minX + pos.x, y: bounds.minY + pos.y),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
        }
    }
}

/// Structured native SwiftUI card for a completed Trainyard background job.
@available(iOS 17.0, macOS 14.0, *)
struct NativeTrainyardJobNoticeCard: View {
    let job: NativeTrainyardJobNotice
    let isHighlighted: Bool
    var cornerRadius: CGFloat = 10
    /// Extra top padding inside `summarySection` when a top-edge cut-in sender tab
    /// (`NativeEdgeCutIn`) straddles the card's top border.
    var hasTopSenderTab: Bool = false
    let onToggleToolbar: (CGPoint) -> Void

    @NativeRowState("trainyardJob.logExpanded") private var storedLogExpanded: Bool? = nil
    @NativeRowState("trainyardJob.detailsExpanded") private var detailsExpanded = false
    @State private var copiedPath = false

    private var isLogExpanded: Bool {
        storedLogExpanded ?? job.defaultLogExpanded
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

            if let logTail = job.logTail {
                divider
                logSection(logTail)
            }

            divider
            footerBar
            if detailsExpanded && job.hasDetails {
                detailsSection
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: cardShape)
        .overlay(cardShape.strokeBorder(borderStroke, lineWidth: isHighlighted ? 2 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeTrainyardJob.card.\(job.jobId)")
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.ripul(.separator).opacity(0.65))
            .frame(height: 1)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: job.symbol)
                    .font(.ripulIcon(size: 17, weight: .semibold))
                    .foregroundStyle(job.toneColor)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(job.label)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("NativeTrainyardJob.label")

                    if let why = job.why {
                        Text(why)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("NativeTrainyardJob.why")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(job.badgeLabel)
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(job.toneColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(job.toneColor.opacity(0.14), in: Capsule())
                    .fixedSize()
                    .accessibilityIdentifier("NativeTrainyardJob.badge")
            }

            NativeJobMetaFlowLayout(horizontalSpacing: 8, verticalSpacing: 5) {
                Text(job.jobId)
                    .font(.ripul(.caption2, family: .code))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.ripul(.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .accessibilityIdentifier("NativeTrainyardJob.jobId")

                if let exitCode = job.exitCode {
                    Text("exit \(exitCode)")
                        .font(.ripul(.caption).monospacedDigit())
                        .foregroundStyle(.ripul(.textSecondary))
                }

                if let duration = job.durationText {
                    HStack(spacing: 3) {
                        Image(systemName: "clock")
                            .font(.ripulIcon(size: 10))
                        Text(duration)
                            .monospacedDigit()
                    }
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                }

                if let range = job.timeRangeText {
                    Text(range)
                        .font(.ripul(.caption).monospacedDigit())
                        .foregroundStyle(.ripul(.textSecondary))
                }

                if let ranOn = job.ranOn {
                    HStack(spacing: 3) {
                        Image(systemName: "desktopcomputer")
                            .font(.ripulIcon(size: 10))
                        Text(ranOn)
                    }
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let summary = job.summary {
                Text(summary)
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("NativeTrainyardJob.summary")
            }

            if let callout = job.calloutText {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.ripulIcon(size: 12))
                        .foregroundStyle(job.toneColor)
                        .padding(.top, 2)
                    Text(callout)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(job.toneColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityIdentifier("NativeTrainyardJob.callout")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, hasTopSenderTab ? 14 : 10)
        .padding(.bottom, 10)
    }

    private func logSection(_ logTail: String) -> some View {
        let count = job.logLineCount
        let lineWords = "\(count) \(count == 1 ? "line" : "lines")"
        let countLabel = job.logTruncated ? "last \(lineWords)" : lineWords

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    storedLogExpanded = !isLogExpanded
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .font(.ripulIcon(size: 11, weight: .medium))
                        .foregroundStyle(.ripul(.textSecondary))
                    Text("Log output")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    Text(countLabel)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .rotationEffect(.degrees(isLogExpanded ? 180 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isLogExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("NativeTrainyardJob.logToggle")

            if isLogExpanded {
                NativeToolCodeBlock(
                    text: logTail,
                    compact: true,
                    identifier: "NativeTrainyardJob.log"
                )
                .nativeChatRowStateScope("trainyardJobLog:\(job.jobId)")
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if job.hasDetails {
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
                .accessibilityIdentifier("NativeTrainyardJob.detailsToggle")
            }

            Spacer(minLength: 0)

            Button {
                job.helpSection.open()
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
            .accessibilityLabel("Help: \(job.helpSection.label)")
            .accessibilityIdentifier("NativeTrainyardJob.helpLink")

            if let machineId = job.machineId {
                Button {
                    NotificationCenter.default.post(
                        name: .ripulTrainRowOpened,
                        object: nil,
                        userInfo: ["machineId": machineId, "jobId": job.jobId]
                    )
                } label: {
                    HStack(spacing: 4) {
                        Text("Open Job")
                        Image(systemName: "arrow.up.forward.square")
                            .font(.ripulIcon(size: 11, weight: .medium))
                    }
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.accent))
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("NativeTrainyardJob.openJob")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let logFile = job.logFile, let shortLog = job.shortLogFile {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log file")
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                        Text(shortLog)
                            .font(.ripul(.caption, family: .code))
                            .foregroundStyle(.ripul(.text))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button {
                        copyJobTextToClipboard(logFile)
                        copiedPath = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedPath = false
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                                .font(.ripulIcon(size: 10))
                            Text(copiedPath ? "Copied" : "Copy")
                        }
                        .font(.ripul(.caption2, weight: .medium))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.ripul(.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("NativeTrainyardJob.copyLogPath")
                }
            }

            if let shortCwd = job.shortCwd {
                detailRow(label: "Folder", value: shortCwd, code: true)
            }

            if let command = job.command {
                detailRow(label: "Command", value: command, code: true)
            }

            if job.startedAt != nil || job.endedAt != nil {
                HStack(spacing: 16) {
                    if let startedAt = job.startedAt {
                        detailRow(label: "Started", value: job.exactTimeText(startedAt), code: false)
                    }
                    if let endedAt = job.endedAt {
                        detailRow(label: "Finished", value: job.exactTimeText(endedAt), code: false)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .accessibilityIdentifier("NativeTrainyardJob.details")
    }

    private func detailRow(label: String, value: String, code: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textSecondary))
            Text(value)
                .font(code ? .ripul(.caption, family: .code) : .ripul(.caption).monospacedDigit())
                .foregroundStyle(.ripul(.text))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private func copyJobTextToClipboard(_ text: String) {
    #if os(iOS)
    UIPasteboard.general.string = text
    #elseif os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}
