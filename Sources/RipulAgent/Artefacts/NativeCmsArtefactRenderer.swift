#if os(iOS)
  import SwiftUI
  import UIKit

  private struct NativeCmsArtefactHighlight: Equatable, Identifiable {
    let label: String
    let value: String
    let tone: String
    var id: String { "\(label):\(value)" }
  }

  private struct NativeCmsArtefactSnapshot: Equatable {
    let artefactId: String
    let revision: Int
    let latestRevision: Int
    let title: String
    let subtitle: String
    let projectName: String
    let openLabel: String
    let consumer: Bool
    let totalQuestions: Int
    let decidedQuestions: Int
    let openQuestions: Int
    let checklistTotal: Int
    let checklistDone: Int
    let openBugs: Int
    let highlights: [NativeCmsArtefactHighlight]

    init(raw: [String: Any]) throws {
      guard let id = raw["artefactId"] as? String, !id.isEmpty else {
        throw CocoaError(.coderInvalidValue)
      }
      self.artefactId = id
      self.revision = (raw["revision"] as? NSNumber)?.intValue ?? 1
      self.latestRevision = (raw["latestRevision"] as? NSNumber)?.intValue ?? self.revision
      self.title = (raw["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Artefact"
      self.subtitle = (raw["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      self.projectName = (raw["projectName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let rawOpen = (raw["openLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      self.openLabel = rawOpen.isEmpty ? "Open" : rawOpen
      self.consumer = (raw["consumer"] as? Bool) ?? false
      self.totalQuestions = (raw["totalQuestions"] as? NSNumber)?.intValue ?? 0
      self.decidedQuestions = (raw["decidedQuestions"] as? NSNumber)?.intValue ?? 0
      self.openQuestions = (raw["openQuestions"] as? NSNumber)?.intValue ?? 0
      self.checklistTotal = (raw["checklistTotal"] as? NSNumber)?.intValue ?? 0
      self.checklistDone = (raw["checklistDone"] as? NSNumber)?.intValue ?? 0
      self.openBugs = (raw["openBugs"] as? NSNumber)?.intValue ?? 0
      let rawHighlights = raw["highlights"] as? [[String: Any]] ?? []
      self.highlights = rawHighlights.prefix(6).compactMap { dict in
        guard let label = dict["label"] as? String, !label.isEmpty,
              let value = dict["value"] as? String, !value.isEmpty
        else { return nil }
        return NativeCmsArtefactHighlight(
          label: label,
          value: value,
          tone: (dict["tone"] as? String) ?? "neutral"
        )
      }
    }
  }

  @MainActor private final class NativeCmsArtefactCardState: ObservableObject {
    @Published var snapshot: NativeCmsArtefactSnapshot?
    var event: (([String: Any]) -> Void)?
    var sizeChanged: (() -> Void)?

    func openArtefact() {
      guard let snapshot else {
        event?(["action": "open"])
        return
      }
      let encoded = snapshot.artefactId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? snapshot.artefactId
      if let url = URL(string: "\(AgentConfiguration.defaultBaseURL.absoluteString)/popup#/artefacts/\(encoded)"),
         RipulSecureConnection.open(url) {
        return
      }
      event?(["action": "open"])
    }
  }

  /// Native in-chat card renderer for `cms/v1` artefacts (`artefact.cms/v1`).
  /// Parses the snapshot dictionary directly without main-thread JSON decoding
  /// and opens the native `CmsArtefactView` in one tap.
  @MainActor final class NativeCmsArtefactRenderer: NativeEmbeddedRenderer {
    private let state = NativeCmsArtefactCardState()
    private lazy var host: UIHostingController<NativeCmsArtefactCardView> = {
      let host = UIHostingController(rootView: NativeCmsArtefactCardView(state: state))
      host.safeAreaRegions = []
      host.sizingOptions = [.preferredContentSize] // scroll-ok: isolated single-card native chat embed host (not a scroll/list container)
      host.view.backgroundColor = .clear
      host.view.accessibilityIdentifier = "NativeCmsArtefact.card"
      return host
    }()

    var viewController: UIViewController { host }
    var onEvent: (([String: Any]) -> Void)? {
      get { state.event }
      set { state.event = newValue }
    }
    var onSizeChange: (() -> Void)? {
      get { state.sizeChanged }
      set { state.sizeChanged = newValue }
    }
    var isEditing: Bool { false }
    var accessibilityElements: [Any] { [host.view!] }

    func update(snapshot: [String: Any]) throws {
      let parsed = try NativeCmsArtefactSnapshot(raw: snapshot)
      if state.snapshot != parsed {
        state.snapshot = parsed
        state.sizeChanged?()
      }
    }

    func sizeThatFits(width: CGFloat) -> CGSize {
      host.sizeThatFits(in: CGSize(width: width, height: 2000))
    }
  }

  private struct NativeCmsArtefactCardView: View {
    @ObservedObject var state: NativeCmsArtefactCardState

    var body: some View {
      let _ = MainThreadSampler.count("CmsArtefactEmbed.body")
      VStack(alignment: .leading, spacing: 10) {
        if let snap = state.snapshot {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(snap.title)
              .font(.ripul(.headline))
              .foregroundStyle(.ripul(.text))
              .lineLimit(2)
            Spacer(minLength: 4)
            if !snap.projectName.isEmpty {
              Text(snap.projectName)
                .font(.ripul(.caption2).weight(.semibold))
                .foregroundStyle(.ripul(.accent))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
            }
            if !snap.consumer {
              let hasNewer = snap.latestRevision > snap.revision
              Text(hasNewer ? "r\(snap.revision) → r\(snap.latestRevision)" : "r\(snap.revision)")
                .font(.ripul(.caption2).weight(.semibold))
                .foregroundStyle(hasNewer ? Color.ripul(.accent) : Color.ripul(.textSecondary))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                  hasNewer ? Color.ripul(.accent).opacity(0.12) : Color.ripul(.surfaceSunken),
                  in: Capsule()
                )
            }
          }

          if !snap.subtitle.isEmpty {
            Text(snap.subtitle)
              .font(.ripul(.caption))
              .foregroundStyle(.ripul(.textSecondary))
              .lineLimit(2)
          }

          if snap.totalQuestions > 0 {
            let pct = Int(round((Double(snap.decidedQuestions) / Double(max(1, snap.totalQuestions))) * 100))
            VStack(alignment: .leading, spacing: 5) {
              HStack {
                Text(
                  snap.openQuestions == 0
                    ? "\(snap.decidedQuestions) of \(snap.totalQuestions) decided · All settled"
                    : "\(snap.decidedQuestions) of \(snap.totalQuestions) decided · \(snap.openQuestions) open"
                )
                .font(.ripul(.caption).weight(.semibold))
                .foregroundStyle(snap.openQuestions == 0 ? Color.ripul(.success) : Color.ripul(.text))
                Spacer()
                Text("\(pct)%")
                  .font(.ripul(.caption2))
                  .foregroundStyle(.ripul(.textSecondary))
              }
              ProgressView(value: Double(snap.decidedQuestions), total: Double(max(1, snap.totalQuestions)))
                .tint(snap.openQuestions == 0 ? .ripul(.success) : .ripul(.accent))
            }
          }

          let pills = buildPills(snap)
          if pills.count == 1, let only = pills.first {
            Text(only.text)
              .font(.ripul(.caption2).weight(.semibold))
              .foregroundStyle(only.color)
              .padding(.horizontal, 8)
              .padding(.vertical, 4)
              .background(only.color.opacity(0.12), in: Capsule())
          } else if pills.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                ForEach(pills) { pill in
                  Text(pill.text)
                    .font(.ripul(.caption2).weight(.semibold))
                    .foregroundStyle(pill.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(pill.color.opacity(0.12), in: Capsule())
                }
              }
            }
          }

          Button {
            state.openArtefact()
          } label: {
            Label(snap.openLabel, systemImage: "arrow.up.right.square")
              .frame(maxWidth: .infinity)
          }
          .ripulProminentButtonStyle()
          .uiKitIdentifier("NativeCmsArtefact.open")
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .stroke(Color.ripul(.separator), lineWidth: 1)
      )
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGSize.self) { proxy in
        proxy.size
      } action: { _ in
        state.sizeChanged?()
      }
    }

    private struct PillItem: Identifiable {
      let id: String
      let text: String
      let color: Color
    }

    private func buildPills(_ snap: NativeCmsArtefactSnapshot) -> [PillItem] {
      var out: [PillItem] = []
      if snap.checklistTotal > 0 {
        let done = snap.checklistDone == snap.checklistTotal
        out.append(PillItem(
          id: "checklist",
          text: "Checklist: \(snap.checklistDone)/\(snap.checklistTotal)",
          color: done ? .ripul(.success) : .ripul(.accent)
        ))
      }
      if snap.openBugs > 0 {
        out.append(PillItem(
          id: "bugs",
          text: "\(snap.openBugs) active \(snap.openBugs == 1 ? "bug" : "bugs")",
          color: .ripul(.warning)
        ))
      }
      for h in snap.highlights {
        out.append(PillItem(
          id: "hl-\(h.id)",
          text: "\(h.label): \(h.value)",
          color: toneColor(h.tone)
        ))
      }
      return out
    }

    private func toneColor(_ tone: String) -> Color {
      switch tone {
      case "success": return .ripul(.success)
      case "warning": return .ripul(.warning)
      case "danger": return .ripul(.danger)
      case "info": return .ripul(.accent)
      default: return .ripul(.textSecondary)
      }
    }
  }
#endif
