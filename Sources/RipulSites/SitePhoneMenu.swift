#if os(iOS)
import SwiftUI
import RipulAgent

/// Every phone there is to choose, by year, the Duo first: shut or open. For inside a menu.
struct SitePhoneChoices: View {
    /// The one in use, ticked. Nil: none is.
    var chosen: RipulPhone?
    let choose: (RipulPhone) -> Void

    var body: some View {
        ForEach(RipulPhone.families, id: \.name) { family in
            if family.phones.count == 1, let only = family.phones.first {
                item(only)
            } else {
                RipulMenu { MenuIcons { ForEach(family.phones) { item($0) } } } label: {
                    Label(family.name, systemImage: family.phones.contains { $0 == chosen } ? "checkmark" : family.symbol)
                }
            }
        }
    }

    private func item(_ model: RipulPhone) -> some View {
        // Too long for a line, it is broken before its size and not inside it.
        Button("\(model.name), \(Int(model.width))\u{A0}×\u{A0}\(Int(model.height))", systemImage: model == chosen ? "checkmark" : model.symbol) { choose(model) }
    }
}
#endif
