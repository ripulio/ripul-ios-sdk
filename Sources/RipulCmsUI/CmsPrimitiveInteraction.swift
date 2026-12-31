import SwiftUI

/// Extra context for actions in a primitive tree. Only an explicitly completed
/// hold (or its accessible confirmation) substitutes for a mutation prompt.
struct CmsPrimitiveDispatch {
    let perform: (CmsCardAction, [String: CmsJSON]?, String, Bool) -> Void
    /// Whether the block says which change it is saving (`cmsPrimitiveWorking`), so its controls can show it.
    let showsWorking: Bool

    init(perform: @escaping (CmsCardAction, [String: CmsJSON]?, String, Bool) -> Void) {
        self.init(showsWorking: true, perform: perform)
    }

    init(showsWorking: Bool, perform: @escaping (CmsCardAction, [String: CmsJSON]?, String, Bool) -> Void) {
        self.perform = perform
        self.showsWorking = showsWorking
    }
}

private struct CmsPrimitiveDispatchKey: EnvironmentKey {
    static let defaultValue: CmsPrimitiveDispatch? = nil
}

private struct CmsPrimitiveWorkingKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var cmsPrimitiveDispatch: CmsPrimitiveDispatch? {
        get { self[CmsPrimitiveDispatchKey.self] }
        set { self[CmsPrimitiveDispatchKey.self] = newValue }
    }

    /// The mutation a press in this tree started and is waiting on.
    var cmsPrimitiveWorking: String? {
        get { self[CmsPrimitiveWorkingKey.self] }
        set { self[CmsPrimitiveWorkingKey.self] = newValue }
    }
}

extension CmsJSON {
    /// Whether a control somewhere in this tree runs a mutation.
    func runs(_ slug: String) -> Bool {
        switch self {
        case .object(let fields): fields["run"]?.stringValue == slug || fields.values.contains { $0.runs(slug) }
        case .array(let items): items.contains { $0.runs(slug) }
        default: false
        }
    }
}

/// A pressed control while its change is being saved: faded, with the system's spinner over it.
struct CmsWorkingControl: ViewModifier {
    let on: Bool
    let color: Color

    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.3 : 1)
            .overlay {
                if on {
                    ViewThatFits {
                        ProgressView().controlSize(.large).padding(12)
                        ProgressView()
                    }
                    .tint(color)
                }
            }
            .accessibilityValue(on ? Text("Working") : Text(verbatim: ""))
            .animation(.easeOut(duration: 0.15), value: on)
    }
}

/// While the whole page waits on a change: dimmed, with a spinner over it.
struct CmsWorkingPanel: View {
    let theme: CmsPortalTheme

    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            ProgressView().controlSize(.large).tint(theme.primary)
                .padding(28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Saving")
        .cmsInspectorID("Cms.working")
    }
}

extension CmsPrimitive {
    func actionLabel(_ spec: CmsJSON?) -> String {
        for value in [spec?.objectValue?.string("confirmLabel"), label, text] {
            if let title = value?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                return title
            }
        }
        return "OK"
    }
}

struct CmsTimedHold: Equatable {
    /// What the hold is about: the inputs it would send, or the whole row where it isn't a mutation. A refresh that
    /// leaves them as they were (a shift whose break has just ended) doesn't end a hold under the person's finger.
    func subject(_ row: [String: CmsJSON]?) -> [String: CmsJSON]? {
        if case .run(_, let inputs, _) = action.inner { return CmsCards.inputs(inputs, row: row) }
        return row
    }

    let action: CmsCardAction
    let duration: Double
    let hint: String
    /// `leading` or `trailing`: the hint is a bubble beside the control, wrapping within the screen. Else a line above it.
    let hintEdge: HorizontalEdge?
    let label: String
    let ring: CmsPaletteRole

    init?(_ node: CmsPrimitive) {
        guard let config = node.hold?.objectValue, node.choice == nil,
              let action = CmsCardAction(config["action"]) else { return nil }
        let seconds = config.double("seconds") ?? 1
        guard seconds.isFinite, (0.35...5).contains(seconds) else { return nil }
        duration = seconds
        self.action = action
        label = node.actionLabel(node.hold)
        hint = config.string("hint").flatMap { $0.isEmpty ? nil : $0 } ?? "Press and hold to confirm"
        switch config.string("hintEdge") {
        case "leading": hintEdge = .leading
        case "trailing": hintEdge = .trailing
        default: hintEdge = nil
        }
        ring = config.string("ring").flatMap(CmsPaletteRole.init(rawValue:)) ?? .accent
    }

    /// A drag that left the control cannot arm again until the finger lifts.
    /// An old timer task cannot complete a newer press.
    struct Press: Equatable {
        private(set) var token: UUID?
        private(set) var tracking = false

        mutating func move(inside: Bool) {
            if !tracking {
                tracking = true
                token = inside ? UUID() : nil
            } else if !inside {
                token = nil
            }
        }

        mutating func complete(_ id: UUID) -> Bool {
            guard token == id else { return false }
            token = nil
            return true
        }

        mutating func release() -> Bool {
            let showHint = token != nil
            self = Press()
            return showHint
        }
    }
}

/// Choices expose only the selected stable value under the named input column.
/// Incomplete, empty, duplicated or oversized options never auto-select.
struct CmsActionChoice: Equatable {
    struct Option: Identifiable, Equatable {
        let id: String
        let title: String
        let value: CmsJSON
    }

    let title: String
    /// A sentence under the title, its `{column}` slots filled from the row.
    let message: String?
    /// `prefer: "first"`: the first option is the one to expect, so it stands out.
    let prefersFirst: Bool
    let action: CmsCardAction
    let options: [Option]
    let column: String
    let row: [String: CmsJSON]

    init?(_ node: CmsPrimitive) {
        guard let config = node.choice?.objectValue, node.hold == nil,
              let action = CmsCardAction(config["action"]),
              let title = config.string("title"), !title.isEmpty,
              let column = config.string("selection"), !column.isEmpty,
              let row = node.row, let source = config.string("fromColumn"),
              let items = row[source]?.arrayValue, (1...6).contains(items.count) else { return nil }
        var options = [Option]()
        var seen = Set<String>()
        for item in items {
            guard let data = item.objectValue, let value = data[config.string("key") ?? "id"],
                  let name = data.string(config.string("labelColumn") ?? "name")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, name.count <= 100 else { return nil }
            switch value {
            case .number(let n) where n.isFinite: break
            case .string(let string) where !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty: break
            default: return nil
            }
            let id = value.displayString
            guard id.count <= 128, seen.insert(id).inserted else { return nil }
            let detail = config.string("detailColumn").flatMap { data.string($0) } ?? ""
            guard detail.count <= 80 else { return nil }
            options.append(.init(id: id, title: detail.isEmpty ? name : name + (config.string("separator") ?? " · ") + detail, value: value))
        }
        self.title = title
        message = config.string("message").flatMap { text in
            CmsPrimitives.fill(text) { column, _ in row[column].map { CmsCards.text($0) } ?? "" }
        }
        prefersFirst = config.string("prefer") == "first"
        self.action = action
        self.options = options
        self.column = column
        self.row = row
    }

    func selecting(_ id: String?) -> [String: CmsJSON]? {
        guard let id, let selected = options.first(where: { $0.id == id }) else { return nil }
        var values = row
        values[column] = selected.value
        return values
    }
}

private struct CmsSystemTint: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.tint(nil as Color?) } else { content }
    }
}

struct CmsChoiceControl<Content: View>: View {
    let choice: CmsActionChoice
    let perform: ([String: CmsJSON]) -> Void
    @ViewBuilder let content: () -> Content
    @State private var presented: CmsActionChoice?

    var body: some View {
        Button { presented = choice } label: { content().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onChange(of: choice) { _, _ in presented = nil }
            .ripulAlert(choice.title, isPresented: Binding(get: { presented != nil },
                                                           set: { if !$0 { presented = nil } }),
                        presenting: presented) { snapshot in
                ForEach(snapshot.options) { option in
                    if snapshot.prefersFirst, option.id == snapshot.options.first?.id {
                        pick(option, from: snapshot).keyboardShortcut(.defaultAction)
                    } else {
                        pick(option, from: snapshot)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { snapshot in
                if let message = snapshot.message { Text(message) }
            }
            // The system fills the preferred choice in its own blue whatever the tint, so the words on it
            // keep the system's colours too: the site's tint on that blue can't be read.
            .modifier(CmsSystemTint(on: choice.prefersFirst))
    }


    private func pick(_ option: CmsActionChoice.Option, from snapshot: CmsActionChoice) -> some View {
        Button(option.title) {
            guard snapshot == choice, let row = snapshot.selecting(option.id) else { return }
            perform(row)
        }
    }
}

struct CmsHoldControl<Content: View>: View {
    let hold: CmsTimedHold
    let row: [String: CmsJSON]?
    let color: Color
    let theme: CmsPortalTheme
    let perform: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var press = CmsTimedHold.Press()
    @State private var size = CGSize.zero
    @State private var progress: CGFloat = 0
    @State private var hint: UUID?
    /// How much of the screen is free on each side of the control, for a hint beside it.
    @State private var room = (leading: CGFloat(0), trailing: CGFloat(0))
    @State private var confirming = false
    @GestureState private var touching = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content()
            .contentShape(Rectangle())
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                guard hold.hintEdge != nil, let width = Self.screenWidth else { return }
                room = (max(0, frame.minX), max(0, width - frame.maxX))
            }
            .overlay {
                if press.token != nil {
                    Circle().trim(from: 0, to: reduceMotion ? 1 : progress)
                        .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: hold.hintEdge == .trailing ? .trailing : .leading) {
                if hint != nil, let edge = hold.hintEdge { bubble(edge) }
            }
            .overlay(alignment: .top) {
                if hint != nil, hold.hintEdge == nil {
                    Text(hold.hint).font(theme.font(.caption)).padding(6)
                        .background(.regularMaterial, in: Capsule())
                        .fixedSize().offset(y: -34).allowsHitTesting(false)
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, state, _ in state = true }
                .onChanged { value in
                    hint = nil
                    press.move(inside: !confirming && phase == .active &&
                               CGRect(origin: .zero, size: size).contains(value.location))
                }
                .onEnded { value in
                    if press.release(), CGRect(origin: .zero, size: size).contains(value.location) {
                        hint = UUID()
                    }
                    progress = 0
                })
            .onChange(of: touching) { _, active in
                if !active { press = .init(); progress = 0 }
            }
            .onChange(of: phase) { _, next in if next != .active { cancel() } }
            .onChange(of: hold.subject(row)) { _, _ in cancel() }
            .onChange(of: hold) { _, _ in cancel() }
            .onDisappear { cancel() }
            .task(id: press.token) {
                guard let token = press.token else { progress = 0; return }
                if !reduceMotion { withAnimation(.linear(duration: hold.duration)) { progress = 1 } }
                do { try await Task.sleep(for: .seconds(hold.duration)) } catch { return }
                guard !Task.isCancelled, touching, phase == .active, press.complete(token) else { return }
                progress = 0
                perform()
            }
            .task(id: hint) {
                guard let visible = hint else { return }
                // Long enough to read it
                let words = Double(hold.hint.split(separator: " ").count)
                do { try await Task.sleep(for: .seconds(max(1.5, words * 0.35))) } catch { return }
                if visible == hint { hint = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hold.label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if !press.tracking { confirming = true } }
            .ripulAlert(hold.label, isPresented: $confirming) {
                Button(hold.label) { perform() }
                Button("Cancel", role: .cancel) {}
            }
    }

    private static var screenWidth: CGFloat? {
        #if canImport(UIKit)
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })?
            .keyWindow?.bounds.width
        #else
        nil
        #endif
    }

    /// The hint beside the control, as wide as the words need and the screen has: a long one wraps.
    private func bubble(_ edge: HorizontalEdge) -> some View {
        let space = max(80, (edge == .leading ? room.leading : room.trailing) - 16)
        let words = Text(hold.hint).font(theme.font(size: 14, weight: .regular)).foregroundStyle(theme.textPrimary)
        return ViewThatFits(in: .horizontal) {
            words.lineLimit(1).fixedSize()
            words.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(theme.background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        // It points at the control.
        .overlay(alignment: edge == .leading ? .trailing : .leading) {
            Rectangle().fill(theme.background).frame(width: 10, height: 10)
                .rotationEffect(.degrees(45)).offset(x: edge == .leading ? 4 : -4)
        }
        .frame(width: space, alignment: edge == .leading ? .trailing : .leading)
        .offset(x: (space + 10) * (edge == .leading ? -1 : 1))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func cancel() {
        if touching { press.move(inside: false) } else { press = .init() }
        progress = 0
        hint = nil
        confirming = false
    }
}
