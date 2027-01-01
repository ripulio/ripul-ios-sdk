#if os(iOS)
import SwiftUI
import UIKit

/// Native SwiftUI twin of `BookingHubPanel` (BookingHubPanel.tsx):
/// Shown inline inside a `CmsGuestBookingCard` on My bookings when the site enables
/// the shared Booking Hub (`bookingHub: true`).
///
/// - Lead guests invite party members by email or native iOS `ShareLink` (WhatsApp/iMessage),
///   split equally or with custom shares against the unpaid balance (D1), and toggle group
///   payment visibility (D2).
/// - Invited guests see the party (respecting D2), pay their remaining share via Apple Pay /
///   Stripe Checkout in `SFSafariViewController`, and optionally spend their own loyalty points
///   within the stay-wide cap (D5).
struct CmsBookingHubPanel: View {
    let orderId: String
    var onChanged: () -> Void = {}

    @EnvironmentObject private var runtime: CmsRuntime
    @StateObject private var safari = CmsSafariCheckoutPresenter()
    @State private var hub: CmsBookingHub?
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?

    // Lead invite form
    @State private var inviteName = ""
    @State private var inviteEmail = ""
    @State private var invitePounds = ""
    @State private var shareLinks: [String: URL] = [:]
    @State private var groupLinkURL: URL?

    // Lead inline share editor
    @State private var editingMemberId: String?
    @State private var editPounds = ""

    // Invited guest D5 points spending
    @State private var usePoints = false
    @State private var pointsText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            if loading && hub == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else if let hub {
                header(hub)
                if let notice {
                    CmsBookingNotice(kind: .success, title: notice, onClose: { self.notice = nil })
                }
                if let error {
                    CmsBookingNotice(kind: .warning, title: error, onClose: { self.error = nil })
                }
                membersList(hub)
                if !hub.isLead, let rem = hub.myRemainingMinor, rem > 0 {
                    memberPaySection(hub, remainingMinor: rem)
                }
                if hub.isLead {
                    leadControls(hub)
                }
            } else if let error {
                CmsBookingNotice(kind: .error, title: error)
            }
        }
        .task(id: orderId) { await load() }
    }

    @ViewBuilder
    private func header(_ hub: CmsBookingHub) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Booking Hub · Party (\(hub.members.count))")
                .font(runtime.theme.words(.subheadline, weight: .semibold))
                .foregroundStyle(runtime.theme.textPrimary)
            Spacer(minLength: 4)
            if hub.isLead {
                if let url = groupLinkURL {
                    ShareLink(item: url) {
                        Label("Share link", systemImage: "square.and.arrow.up")
                            .font(runtime.theme.words(.caption, weight: .semibold))
                    }
                    .ripulEvenButtons()
                    .buttonStyle(.bordered)
                    .buttonBorderShape(runtime.theme.buttonShape)
                    .controlSize(.small)
                    .tint(runtime.theme.primary)
                } else {
                    Button("Group link") {
                        Task { await generateGroupLink() }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(runtime.theme.buttonShape)
                    .controlSize(.small)
                    .tint(runtime.theme.primary)
                    .disabled(busy)
                }
            }
        }
    }

    @ViewBuilder
    private func membersList(_ hub: CmsBookingHub) -> some View {
        let money = { CmsBookingWording.money($0, hub.currency) }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(hub.members) { m in
                let isEditing = editingMemberId == m.id
                let tag: (String, CmsBookingWording.Tone) = {
                    if m.role == "lead" { return ("Lead", .neutral) }
                    if (m.shareMinor ?? 0) > 0 && (m.remainingMinor ?? 0) == 0 { return ("Paid", .success) }
                    return m.status == "joined" ? ("Joined", .info) : ("Invited", .neutral)
                }()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(m.name)\(m.role == "lead" ? " (Lead)" : m.isMe == true ? " (You)" : "")")
                                .font(runtime.theme.words(.subheadline, weight: .semibold))
                                .foregroundStyle(runtime.theme.textPrimary)
                            if let email = m.email, !email.isEmpty {
                                Text(email)
                                    .font(runtime.theme.words(.caption))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        Spacer(minLength: 4)
                        CmsBookingTag(label: tag.0, tone: tag.1, outlined: true)
                        if let share = m.shareMinor {
                            Text(share > 0 || m.role == "lead" ? money(share) : "No split")
                                .font(runtime.theme.words(.subheadline, weight: .semibold))
                                .monospacedDigit()
                        }
                    }

                    if let share = m.shareMinor, share > 0, let paid = m.paidMinor, paid > 0 {
                        let ptsNote = (m.pointsUsed ?? 0) > 0 ? " (incl. \(CmsBookingWording.count(m.pointsUsed!)) pts)" : ""
                        let remNote = (m.remainingMinor ?? 0) > 0 ? " · Remaining \(money(m.remainingMinor!))" : " · Settled"
                        Text("Paid \(money(paid))\(ptsNote)\(remNote)")
                            .font(runtime.theme.words(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .monospacedDigit()
                    }

                    if hub.isLead && m.role == "guest" {
                        if isEditing {
                            HStack(spacing: 8) {
                                TextField("Share (\(hub.currency.uppercased()))", text: $editPounds)
                                    .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                                    .keyboardType(.decimalPad)
                                    .frame(maxWidth: 120)
                                Button("Save") {
                                    Task { await saveEditedShare(memberId: m.id) }
                                }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(runtime.theme.buttonShape)
                                .controlSize(.small)
                                .tint(runtime.theme.primary)
                                .disabled(busy)
                                Button("Cancel") { editingMemberId = nil }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        } else {
                            HStack(spacing: 12) {
                                Button("Edit share") {
                                    editingMemberId = m.id
                                    let pounds = Double(m.shareMinor ?? 0) / 100.0
                                    editPounds = pounds.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(pounds))" : String(format: "%.2f", pounds)
                                }
                                .font(runtime.theme.words(.caption, weight: .semibold))
                                .foregroundStyle(runtime.theme.primary)

                                if let url = shareLinks[m.id] ?? m.inviteUrl.flatMap(URL.init(string:)) {
                                    ShareLink(item: url) {
                                        Text("Share link")
                                            .font(runtime.theme.words(.caption, weight: .semibold))
                                            .foregroundStyle(runtime.theme.primary)
                                    }
                                } else {
                                    Button("Get link") {
                                        Task { await refreshMemberLink(member: m) }
                                    }
                                    .font(runtime.theme.words(.caption, weight: .semibold))
                                    .foregroundStyle(runtime.theme.primary)
                                }

                                if let email = m.email, !email.isEmpty {
                                    Button("Resend") {
                                        Task { await resendEmail(member: m) }
                                    }
                                    .font(runtime.theme.words(.caption, weight: .semibold))
                                    .foregroundStyle(runtime.theme.primary)
                                }

                                if (m.paidMinor ?? 0) == 0 {
                                    Spacer(minLength: 4)
                                    Button("Remove", role: .destructive) {
                                        Task { await removeMember(memberId: m.id) }
                                    }
                                    .font(runtime.theme.words(.caption, weight: .semibold))
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: runtime.theme.cardCorner(12), style: .continuous)
                        .fill(Color.ripul(.surface))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: runtime.theme.cardCorner(12), style: .continuous)
                        .strokeBorder(runtime.theme.textSecondary.opacity(0.18), lineWidth: 1)
                )
            }
        }
    }

    @ViewBuilder
    private func memberPaySection(_ hub: CmsBookingHub, remainingMinor: Int) -> some View {
        let money = { CmsBookingWording.money($0, hub.currency) }
        let rewards = hub.rewards
        let parsedPts: Int? = {
            let t = pointsText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.allSatisfy(\.isNumber) else { return nil }
            return Int(t)
        }()
        let ptsError: String? = {
            guard usePoints, let r = rewards, r.maxPointsUsable > 0 else { return nil }
            guard let p = parsedPts, p >= r.minPoints else { return "Enter at least \(CmsBookingWording.count(r.minPoints)) points." }
            if p > r.maxPointsUsable { return "Up to \(CmsBookingWording.count(r.maxPointsUsable)) points can be used on this share." }
            return nil
        }()
        let appliedPts = (usePoints && ptsError == nil) ? (parsedPts ?? 0) : 0
        let discountMinor = appliedPts > 0 ? (rewards?.discount(for: appliedPts) ?? 0) : 0
        let cashDue = max(0, remainingMinor - discountMinor)
        let invalidCashGap = cashDue > 0 && cashDue < 50

        VStack(alignment: .leading, spacing: 10) {
            Text("Your remaining share: \(money(remainingMinor))\(hub.balanceDueOn.map { " · due before \(CmsBookingWording.day($0))" } ?? "")")
                .font(runtime.theme.words(.subheadline, weight: .semibold))
                .monospacedDigit()

            if let r = rewards, r.maxPointsUsable > 0 {
                let presets = Self.pointPresets(minPoints: r.minPoints, maxPoints: r.maxPointsUsable)
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { usePoints },
                        set: { on in
                            usePoints = on
                            if on && pointsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                pointsText = "\(r.maxPointsUsable)"
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use your reward points")
                                .font(runtime.theme.words(.subheadline, weight: .semibold))
                            Text("You have \(CmsBookingWording.count(r.availablePoints)) pts — use up to \(CmsBookingWording.count(r.maxPointsUsable)) (\(money(r.maxDiscountMinor)) off).")
                                .font(runtime.theme.words(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(runtime.theme.primary)

                    if usePoints {
                        HStack(spacing: 8) {
                            TextField("Points", text: Binding(
                                get: { pointsText },
                                set: { pointsText = $0.filter(\.isNumber) }
                            ))
                            .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                            .keyboardType(.numberPad)
                            .monospacedDigit()
                            .frame(maxWidth: 130)

                            Spacer(minLength: 4)

                            ForEach(presets, id: \.label) { preset in
                                let active = appliedPts == preset.points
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
                            }
                        }

                        if r.maxPointsUsable > r.minPoints {
                            Slider(
                                value: Binding(
                                    get: { Double(min(r.maxPointsUsable, max(r.minPoints, parsedPts ?? r.minPoints))) },
                                    set: { pointsText = "\(Int($0.rounded()))" }
                                ),
                                in: Double(r.minPoints)...Double(r.maxPointsUsable),
                                step: 1
                            )
                            .tint(runtime.theme.primary)
                        }

                        if let err = ptsError {
                            Text(err).font(runtime.theme.words(.caption)).foregroundStyle(.ripul(.warning))
                        } else if invalidCashGap {
                            Text("Leave either \(money(0)) or at least \(money(50)) to pay by card.")
                                .font(runtime.theme.words(.caption))
                                .foregroundStyle(.ripul(.warning))
                        } else {
                            Text("\(money(discountMinor)) off (\(CmsBookingWording.count(r.minPoints))–\(CmsBookingWording.count(r.maxPointsUsable)) pts)")
                                .font(runtime.theme.words(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .monospacedDigit()
                        }
                    }
                }
            } else if let reason = rewards?.reason, !reason.isEmpty {
                Text(reason)
                    .font(runtime.theme.words(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }

            let canPay = !busy && ptsError == nil && !invalidCashGap
            Button {
                Task { await payShare(usePoints: appliedPts) }
            } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().controlSize(.small).tint(runtime.theme.primaryContrast) }
                    Text(cashDue == 0 && appliedPts > 0
                         ? "Settle share with \(CmsBookingWording.count(appliedPts)) points"
                         : "Pay \(money(cashDue)) securely")
                        .font(runtime.theme.words(.subheadline, weight: .semibold))
                }
                .foregroundStyle(canPay || busy ? runtime.theme.primaryContrast : Color.ripul(.textSecondary))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(runtime.theme.buttonShape)
            .controlSize(.large)
            .tint(runtime.theme.primary)
            .disabled(!canPay)
            .accessibilityIdentifier("Cms.bookingHub.payShare")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: runtime.theme.cardCorner(12), style: .continuous)
                .fill(Color.ripul(.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: runtime.theme.cardCorner(12), style: .continuous)
                .strokeBorder(runtime.theme.primary.opacity(0.25), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func leadControls(_ hub: CmsBookingHub) -> some View {
        let money = { CmsBookingWording.money($0, hub.currency) }
        let assignable = hub.assignableBalanceMinor ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(alignment: .center) {
                Text("Invite a guest")
                    .font(runtime.theme.words(.subheadline, weight: .semibold))
                Spacer(minLength: 4)
                if hub.members.count > 1 && (hub.balanceMinor ?? 0) > 0 {
                    Button("Split equally") {
                        Task { await applyEqualSplit() }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(runtime.theme.buttonShape)
                    .controlSize(.small)
                    .tint(runtime.theme.primary)
                    .disabled(busy)
                    .accessibilityIdentifier("Cms.bookingHub.equalSplit")
                }
            }
            Text(assignable > 0
                 ? "Up to \(money(assignable)) of the unpaid balance can be assigned."
                 : "Unpaid balance is fully assigned.")
                .font(runtime.theme.words(.caption))
                .foregroundStyle(.ripul(.textSecondary))

            TextField("Guest name", text: $inviteName)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .textInputAutocapitalization(.words)
                .disabled(busy)
                .accessibilityIdentifier("Cms.bookingHub.inviteName")

            TextField("Email (optional — leave blank for share link)", text: $inviteEmail)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(busy)
                .accessibilityIdentifier("Cms.bookingHub.inviteEmail")

            TextField("Share in \(hub.currency.uppercased()) (optional, e.g. 250)", text: $invitePounds)
                .modifier(CmsSiteFieldStyle(theme: runtime.theme))
                .keyboardType(.decimalPad)
                .disabled(busy)
                .accessibilityIdentifier("Cms.bookingHub.inviteShare")

            let canInvite = !busy && !inviteName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button {
                Task { await inviteGuest() }
            } label: {
                Text(inviteEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Create share link" : "Invite guest")
                    .font(runtime.theme.words(.subheadline, weight: .semibold))
                    .foregroundStyle(canInvite ? runtime.theme.primaryContrast : Color.ripul(.textSecondary))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(runtime.theme.buttonShape)
            .controlSize(.regular)
            .tint(runtime.theme.primary)
            .disabled(!canInvite)
            .accessibilityIdentifier("Cms.bookingHub.inviteSubmit")

            Toggle(isOn: Binding(
                get: { hub.showGroupTotals },
                set: { val in Task { await setGroupVisibility(val) } }
            )) {
                Text("Show full booking total & everyone’s shares to invited guests")
                    .font(runtime.theme.words(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            .tint(runtime.theme.primary)
            .disabled(busy)
            .accessibilityIdentifier("Cms.bookingHub.privacyToggle")
        }
    }

    // MARK: - Actions

    private func load() async {
        guard let client = runtime.bookings else { return }
        loading = true
        error = nil
        do {
            let loaded = try await client.bookingHub(orderId: orderId)
            hub = loaded
            if let r = loaded.rewards, r.maxPointsUsable > 0, pointsText.isEmpty {
                pointsText = "\(r.maxPointsUsable)"
            }
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "The Booking Hub could not be loaded."
        }
        loading = false
    }

    private func generateGroupLink() async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil; notice = nil
        do {
            let updated = try await client.updateBookingHubSettings(orderId: orderId, generateGroupLink: true)
            hub = updated
            if let raw = updated.groupInviteUrl, let url = URL(string: raw) {
                groupLinkURL = url
                UIPasteboard.general.string = raw
                notice = "Group invite link copied — tap Share link to send via WhatsApp or Messages."
            }
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not create group link."
        }
        busy = false
    }

    private func setGroupVisibility(_ show: Bool) async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil
        do {
            hub = try await client.updateBookingHubSettings(orderId: orderId, showGroupTotals: show)
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not update privacy setting."
        }
        busy = false
    }

    private func applyEqualSplit() async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil; notice = nil
        do {
            hub = try await client.applyBookingHubEqualSplit(orderId: orderId)
            notice = "Split equally across the party (your deposit is credited toward your share)."
            onChanged()
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not split equally."
        }
        busy = false
    }

    private func inviteGuest() async {
        guard let client = runtime.bookings else { return }
        let name = inviteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = inviteEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let shareMinor = Int(((Double(invitePounds) ?? 0) * 100.0).rounded())
        busy = true; error = nil; notice = nil
        do {
            let res = try await client.inviteBookingHubMember(
                orderId: orderId,
                name: name,
                email: email.isEmpty ? nil : email,
                shareMinor: max(0, shareMinor),
                sendEmail: !email.isEmpty
            )
            hub = res.hub
            if let memberId = res.memberId, let raw = res.inviteUrl, let url = URL(string: raw) {
                shareLinks[memberId] = url
                UIPasteboard.general.string = raw
                notice = email.isEmpty
                    ? "Share link copied for \(name) — tap Share link on their row to send."
                    : "Invited \(name) by email and copied their link."
            } else {
                notice = "Invited \(name)."
            }
            inviteName = ""
            inviteEmail = ""
            invitePounds = ""
            onChanged()
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not invite guest."
        }
        busy = false
    }

    private func saveEditedShare(memberId: String) async {
        guard let client = runtime.bookings else { return }
        let shareMinor = Int(((Double(editPounds) ?? 0) * 100.0).rounded())
        busy = true; error = nil
        do {
            let res = try await client.updateBookingHubMember(orderId: orderId, memberId: memberId, shareMinor: max(0, shareMinor))
            hub = res.hub
            editingMemberId = nil
            onChanged()
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not update share."
        }
        busy = false
    }

    private func refreshMemberLink(member: CmsBookingHubMember) async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil; notice = nil
        do {
            let res = try await client.updateBookingHubMember(orderId: orderId, memberId: member.id, refreshLink: true)
            hub = res.hub
            if let raw = res.inviteUrl, let url = URL(string: raw) {
                shareLinks[member.id] = url
                UIPasteboard.general.string = raw
                notice = "Link copied for \(member.name) — tap Share link to send."
            }
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not create link."
        }
        busy = false
    }

    private func resendEmail(member: CmsBookingHubMember) async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil; notice = nil
        do {
            let res = try await client.updateBookingHubMember(orderId: orderId, memberId: member.id, resendEmail: true)
            hub = res.hub
            if let raw = res.inviteUrl, let url = URL(string: raw) {
                shareLinks[member.id] = url
            }
            notice = "Resent invite email to \(member.email ?? member.name)."
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not resend email."
        }
        busy = false
    }

    private func removeMember(memberId: String) async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil
        do {
            hub = try await client.removeBookingHubMember(orderId: orderId, memberId: memberId)
            onChanged()
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Could not remove guest."
        }
        busy = false
    }

    private func payShare(usePoints: Int) async {
        guard let client = runtime.bookings else { return }
        busy = true; error = nil; notice = nil
        do {
            let res = try await client.startBookingHubSplitPayment(orderId: orderId, usePoints: usePoints > 0 ? usePoints : nil)
            if res.status == "paid" {
                notice = "Your share is settled with reward points — thank you!"
                await load()
                onChanged()
                busy = false
                return
            }
            guard let url = CmsBookingQuote.safeExternalURL(res.url) else {
                error = "Payment link was invalid."
                busy = false
                return
            }
            let opened = safari.open(url) {
                Task { @MainActor in
                    await load()
                    onChanged()
                    busy = false
                }
            }
            if !opened {
                error = "Payment link could not be opened."
                busy = false
            }
        } catch {
            self.error = (error as? CmsBookingsError)?.errorDescription ?? "Payment could not be started."
            busy = false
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
}
#endif
