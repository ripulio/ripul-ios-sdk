#if os(iOS)
import SwiftUI
import RipulAgent

/// Words on the page, to type over. What is in braces the site fills in, so what each says now is under it.
struct SitePhraseList: View {
    let phrases: [SitePhrase]
    let context: SiteFieldContext
    /// They are on the page now, and not what it says at another time.
    var isShowing = true
    /// Each as it was found: once its box is emptied, nothing else ties the places it is kept in.
    @State private var found: [[SiteKey]: SitePhrase] = [:]
    @FocusState private var typing: [SiteKey]?

    private var workspace: SiteWorkspace { context.workspace }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(phrases) { phrase in
                box(found[phrase.path] ?? phrase)
                    .focused($typing, equals: phrase.path)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    // The one that was tapped.
                    .background(isShowing && workspace.seen?.touched == phrase.path && phrases.count > 1 ? Color.ripul(.accent).opacity(0.12) : .clear, in: .rect(cornerRadius: 10))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -6)
                    .id(phrase.path)
            }
        }
        .onChange(of: phrases.map(\.path), initial: true) {
            for phrase in phrases where found[phrase.path] == nil { found[phrase.path] = phrase }
        }
        .onChange(of: workspace.types, initial: true) { _, path in
            guard let path, phrases.contains(where: { $0.path == path }) else { return }
            typing = path
            workspace.types = nil
        }
    }

    private func box(_ phrase: SitePhrase) -> some View {
        let text = context.value(phrase.path)?.stringValue ?? ""
        return VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: phrase.label).font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary))
            SiteTextField(text: Binding(get: { text }, set: { say($0, in: phrase) }), isMultiline: phrase.text.count > 34 || phrase.text.contains("\n"))
                .accessibilityIdentifier("Sites.phrase.\(phrase.label)")
            if isShowing, let now = workspace.reads(phrase.saying(text), in: context.ref) {
                Text("Reads “\(now)”").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textTertiary)).lineLimit(2)
            }
        }
    }

    private func say(_ words: String, in phrase: SitePhrase) {
        workspace.editor.set(context.ref, [phrase.path] + phrase.copies, to: words, name: "Change \(phrase.label)")
    }
}
#endif
