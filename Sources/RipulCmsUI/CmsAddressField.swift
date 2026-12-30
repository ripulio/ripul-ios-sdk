import Foundation

/// `address` on a text input: the phone suggests places as it is typed, and the one chosen fills other inputs with its
/// parts. Typed by hand they are left blank, for nobody has said where it is.
public struct CmsAddressInput: Codable, Equatable {
    /// An input's name, and the part of the place it takes (`CmsAddress.parts`).
    public var fills: [String: String]? = nil
}

/// A place somebody chose for an address.
struct CmsAddress: Equatable {
    /// As the field shows it: "Corner Shop, 12 High Street, Lewisham, London".
    var words: String
    /// `latitude`, `longitude`, `name`, `line1`, `city`, `county`, `postcode`, `country`. What it hasn't is left out.
    var parts: [String: String] = [:]

    /// What each input takes from a place. Blank for a part it hasn't, and for all of them with no place.
    static func values(_ fills: [String: String]?, of place: CmsAddress?) -> [String: String] {
        (fills ?? [:]).mapValues { place?.parts[$0] ?? "" }
    }

    /// What changes in the form as a place is chosen for `input`, and as it is typed by hand (no place). An input the person can see
    /// is theirs: typing leaves it alone, and a place writes only the parts it has. The address itself takes its words, or a part
    /// where it fills itself.
    static func changes(of input: CmsActionInputDef, among inputs: [CmsActionInputDef], to place: CmsAddress?) -> [String: String] {
        let seen = Set(inputs.lazy.filter { $0.hidden != true }.map(\.name))
        var changes = values(input.address?.fills, of: place).filter { !$0.value.isEmpty || !seen.contains($0.key) }
        if let place, changes[input.name] == nil { changes[input.name] = place.words }
        return changes
    }
}

#if os(iOS)
import MapKit
import SwiftUI

extension CmsAddress {
    init(words: String, name: String?, at place: CLPlacemark) {
        self.words = words
        func set(_ part: String, _ value: String?) { if let value, !value.isEmpty { parts[part] = value } }
        if let at = place.location?.coordinate {
            set("latitude", String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), at.latitude))
            set("longitude", String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), at.longitude))
        }
        let line = [place.subThoroughfare, place.thoroughfare].compactMap { $0 }.joined(separator: " ")
        set("name", name == line ? nil : name)
        set("line1", line)
        set("city", place.locality)
        // London's is London: written once.
        let county = place.subAdministrativeArea ?? place.administrativeArea
        set("county", county == place.locality ? nil : county)
        set("postcode", place.postalCode)
        set("country", place.country)
    }
}

/// Apple's places for what has been typed. It asks as little as it can: nothing under three letters, and iOS itself
/// waits for a pause between them.
@MainActor
private final class CmsAddressFinder: NSObject, ObservableObject {
    @Published private(set) var found: [MKLocalSearchCompletion] = []
    private lazy var completer: MKLocalSearchCompleter = {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = self
        return completer
    }()

    func look(for text: String) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.count >= 3 else { stop(); return }
        completer.queryFragment = typed
    }

    func stop() {
        completer.cancel()
        if !found.isEmpty { found = [] }
    }

    /// Where a suggestion is. With no signal it is only its words.
    func place(_ suggestion: MKLocalSearchCompletion) async -> CmsAddress {
        let words = [suggestion.title, suggestion.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
        guard let item = try? await MKLocalSearch(request: .init(completion: suggestion)).start().mapItems.first
        else { return CmsAddress(words: words) }
        return CmsAddress(words: words, name: item.name, at: item.placemark)
    }
}

extension CmsAddressFinder: @preconcurrency MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) { found = completer.results }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) { found = [] }
}

/// The places under an address as it is typed.
struct CmsAddressSuggestions: View {
    let theme: CmsPortalTheme
    let text: String
    let choose: (CmsAddress) -> Void
    @StateObject private var finder = CmsAddressFinder()
    @State private var chosen: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(finder.found.prefix(4).enumerated()), id: \.offset) { index, place in
                if index > 0 { CmsFormLine(theme: theme) }
                Button { pick(place, at: index) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(theme.accent).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.title).font(theme.words(.subheadline, weight: .medium)).foregroundStyle(theme.textPrimary)
                            if !place.subtitle.isEmpty {
                                Text(place.subtitle).font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(theme.textSecondary))
                            }
                        }
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if chosen == index { ProgressView() }
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .cmsInspectorID("Cms.recordForm.address")
            }
        }
        .disabled(chosen != nil)
        .onAppear { finder.look(for: text) }
        .onChange(of: text) { _, typed in finder.look(for: typed) }
        .onDisappear { finder.stop() }
    }

    private func pick(_ place: MKLocalSearchCompletion, at index: Int) {
        chosen = index
        Task {
            let address = await finder.place(place)
            chosen = nil
            choose(address)
        }
    }
}
#endif
