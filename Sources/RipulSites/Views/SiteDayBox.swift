#if os(iOS)
import SwiftUI
import RipulCmsUI
import RipulThemeKit

/// A day, chosen on a calendar: `settings.day` on Ripul's `site_settings` page. Looking at the calendar sets nothing.
struct SiteDayBox: View {
    let day: String
    let hint: String
    let set: (String) -> Void

    @State private var isOpen = false
    @State private var picked = Date()

    var body: some View {
        Button {
            picked = SiteDay.date(day) ?? Date()
            isOpen = true
        } label: {
            HStack(spacing: 8) {
                // Something written that is no day (`{starts}`) is shown as it was written.
                Text(verbatim: SiteDay.words(day) ?? (day.isEmpty ? hint : day)).foregroundStyle(.ripul(day.isEmpty ? .textSecondary : .text)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "calendar").foregroundStyle(.ripul(.accent))
            }
            .font(.ripul(SiteText.setting))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isOpen) { calendar.presentationCompactAdaptation(.popover) }
    }

    private var calendar: some View {
        VStack(spacing: 8) {
            DatePicker("Day", selection: $picked, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
            HStack {
                if !day.isEmpty { Button("Any Day") { choose("") } }
                Spacer()
                Button("Choose") { choose(SiteDay.kept(picked)) }.fontWeight(.semibold)
            }
            .font(.ripul(SiteText.setting))
            .tint(.ripul(.accent))
        }
        .padding()
        .frame(width: 320)
    }

    private func choose(_ next: String) {
        isOpen = false
        if next != day { set(next) }
    }
}
#endif
