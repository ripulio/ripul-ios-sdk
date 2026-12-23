#if os(iOS)
import SwiftUI
import RipulAgent

/// Words on the page, to type over. What is in braces the site fills in, so what they say now is under them.
struct SitePhraseRow: View {
    let phrase: SitePhrase
    /// What they belong to, when that needs saying: a card's look when it is empty, a question asked first.
    var look = ""
    let context: SiteFieldContext
    /// They are on the page now, and not what it says at another time.
    let isShowing: Bool
    /// The one of several that was tapped.
    let isTouched: Bool
    /// Tapped a second time on the page, to be typed over at once. Told, as a line in a list hears nothing of the workspace.
    let isAsked: Bool
    let typing: FocusState<[SiteKey]?>.Binding

    private var workspace: SiteWorkspace { context.workspace }

    var body: some View {
        let text = context.value(phrase.path)?.stringValue ?? ""
        SiteStackedLine(name: look.isEmpty ? phrase.label : "\(look): \(phrase.label)") {
            SiteTextField(text: Binding(get: { text }, set: say), isMultiline: phrase.text.count > 34 || phrase.text.contains("\n"))
                .focused(typing, equals: phrase.path)
                .accessibilityIdentifier("Sites.phrase.\(phrase.label)")
            if isShowing, let now = workspace.reads(phrase.saying(text), in: context.ref) {
                Text("Reads “\(now)”").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).lineLimit(2)
            }
        }
        // The words are a thin line in it, and a finger lands anywhere on it.
        .contentShape(Rectangle())
        .onTapGesture { typing.wrappedValue = phrase.path }
        .modifier(SiteSettingLine(isLit: isTouched || typing.wrappedValue == phrase.path))
        .id(phrase.path)
        .onChange(of: isAsked, initial: true) { _, isAsked in
            guard isAsked else { return }
            typing.wrappedValue = phrase.path
            workspace.types = nil
        }
    }

    private func say(_ words: String) {
        guard context.differ(words, at: phrase.path) else { return }
        workspace.editor.set(context.ref, [phrase.path] + phrase.copies, to: words, name: "Change \(phrase.label)")
    }
}
#endif
