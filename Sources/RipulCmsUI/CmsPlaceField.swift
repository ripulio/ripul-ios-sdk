#if os(iOS)
import CoreLocation
import SwiftUI

/// `type: "location"`: an address typed, with places suggested, or where the person is standing.
struct CmsPlaceField: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    /// The answer as it is saved (`CmsPlaceAnswer.saved`).
    @Binding var text: String
    /// Shown and not changed.
    var fixed = false
    /// The answer has no space at its end, and the next word needs one while it is typed.
    @State private var typed = ""
    @State private var suggesting = false
    @State private var finding = false
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.isEnabled) private var isEnabled

    private var mayLocate: Bool { Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil }

    var body: some View {
        let place = CmsPlaceAnswer(.string(text))
        VStack(alignment: .leading, spacing: 8) {
            CmsAnswerLabel(theme: theme, input: input)
            if fixed {
                Text(place.address.isEmpty ? (place.point == nil ? "None" : point(place)) : place.address)
                    .font(theme.words(.body)).foregroundStyle(theme.textPrimary).fixedSize(horizontal: false, vertical: true)
            } else {
                address(place)
                if focused, suggesting, isEnabled { CmsAddressSuggestions(theme: theme, text: typed, choose: choose) }
            }
            // One under the other where they don't fit side by side whole.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { chips(place) }
                VStack(alignment: .leading, spacing: 8) { chips(place) }
            }
            if let problem {
                Text(problem).font(theme.lettered(.formError, theme.words(.footnote))).foregroundStyle(theme.formError(Color.ripul(.danger))).fixedSize(horizontal: false, vertical: true)
            }
            if place.point != nil, !place.address.isEmpty {
                Text(point(place)).font(theme.lettered(.formHint, theme.words(.footnote))).monospacedDigit().foregroundStyle(theme.formHint(theme.textSecondary))
                    .accessibilityLabel("Coordinates " + point(place)).cmsInspectorID("Cms.place.point")
            }
            if input.showRadius == true { radius(place) }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private func chips(_ place: CmsPlaceAnswer) -> some View {
        if !fixed, mayLocate {
            Button(action: locate) { chip(finding ? "Finding you…" : "Use where I am", "location", busy: finding) }
                .disabled(finding).cmsInspectorID("Cms.place.locate")
        }
        if let url = place.mapsURL {
            Button { openURL(url) } label: { chip("Open in Maps", "map") }.cmsInspectorID("Cms.place.maps")
        }
    }

    private func address(_ place: CmsPlaceAnswer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "mappin.and.ellipse").foregroundStyle(theme.textSecondary).accessibilityHidden(true)
            TextField(input.placeholder ?? "Address or postcode", text: Binding(
                get: { typed.trimmingCharacters(in: .whitespacesAndNewlines) == place.address ? typed : place.address },
                set: { words in
                    guard words != typed || words != place.address else { return }
                    typed = words
                    suggesting = true
                    problem = nil
                    change { $0.address = words }
                }), axis: .vertical)
                .lineLimit(1...3)
                .font(theme.words(.callout)).foregroundStyle(theme.textPrimary)
                .textContentType(.fullStreetAddress).autocorrectionDisabled()
                .focused($focused)
                .accessibilityLabel(input.displayLabel)
                .cmsInspectorID("Cms.place.address")
            if !text.isEmpty, isEnabled {
                Button { (typed, text, problem) = ("", "", nil) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(theme.textSecondary).frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Clear " + input.displayLabel)
                .cmsInspectorID("Cms.place.clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func chip(_ words: String, _ symbol: String, busy: Bool = false) -> some View {
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small) } else { Image(systemName: symbol) }
            Text(words).multilineTextAlignment(.leading)
        }
        .font(theme.words(.subheadline, weight: .medium)).foregroundStyle(theme.primary)
        .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 44)
        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
    }

    private func radius(_ place: CmsPlaceAnswer) -> some View {
        let metres = place.radiusMeters ?? 150
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Radius").cmsLettered(theme, .formLabel).foregroundStyle(theme.formLabel(theme.textSecondary))
                Spacer()
                Text("\(metres) m").fontWeight(.semibold).monospacedDigit().foregroundStyle(theme.textPrimary)
            }
            .font(theme.words(.footnote)).accessibilityHidden(true)
            if !fixed {
                Slider(value: Binding(get: { Double(min(1000, max(50, metres))) }, set: { next in change { $0.radiusMeters = Int(next) } }), in: 50...1000, step: 25)
                    .tint(theme.primary)
                    .accessibilityLabel("Radius").accessibilityValue("\(metres) metres")
                    .cmsInspectorID("Cms.place.radius")
            }
        }
    }

    private func point(_ place: CmsPlaceAnswer) -> String {
        place.point.map { CmsPlaceAnswer.degrees($0.lat) + ", " + CmsPlaceAnswer.degrees($0.lng) } ?? ""
    }

    private func change(_ edit: (inout CmsPlaceAnswer) -> Void) {
        var place = CmsPlaceAnswer(.string(text))
        edit(&place)
        text = place.saved
    }

    private func choose(_ place: CmsAddress) {
        change {
            $0.address = place.words
            ($0.lat, $0.lng) = (place.parts["latitude"].flatMap(Double.init), place.parts["longitude"].flatMap(Double.init))
        }
        (typed, suggesting, focused) = (place.words, false, false)
    }

    private func locate() {
        (finding, problem, focused) = (true, nil, false)
        Task { @MainActor in
            defer { finding = false }
            do {
                let at = try await CmsWhereIAm().find()
                let named = try? await CLGeocoder().reverseGeocodeLocation(at).first.map { CmsAddress(words: "", name: $0.name, at: $0).parts }
                change {
                    ($0.lat, $0.lng) = (at.coordinate.latitude, at.coordinate.longitude)
                    // A name somebody has given it stays.
                    guard $0.address.isEmpty else { return }
                    let line = ["line1", "city", "postcode"].compactMap { named?[$0] }.joined(separator: ", ")
                    $0.address = line.isEmpty ? CmsPlaceAnswer.degrees(at.coordinate.latitude) + ", " + CmsPlaceAnswer.degrees(at.coordinate.longitude) : line
                }
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Where the phone is, once.
@MainActor
private final class CmsWhereIAm: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Failure: LocalizedError {
        case refused, notFound
        var errorDescription: String? {
            self == .refused ? "This app may not use your location. You can allow it in Settings, or type the address." : "Your location couldn't be found. Try again, or type the address."
        }
    }

    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation, Error>?

    func find() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { waiting in
            self.waiting = waiting
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            // iOS says how it stands as soon as there is a delegate.
            manager.delegate = self
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waiting != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: finish(.failure(Failure.refused))
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let last = locations.last { finish(.success(last)) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(.failure(Failure.notFound)) }

    private func finish(_ result: Result<CLLocation, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }
}
#endif
