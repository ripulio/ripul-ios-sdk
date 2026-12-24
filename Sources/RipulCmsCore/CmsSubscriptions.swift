import Foundation

/// Selling subscriptions from a site (`portalConfig.subscriptions`): the names of the site's own queries and mutations.
/// Twin of `cmsSubscriptions.ts`; `cmsSubscriptions.cases.json` holds the two equal.
///
/// The site's server alone decides what is offered to whom and who is entitled. The app asks the store for its prices
/// and takes the payment. Nothing here works out an entitlement or a price.
public struct CmsSubscriptions: Equatable, Sendable {
    public typealias Row = [String: CmsJSON]

    public static let offersQuery = "host:store_offers"
    public static let entitlementsQuery = "host:entitlements"
    public static let stateQuery = "host:store_state"
    /// The entitlement that opens everything.
    public static let everything = "*"
    public static let smallestSaving = 5

    /// Query: one row per plan on offer. It is told `placement`, `entitlement` and `source`.
    public var catalogue: String
    /// Query: one row about the plans together.
    public var offering: String?
    /// Query: one row per entitlement.
    public var entitlements: String
    /// Mutation that puts a purchase on the server's record.
    public var confirm: String
    /// Mutation that moves a purchase to this account from another.
    public var transfer: String?
    /// Query: the server's signature for one of the store's offers (`offer_id` on a plan), asked for as somebody buys.
    public var signature: String?
    /// The page a locked action opens.
    public var paywall: String
    public var keepOfflineHours: Double = 72

    /// Nil for a site that sells nothing, or whose entry can't be read.
    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        func name(_ key: String) -> String? {
            let value = o[key].map(Self.text) ?? ""
            return value.isEmpty ? nil : value
        }
        guard let catalogue = name("catalogue"), let entitlements = name("entitlements"),
              let confirm = name("confirm"), let paywall = name("paywall") else { return nil }
        self.catalogue = catalogue
        self.entitlements = entitlements
        self.confirm = confirm
        self.paywall = paywall
        offering = name("offering")
        transfer = name("transfer")
        signature = name("signature")
        if let hours = o["keepOfflineHours"]?.doubleValue, (0...720).contains(hours) { keepOfflineHours = hours }
    }

    package static func text(_ v: CmsJSON?) -> String {
        switch v {
        case .string(let s)?: return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .number?, .bool?: return v?.displayString ?? ""
        default: return ""
        }
    }

    package static func isOn(_ v: CmsJSON?) -> Bool {
        v == .bool(true) || v == .number(1) || v == .string("1") || v == .string("true")
    }

    /// A list a row holds: an array, or words with commas between.
    package static func listed(_ v: CmsJSON?) -> [String] {
        let parts: [String]
        if case .array(let items)? = v { parts = items.map { text($0) } } else { parts = text(v).components(separatedBy: ",") }
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

// MARK: - Who may use what

extension CmsSubscriptions {
    /// `unknown` is not `no`: somebody who may be paying is never shown a paywall because a read failed.
    public enum Answer: String, Sendable { case yes, no, unknown }

    /// Whether the person may use `key`. `rows` is the server's answer, nil while there is none. `granted` is what the
    /// record itself opens whatever they pay for: a list, or words with commas between.
    public static func answer(_ rows: [CmsJSON]?, key: String, granted: CmsJSON? = nil) -> Answer {
        func opens(_ k: String) -> Bool { k == key || k == everything }
        if listed(granted).contains(where: opens) { return .yes }
        guard let rows else { return .unknown }
        return rows.contains { row in
            guard let o = row.objectValue else { return false }
            return isOn(o["active"]) && opens(text(o["key"]))
        } ? .yes : .no
    }

    /// Whether a plan opens what somebody tapped, so a paywall can say when the one that is chosen wouldn't (`opens_it`).
    /// With no plan, or nothing tapped, there is nothing to say.
    public static func opens(_ plan: Row?, _ key: String) -> Bool {
        guard let plan, !key.isEmpty else { return true }
        return listed(plan["entitlements"]).contains { $0 == key || $0 == everything }
    }

    /// `{ entitled: key, is?, grantedBy? }`, a condition any block can have. `is` is `yes` unless it says `no` or `unknown`.
    /// Nil when the condition asks something else.
    public static func holds(_ condition: Row, row: Row?, entitlements: () -> [Row]?) -> Bool? {
        let key = text(condition["entitled"])
        guard !key.isEmpty else { return nil }
        let granted = condition.string("grantedBy").flatMap { CmsPrimitives.rowValue(row, $0) }
        return answer(entitlements()?.map(CmsJSON.object), key: key, granted: granted).rawValue == condition.string("is") ?? "yes"
    }

    /// Whether the last answer may still be used with no signal: until the plan's own end, or `hours` after it was read
    /// when it has none. After that nobody can say, which is not the same as no. A no is never kept: they may have paid
    /// since, on another device.
    public static func stillGood(_ rows: [Row], checkedAt: Date, now: Date, hours: Double = 72) -> Bool {
        let kept = checkedAt.addingTimeInterval(hours * 3600)
        let ends = rows.filter { isOn($0["active"]) }.map { date(text($0["ends_at"])) ?? kept }
        return ends.min().map { now < $0 } ?? false
    }

    /// Whether an offer may open by itself now, by what its `offering` row says: not within `cooldown_hours` of the last
    /// time, and `max_impressions` times at most. `shown` is when it did. A tap always opens it.
    public static func mayShowItself(_ offering: Row, shown: [Date], now: Date = Date()) -> Bool {
        func limit(_ name: String) -> Double? { Double(text(offering[name])).flatMap { $0 > 0 ? $0 : nil } }
        if let most = limit("max_impressions"), Double(shown.count) >= most { return false }
        if let hours = limit("cooldown_hours"), let last = shown.max(), now < last.addingTimeInterval(hours * 3600) { return false }
        return true
    }

    private static func date(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: s)
    }
}

// MARK: - What is on offer

extension CmsSubscriptions {
    /// What somebody pays first, as the store describes it: its introductory offer, or one of its offers for some people.
    public struct FirstPrice: Equatable, Sendable {
        /// "7 days", when it is free.
        public var trial: String?
        /// When it is paid: "£1.99 a month for 3 months".
        public var words: String?
        /// How much less than the plan's own price that is, in percent (`firstSaving`).
        public var saving: Int?

        public init(trial: String? = nil, words: String? = nil, saving: Int? = nil) {
            self.trial = trial
            self.words = words
            self.saving = saving
        }
    }

    /// How much less a first price is than the plan's own for the same time, in whole percent; nil when they can't be compared.
    public static func firstSaving(_ first: (amount: Double, period: Product.Period, count: Int),
                                   plan: (amount: Double, period: Product.Period, count: Int)) -> Int? {
        func span(_ p: (amount: Double, period: Product.Period, count: Int)) -> (months: Bool, length: Double) {
            switch p.period {
            case .day: return (false, Double(p.count))
            case .week: return (false, Double(7 * p.count))
            case .month: return (true, Double(p.count))
            case .year: return (true, Double(12 * p.count))
            }
        }
        let start = span(first), whole = span(plan)
        guard start.months == whole.months, plan.amount > 0, start.length > 0, whole.length > 0 else { return nil }
        return Int(((1 - first.amount / start.length / (plan.amount / whole.length)) * 100).rounded())
    }

    /// One product as the store describes it to this person.
    public struct Product: Equatable, Sendable {
        public enum Period: String, Sendable { case day, week, month, year }
        public var id: String
        /// What is charged each period, as the store writes it.
        public var price: String
        public var amount: Double
        public var currency: String
        public var period: Period
        public var periodCount: Int
        /// A longer plan's price a month, as the store would write it.
        public var perMonth: String?
        /// The introductory offer, only when the store says this person can still have it.
        public var first: FirstPrice
        /// The store's offers for some people (to stay, to come back), by the store's own id. The server says who has one.
        public var deals: [String: FirstPrice]
        /// The store's own group: two subscriptions in different groups are two bills.
        public var group: String?

        public init(id: String, price: String, amount: Double, currency: String, period: Period, periodCount: Int,
                    perMonth: String? = nil, first: FirstPrice = .init(), deals: [String: FirstPrice] = [:], group: String? = nil) {
            self.id = id
            self.price = price
            self.amount = amount
            self.currency = currency
            self.period = period
            self.periodCount = periodCount
            self.perMonth = perMonth
            self.first = first
            self.deals = deals
            self.group = group
        }
    }

    /// "7 days", "1 month", "3 months": how long an offer lasts, in every store's words. Weeks are said in days.
    public static func spelled(_ unit: Product.Period, _ count: Int) -> String {
        let n = unit == .week ? count * 7 : count
        return "\(n) \(unit == .week ? "day" : unit.rawValue)\(n == 1 ? "" : "s")"
    }

    /// Whether a line promises something free. "Hassle-free" promises nothing.
    static func promisesTrial(_ line: String) -> Bool {
        if line.contains("{trial}") { return true }
        let plain = line.lowercased().replacingOccurrences(of: #"[\p{L}\p{N}]+-free(?![\p{L}\p{N}_])"#, with: " ", options: .regularExpression)
        return plain.range(of: #"\b(free|trial|trials)\b"#, options: .regularExpression) != nil
    }

    private static let slot = try! NSRegularExpression(pattern: #"\{([a-z_]+)\}"#)

    /// A line of an offer with its slots filled, or nil when it can't be said: a slot has nothing in it, or it promises a
    /// trial the store hasn't confirmed.
    public static func line(_ template: CmsJSON?, offer: Row) -> String? {
        let said = text(template)
        guard !said.isEmpty, !promisesTrial(said) || !text(offer["trial"]).isEmpty else { return nil }
        var filled = "", end = said.startIndex
        for match in slot.matches(in: said, range: NSRange(said.startIndex..., in: said)) {
            guard let whole = Range(match.range, in: said), let name = Range(match.range(at: 1), in: said) else { continue }
            let value = text(offer[String(said[name])])
            guard !value.isEmpty else { return nil }
            filled += said[end..<whole.lowerBound] + value
            end = whole.upperBound
        }
        filled += said[end...]
        filled = filled.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return filled.isEmpty ? nil : filled
    }

    private struct Sold { var plan: Row; var product: Product; var starts: FirstPrice; var period: Product.Period; var count: Int }

    /// The plans that can be bought now, each the site's row with the store's price on it. One the store doesn't know is
    /// left out: a plan never shows a price from anywhere else. `first` is the product the offering would choose.
    ///
    /// A plan with an `offer_id` is sold at that offer of the store's, and what is said of its first price is the offer's.
    /// It is left out when the store has no such offer: its words would promise what nobody gets.
    public static func offers(_ plans: [CmsJSON], products: [Product], first: CmsJSON? = nil) -> [Row] {
        let byID = Dictionary(products.map { ($0.id, $0) }) { _, new in new }
        let sold: [Sold] = plans.compactMap { item in
            guard let plan = item.objectValue, let product = byID[text(plan["product_id"])] else { return nil }
            let deal = text(plan["offer_id"])
            guard let starts = deal.isEmpty ? product.first : product.deals[deal] else { return nil }
            let weeks = product.period == .day && product.periodCount % 7 == 0
            return Sold(plan: plan, product: product, starts: starts, period: weeks ? .week : product.period,
                        count: weeks ? product.periodCount / 7 : product.periodCount)
        }
        let levels = Set(sold.map { text($0.plan["level_key"]) }.filter { !$0.isEmpty })
        let wanted = text(first)
        let chosen = (wanted.isEmpty ? nil : sold.firstIndex { text($0.plan["product_id"]) == wanted })
            ?? sold.firstIndex { isOn($0.plan["is_default"]) } ?? 0

        return sold.enumerated().map { i, s in
            let monthly = sold.first {
                $0.period == .month && $0.count == 1 && $0.product.currency == s.product.currency
                    && text($0.plan["level_key"]) == text(s.plan["level_key"])
            }
            let span = s.period == .year ? 12 * s.count : s.period == .month ? s.count : 0
            var saving = 0
            if let monthly, span > 1, monthly.product.amount > 0 {
                saving = Int(((1 - s.product.amount / (monthly.product.amount * Double(span))) * 100).rounded())
            }
            let word = s.period.rawValue
            var offer = s.plan
            offer["price"] = .string(s.product.price)
            offer["amount"] = .number(s.product.amount)
            offer["currency"] = .string(s.product.currency)
            offer["period"] = .string(s.count == 1 ? word : "\(s.count) \(word)s")
            offer["price_per_month"] = s.product.perMonth.map(CmsJSON.string) ?? .null
            offer["saving_percent"] = saving >= smallestSaving ? .number(Double(saving)) : .null
            offer["trial"] = s.starts.trial.map(CmsJSON.string) ?? .null
            offer["first_offer"] = s.starts.words.map(CmsJSON.string) ?? .null
            offer["first_saving_percent"] = s.starts.saving.flatMap { $0 >= smallestSaving ? .number(Double($0)) : nil } ?? .null
            // What a button has to have beside it: "7 days free, then £39.99 a year".
            let per = s.count == 1 ? "a \(word)" : "every \(s.count) \(word)s"
            let start = s.starts.trial.map { "\($0) free, then " } ?? s.starts.words.map { "\($0), then " } ?? ""
            offer["per"] = .string(per)
            offer["terms"] = .string("\(start)\(s.product.price) \(per)")
            offer["is_default"] = .bool(i == chosen)

            let names: [Product.Period: String] = [.day: "Daily", .week: "Weekly", .month: "Monthly", .year: "Yearly"]
            let title = line(s.plan["title"], offer: offer) ?? (s.count == 1 ? names[s.period] ?? "" : "Every \(s.count) \(word)s")
            let level = text(s.plan["level_name"])
            // Two plans never read the same: "Monthly" beside "Monthly" says nothing.
            let says = levels.count < 2 || level.isEmpty || title.lowercased().contains(level.lowercased())
            offer["name"] = .string(says ? title : "\(level) · \(title)")
            let filled = offer
            for key in ["subtitle", "badge", "button"] { offer[key] = line(s.plan[key], offer: filled).map(CmsJSON.string) ?? .null }
            // As rows, for a list in a layout to repeat (`fromColumn: 'bullets'`, `{text}`).
            offer["bullets"] = .array((s.plan["bullets"]?.arrayValue ?? []).compactMap { line($0, offer: filled).map { .object(["text": .string($0)]) } })
            return offer
        }
    }

    /// How the list of plans stands. `unavailable`: there are plans and the store priced none. `none`: the server offers
    /// this person nothing.
    /// `no_store`: nothing can be bought here, whatever is on offer.
    public enum PlansState: String, Sendable { case loading, ready, unavailable, none, noStore = "no_store" }

    public static func plansState(_ plans: [CmsJSON]?, products: [Product]?) -> PlansState {
        if let plans, plans.isEmpty { return .none }
        guard let plans, let products else { return .loading }
        return offers(plans, products: products).isEmpty ? .unavailable : .ready
    }
}

// MARK: - While a site is being designed

/// Where a site is drawn to be designed there is no store, and often no server that offers this person anything. Samples
/// stand in, so its locks and its paywall can be seen: the plans the server offers, or two when it offers none, each at a
/// made-up price. Nobody else is ever shown one.
extension CmsSubscriptions {
    public static let samplePlans: [CmsJSON] = {
        let bullets = CmsJSON.array(["What this plan opens, in your words", "Something else it opens", "And one more"].map(CmsJSON.string))
        return [
            .object(["product_id": "sample.yearly", "title": "Yearly", "subtitle": "{price_per_month} a month", "badge": "Save {saving_percent}%",
                     "button": "Start {trial} free"].mapValues(CmsJSON.string)
                .merging(["is_default": .bool(true), "entitlements": .array([.string(everything)]), "bullets": bullets]) { _, new in new }),
            .object(["product_id": .string("sample.monthly"), "title": .string("Monthly"), "entitlements": .array([.string(everything)]), "bullets": bullets])
        ]
    }()
    public static let sampleOffering: Row = ["headline": .string("Your offer’s headline"), "subheadline": .string("A line about what it gives them.")]
    public static let sampleBuy = "This is a sample. Nothing is bought while you design."

    /// What a sample of each plan costs, by how long its own name says it lasts.
    public static func sampleProducts(_ plans: [CmsJSON], write: (Double) -> String) -> [Product] {
        plans.compactMap { item in
            guard let plan = item.objectValue else { return nil }
            let id = text(plan["product_id"]), says = "\(id) \(text(plan["title"]))".lowercased()
            guard !id.isEmpty else { return nil }
            func named(_ pattern: String) -> Bool { says.range(of: pattern, options: .regularExpression) != nil }
            let (period, count, amount): (Product.Period, Int, Double) = named("year|annual") ? (.year, 1, 39.99)
                : named("quarter|3.?month") ? (.month, 3, 12.99) : named("week") ? (.week, 1, 1.99) : (.month, 1, 4.99)
            let span = period == .year ? 12 : period == .month ? count : 0
            // An offer the server names is half price the first time, so what the page says of one can be seen.
            let deal = text(plan["offer_id"]), half = FirstPrice(words: "\(write(amount / 2)) for \(count) \(period.rawValue)\(count == 1 ? "" : "s")", saving: 50)
            return Product(id: id, price: write(amount), amount: amount, currency: "GBP", period: period, periodCount: count,
                           perMonth: span > 1 ? write(amount / Double(span)) : nil, first: .init(trial: span > 1 ? "7 days" : nil),
                           deals: deal.isEmpty ? [:] : [deal: half], group: "sample")
        }
    }
}

// MARK: - Buying

extension CmsSubscriptions {
    /// What the site's `confirm` may answer. Only `granted` and `refused` close the store's copy of the purchase.
    public enum Outcome: String, Sendable { case granted, refused, otherAccount = "other_account", retry }

    /// The server's answer to a purchase. One that can't be read is `retry`: a payment is never closed on a guess.
    public static func outcome(_ result: CmsJSON?) -> (outcome: Outcome, message: String?) {
        let row = result?.arrayValue?.first ?? result
        guard let o = row?.objectValue else { return (.retry, nil) }
        let message = text(o["message"])
        return (Outcome(rawValue: text(o["outcome"])) ?? .retry, message.isEmpty ? nil : message)
    }

    /// A subscription the store will charge for again.
    public struct Renewing: Equatable, Sendable {
        public var product: String
        public var group: String?
        public init(product: String, group: String?) {
            self.product = product
            self.group = group
        }
    }

    public enum Check: String, Sendable { case allow, secondBill = "second_bill", elsewhere, unknown }

    /// Whether buying would leave somebody paying twice. `renewing` is nil when the store couldn't say; `elsewhere` names
    /// another store they already pay through. What can't be checked is refused.
    public static func check(_ target: Renewing, renewing: [Renewing]?, elsewhere: String? = nil) -> Check {
        func known(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
        if known(elsewhere) != nil { return .elsewhere }
        guard let renewing else { return .unknown }
        // The product they already have is the store's to refuse: it says they're subscribed.
        if renewing.isEmpty || renewing.contains(where: { $0.product == target.product }) { return .allow }
        guard let group = known(target.group) else { return .unknown }
        if renewing.contains(where: { known($0.group).map { $0 != group } ?? false }) { return .secondBill }
        return renewing.contains { known($0.group) == nil } ? .unknown : .allow
    }

    /// Whether a purchase nobody here just made may be sent as whoever is signed in. Somebody else's waits for them:
    /// sent now, it would give this person what the other paid for.
    public static func maySendUnasked(first: Bool, stamped: String?, mine: String?, begunBy: String?, account: String) -> Bool {
        guard first else { return true }
        if let stamped, !stamped.isEmpty, stamped.lowercased() != (mine ?? "").lowercased() { return false }
        guard let begunBy, !begunBy.isEmpty else { return true }
        return begunBy == account
    }
}
