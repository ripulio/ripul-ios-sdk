import Foundation

// A booking site's own routes (packages/api/src/cmsBookings/handlers.ts), for
// the native twins of `availabilityCalendar` checkout, `guestBookings`,
// `websiteBookings` and `extraNights`.
// Guest and staff routes carry the site's emailed-code session (`CmsSiteSignIn`);
// quote, checkout and order status are public booking routes.
//
//   POST quote · POST checkout · GET orders/<bko_…>?t=<token>
//   GET  guest/profile · guest/bookings · guest/points · guest/add-ons?order=<id>
//   POST guest/add-ons {orderId, items}
//   GET  staff/bookings (every channel) · staff/nights (offer candidates)
//   POST staff/orders/<bko_…>/cancel {refund} · staff/orders/<bko_…>/keep
//   POST staff/bookings/<Lodgify id>/cancel · staff/nights {orderIds, levers, preview}

// MARK: - Booking Checkout (Public)

/// Guest details entered for a direct booking checkout (AvailabilityCheckout.tsx).
public struct CmsBookingGuestDetails: Codable, Equatable, Sendable {
    public var firstName: String
    public var lastName: String
    public var email: String
    public var phone: String
    public var notes: String

    public init(firstName: String = "", lastName: String = "", email: String = "", phone: String = "", notes: String = "") {
        self.firstName = firstName
        self.lastName = lastName
        self.email = email
        self.phone = phone
        self.notes = notes
    }

    /// True when required fields are filled, email is well-formed, and booking terms are accepted.
    public func isComplete(acceptedTerms: Bool) -> Bool {
        acceptedTerms
            && !firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !lastName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && CmsSiteSignInRules.isEmail(email)
            && !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Trimmed copy for the checkout request payload (`notes` omitted when empty).
    func requestPayload() -> [String: String] {
        var out: [String: String] = [
            "firstName": firstName.trimmingCharacters(in: .whitespacesAndNewlines),
            "lastName": lastName.trimmingCharacters(in: .whitespacesAndNewlines),
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "phone": phone.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty { out["notes"] = trimmedNotes }
        return out
    }
}

/// Result of `POST /v1/cms-bookings/<site>/checkout`.
public struct CmsBookingCheckoutResult: Codable, Equatable, Sendable {
    public var orderId: String
    public var token: String
    public var url: String
}

/// Result of `GET /v1/cms-bookings/<site>/orders/<orderId>?t=<token>`.
public struct CmsBookingOrderStatus: Codable, Equatable, Sendable {
    public struct Stay: Codable, Equatable, Sendable {
        public var key: String?
        public var label: String
        public var totalMinor: Int?
    }

    public var orderId: String
    public var status: String
    public var arrival: String
    public var departure: String
    public var stays: [Stay]
    public var currency: String
    public var totalMinor: Int
    public var paidNowMinor: Int
    public var balanceMinor: Int
    public var balanceDueOn: String?
    public var pointsUsed: Int?
    public var pointsDiscountMinor: Int?
    public var guestFirstName: String
    public var guestEmail: String

    /// True once Stripe and the booking system have reached a terminal state.
    public var isSettled: Bool {
        status == "confirmed" || status == "balance_paid" || status == "refunded" || status == "released" || status == "failed"
    }

    /// True when the stay is confirmed and booked.
    public var isConfirmed: Bool {
        status == "confirmed" || status == "balance_paid"
    }
}

/// The site's price and checkout endpoints for a stay (`packages/shared-types/src/cmsBookings.ts`).
public struct CmsBookingQuote: Decodable, Equatable, Sendable {
    public struct Stay: Codable, Equatable, Sendable {
        public var key: String
        public var adults: Int
        public var children: Int

        public init(key: String, adults: Int, children: Int) {
            self.key = key
            self.adults = adults
            self.children = children
        }
    }

    public struct Priced: Decodable, Equatable, Sendable {
        public var key: String
        public var label: String?
        public var available: Bool
        public var totalMinor: Int?
        public var reason: String?
    }

    public struct RewardBucket: Decodable, Equatable, Sendable {
        public var maxPoints: Int
        public var pencePerPoint: Double

        public init(maxPoints: Int, pencePerPoint: Double) {
            self.maxPoints = maxPoints
            self.pencePerPoint = pencePerPoint
        }
    }

    public struct Rewards: Decodable, Equatable, Sendable {
        public var availablePoints: Int
        public var minPoints: Int
        public var maxPointsUsable: Int
        public var maxDiscountMinor: Int
        public var appliedPoints: Int
        public var discountMinor: Int
        public var buckets: [RewardBucket]
        public var reason: String?

        public init(
            availablePoints: Int,
            minPoints: Int,
            maxPointsUsable: Int,
            maxDiscountMinor: Int,
            appliedPoints: Int = 0,
            discountMinor: Int = 0,
            buckets: [RewardBucket] = [],
            reason: String? = nil
        ) {
            self.availablePoints = availablePoints
            self.minPoints = minPoints
            self.maxPointsUsable = maxPointsUsable
            self.maxDiscountMinor = maxDiscountMinor
            self.appliedPoints = appliedPoints
            self.discountMinor = discountMinor
            self.buckets = buckets
            self.reason = reason
        }

        /// Instant client preview of the cash discount (minor units) for a chosen point amount,
        /// mirroring the server's highest-value-first `discountForPoints`.
        public func discount(for points: Int) -> Int {
            guard points > 0 else { return 0 }
            var remaining = points
            var total = 0
            for bucket in buckets where remaining > 0 {
                let take = min(remaining, bucket.maxPoints)
                total += Int(floor(Double(take) * bucket.pencePerPoint))
                remaining -= take
            }
            return min(total, maxDiscountMinor)
        }
    }

    public struct PreviewTotals: Equatable, Sendable {
        public var grossMinor: Int
        public var discountMinor: Int
        public var totalMinor: Int
        public var dueNowMinor: Int
        public var balanceMinor: Int
    }

    public var currency: String
    public var stays: [Priced]
    public var available: Bool
    public var grossTotalMinor: Int?
    public var totalMinor: Int
    public var dueNowMinor: Int
    public var balanceMinor: Int
    public var balanceDueOn: String?
    public var depositPercent: Int?
    public var rewardsEnabled: Bool?
    public var rewards: Rewards?
    public var termsUrl: String?
    public var unitNounPlural: String?

    /// Live preview totals when the guest selects a custom number of points (0 = no points used).
    public func previewTotals(usingPoints points: Int) -> PreviewTotals {
        let gross = grossTotalMinor ?? totalMinor
        let discount = (points > 0 ? rewards?.discount(for: points) : 0) ?? 0
        let net = max(0, gross - discount)
        if balanceDueOn != nil {
            let pct = depositPercent ?? 20
            let dueNow = Int((Double(net * pct) / 100.0).rounded())
            return PreviewTotals(grossMinor: gross, discountMinor: discount, totalMinor: net, dueNowMinor: dueNow, balanceMinor: max(0, net - dueNow))
        }
        return PreviewTotals(grossMinor: gross, discountMinor: discount, totalMinor: net, dueNowMinor: net, balanceMinor: 0)
    }

    public struct Refusal: LocalizedError, Equatable {
        public let errorDescription: String?
        public init(errorDescription: String?) { self.errorDescription = errorDescription }
    }

    private static func encodeSite(_ site: String) -> String {
        site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? site
    }

    public nonisolated static func fetch(
        site: String,
        arrival: String,
        departure: String,
        units: [Stay],
        token: String? = nil,
        baseUrl: String = RipulDomain.llmProxyURL,
        send: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async throws -> CmsBookingQuote {
        guard let url = URL(string: "\(baseUrl)/v1/cms-bookings/\(encodeSite(site))/quote") else {
            throw Refusal(errorDescription: "Something went wrong.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        struct Body: Encodable { var arrival: String; var departure: String; var units: [Stay] }
        // main-thread-ok: nonisolated async booking API call (tiny quote payload)
        request.httpBody = try JSONEncoder().encode(Body(arrival: arrival, departure: departure, units: units))
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            struct Failure: Decodable { var error: String? }
            // main-thread-ok: nonisolated async booking API error decode
            let words = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw Refusal(errorDescription: words ?? "Something went wrong. Nothing has been charged.")
        }
        // main-thread-ok: nonisolated async booking quote decode
        return try JSONDecoder().decode(CmsBookingQuote.self, from: data)
    }

    public nonisolated static func startCheckout(
        site: String,
        arrival: String,
        departure: String,
        units: [Stay],
        guest: CmsBookingGuestDetails,
        usePoints: Int? = nil,
        token: String? = nil,
        baseUrl: String = RipulDomain.llmProxyURL,
        send: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async throws -> CmsBookingCheckoutResult {
        guard let url = URL(string: "\(baseUrl)/v1/cms-bookings/\(encodeSite(site))/checkout") else {
            throw Refusal(errorDescription: "Payment could not be started. Nothing has been charged.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "arrival": arrival,
            "departure": departure,
            "units": units.map { ["key": $0.key, "adults": $0.adults, "children": $0.children] },
            "guest": guest.requestPayload(),
            "acceptTerms": true,
        ]
        if let usePoints, usePoints > 0 {
            body["usePoints"] = usePoints
        }
        // main-thread-ok: nonisolated async booking checkout encode (tiny payload)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Failure: Decodable { var error: String? }
            // main-thread-ok: nonisolated async booking checkout error decode
            let words = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw Refusal(errorDescription: words ?? "Payment could not be started. Nothing has been charged.")
        }
        // main-thread-ok: nonisolated async booking checkout decode
        return try JSONDecoder().decode(CmsBookingCheckoutResult.self, from: data)
    }

    public nonisolated static func orderStatus(
        site: String,
        orderId: String,
        token: String,
        baseUrl: String = RipulDomain.llmProxyURL,
        send: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async throws -> CmsBookingOrderStatus {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        let encOrder = orderId.addingPercentEncoding(withAllowedCharacters: allowed) ?? orderId
        let encToken = token.addingPercentEncoding(withAllowedCharacters: allowed) ?? token
        guard let url = URL(string: "\(baseUrl)/v1/cms-bookings/\(encodeSite(site))/orders/\(encOrder)?t=\(encToken)") else {
            throw Refusal(errorDescription: "Could not check your booking status.")
        }
        let (data, response) = try await send(URLRequest(url: url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Refusal(errorDescription: "Could not check your booking status.")
        }
        // main-thread-ok: nonisolated async booking order status decode
        return try JSONDecoder().decode(CmsBookingOrderStatus.self, from: data)
    }

    /// Minor units as money, as the web's `Intl.NumberFormat('en-GB', currency)`.
    public static func money(_ minor: Int, _ currency: String) -> String {
        CmsBookingWording.money(minor, currency)
    }

    /// "Thu 5 Nov 2026".
    public static func day(_ iso: String) -> String {
        guard let date = CmsAvailability.date(String(iso.prefix(10))) else { return iso }
        let f = DateFormatter(); f.calendar = CmsCalendar.current; f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "EEE d MMM yyyy"
        return f.string(from: date)
    }

    /// Validates an external payment or booking-terms link (http/https only).
    public static func safeExternalURL(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

// MARK: - Guest

public struct CmsGuestProfile: Codable, Equatable, Sendable {
    public var email: String
    public var firstName: String?
    public var lastName: String?
    public var phone: String?
}

public struct CmsGuestAddOnItem: Codable, Equatable, Sendable {
    public var id: String
    public var quantity: Int
    public var answer: String?

    public init(id: String, quantity: Int, answer: String? = nil) {
        self.id = id
        self.quantity = quantity
        self.answer = answer
    }
}

public struct CmsGuestAddOnCheckoutResult: Codable, Equatable, Sendable {
    public var addOnOrderId: String
    public var url: String
}

public struct CmsGuestBooking: Codable, Equatable, Identifiable, Sendable {
    public struct Stay: Codable, Equatable, Sendable {
        public var label: String
        public var adults: Int
        public var children: Int
        public var totalMinor: Int
    }
    public struct AddOnLine: Codable, Equatable, Sendable {
        public var name: String
        public var quantity: Int
        public var unitMinor: Int
        public var answer: String?
        public var addedBy: String?
    }
    public var id: String
    public var reference: String
    public var status: String
    public var arrival: String
    public var departure: String
    public var nights: Int
    public var stays: [Stay]
    public var currency: String
    public var totalMinor: Int
    public var paidMinor: Int
    public var balanceMinor: Int
    public var balanceDueOn: String?
    public var cancelledAt: String?
    public var refundedMinor: Int?
    public var addOns: [AddOnLine]
    public var addOnsOpen: Bool
    public var role: String?
    public var leadName: String?
    public var hubEnabled: Bool?
    public var memberCount: Int?
    public var showGroupTotals: Bool?
    public var myShareMinor: Int?
    public var myPaidMinor: Int?
    public var myRemainingMinor: Int?

    public var isCancelled: Bool { status == "cancelled" || status == "refunded" }
    public var isInvitedGuest: Bool { role == "guest" }
}

// MARK: - Booking Hub & Bill Split

public struct CmsBookingHubMember: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var role: String
    public var name: String
    public var email: String?
    public var status: String
    public var shareMinor: Int?
    public var paidMinor: Int?
    public var remainingMinor: Int?
    public var pointsUsed: Int?
    public var inviteUrl: String?
    public var isMe: Bool?
}

public struct CmsBookingHub: Decodable, Equatable, Sendable {
    public struct Stay: Decodable, Equatable, Sendable {
        public var label: String
        public var adults: Int
        public var children: Int
        public var totalMinor: Int?
    }

    public var orderId: String
    public var reference: String
    public var status: String
    public var arrival: String
    public var departure: String
    public var nights: Int
    public var stays: [Stay]
    public var currency: String
    public var role: String
    public var leadName: String
    public var showGroupTotals: Bool
    public var totalMinor: Int?
    public var paidMinor: Int?
    public var balanceMinor: Int?
    public var balanceDueOn: String?
    public var assignedSplitsMinor: Int?
    public var assignableBalanceMinor: Int?
    public var groupInviteUrl: String?
    public var members: [CmsBookingHubMember]
    public var myMemberId: String?
    public var myShareMinor: Int?
    public var myPaidMinor: Int?
    public var myRemainingMinor: Int?
    public var rewardsEnabled: Bool?
    public var rewards: CmsBookingQuote.Rewards?
    public var addOns: [CmsGuestBooking.AddOnLine]
    public var addOnsOpen: Bool

    public var isLead: Bool { role == "lead" }
}

public struct CmsBookingHubInviteResult: Decodable, Equatable, Sendable {
    public var hub: CmsBookingHub
    public var memberId: String?
    public var inviteUrl: String?
}

public struct CmsBookingHubPaymentResult: Decodable, Equatable, Sendable {
    public var paymentId: String
    public var status: String
    public var url: String?
}

public struct CmsGuestAddOn: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var description: String?
    public var category: String?
    public var priceMinor: Int
    public var maxQuantity: Int
    public var question: String?
    public var image: String?
    public var posted: Bool
    public var postageMinor: Int?
    public var orderBy: String?
    public var left: Int?
}

public struct CmsGuestPoints: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var kind: String
        public var points: Int
        public var startsOn: String?
        public var endsOn: String?
        public var cottage: String?
        public var on: String
        public var note: String?
    }
    public var enabled: Bool
    public var currency: String?
    public var points: Int?
    public var worthMinor: Int?
    public var bestWorthMinor: Int?
    public var bestBand: String?
    public var expiresOn: String?
    public var canSpend: Bool?
    public var entries: [Entry]?
}

/// The guest's three lists, as the web's `GuestBookingsRender` sorts them.
public struct CmsGuestBookingSections: Equatable {
    public var upcoming: [CmsGuestBooking]
    public var past: [CmsGuestBooking]
    public var cancelled: [CmsGuestBooking]

    /// `today` is the web's `new Date().toISOString().slice(0, 10)`.
    public init(_ bookings: [CmsGuestBooking], today: String) {
        let live = bookings.filter { !$0.isCancelled }
        upcoming = live.filter { $0.departure >= today }.sorted { $0.arrival < $1.arrival }
        past = live.filter { $0.departure < today }
        cancelled = bookings.filter(\.isCancelled)
    }
}

/// The add-ons picker's sums, as the server charges them: postage once for the
/// order, the highest of the posted add-ons chosen.
public struct CmsAddOnBasket: Equatable {
    public var postageMinor: Int
    public var posting: Bool
    public var totalMinor: Int
    /// The first add-on chosen whose question has no answer yet.
    public var unanswered: CmsGuestAddOn?

    public init(addOns: [CmsGuestAddOn], quantities: [String: Int], answers: [String: String]) {
        let chosen = addOns.filter { (quantities[$0.id] ?? 0) > 0 }
        postageMinor = max(0, chosen.filter(\.posted).map { $0.postageMinor ?? 0 }.max() ?? 0)
        posting = chosen.contains(where: \.posted)
        totalMinor = chosen.reduce(0) { $0 + $1.priceMinor * (quantities[$1.id] ?? 0) } + postageMinor
        unanswered = chosen.first { addOn in
            addOn.question != nil && (answers[addOn.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// `step`: one more or fewer, within 0 and the add-on's most.
    public static func step(_ quantity: Int, by: Int, max: Int) -> Int { Swift.min(max, Swift.max(0, quantity + by)) }
}

// MARK: - Staff

public struct CmsStaffOrder: Codable, Equatable, Identifiable, Sendable {
    public struct Guest: Codable, Equatable, Sendable {
        public var name: String
        public var email: String
        public var phone: String
        public var notes: String?
    }
    public struct Stay: Codable, Equatable, Sendable {
        public var label: String
        public var adults: Int
        public var children: Int
        public var totalMinor: Int
        public var bookingId: Int?
    }
    public struct Extra: Codable, Equatable, Sendable {
        public var name: String
        public var quantity: Int
        public var unitMinor: Int
        public var answer: String?
    }
    public struct Nights: Codable, Equatable, Sendable {
        public var nights: [String]
        public var paidMinor: Int
    }
    public struct Cancel: Codable, Equatable, Sendable {
        public var termsMinor: Int?
        public var fullMinor: Int
        public var daysToArrival: Int
        public var fullRefundUntilDays: Int?
    }
    public var id: String
    public var status: String
    public var state: String
    public var arrival: String
    public var departure: String
    public var currency: String
    public var guest: Guest
    public var stays: [Stay]
    public var totalMinor: Int
    public var paidMinor: Int
    public var balanceMinor: Int
    public var balanceDueOn: String?
    public var extras: [Extra]
    public var extraNights: [Nights]
    public var refundedMinor: Int?
    public var cancelledAt: String?
    public var problem: String?
    public var createdAt: String
    public var cancel: Cancel?

    /// The web's `ended`: cancelled, cancelling, or the stay is over.
    public func hasEnded(today: String) -> Bool {
        status == "cancelled" || status == "cancelling" || departure < today
    }

    /// The web's `reference`: the id without `bko_`, eight characters, upper case.
    public var reference: String { String(id.replacingOccurrences(of: "bko_", with: "", options: .anchored).prefix(8)).uppercased() }
}

public struct CmsLodgifyBooking: Codable, Equatable, Identifiable, Sendable {
    public struct Guest: Codable, Equatable, Sendable {
        public var name: String
        public var email: String
        public var phone: String
    }
    public struct Nights: Codable, Equatable, Sendable {
        public var nights: [String]
        public var paidMinor: Int
        public var linked: [Int]
    }
    /// What the website can do to it.
    public enum Action: Codable, Equatable, Sendable {
        /// Cancel to Lodgify's bin from here, refunding what the website sold for it.
        case cancel(refundMinor: Int)
        /// The guest paid Lodgify: only Lodgify's own cancel refunds that.
        case lodgify(paidMinor: Int, nightsMinor: Int)
        /// Booking.com or Airbnb, which own the booking and its money.
        case channel(String)

        private enum Keys: String, CodingKey { case kind, refundMinor, paidMinor, nightsMinor, channel }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            switch try c.decode(String.self, forKey: .kind) {
            case "cancel": self = .cancel(refundMinor: try c.decodeIfPresent(Int.self, forKey: .refundMinor) ?? 0)
            case "lodgify": self = .lodgify(paidMinor: try c.decodeIfPresent(Int.self, forKey: .paidMinor) ?? 0,
                                            nightsMinor: try c.decodeIfPresent(Int.self, forKey: .nightsMinor) ?? 0)
            default: self = .channel(try c.decodeIfPresent(String.self, forKey: .channel) ?? "")
            }
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            switch self {
            case .cancel(let refund): try c.encode("cancel", forKey: .kind); try c.encode(refund, forKey: .refundMinor)
            case .lodgify(let paid, let nights):
                try c.encode("lodgify", forKey: .kind); try c.encode(paid, forKey: .paidMinor); try c.encode(nights, forKey: .nightsMinor)
            case .channel(let channel): try c.encode("channel", forKey: .kind); try c.encode(channel, forKey: .channel)
            }
        }
    }
    public var bookingId: Int
    public var channel: String
    public var status: String
    public var unit: String
    public var arrival: String
    public var departure: String
    public var currency: String
    public var guest: Guest
    public var people: Int
    public var totalMinor: Int
    public var paidMinor: Int
    public var dueMinor: Int
    public var extraNights: [Nights]
    public var extraNightFor: Int?
    public var lodgifyUrl: String
    public var action: Action

    public var id: Int { bookingId }
}

public struct CmsStaffBookings: Codable, Equatable, Sendable {
    public var website: [CmsStaffOrder]
    public var lodgify: [CmsLodgifyBooking]
}

public struct CmsStaffCancelResult: Codable, Equatable, Sendable {
    public var refundedMinor: Int
    public var terms: String?
    public var problems: [String]
}

public struct CmsLodgifyCancelResult: Codable, Equatable, Sendable {
    public var cancelled: [Int]
    public var refundedMinor: Int
    public var problems: [String]
}

/// How a website booking is refunded when it is cancelled.
public enum CmsRefundChoice: String, CaseIterable, Sendable {
    case terms, full, none

    /// The web's `refundFor`.
    public func minor(for cancel: CmsStaffOrder.Cancel) -> Int {
        switch self {
        case .none: return 0
        case .full: return cancel.fullMinor
        case .terms: return cancel.termsMinor ?? 0
        }
    }

    /// The web's `startCancel`: by the terms unless the terms give nothing to offer.
    public static func initial(for cancel: CmsStaffOrder.Cancel?) -> CmsRefundChoice {
        cancel?.termsMinor == nil ? .full : .terms
    }
}

/// One row of Manage bookings: the website's own, or one from Lodgify.
public enum CmsStaffBookingRow: Equatable, Identifiable {
    case website(CmsStaffOrder)
    case lodgify(CmsLodgifyBooking)

    public var id: String {
        switch self {
        case .website(let order): return order.id
        case .lodgify(let booking): return "lgy-\(booking.bookingId)"
        }
    }

    var arrival: String {
        switch self {
        case .website(let order): return order.arrival
        case .lodgify(let booking): return booking.arrival
        }
    }

    /// The web's `shown`: every word typed found in the row's text, ended
    /// website bookings only when asked for, all in arrival order.
    public static func shown(_ bookings: CmsStaffBookings, search: String, showEnded: Bool, today: String) -> [CmsStaffBookingRow] {
        let words = CmsBookingWording.words(search)
        let website = bookings.website
            .filter { (showEnded || !$0.hasEnded(today: today)) && CmsBookingWording.matches(words, CmsBookingWording.haystack($0)) }
            .map(CmsStaffBookingRow.website)
        let lodgify = bookings.lodgify
            .filter { CmsBookingWording.matches(words, CmsBookingWording.haystack($0)) }
            .map(CmsStaffBookingRow.lodgify)
        // A stable sort, as the web's Array.sort is.
        return (website + lodgify).enumerated()
            .sorted { $0.element.arrival == $1.element.arrival ? $0.offset < $1.offset : $0.element.arrival < $1.element.arrival }
            .map(\.element)
    }
}

// MARK: - Extra nights

public struct CmsNightCandidate: Codable, Equatable, Identifiable, Sendable {
    public var orderId: String
    public var reference: String
    public var source: String
    public var guest: String
    public var email: String
    public var units: [String]
    public var arrival: String
    public var departure: String
    public var before: [String]
    public var after: [String]
    public var offers: Int
    public var lastOfferedAt: String?
    public var lastOfferStatus: String?
    public var bought: Bool
    public var stopped: Bool
    public var locked: String?

    public var id: String { orderId }
}

public struct CmsNightCandidates: Codable, Equatable, Sendable {
    public var candidates: [CmsNightCandidate]
    public var currency: String
}

public struct CmsNightSendResult: Codable, Equatable, Identifiable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var name: String
        public var nights: [String]
        public var fullMinor: Int
        public var priceMinor: Int
    }
    public var orderId: String
    public var reference: String
    public var sent: Bool
    public var to: String?
    public var skipped: String?
    public var options: [Option]?

    public var id: String { orderId }
}

/// The levers of one send, each a whole number within its range or nil (the
/// web's `levers`).
public struct CmsNightLevers: Equatable {
    public var discountPct: Int?
    public var skipOfferedWithinDays: Int?
    public var maxOffersPerBooking: Int?

    public init(discount: String, skipDays: String, maxOffers: String) {
        func whole(_ text: String, _ min: Int, _ max: Int) -> Int? {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            // `Number('')` is 0 on the web, so an empty box is 0 there too.
            guard let n = trimmed.isEmpty ? 0 : Int(trimmed), n >= min, n <= max else { return nil }
            return n
        }
        discountPct = whole(discount, 0, 50)
        skipOfferedWithinDays = whole(skipDays, 0, 365)
        maxOffersPerBooking = whole(maxOffers, 0, 20)
    }

    public var isValid: Bool { discountPct != nil && skipOfferedWithinDays != nil && maxOffersPerBooking != nil }

    /// The web's `heldBack`: why the levers (or the booking itself) leave it
    /// out, in the server's words, or nil when it can be offered.
    public func heldBack(_ c: CmsNightCandidate, now: Date = Date()) -> String? {
        if let locked = c.locked { return locked }
        if c.stopped { return "Asked for no more offers" }
        if c.bought { return "Bought extra nights already" }
        if let most = maxOffersPerBooking, most > 0, c.offers >= most {
            return "Offered \(c.offers) time\(c.offers == 1 ? "" : "s")"
        }
        if let days = skipOfferedWithinDays, days > 0, let last = c.lastOfferedAt, let at = CmsSiteSession.date(last),
           now.timeIntervalSince(at) < Double(days) * 86_400 {
            return "Offered \(CmsBookingWording.weekdayDay(String(last.prefix(10)))), within \(days) days"
        }
        return nil
    }
}

// MARK: - Wording

/// The web blocks' words for money, days and states, so the app says what the website says.
public enum CmsBookingWording {
    private static let gb = Locale(identifier: "en_GB")

    /// `Intl.NumberFormat('en-GB', { style: 'currency', currency })`.
    public static func money(_ minor: Int, _ currency: String) -> String {
        let f = NumberFormatter()
        f.locale = gb
        f.numberStyle = .currency
        f.currencyCode = currency.uppercased()
        return f.string(from: NSNumber(value: Double(minor) / 100)) ?? "\(minor)"
    }

    private static func parse(_ iso: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(iso.prefix(10)))
    }

    private static func format(_ iso: String, _ pattern: String) -> String {
        guard let date = parse(iso) else { return iso }
        let f = DateFormatter()
        f.locale = gb
        f.timeZone = .current
        f.dateFormat = pattern
        return f.string(from: date)
    }

    /// `EEE d MMM yyyy`: "Fri 6 Nov 2026".
    public static func day(_ iso: String) -> String { format(iso, "EEE d MMM yyyy") }
    /// `EEE d MMM`: "Fri 6 Nov".
    public static func weekdayDay(_ iso: String) -> String { format(iso, "EEE d MMM") }
    /// `d MMM yyyy`.
    public static func dayMonthYear(_ iso: String) -> String { format(iso, "d MMM yyyy") }
    /// `d MMM`.
    public static func dayMonth(_ iso: String) -> String { format(iso, "d MMM") }
    /// `MMMM yyyy`, for searching by month.
    public static func month(_ iso: String) -> String { format(iso, "MMMM yyyy") }

    /// `EEE d MMM, HH:mm` of a full timestamp, in the viewer's time zone.
    public static func orderBy(_ iso: String) -> String {
        guard let date = CmsSiteSession.date(iso) else { return iso }
        let f = DateFormatter()
        f.locale = gb
        f.dateFormat = CmsClock.pattern("EEE d MMM, HH:mm")
        return f.string(from: date)
    }

    /// Today as the web reads it: `new Date().toISOString().slice(0, 10)` (UTC).
    public static func today(_ now: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f.string(from: now)
    }

    /// The guest list's party: "2 adults, 1 child".
    public static func guestParty(adults: Int, children: Int) -> String {
        var parts = ["\(adults) \(adults == 1 ? "adult" : "adults")"]
        if children > 0 { parts.append("\(children) \(children == 1 ? "child" : "children")") }
        return parts.joined(separator: ", ")
    }

    /// The staff list's party: "2 adults, 1 child" (built from "adult"+"s").
    public static func staffParty(adults: Int, children: Int) -> String {
        var parts = ["\(adults) adult\(adults == 1 ? "" : "s")"]
        if children > 0 { parts.append("\(children) child\(children == 1 ? "" : "ren")") }
        return parts.joined(separator: ", ")
    }

    public enum Tone: Equatable { case success, neutral, warning, info, error }

    /// The guest's status lozenge (`STATUS` in GuestBookingsBlock.tsx).
    public static func guestStatus(_ status: String) -> (label: String, tone: Tone) {
        switch status {
        case "confirmed": return ("Booked", .success)
        case "balance_paid": return ("Booked, paid in full", .success)
        case "paid": return ("Confirming", .info)
        case "balance_failed": return ("Balance to pay", .warning)
        case "cancelled": return ("Cancelled", .neutral)
        case "refunded": return ("Refunded", .neutral)
        default: return (status, .neutral)
        }
    }

    /// The staff state lozenge's tone (`tone` in WebsiteBookingsBlock.tsx).
    public static func staffTone(_ status: String) -> Tone {
        switch status {
        case "needs_review", "balance_failed": return .warning
        case "balance_paid", "confirmed": return .success
        default: return .neutral
        }
    }

    /// What became of an extra-nights offer (`LAST_STATUS`).
    public static func lastOfferStatus(_ status: String?) -> String? {
        switch status {
        case "sent": return "not taken up yet"
        case "awaiting_payment": return "paying now"
        case "expired": return "ended"
        case "refunded": return "refunded"
        case "failed": return "needs a look"
        default: return nil
        }
    }

    /// The points history line (`entryText` in GuestPoints.tsx).
    public static func pointsEntry(_ e: CmsGuestPoints.Entry) -> String {
        switch e.kind {
        case "Earned":
            return "\(e.cottage ?? "Your stay"), \(e.startsOn.map(dayMonth) ?? "")\(e.endsOn.map { " – \(dayMonthYear($0))" } ?? "")"
        case "Expired": return "Expired \(dayMonthYear(e.on))"
        case "Spent": return "Used \(dayMonthYear(e.on))"
        default:
            let note = e.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return note.isEmpty ? "Added \(dayMonthYear(e.on))" : note
        }
    }

    /// `toLocaleString('en-GB')`: "1,250".
    public static func count(_ n: Int) -> String {
        let f = NumberFormatter()
        f.locale = gb
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func words(_ search: String) -> [String] {
        search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ words: [String], _ haystack: String) -> Bool {
        words.allSatisfy { haystack.contains($0) }
    }

    static func haystack(_ o: CmsStaffOrder) -> String {
        ([o.guest.name, o.guest.email, o.guest.phone, o.reference, o.state]
            + o.stays.map { "\($0.label) \($0.bookingId.map(String.init) ?? "")" }
            + [weekdayDay(o.arrival), month(o.arrival)]).joined(separator: " ").lowercased()
    }

    static func haystack(_ b: CmsLodgifyBooking) -> String {
        [b.guest.name, b.guest.email, b.guest.phone, "B\(b.bookingId)", String(b.bookingId), b.channel, b.unit, b.status,
         weekdayDay(b.arrival), month(b.arrival)].joined(separator: " ").lowercased()
    }

    static func haystack(_ c: CmsNightCandidate) -> String {
        ([c.guest, c.email, c.reference, c.source] + c.units + [weekdayDay(c.arrival), weekdayDay(c.departure), month(c.arrival)])
            .joined(separator: " ").lowercased()
    }

    /// Extra-nights search: every word typed, and only those offerable when asked.
    public static func shownCandidates(_ all: [CmsNightCandidate], search: String, onlyOfferable: Bool,
                                       levers: CmsNightLevers, now: Date = Date()) -> [CmsNightCandidate] {
        let words = words(search)
        return all.filter { (!onlyOfferable || levers.heldBack($0, now: now) == nil) && matches(words, haystack($0)) }
    }
}

// MARK: - Client

public enum CmsBookingsError: Error, LocalizedError, Equatable {
    case signedOut
    case refused(status: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .signedOut: return "Your sign-in has run out; please sign in again."
        case .refused(_, let message): return message
        }
    }
}

/// The booking routes for one site, signed in as `token()`.
public struct CmsBookingsClient: Sendable {
    public let site: String
    let baseUrl: String
    let token: @Sendable () async -> String?
    let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public init(site: String, baseUrl: String = RipulDomain.llmProxyURL,
                token: @escaping @Sendable () async -> String?,
                send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }) {
        self.site = site
        self.baseUrl = baseUrl
        self.token = token
        self.send = send
    }

    func request(_ path: String, method: String? = nil, body: [String: Any]? = nil, signedOutMessage: String) async throws -> Data {
        guard let token = await token() else { throw CmsBookingsError.refused(status: 401, message: signedOutMessage) }
        let site = site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? site
        guard let url = URL(string: "\(baseUrl)/v1/cms-bookings/\(site)/\(path)") else {
            throw CmsBookingsError.refused(status: 0, message: "Something went wrong; please try again.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method ?? (body == nil ? "GET" : "POST")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = CmsSiteSignInError.message(in: data) ?? "Something went wrong; please try again."
            throw CmsBookingsError.refused(status: status, message: message)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw CmsBookingsError.refused(status: 200, message: "Something went wrong; please try again.")
        }
    }

    // Guest. A 401 here is a session the server no longer knows: signed out.

    private func guest(_ path: String, body: [String: Any]? = nil) async throws -> Data {
        do {
            return try await request("guest/\(path)", body: body, signedOutMessage: CmsBookingsError.signedOut.errorDescription!)
        } catch CmsBookingsError.refused(let status, _) where status == 401 {
            throw CmsBookingsError.signedOut
        }
    }

    public func guestProfile() async throws -> CmsGuestProfile {
        try decode(CmsGuestProfile.self, try await guest("profile"))
    }

    public func guestBookings() async throws -> [CmsGuestBooking] {
        struct Answer: Decodable { var bookings: [CmsGuestBooking] }
        return try decode(Answer.self, try await guest("bookings")).bookings
    }

    public func guestAddOns(order: String) async throws -> [CmsGuestAddOn] {
        struct Answer: Decodable { var addOns: [CmsGuestAddOn] }
        // encodeURIComponent's set.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        let encoded = order.addingPercentEncoding(withAllowedCharacters: allowed) ?? order
        return try decode(Answer.self, try await guest("add-ons?order=\(encoded)")).addOns
    }

    public func startGuestAddOns(orderId: String, items: [CmsGuestAddOnItem]) async throws -> CmsGuestAddOnCheckoutResult {
        let encodedItems: [[String: Any]] = items.map { item in
            var obj: [String: Any] = ["id": item.id, "quantity": item.quantity]
            if let answer = item.answer?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty {
                obj["answer"] = answer
            }
            return obj
        }
        return try decode(CmsGuestAddOnCheckoutResult.self,
                          try await guest("add-ons", body: ["orderId": orderId, "items": encodedItems]))
    }

    /// Nil when they cannot be read: points are a bonus on the page.
    public func guestPoints() async -> CmsGuestPoints? {
        guard let data = try? await guest("points") else { return nil }
        return try? JSONDecoder().decode(CmsGuestPoints.self, from: data)
    }

    // Booking Hub & Bill Split (hub.ts).

    private func hub(_ path: String, method: String? = nil, body: [String: Any]? = nil) async throws -> Data {
        do {
            return try await request("hub/\(path)", method: method, body: body, signedOutMessage: CmsBookingsError.signedOut.errorDescription!)
        } catch CmsBookingsError.refused(let status, _) where status == 401 {
            throw CmsBookingsError.signedOut
        }
    }

    public func bookingHub(orderId: String) async throws -> CmsBookingHub {
        try decode(CmsBookingHub.self, try await hub("orders/\(orderId)"))
    }

    public func updateBookingHubSettings(orderId: String, showGroupTotals: Bool? = nil, generateGroupLink: Bool = false) async throws -> CmsBookingHub {
        var body: [String: Any] = [:]
        if let showGroupTotals { body["showGroupTotals"] = showGroupTotals }
        if generateGroupLink { body["generateGroupLink"] = true }
        return try decode(CmsBookingHub.self, try await hub("orders/\(orderId)/settings", method: "PATCH", body: body))
    }

    public func applyBookingHubEqualSplit(orderId: String) async throws -> CmsBookingHub {
        try decode(CmsBookingHub.self, try await hub("orders/\(orderId)/equal-split", method: "POST", body: [:]))
    }

    public func inviteBookingHubMember(orderId: String, name: String, email: String? = nil, shareMinor: Int = 0, sendEmail: Bool = true) async throws -> CmsBookingHubInviteResult {
        var body: [String: Any] = ["name": name, "shareMinor": shareMinor, "sendEmail": sendEmail]
        if let email = email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            body["email"] = email
        }
        return try decode(CmsBookingHubInviteResult.self, try await hub("orders/\(orderId)/members", method: "POST", body: body))
    }

    public func updateBookingHubMember(
        orderId: String,
        memberId: String,
        name: String? = nil,
        shareMinor: Int? = nil,
        resendEmail: Bool = false,
        refreshLink: Bool = false
    ) async throws -> CmsBookingHubInviteResult {
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        if let shareMinor { body["shareMinor"] = shareMinor }
        if resendEmail { body["resendEmail"] = true }
        if refreshLink { body["refreshLink"] = true }
        return try decode(CmsBookingHubInviteResult.self, try await hub("orders/\(orderId)/members/\(memberId)", method: "PATCH", body: body))
    }

    public func removeBookingHubMember(orderId: String, memberId: String) async throws -> CmsBookingHub {
        try decode(CmsBookingHub.self, try await hub("orders/\(orderId)/members/\(memberId)", method: "DELETE"))
    }

    public func startBookingHubSplitPayment(orderId: String, usePoints: Int? = nil) async throws -> CmsBookingHubPaymentResult {
        var body: [String: Any] = ["orderId": orderId]
        if let usePoints, usePoints > 0 { body["usePoints"] = usePoints }
        return try decode(CmsBookingHubPaymentResult.self, try await hub("pay", method: "POST", body: body))
    }

    // Staff.

    private static let staffSignIn = "Sign in again to manage bookings."

    public func staffBookings() async throws -> CmsStaffBookings {
        try decode(CmsStaffBookings.self, try await request("staff/bookings", signedOutMessage: Self.staffSignIn))
    }

    public func cancelOrder(_ id: String, refund: CmsRefundChoice) async throws -> CmsStaffCancelResult {
        try decode(CmsStaffCancelResult.self, try await request("staff/orders/\(id)/cancel", body: ["refund": refund.rawValue],
                                                                signedOutMessage: Self.staffSignIn))
    }

    public func keepOrder(_ id: String) async throws {
        _ = try await request("staff/orders/\(id)/keep", body: [:], signedOutMessage: Self.staffSignIn)
    }

    public func cancelLodgify(_ bookingId: Int) async throws -> CmsLodgifyCancelResult {
        try decode(CmsLodgifyCancelResult.self, try await request("staff/bookings/\(bookingId)/cancel", body: [:],
                                                                  signedOutMessage: Self.staffSignIn))
    }

    private static let offersSignIn = "Sign in again to send offers."

    public func nightCandidates() async throws -> CmsNightCandidates {
        try decode(CmsNightCandidates.self, try await request("staff/nights", signedOutMessage: Self.offersSignIn))
    }

    /// Send the offer email (or, with `preview`, a sample to the site's own mailbox).
    public func sendNightOffers(orderIds: [String], levers: CmsNightLevers, preview: Bool) async throws -> [CmsNightSendResult] {
        struct Answer: Decodable { var results: [CmsNightSendResult] }
        let body: [String: Any] = [
            "orderIds": orderIds,
            "discountPct": levers.discountPct ?? 0,
            "skipOfferedWithinDays": levers.skipOfferedWithinDays ?? 0,
            "maxOffersPerBooking": levers.maxOffersPerBooking ?? 0,
            "preview": preview,
        ]
        return try decode(Answer.self, try await request("staff/nights", body: body, signedOutMessage: Self.offersSignIn)).results
    }
}
