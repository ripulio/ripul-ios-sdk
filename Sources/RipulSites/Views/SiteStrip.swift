#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgent

/// Under the phones on an iPhone: what a tap on one does, and what there is to do to it. All of it is the app's own
/// glass, and says its name where there is room for it.
struct SiteStrip: View {
    @ObservedObject var workspace: SiteWorkspace
    static let height: CGFloat = 58
    /// The glass switch is this high, and what stands beside it.
    private static let control: CGFloat = 42

    private var editor: SiteEditor { workspace.editor }
    private enum Names { case all, chosen, none }

    var body: some View {
        // As much of it by name as fits.
        ViewThatFits(in: .horizontal) {
            row(.all, isNamed: true, hasMore: true)
            row(.all, isNamed: true)
            row(.all, hasMore: true)
            row(.all)
            row(.chosen)
            row(.none)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
    }

    private func row(_ names: Names, isNamed: Bool = false, hasMore: Bool = false) -> some View {
        HStack(spacing: isNamed ? 7 : 5) {
            ways(names)
            Spacer(minLength: 1)
            if let tool = workspace.tool {
                button(tool is SiteBlocksTool ? "Outline" : tool.listTitle, "list.bullet.indent", isNamed: isNamed) { workspace.lists = .tool }
                if tool is SiteBlocksTool { button("Add Block", "plus", isNamed: isNamed, word: "Add") { workspace.adds = SiteAddition(place: nil, index: nil) } }
                button("Undo", "arrow.uturn.backward", isOn: editor.canUndo, isNamed: isNamed) { editor.undo() }
                if hasMore { button("Redo", "arrow.uturn.forward", isOn: editor.canRedo, isNamed: isNamed) { editor.redo() } }
                if isNamed { Spacer(minLength: 1) }
            }
            if hasMore { button("Pages", "doc.on.doc", isNamed: isNamed) { workspace.lists = .pages } }
            if workspace.isWide, workspace.phones.count > 1 {
                button(workspace.isTogether ? "Move by Themselves" : "Move Together", "link", isNamed: isNamed, word: "Together", isChosen: workspace.isTogether) { withAnimation(.snappy) { workspace.isTogether.toggle() } }
            }
            button(workspace.isWide ? "One Phone" : "Side by Side", workspace.isWide ? "iphone" : "rectangle.split.3x1", isNamed: isNamed) {
                withAnimation(.snappy) { workspace.isWide.toggle() }
            }
        }
    }

    /// Playing the app, or a tool in hand.
    private func ways(_ names: Names) -> some View {
        let inHand = workspace.tool?.id ?? ""
        func way(_ id: String, _ word: String, _ symbol: String) -> RipulGlassSegmentedControl<String>.Segment {
            .init(option: id, title: names == .all || (names == .chosen && id == inHand) ? word : nil, systemImage: symbol, accessibilityLabel: word, accessibilityIdentifier: "Sites.way.\(id.isEmpty ? "play" : id)")
        }
        return RipulGlassSegmentedControl(selection: Binding(get: { inHand }, set: { workspace.use($0) }),
                                          segments: [way("", "Play", "play.fill")] + workspace.tools.map { way($0.id, $0.word, $0.symbol) }, denseLabels: names == .chosen)
            // Another site's pages are looked at, and not changed here.
            .disabled(workspace.borrowsFrom != nil)
    }

    private func button(_ name: LocalizedStringKey, _ symbol: String, isOn: Bool = true, isNamed: Bool, word: LocalizedStringKey? = nil, isChosen: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if isNamed { Text(word ?? name).fixedSize() }
            }
            .font(.ripul(SiteText.label, weight: .semibold))
            .foregroundStyle(isChosen ? .ripul(.accent) : isOn ? .ripul(.text) : .ripul(.textQuaternary))
            .padding(.horizontal, isNamed ? 14 : 0)
            .frame(minWidth: Self.control)
            .frame(height: Self.control)
            .contentShape(Capsule())
            .ripulGlassCapsule(interactive: isOn)
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The way back from a phone that fills the screen. It is dragged out of the way of what is under it, to either side.
struct SiteShrinker: View {
    let room: CGSize
    let shrink: () -> Void
    /// How far down it stands, of all there is, and on which side. Half way down there is least of an app to press.
    @State private var height: CGFloat = 0.5
    @State private var isLeading = false
    @GestureState private var pull = CGSize.zero

    var body: some View {
        Image(systemName: "arrow.down.right.and.arrow.up.left").font(.ripul(SiteText.label, weight: .bold)).foregroundStyle(.ripul(.text))
            .frame(width: 46, height: 46)
            .ripulGlassCapsule()
            .contentShape(Circle())
            // The page under it would take its taps from it.
            .background { SiteAppSolid() }
            .onTapGesture(perform: shrink)
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .updating($pull) { drag, pull, _ in pull = drag.translation }
                    .onEnded { drag in
                        withAnimation(.snappy) {
                            height = min(0.88, max(0.12, height + drag.predictedEndTranslation.height / max(1, room.height)))
                            isLeading = drag.predictedEndLocation.x < room.width / 2
                        }
                    }
            )
            .offset(pull)
            .position(x: isLeading ? 34 : room.width - 34, y: room.height * height)
            .accessibilityElement()
            .accessibilityLabel("Make It Smaller")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, shrink)
            .accessibilityIdentifier("Sites.phone.shrink")
    }
}
#endif
