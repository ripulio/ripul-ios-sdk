#if os(iOS)
import SwiftUI
import UIKit
import MarkdownUI

private struct NativeInteractionResponsePresentation: Equatable {
  let selected: Set<Int>
  let picked: Int?
  let sending: Bool
  let completed: Bool
  let disabled: Bool
  let answer: String
  let error: String
}

@MainActor private final class NativeInteractionState: ObservableObject {
  @Published var snapshot: NativeInteractionSnapshot?
  @Published var selected: Set<Int> = []
  /// A choice picked on a card that confirms, waiting for OK.
  @Published var picked: Int?
  @Published var date = Date()
  @Published var text = ""
  @Published var awaitingSubmission = false
  @Published var passwordProblem: String?
  var editSequence = 0
  var editing = false
  var event: (([String: Any]) -> Void)?
  var sizeChanged: (() -> Void)?
  var disabled: Bool { snapshot?.disabled != false || awaitingSubmission || snapshot?.expectsResponse != true }
  var responsePresentation: NativeInteractionResponsePresentation {
    .init(selected: selected, picked: picked, sending: snapshot?.busy == true || awaitingSubmission,
          completed: snapshot?.completed == true, disabled: disabled,
          answer: snapshot?.answer ?? "", error: snapshot?.error ?? "")
  }
  func edit(_ action: String, _ values: [String: Any]) {
    guard !disabled else { return }
    editSequence += 1
    event?(values.merging(["action": action, "editSequence": editSequence]) { _, new in new })
  }
  func choose(_ index: Int) {
    guard !disabled, let snapshot, snapshot.options.indices.contains(index) else { return }
    if snapshot.multiSelect {
      if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
      edit("selection", ["indices": selected.sorted()])
    } else if snapshot.confirmAnswer == true {
      picked = index
    } else {
      selected = [index]
      submit("choose", ["index": index])
    }
  }
  /// The picks, in the card's order: what OK sends.
  var pickedIndices: [Int] {
    guard let snapshot else { return [] }
    return snapshot.multiSelect ? selected.sorted() : picked.map { [$0] } ?? []
  }
  func isChosen(_ index: Int) -> Bool { selected.contains(index) || picked == index }
  /// OK: the pick goes as a tap on it would have.
  func confirmPicked() {
    guard !disabled, let snapshot else { return }
    if snapshot.multiSelect {
      guard !selected.isEmpty else { return }
      submit("submitSelection", ["indices": selected.sorted()])
    } else if let picked, snapshot.options.indices.contains(picked) {
      selected = [picked]
      submit("choose", ["index": picked])
    }
  }
  /// Cancel: the pick is taken back.
  func cancelPicked() {
    guard !disabled, let snapshot else { return }
    if snapshot.multiSelect {
      selected = []
      edit("selection", ["indices": [Int]()])
    } else {
      picked = nil
    }
  }
  /// Sealed to the Mac that asked before the page has it (`SecretSealing`).
  func sendPassword(_ typed: String) {
    guard !disabled else { return }
    passwordProblem = nil
    Task { @MainActor in
      do { submit("submitText", ["value": try await SecretSealing.sealed(typed, for: place)]) } catch { passwordProblem = error.localizedDescription }
    }
  }
  var place: SecretSealing.Place { .init(chatId: snapshot?.chatId ?? "", questionId: snapshot?.questionId ?? "") }
  func submit(_ action: String, _ values: [String: Any]) {
    guard !disabled else { return }
    awaitingSubmission = true
    event?(values.merging(["action": action]) { _, new in new })
  }
}

/// The same NativeSlotAttachment host used by artefacts owns scrolling, size and lifetime.
@MainActor final class NativeInteractionRenderer: NativeEmbeddedRenderer {
  private let state = NativeInteractionState()
  private var heightTransition = NativeInteractionHeightTransition()
  private var lastResponsePresentation: NativeInteractionResponsePresentation?
  private var animateHeightUntil: TimeInterval = 0
  private var heightTimer: Timer?
  private lazy var host: UIHostingController<NativeInteractionPanel> = {
    let host = UIHostingController(rootView: NativeInteractionPanel(state: state))
    host.safeAreaRegions = []
    host.sizingOptions = [.preferredContentSize]
    host.view.backgroundColor = .clear
    host.view.accessibilityIdentifier = "NativeInteraction.panel"
    return host
  }()
  var viewController: UIViewController { host }
  var onEvent: (([String: Any]) -> Void)? {
    get { state.event }
    set { state.event = newValue }
  }
  var onSizeChange: (() -> Void)? {
    get { state.sizeChanged }
    set {
      state.sizeChanged = newValue
      if newValue == nil { heightTimer?.invalidate(); heightTimer = nil }
    }
  }
  var isEditing: Bool { state.editing }
  var accessibilityElements: [Any] { [host.view!] }
  func update(snapshot: [String: Any]) throws {
    let next = try NativeInteractionSnapshot.decode(snapshot)
    if next.editSequence >= state.editSequence || next.completed {
      let selected = Set(next.selectedIndices)
      if state.selected != selected { state.selected = selected }
      if state.text != next.text { state.text = next.text }
      let date = NativeInteractionSnapshot.date(next.selectedDate, includeTime: next.dateInput?.includeTime == true) ?? Date()
      let clamped = min(max(date, next.dateRange.lowerBound), next.dateRange.upperBound)
      if state.date != clamped { state.date = clamped }
      state.editSequence = next.editSequence
    }
    if next.disabled || !next.error.isEmpty { state.awaitingSubmission = false }
    if next.completed || !next.options.indices.contains(state.picked ?? 0) { state.picked = nil }
    state.snapshot = next
  }
  func sizeThatFits(width: CGFloat) -> CGSize {
    let target = host.sizeThatFits(in: CGSize(width: width, height: 20000))
    let now = CACurrentMediaTime()
    let response = state.responsePresentation
    if let previous = lastResponsePresentation, previous != response {
      animateHeightUntil = now + NativeInteractionHeightTransition.duration
    }
    lastResponsePresentation = response
    heightTransition.update(target: target, at: now,
      animated: !UIAccessibility.isReduceMotionEnabled &&
        (now < animateHeightUntil || heightTransition.isAnimating(at: now)))
    if heightTransition.isAnimating(at: now), heightTimer == nil {
      // Only run during a response resize. The existing host coalesces these
      // signals and commits each intermediate height through its usual ack.
      let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
        MainActor.assumeIsolated {
          guard let self else { timer.invalidate(); return }
          guard self.host.view.window != nil, self.state.sizeChanged != nil else {
            timer.invalidate()
            self.heightTimer = nil
            return
          }
          self.state.sizeChanged?()
          if !self.heightTransition.isAnimating(at: CACurrentMediaTime()) {
            timer.invalidate()
            self.heightTimer = nil
          }
        }
      }
      heightTimer = timer
      RunLoop.main.add(timer, forMode: .common)
    }
    return heightTransition.size(at: now)
  }
}

private struct NativeInteractionPanel: View {
  @ObservedObject var state: NativeInteractionState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focused: Bool
  @State private var activeTab = 0
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let snapshot = state.snapshot {
        if snapshot.severity == "warning" || snapshot.severity == "error" || snapshot.severity == "success" {
          Label(snapshot.severity.capitalized, systemImage: snapshot.severity == "success" ? "checkmark.circle" : "exclamationmark.triangle")
            .font(.ripul(.caption)).foregroundStyle(snapshot.severity == "error" ? Color.ripul(.danger) : Color.ripul(.textSecondary))
        }
        if let decision = snapshot.decision {
          // Marked as a decision by its agent (D10 in Projects): the answer is kept as one.
          Label("Decision · \(decision.levelName ?? decision.level.capitalized)", systemImage: "arrow.triangle.branch")
            .font(.ripul(.caption, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .lineLimit(1)
            .accessibilityIdentifier("NativeInteraction.decision")
        }
        if let recipients = snapshot.recipients, !recipients.isEmpty {
          let label = "For \(ListFormatter.localizedString(byJoining: recipients))\(snapshot.isPermission == true ? " · Approval" : "")"
          let tint: Color = snapshot.isPermission == true ? Color.ripul(.warning) : Color.ripul(.textSecondary)
          let bg: Color = snapshot.isPermission == true ? Color.ripul(.warning).opacity(0.14) : Color.ripul(.text).opacity(0.08)
          Label(label, systemImage: snapshot.isPermission == true ? "lock.shield" : "person.fill")
            .font(.ripul(.caption, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(bg, in: Capsule())
            .lineLimit(1)
            .accessibilityIdentifier("NativeInteraction.recipients")
        }
        NativeChatMarkdownBody(content: snapshot.question, selectable: true)
          .equatable()
          .accessibilityIdentifier("NativeInteraction.question")
        tabContent(snapshot)
        tableContent(snapshot)
        if !snapshot.options.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(snapshot.options, id: \.index) { option in
              Button { state.choose(option.index) } label: {
                HStack(alignment: .top, spacing: 10) {
                  Image(systemName: state.isChosen(option.index)
                    ? (snapshot.multiSelect ? "checkmark.square.fill" : "checkmark.circle.fill")
                    : (snapshot.multiSelect ? "square" : "circle"))
                  VStack(alignment: .leading, spacing: 4) {
                    Text(option.label).fontWeight(.medium)
                    if !option.description.isEmpty { Text(QuestionCardMarkdown.inlineAttributed(option.description)).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary)) }
                  }
                  Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
              }
              .modifier(NativeInteractionButtonStyle(prominent: state.isChosen(option.index)))
              .disabled(state.disabled)
              .accessibilityIdentifier("NativeInteraction.option.\(option.index)")
              .accessibilityAddTraits(state.isChosen(option.index) ? .isSelected : [])
            }
            if snapshot.confirmAnswer == true && snapshot.expectsResponse && !snapshot.completed {
              confirmation(snapshot)
            } else if snapshot.multiSelect && snapshot.expectsResponse && !snapshot.completed {
              Button("Submit selection") {
                focused = false
                state.submit("submitSelection", ["indices": state.selected.sorted()])
              }.modifier(NativeInteractionButtonStyle(prominent: true))
                .disabled(state.disabled || state.selected.isEmpty)
                .accessibilityIdentifier("NativeInteraction.submitSelection")
            }
          }
        }
        if let input = snapshot.dateInput {
          DatePicker(input.includeTime == true ? "Date and time" : "Date", selection: Binding(
            get: { state.date }, set: { value in
              state.date = value
              state.edit("date", ["value": NativeInteractionSnapshot.dateString(value, includeTime: input.includeTime == true)])
            }), in: snapshot.dateRange,
            displayedComponents: input.includeTime == true ? [.date, .hourAndMinute] : [.date])
            .datePickerStyle(.compact).disabled(state.disabled)
            .accessibilityIdentifier("NativeInteraction.date")
          if snapshot.expectsResponse && !snapshot.completed {
            Button("Submit date") {
              focused = false
              state.submit("submitDate", ["value": NativeInteractionSnapshot.dateString(state.date, includeTime: input.includeTime == true)])
            }.modifier(NativeInteractionButtonStyle(prominent: true)).disabled(state.disabled)
              .accessibilityIdentifier("NativeInteraction.submitDate")
          }
        }
        if snapshot.expectsResponse && !snapshot.completed {
          if snapshot.passwordInput == true {
            // Not told to the page letter by letter, as an answer's draft is: a secret leaves here once, when it is sent.
            SecureField("Enter password or secret", text: $state.text)
              .textFieldStyle(.roundedBorder).focused($focused).disabled(state.disabled)
              .accessibilityIdentifier("NativeInteraction.text")
              .ripulPrivateInput()
          } else {
            TextField(snapshot.options.isEmpty && snapshot.dateInput == nil ? "Your answer" : "Or write an answer", text: Binding(
              get: { state.text }, set: { value in state.text = value; state.edit("text", ["value": value]) }), axis: .vertical)
              .textFieldStyle(.roundedBorder).lineLimit(1...6).focused($focused).disabled(state.disabled)
              .accessibilityIdentifier("NativeInteraction.text")
          }
          Button(snapshot.passwordInput == true ? "Send secret" : "Send answer") {
            focused = false
            let submitted = state.text
            if snapshot.passwordInput == true {
              state.text = ""
              state.sendPassword(submitted)
            } else {
              state.submit("submitText", ["value": submitted])
            }
          }.modifier(NativeInteractionButtonStyle(prominent: true))
            .disabled(state.disabled || state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("NativeInteraction.submitText")
          if snapshot.passwordInput == true {
            if let problem = state.passwordProblem {
              Text(problem).font(.ripul(.caption)).foregroundStyle(.ripul(.danger)).fixedSize(horizontal: false, vertical: true)
            } else {
              SecretSealingNote(state.place)
            }
          }
        }
        if snapshot.busy || state.awaitingSubmission {
          ProgressView("Sending answer…").font(.ripul(.caption))
        } else if snapshot.completed && snapshot.expectsResponse {
          let answeredLabel = snapshot.answeredBy.flatMap { $0.isEmpty ? nil : "Answered by \($0)" } ?? "Answered"
          Label(answeredLabel, systemImage: "checkmark.circle").font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
        }
        if !snapshot.answer.isEmpty {
          Label { Text(snapshot.answer).ripulText().textSelection(.enabled) } icon: { Image(systemName: "arrowshape.turn.up.left") }
            .accessibilityIdentifier("NativeInteraction.answer")
        }
        if !snapshot.error.isEmpty {
          Text(snapshot.error).foregroundStyle(.ripul(.danger)).font(.ripul(.callout))
            .accessibilityIdentifier("NativeInteraction.error")
        }
        if snapshot.canDiscuss == true {
          Button {
            focused = false
            state.event?(["action": "discuss"])
          } label: {
            Label(QuestionThreadRules.inChatDiscussLabel(count: snapshot.discussionMessageCount, completed: snapshot.completed),
                  systemImage: "bubble.left.and.bubble.right")
              .font(.ripul(.caption, weight: .semibold))
          }
          .buttonStyle(.borderless)
          .foregroundStyle(Color.accentColor)
          .accessibilityIdentifier("NativeInteraction.discuss")
        }
      }
    }
    .font(.ripul(.callout)).frame(maxWidth: .infinity, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .animation(reduceMotion ? nil : .timingCurve(1.0 / 3, 0, 2.0 / 3, 1,
      duration: NativeInteractionHeightTransition.duration), value: state.responsePresentation)
    .background {
      GeometryReader { geometry in Color.clear.onChange(of: geometry.size) { _, _ in state.sizeChanged?() } }
    }
    .onChange(of: focused) { _, value in state.editing = value; state.sizeChanged?() }
    .onChange(of: state.snapshot?.disabled) { _, value in if value == true { focused = false } }
    .environment(\.openURL, OpenURLAction { url in
      if let chatLink = RipulChatLink.parse(url) {
        NotificationCenter.default.post(name: .ripulOpenAppURL, object: chatLink.openChatURL)
        return .handled
      }
      if RipulSecureConnection.open(url) { return .handled }
      if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
        UIApplication.shared.open(url)
        return .handled
      }
      return .discarded
    })
    .keyboardDoneButton(when: focused) { focused = false }
  }

  /// What a pick commits to, sent only with OK; Cancel takes it back. Peter, 24 November 2026: "answering a question in
  /// the ux needs to be tow steps (even for a multi choice). Tap answers, card shows an ok or cancel, then tap ok, and you
  /// see what you are committing to". A card marked as a decision says where its answer is kept.
  @ViewBuilder private func confirmation(_ snapshot: NativeInteractionSnapshot) -> some View {
    let labels = state.pickedIndices.compactMap { index in snapshot.options.first { $0.index == index }?.label }
    if labels.isEmpty {
      if snapshot.multiSelect {
        Text("Choose any that apply, then OK.").font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
          .accessibilityIdentifier("NativeInteraction.chooseHint")
      }
    } else {
      VStack(alignment: .leading, spacing: 8) {
        Text(snapshot.decision == nil ? "Send this answer?" : "Keep this as your decision?")
          .font(.ripul(.caption, weight: .semibold)).foregroundStyle(.ripul(.textSecondary))
          .accessibilityIdentifier("NativeInteraction.confirmTitle")
        ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
          Label(label, systemImage: "checkmark").fontWeight(.semibold)
            .accessibilityIdentifier("NativeInteraction.confirmChoice")
        }
        if let decision = snapshot.decision {
          Text("Kept in the project's decision log as a \((decision.levelName ?? decision.level).lowercased()): \(decision.title)")
            .font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
            .accessibilityIdentifier("NativeInteraction.decisionNote")
        }
        HStack(spacing: 10) {
          Button { state.cancelPicked() } label: { Text("Cancel").frame(maxWidth: .infinity) }
            .modifier(NativeInteractionButtonStyle())
            .disabled(state.disabled)
            .accessibilityIdentifier("NativeInteraction.cancelAnswer")
          Button {
            focused = false
            state.confirmPicked()
          } label: { Text("OK").frame(maxWidth: .infinity) }
            .modifier(NativeInteractionButtonStyle(prominent: true))
            .disabled(state.disabled)
            .accessibilityIdentifier("NativeInteraction.confirmAnswer")
        }
      }
      .padding(12).frame(maxWidth: .infinity, alignment: .leading)
      .background(.ripul(.textQuaternary), in: RoundedRectangle(cornerRadius: 12))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("NativeInteraction.confirm")
    }
  }

  @ViewBuilder private func tabContent(_ snapshot: NativeInteractionSnapshot) -> some View {
    if snapshot.tabs.count > 1 {
      RipulPicker("Details", selection: $activeTab) {
        ForEach(snapshot.tabs.indices, id: \.self) { index in Text(snapshot.tabs[index].title).tag(index) }
      }.pickerStyle(.menu).accessibilityIdentifier("NativeInteraction.tabs")
    }
    if !snapshot.tabs.isEmpty {
      NativeChatMarkdownBody(content: snapshot.tabs[min(activeTab, snapshot.tabs.count - 1)].content, selectable: true)
        .equatable()
    }
  }

  @ViewBuilder private func tableContent(_ snapshot: NativeInteractionSnapshot) -> some View {
    if !snapshot.rows.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(snapshot.rows.indices, id: \.self) { index in
          let row = snapshot.rows[index]
          VStack(alignment: .leading, spacing: 6) {
            ForEach(snapshot.headers.indices, id: \.self) { column in
              VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.headers[column]).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                Markdown(row.cells[column])
              }
            }
            if row.optionIndex >= 0 {
              Button(state.isChosen(row.optionIndex) ? "Selected" : "Select") { state.choose(row.optionIndex) }
                .modifier(NativeInteractionButtonStyle(prominent: state.isChosen(row.optionIndex)))
                .disabled(state.disabled)
            }
            if let url = URL(string: row.link), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
              Link("Open link", destination: url)
            }
          }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.textQuaternary), in: RoundedRectangle(cornerRadius: 10))
        }
      }
    }
  }
}

/// Use the system's interactive glass button treatment, including its disabled
/// appearance. Keep the same shape for multiline choices and their actions.
private struct NativeInteractionButtonStyle: ViewModifier {
  var prominent = false

  func body(content: Content) -> some View {
    Group {
      if #available(iOS 26.0, *) {
        if prominent {
          content.ripulGlassProminentButtonStyle()
        } else {
          content.buttonStyle(.glass)
        }
      } else {
        if prominent {
          content.ripulProminentButtonStyle()
        } else {
          content.buttonStyle(.bordered)
        }
      }
    }
    .buttonBorderShape(.roundedRectangle(radius: 12))
  }
}
#endif
