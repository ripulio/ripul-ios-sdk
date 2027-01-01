import SwiftUI

// Nothing but the extension in this file: a change to an extension of `View` compiles the rest of its module.

extension View {
    /// On a row of buttons: each is as tall as its words, whatever icon it has or hasn't.
    ///
    ///     HStack { Button { … } label: { Label("Details", systemImage: "doc") }; Button("Stop") { … } }
    ///         .ripulEvenButtons()
    ///
    /// It reaches every `Label` inside. An icon that isn't in a `Label` needs `ripulEvenIcon()`, and
    /// one with no words beside it `ripulEvenLoneIcon()`. The buttons still have to share a font, a
    /// padding and a control size. A menu's own items keep their icons: a menu takes its label style
    /// from inside.
    public func ripulEvenButtons() -> some View {
        labelStyle(RipulEvenButtonLabelStyle())
    }

    /// On an icon, a badge or a spinner beside a button's words in a stack: it adds nothing to the
    /// button's height, as `ripulEvenButtons()` does for a `Label`'s icon.
    ///
    /// Never on all a button holds: that leaves nothing to press. Use `ripulEvenLoneIcon()`.
    public func ripulEvenIcon() -> some View {
        frame(height: 0)
    }

    /// On an icon, or a spinner, that is all a button holds, so that it is as tall as the buttons
    /// with words beside it: `font` is the font of those words. Leave it out where they set none of
    /// their own: a system button (bordered, glass) gives its label one.
    public func ripulEvenLoneIcon(_ font: Font? = nil) -> some View {
        RipulEvenLoneIcon(font: font, icon: self)
    }
}
