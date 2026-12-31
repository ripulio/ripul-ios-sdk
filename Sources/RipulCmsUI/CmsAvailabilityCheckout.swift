#if os(iOS)
import SwiftUI
import UIKit
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif

/// Presents a Stripe Checkout (or booking terms) URL inside `SFSafariViewController`
/// on iOS so Apple Pay stays in-app and dismissing returns straight to the caller.
/// Falls back to `UIApplication.shared.open` on macCatalyst.
@MainActor
final class CmsSafariCheckoutPresenter: NSObject, ObservableObject {
    private weak var presented: UIViewController?
    private var onDismiss: (() -> Void)?

    @discardableResult
    func open(_ url: URL, onDismiss: (() -> Void)? = nil) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        #if targetEnvironment(macCatalyst)
        self.onDismiss = nil
        UIApplication.shared.open(url)
        onDismiss?()
        return true
        #else
        guard let top = Self.topViewController() else {
            UIApplication.shared.open(url)
            onDismiss?()
            return true
        }
        let browser = SFSafariViewController(url: url)
        browser.dismissButtonStyle = .close
        browser.delegate = self
        self.presented = browser
        self.onDismiss = onDismiss
        top.present(browser, animated: true)
        return true
        #endif
    }

    func dismiss(animated: Bool = true) {
        guard let presented else { return }
        self.presented = nil
        let callback = onDismiss
        onDismiss = nil
        presented.dismiss(animated: animated) {
            callback?()
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }
}

#if !targetEnvironment(macCatalyst)
extension CmsSafariCheckoutPresenter: SFSafariViewControllerDelegate {
    nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.presented = nil
            let callback = self.onDismiss
            self.onDismiss = nil
            callback?()
        }
    }
}
#endif

/// The calendar's `checkout` flow natively: the full twin of the web's
/// `CheckoutPanel` (AvailabilityCheckout.tsx). Each unit free for the stay can
/// be ticked with its adults and children; the server quotes the stay, holds
/// the units, opens the site's Stripe Checkout in `SFSafariViewController`,
/// and polls the order until confirmed.
struct CmsAvailabilityCheckout: View {
    struct Unit: Equatable {
        var key: String
        var label: String
        var maxGuests: Int
        var colour: Color
        /// Free every night of the stay, by the calendar's own reading.
        var free: Bool
    }

    struct Choice: Equatable {
        var selected = false
        var adults = 2
        var children = 0
    }

    private enum Stage { case choose, details }

    let site: String
    let arrival: String
    let departure: String
    let mark: Color
    let units: [Unit]
    /// "Sign in and we will fill in your details": the calendar opens the app's sign-in sheet.
    var signIn: () -> Void = {}
    /// Reports order status updates (paying, confirmed, refunded, released) back to the calendar's banner.
    var onOrderUpdate: (CmsBookingOrderStatus) -> Void = { _ in }

    @EnvironmentObject private var runtime: CmsRuntime
    @StateObject private var safari = CmsSafariCheckoutPresenter()
    @State private var choices: [String: Choice] = [:]
    @State private var quote: CmsBookingQuote?
    @State private var quoting = false
    @State private var error: String?
    @State private var stage: Stage = .choose
    @State private var guest = CmsBookingGuestDetails()
    @State private var profileFilled = false
    @State private var acceptedTerms = false
    @State private var paying = false
    @State private var pollTask: Task<Void, Never>?
    @State private var usePoints = false
    @State private var pointsText = ""

    private var signedInEmail: String? { runtime.siteSignIn?.email }
    private var signedIn: Bool { signedInEmail != nil }

    private var parsedPoints: Int? {
        let trimmed = pointsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isNumber) else { return nil }
        return Int(trimmed)
    }

    private var pointsValidationError: String? {
        guard usePoints, let rewards = quote?.rewards, rewards.maxPointsUsable > 0 else { return nil }
        guard let pts = parsedPoints, pts >= rewards.minPoints else {
            return "Enter at least \(CmsBookingWording.count(rewards.minPoints)) points."
        }
        if pts > rewards.maxPointsUsable {
            return "Up to \(CmsBookingWording.count(rewards.maxPointsUsable)) points can be used on this stay."
        }
        return nil
    }

    private var appliedPoints: Int {
        guard usePoints, let rewards = quote?.rewards, rewards.maxPointsUsable > 0, pointsValidationError == nil, let pts = parsedPoints else {
            return 0
        }
        return pts
    }

    private var chosen: [CmsBookingQuote.Stay] {
        units.filter { $0.free && choices[$0.key]?.selected == true }
            .map { CmsBookingQuote.Stay(key: $0.key, adults: choices[$0.key]!.adults, children: choices[$0.key]!.children) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let signIn = runtime.siteSignIn {
                CmsReturningGuest(signIn: signIn, filled: profileFilled, open: self.signIn)
                    .padding(.bottom, 8)
            }
            ForEach(units, id: \.key) { unit in
                row(unit)
                Divider().overlay(mark.opacity(0.12))
            }
            if !chosen.isEmpty { total }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                    .foregroundStyle(.ripul(.warning))
                    .padding(.top, 10)
            }
            if stage == .choose, quote?.available == true {
                Button {
                    error = nil
                    withAnimation(.snappy) { stage = .details }
                } label: {
                    Text("Continue to your details")
                        .cmsSiteFont("body1", 16, weight: 600)
                        .foregroundStyle(pointsValidationError == nil ? runtime.theme.primaryContrast : Color.ripul(.textSecondary))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(runtime.theme.buttonShape)
                .controlSize(.large)
                .tint(runtime.theme.primary)
                .disabled(pointsValidationError != nil)
                .padding(.top, 14)
                .accessibilityIdentifier("Cms.availabilityCheckout.continue")
            }
            if stage == .details, let quote, quote.available {
                detailsForm(quote)
                    .padding(.top, 14)
            }
        }
        // A new stay starts the choice again.
        .onChange(of: "\(arrival)|\(departure)") { _, _ in
            pollTask?.cancel()
            pollTask = nil
            choices = [:]
            quote = nil
            stage = .choose
            error = nil
            paying = false
            usePoints = false
            pointsText = ""
        }
        .onChange(of: signedInEmail) { _, _ in
            usePoints = false
            pointsText = ""
        }
        .task(id: "\(arrival)|\(departure)|\(signedInEmail ?? "")|\(chosen.map { "\($0.key):\($0.adults):\($0.children)" }.joined(separator: ","))") {
            await requote()
        }
        .task(id: signedInEmail) {
            await prefillReturningGuest()
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    private func row(_ unit: Unit) -> some View {
        let choice = choices[unit.key] ?? Choice()
        let ticked = unit.free && choice.selected
        let price = quote?.stays.first { $0.key == unit.key }?.totalMinor
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                var c = choice; c.selected.toggle(); choices[unit.key] = c
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                        .font(.ripul(.title3))
                        .foregroundStyle(unit.free ? unit.colour : Color.ripul(system: .tertiaryLabel))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(unit.label).cmsSiteFont("body1", 16, weight: 600)
                        Text(!unit.free ? "Not available for these dates."
                             : price.flatMap { p in quote.map { CmsBookingQuote.money(p, $0.currency) } } ?? "Available for your stay.")
                            .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!unit.free || stage == .details)
            .accessibilityLabel("Book \(unit.label)")
            .accessibilityAddTraits(ticked ? .isSelected : [])
            if ticked && stage == .choose {
                // Labelled, as the web's Adults and Children fields are.
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Adults").cmsSiteFont("caption", 12, relativeTo: .caption).foregroundStyle(.ripul(.textSecondary))
                        RipulPicker("Adults", selection: Binding(
                            get: { choice.adults },
                            set: { n in var c = choice; c.adults = n; c.children = min(c.children, unit.maxGuests - n); choices[unit.key] = c })) {
                            ForEach(1...max(1, unit.maxGuests), id: \.self) { Text("\($0)").tag($0) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Children").cmsSiteFont("caption", 12, relativeTo: .caption).foregroundStyle(.ripul(.textSecondary))
                        RipulPicker("Children", selection: Binding(
                            get: { choice.children },
                            set: { n in var c = choice; c.children = n; choices[unit.key] = c })) {
                            ForEach(0...max(0, unit.maxGuests - choice.adults), id: \.self) { Text("\($0)").tag($0) }
                        }
                    }
                }
                .pickerStyle(.menu)
                .tint(runtime.theme.textPrimary)
                .padding(.leading, 36)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var total: some View {
        VStack(alignment: .leading, spacing: 6) {
            if quoting && quote == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Getting the price…").cmsSiteFont("body2", 14, relativeTo: .subheadline)
                }
            }
            if let quote {
                if quote.available {
                    rewardsPanel(quote)
                }
                let totals = quote.previewTotals(usingPoints: appliedPoints)
                if totals.discountMinor > 0 {
                    Text("Stay total \(CmsBookingQuote.money(totals.grossMinor, quote.currency))")
                        .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                        .foregroundStyle(.ripul(.textSecondary))
                        .monospacedDigit()
                    Text("Reward points (\(CmsBookingWording.count(appliedPoints)) pts) −\(CmsBookingQuote.money(totals.discountMinor, quote.currency))")
                        .cmsSiteFont("body2", 14, relativeTo: .subheadline, weight: 600)
                        .foregroundStyle(runtime.theme.primary)
                        .monospacedDigit()
                }
                Text("Total \(CmsBookingQuote.money(totals.totalMinor, quote.currency))")
                    .cmsSiteFont("body1", 16, weight: 700)
                    .monospacedDigit()
                Text(totals.balanceMinor > 0 && quote.balanceDueOn != nil
                     ? "\(CmsBookingQuote.money(totals.dueNowMinor, quote.currency)) now, and the balance of \(CmsBookingQuote.money(totals.balanceMinor, quote.currency)) taken from the same card on \(CmsBookingQuote.day(quote.balanceDueOn!))."
                     : "Paid in full now.")
                    .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private func rewardsPanel(_ quote: CmsBookingQuote) -> some View {
        if let rewards = quote.rewards {
            if rewards.maxPointsUsable > 0 && stage == .choose {
                let presets = Self.pointPresets(minPoints: rewards.minPoints, maxPoints: rewards.maxPointsUsable)
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { usePoints },
                        set: { on in
                            usePoints = on
                            if on && pointsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                pointsText = "\(rewards.maxPointsUsable)"
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use reward points")
                                .cmsSiteFont("body1", 15, weight: 600)
                                .foregroundStyle(runtime.theme.textPrimary)
                            Text("You have \(CmsBookingWording.count(rewards.availablePoints)) points — use up to \(CmsBookingWording.count(rewards.maxPointsUsable)) (\(CmsBookingQuote.money(rewards.maxDiscountMinor, quote.currency)) off) on this stay.")
                                .cmsSiteFont("caption", 13, relativeTo: .footnote)
                                .foregroundStyle(.ripul(.textSecondary))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(runtime.theme.primary)
                    .accessibilityIdentifier("Cms.availabilityCheckout.usePointsToggle")

                    if usePoints {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                TextField("Points to use", text: Binding(
                                    get: { pointsText },
                                    set: { raw in pointsText = raw.filter(\.isNumber) }
                                ))
                                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                                .keyboardType(.numberPad)
                                .monospacedDigit()
                                .frame(maxWidth: 150)
                                .accessibilityIdentifier("Cms.availabilityCheckout.pointsInput")

                                Spacer(minLength: 4)

                                ForEach(presets, id: \.label) { preset in
                                    let active = appliedPoints == preset.points
                                    Button {
                                        pointsText = "\(preset.points)"
                                    } label: {
                                        Text(preset.label)
                                            .cmsSiteFont("caption", 13, relativeTo: .footnote, weight: 600)
                                            .foregroundStyle(active ? runtime.theme.primaryContrast : runtime.theme.primary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(active ? runtime.theme.primary : runtime.theme.primary.opacity(0.1))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("Cms.availabilityCheckout.pointsPreset.\(preset.label)")
                                }
                            }

                            if rewards.maxPointsUsable > rewards.minPoints {
                                Slider(
                                    value: Binding(
                                        get: {
                                            Double(min(rewards.maxPointsUsable, max(rewards.minPoints, parsedPoints ?? rewards.minPoints)))
                                        },
                                        set: { val in
                                            pointsText = "\(Int(val.rounded()))"
                                        }
                                    ),
                                    in: Double(rewards.minPoints)...Double(rewards.maxPointsUsable),
                                    step: 1
                                )
                                .tint(runtime.theme.primary)
                                .accessibilityLabel("Reward points to use")
                                .accessibilityIdentifier("Cms.availabilityCheckout.pointsSlider")
                            }

                            if let validationError = pointsValidationError {
                                Text(validationError)
                                    .cmsSiteFont("caption", 13, relativeTo: .footnote)
                                    .foregroundStyle(.ripul(.warning))
                                    .accessibilityIdentifier("Cms.availabilityCheckout.pointsError")
                            } else {
                                let previewDiscount = rewards.discount(for: appliedPoints)
                                Text("\(CmsBookingQuote.money(previewDiscount, quote.currency)) off this stay (\(CmsBookingWording.count(rewards.minPoints))–\(CmsBookingWording.count(rewards.maxPointsUsable)) pts)")
                                    .cmsSiteFont("caption", 13, relativeTo: .footnote)
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: runtime.theme.cardCorner(12), style: .continuous)
                        .fill(Color.ripul(.surface))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: runtime.theme.cardCorner(12), style: .continuous)
                        .strokeBorder(mark.opacity(0.18), lineWidth: 1)
                )
                .padding(.bottom, 6)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("Cms.availabilityCheckout.rewards")
            } else if rewards.maxPointsUsable == 0, let reason = rewards.reason, !reason.isEmpty {
                let text = rewards.availablePoints > 0
                    ? "You have \(CmsBookingWording.count(rewards.availablePoints)) reward points. \(reason)"
                    : reason
                Text(text)
                    .cmsSiteFont("caption", 13, relativeTo: .footnote)
                    .foregroundStyle(.ripul(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }
        } else if !signedIn && quote.rewardsEnabled == true {
            Button(action: signIn) {
                Text("Have reward points? Sign in to use them on this stay.")
                    .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                    .foregroundStyle(runtime.theme.primary)
                    .underline()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)
            .accessibilityIdentifier("Cms.availabilityCheckout.rewardsSignInHint")
        }
    }

    private static func pointPresets(minPoints: Int, maxPoints: Int) -> [(label: String, points: Int)] {
        let raw: [(String, Int)] = [
            ("25%", Int((Double(maxPoints) * 0.25).rounded())),
            ("50%", Int((Double(maxPoints) * 0.5).rounded())),
            ("Max", maxPoints),
        ]
        var seen: Set<Int> = []
        var out: [(label: String, points: Int)] = []
        for (label, pts) in raw {
            guard pts >= minPoints, (label == "Max" || pts < maxPoints), !seen.contains(pts) else { continue }
            seen.insert(pts)
            out.append((label: label, points: pts))
        }
        return out
    }

    private func detailsForm(_ quote: CmsBookingQuote) -> some View {
        let ready = guest.isComplete(acceptedTerms: acceptedTerms) && !paying && pointsValidationError == nil
        let termsURL = CmsBookingQuote.safeExternalURL(quote.termsUrl)
        let dueNowMinor = quote.previewTotals(usingPoints: appliedPoints).dueNowMinor
        return VStack(alignment: .leading, spacing: 12) {
            TextField("First name", text: $guest.firstName)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .textContentType(.givenName)
                .textInputAutocapitalization(.words)
                .disabled(paying)
                .accessibilityIdentifier("Cms.availabilityCheckout.firstName")

            TextField("Last name", text: $guest.lastName)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .textContentType(.familyName)
                .textInputAutocapitalization(.words)
                .disabled(paying)
                .accessibilityIdentifier("Cms.availabilityCheckout.lastName")

            VStack(alignment: .leading, spacing: 4) {
                TextField("Email", text: $guest.email)
                    .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(paying || signedIn)
                    .accessibilityIdentifier("Cms.availabilityCheckout.email")
                if signedIn {
                    Text("The email you signed in with: the booking is kept under it.")
                        .cmsSiteFont("caption", 12, relativeTo: .footnote)
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }

            TextField("Phone", text: $guest.phone)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .disabled(paying)
                .accessibilityIdentifier("Cms.availabilityCheckout.phone")

            TextField("Anything we should know (optional)", text: $guest.notes, axis: .vertical)
                .lineLimit(2...5)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .disabled(paying)
                .accessibilityIdentifier("Cms.availabilityCheckout.notes")

            HStack(alignment: .center, spacing: 10) {
                Button {
                    acceptedTerms.toggle()
                } label: {
                    Image(systemName: acceptedTerms ? "checkmark.square.fill" : "square")
                        .font(.ripul(.title3))
                        .foregroundStyle(acceptedTerms ? runtime.theme.primary : Color.ripul(.textSecondary))
                }
                .buttonStyle(.plain)
                .disabled(paying)
                .accessibilityLabel("I accept the booking terms")
                .accessibilityAddTraits(acceptedTerms ? .isSelected : [])
                .accessibilityIdentifier("Cms.availabilityCheckout.terms")

                if let termsURL {
                    HStack(spacing: 0) {
                        Text("I accept the ")
                            .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                            .onTapGesture { if !paying { acceptedTerms.toggle() } }
                        Button {
                            safari.open(termsURL)
                        } label: {
                            Text("booking terms")
                                .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                                .underline()
                                .foregroundStyle(runtime.theme.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("Cms.availabilityCheckout.termsLink")
                        Text(".")
                            .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                    }
                } else {
                    Text("I accept the booking terms.")
                        .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                        .onTapGesture { if !paying { acceptedTerms.toggle() } }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)

            VStack(spacing: 8) {
                Button {
                    Task { await pay() }
                } label: {
                    HStack(spacing: 8) {
                        if paying { ProgressView().controlSize(.small).tint(runtime.theme.primaryContrast) }
                        Text(paying
                             ? (quote.unitNounPlural.map { "Holding your \($0)…" } ?? "Holding your booking…")
                             : "Pay \(CmsBookingQuote.money(dueNowMinor, quote.currency)) securely")
                            .cmsSiteFont("body1", 16, weight: 600)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(ready || paying ? runtime.theme.primaryContrast : Color.ripul(.textSecondary))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(runtime.theme.buttonShape)
                .controlSize(.large)
                .tint(runtime.theme.primary)
                .disabled(!ready)
                .accessibilityIdentifier("Cms.availabilityCheckout.pay")

                Button {
                    error = nil
                    withAnimation(.snappy) { stage = .choose }
                } label: {
                    Text("Back")
                        .cmsSiteFont("body2", 15, weight: 500)
                        .foregroundStyle(runtime.theme.primary)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(runtime.theme.buttonShape)
                .controlSize(.regular)
                .tint(runtime.theme.primary)
                .disabled(paying)
                .accessibilityIdentifier("Cms.availabilityCheckout.back")
            }
            .padding(.top, 2)

            Text("\(quote.unitNounPlural.map { "Your \($0) are" } ?? "Your dates are") held for 30 minutes while you pay with Stripe. If any is taken in the meantime, nothing is charged.")
                .cmsSiteFont("caption", 12, relativeTo: .footnote)
                .foregroundStyle(.ripul(.textSecondary))
        }
    }

    private func prefillReturningGuest() async {
        guard let email = signedInEmail else {
            profileFilled = false
            return
        }
        guest.email = email
        guard let client = runtime.bookings else { return }
        guard let profile = try? await client.guestProfile(), !Task.isCancelled else { return }
        if guest.firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let first = profile.firstName {
            guest.firstName = first
        }
        if guest.lastName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let last = profile.lastName {
            guest.lastName = last
        }
        if guest.phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let phone = profile.phone {
            guest.phone = phone
        }
        guest.email = email
        profileFilled = !(profile.firstName ?? "").isEmpty
    }

    private func requote() async {
        let request = chosen
        guard !request.isEmpty else {
            quote = nil
            if stage == .details { stage = .choose }
            return
        }
        quoting = true
        error = nil
        // The web waits 350 ms after the last change before asking.
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        do {
            let token = runtime.siteSignIn?.token()
            let q = try await CmsBookingQuote.fetch(site: site, arrival: arrival, departure: departure, units: request, token: token)
            guard !Task.isCancelled else { return }
            quote = q
            if let rewards = q.rewards, rewards.maxPointsUsable > 0 {
                if pointsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pointsText = "\(rewards.maxPointsUsable)"
                } else if let current = parsedPoints, current > rewards.maxPointsUsable {
                    pointsText = "\(rewards.maxPointsUsable)"
                }
            } else {
                usePoints = false
                pointsText = ""
            }
        } catch {
            guard !Task.isCancelled else { return }
            quote = nil
            self.error = error.localizedDescription
        }
        quoting = false
    }

    private func pay() async {
        let request = chosen
        guard !request.isEmpty, guest.isComplete(acceptedTerms: acceptedTerms), pointsValidationError == nil else { return }
        paying = true
        error = nil
        do {
            let token = runtime.siteSignIn?.token()
            let result = try await CmsBookingQuote.startCheckout(
                site: site,
                arrival: arrival,
                departure: departure,
                units: request,
                guest: guest,
                usePoints: appliedPoints > 0 ? appliedPoints : nil,
                token: token
            )
            guard let checkoutURL = CmsBookingQuote.safeExternalURL(result.url) else {
                error = "Payment link was not valid. Nothing has been charged."
                paying = false
                return
            }
            startOrderPolling(orderId: result.orderId, token: result.token, maxAttempts: 90)
            let opened = safari.open(checkoutURL) { [site] in
                // User dismissed Safari: do a focused final check in case Stripe just confirmed.
                Task { @MainActor in
                    await finishPollingAfterDismiss(site: site, orderId: result.orderId, token: result.token)
                }
            }
            if !opened {
                pollTask?.cancel()
                error = "Payment link could not be opened. Nothing has been charged."
                paying = false
            }
        } catch {
            self.error = error.localizedDescription
            paying = false
        }
    }

    private func startOrderPolling(orderId: String, token: String, maxAttempts: Int) {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            for _ in 0..<maxAttempts {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                if let order = try? await CmsBookingQuote.orderStatus(site: site, orderId: orderId, token: token) {
                    guard !Task.isCancelled else { return }
                    if order.isSettled {
                        onOrderUpdate(order)
                        paying = false
                        safari.dismiss()
                        return
                    }
                    if order.status == "paid" {
                        onOrderUpdate(order)
                    }
                }
            }
        }
    }

    private func finishPollingAfterDismiss(site: String, orderId: String, token: String) async {
        pollTask?.cancel()
        pollTask = nil
        for attempt in 0..<8 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            guard !Task.isCancelled else { return }
            guard let order = try? await CmsBookingQuote.orderStatus(site: site, orderId: orderId, token: token) else {
                break
            }
            onOrderUpdate(order)
            if order.isSettled || (order.status != "paid" && attempt >= 1) {
                break
            }
        }
        paying = false
    }
}

/// Native twin of `OrderBanner` (AvailabilityCheckout.tsx): shown above the
/// availability calendar when returning from Stripe Checkout.
struct CmsBookingOrderBanner: View {
    let order: CmsBookingOrderStatus
    var onClose: () -> Void

    var body: some View {
        let names = order.stays.map(\.label).joined(separator: " and ")
        let dates = "\(CmsBookingQuote.day(order.arrival)) to \(CmsBookingQuote.day(order.departure))"
        if order.isConfirmed {
            let verb = order.stays.count > 1 ? "are" : "is"
            let pointsNote: String = {
                guard let pts = order.pointsUsed, pts > 0 else { return "" }
                return " (after \(CmsBookingWording.count(pts)) reward points for \(CmsBookingQuote.money(order.pointsDiscountMinor ?? 0, order.currency)) off)"
            }()
            let balance = order.balanceMinor > 0 && order.balanceDueOn != nil
                ? ", and the balance of \(CmsBookingQuote.money(order.balanceMinor, order.currency)) will be taken on \(CmsBookingQuote.day(order.balanceDueOn!))"
                : ""
            CmsBookingNotice(
                kind: .success,
                title: "Thank you, \(order.guestFirstName).",
                lines: ["\(names) \(verb) booked for \(dates). You paid \(CmsBookingQuote.money(order.paidNowMinor, order.currency))\(pointsNote)\(balance). A receipt is on its way to \(order.guestEmail)."],
                onClose: onClose
            )
            .cmsInspectorID("Cms.availabilityCalendar.orderBanner")
        } else if order.status == "paid" || order.status == "awaiting_payment" {
            CmsBookingNotice(
                kind: .info,
                title: "Payment received, confirming \(names) for \(dates)…",
                onClose: onClose
            )
            .cmsInspectorID("Cms.availabilityCalendar.orderBanner")
        } else if order.status == "refunded" {
            CmsBookingNotice(
                kind: .warning,
                title: "Your payment arrived after the hold ran out, so it has been refunded in full. Please choose your dates again.",
                onClose: onClose
            )
            .cmsInspectorID("Cms.availabilityCalendar.orderBanner")
        } else {
            let suffix = order.status == "released" ? " and the dates are available again" : ""
            CmsBookingNotice(
                kind: .info,
                title: "Payment was not completed, so nothing has been charged\(suffix).",
                onClose: onClose
            )
            .cmsInspectorID("Cms.availabilityCalendar.orderBanner")
        }
    }
}

/// The web's ReturningGuest (AvailabilityCheckout.tsx), on a site that signs in
/// by an emailed code: signed out, "Booked with us before? Sign in and we will
/// fill in your details", opening the app's sign-in sheet (the chosen stay is
/// kept); signed in, who they are and "Not you?".
private struct CmsReturningGuest: View {
    @ObservedObject var signIn: CmsSiteSignIn
    var filled: Bool = false
    let open: () -> Void
    @EnvironmentObject private var runtime: CmsRuntime

    var body: some View {
        Group {
            if let email = signIn.email {
                let note = filled ? " Your details are filled in from your last booking. " : " "
                Text(Self.line("Signed in as \(email).\(note)", lead: runtime.theme.textSecondary, link: "Not you?", linkColour: runtime.theme.primary))
                    .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                    .onTapGesture { Task { await signIn.signOut() } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Signed in as \(email)")
                    .accessibilityAction(named: "Not you? Sign out") { Task { await signIn.signOut() } }
            } else {
                Text(Self.line("Booked with us before? ", lead: runtime.theme.textPrimary,
                               link: "Sign in and we will fill in your details", linkColour: runtime.theme.primary))
                    .cmsSiteFont("body2", 14, relativeTo: .subheadline)
                    .onTapGesture(perform: open)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Booked with us before? Sign in and we will fill in your details")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsInspectorID("Cms.availabilityCalendar.returning")
    }

    /// Words, then a link in the site's primary, underlined (MUI's Link).
    private static func line(_ words: String, lead: Color, link: String, linkColour: Color) -> AttributedString {
        var first = AttributedString(words)
        first.foregroundColor = lead
        var second = AttributedString(link)
        second.foregroundColor = linkColour
        second.underlineStyle = .single
        return first + second
    }
}
#endif
