import SwiftUI

/// A label whose icon adds nothing to its height.
///
/// A button is as tall as what is in it, and an SF Symbol is taller than the line of text beside
/// it, by up to four points and each by a different amount. So three buttons in a row, one with a
/// document, one with a question mark and one with words alone, stood at three heights (Peter,
/// 1 January 2027). The system's own bordered, prominent and glass buttons do the same.
///
/// Here the icon keeps its width and its place on the line, and the words alone set the height.
/// The system still lays the label out, so nothing moves: only the button's edge.
struct RipulEvenButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.frame(height: 0)
        }
        .labelStyle(.titleAndIcon)
    }
}

/// An icon, or a spinner, that is all a button holds, one line of text tall. A line nobody sees
/// gives the height: a zero-width space has no width of its own.
struct RipulEvenLoneIcon<Icon: View>: View {
    /// The font of the words in the buttons beside it; nil for the one the button sets itself.
    let font: Font?
    let icon: Icon

    var body: some View {
        ZStack {
            line.accessibilityHidden(true)
            icon.frame(height: 0)
        }
    }

    @ViewBuilder
    private var line: some View {
        if let font { Text(verbatim: "\u{200B}").font(font) } else { Text(verbatim: "\u{200B}") }
    }
}
