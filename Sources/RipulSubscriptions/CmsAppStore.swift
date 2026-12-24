import Foundation
import RipulCmsCore
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

/// Apple's App Store, for a CMS site that sells its subscriptions (`portalConfig.subscriptions`):
///
///     config.selling = CmsSellingSetup(store: CmsAppStore(), account: { session.accountID })
///
/// It asks Apple and answers in the site's terms. What is on offer and who is entitled are the site's server's to say, and
/// when a payment is closed is the desk's (`CmsSubscriptionDesk`).
public struct CmsAppStore: CmsSubscriptionStore {
    public let name = "apple"

    public init() {}

    // MARK: Plans

    public func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] {
        var found: [CmsSubscriptions.Product] = []
        for product in try await Product.products(for: ids) {
            if let plan = await Self.plan(product) { found.append(plan) }
        }
        return found
    }

    private static func plan(_ product: Product) async -> CmsSubscriptions.Product? {
        guard let subscription = product.subscription, let unit = unit(subscription.subscriptionPeriod.unit) else { return nil }
        let count = subscription.subscriptionPeriod.value
        let months = unit == .year ? 12 * count : unit == .month ? count : 0
        let amount = Double("\(product.price)") ?? 0
        func first(_ offer: Product.SubscriptionOffer?) -> CmsSubscriptions.FirstPrice? { offer.flatMap { Self.first($0, plan: (amount, unit, count)) } }
        // Only what this person can still have: Apple gives each one introductory offer per group, once.
        let start = await subscription.isEligibleForIntroOffer ? first(subscription.introductoryOffer) : nil
        var deals: [String: CmsSubscriptions.FirstPrice] = [:]
        for offer in Self.deals(subscription) { if let id = offer.id { deals[id] = first(offer) } }
        return .init(id: product.id, price: product.displayPrice, amount: amount,
                     currency: product.priceFormatStyle.currencyCode, period: unit, periodCount: count,
                     perMonth: months > 1 ? (product.price / Decimal(months)).formatted(product.priceFormatStyle) : nil,
                     first: start ?? .init(), deals: deals, group: subscription.subscriptionGroupID)
    }

    /// What somebody pays first, in the store's own price and length.
    private static func first(_ offer: Product.SubscriptionOffer, plan: (Double, CmsSubscriptions.Product.Period, Int)) -> CmsSubscriptions.FirstPrice? {
        guard let each = unit(offer.period.unit) else { return nil }
        let count = offer.period.value * offer.periodCount, lasts = CmsSubscriptions.spelled(each, count), amount = Double("\(offer.price)") ?? 0
        /// Against the plan's own price for as long as one payment lasts.
        func saving(_ count: Int) -> Int? { CmsSubscriptions.firstSaving((amount, each, count), plan: plan) }
        switch offer.paymentMode {
        case .freeTrial: return .init(trial: lasts)
        case .payUpFront: return .init(words: "\(offer.displayPrice) for \(lasts)", saving: saving(count))
        case .payAsYouGo:
            let every = offer.period.value == 1 ? "a \(each.rawValue)" : "every \(CmsSubscriptions.spelled(each, offer.period.value))"
            return .init(words: "\(offer.displayPrice) \(every) for \(lasts)", saving: saving(offer.period.value))
        default: return nil
        }
    }

    /// Apple's offers for some people: to somebody who has or had a plan (signed by the server), and to win one back.
    private static func deals(_ subscription: Product.SubscriptionInfo) -> [Product.SubscriptionOffer] {
        if #available(iOS 18.0, macOS 15.0, *) { return subscription.promotionalOffers + subscription.winBackOffers }
        return subscription.promotionalOffers
    }

    private static func unit(_ unit: Product.SubscriptionPeriod.Unit) -> CmsSubscriptions.Product.Period? {
        switch unit {
        case .day: return .day
        case .week: return .week
        case .month: return .month
        case .year: return .year
        @unknown default: return nil
        }
    }

    /// In every group, not the plans' own alone. One Apple can't vouch for makes the whole answer unknown.
    public func renewing() async -> [CmsSubscriptions.Renewing]? {
        var found: [CmsSubscriptions.Renewing] = []
        for await (group, statuses) in Product.SubscriptionInfo.Status.all {
            for status in statuses where [.subscribed, .inGracePeriod, .inBillingRetryPeriod].contains(status.state) {
                guard case .verified(let renewal) = status.renewalInfo, case .verified(let transaction) = status.transaction else { return nil }
                // One shared by the family is somebody else's bill.
                guard renewal.willAutoRenew, transaction.ownershipType == .purchased else { continue }
                found.append(.init(product: renewal.currentProductID, group: group))
            }
        }
        return found
    }

    // MARK: Buying

    @MainActor
    public func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult {
        let deal = CmsSubscriptions.text(offer["offer_id"])
        do {
            guard let product = try await Product.products(for: [product]).first else { return .failed("The App Store isn’t selling this plan at the moment.") }
            var options: Set<Product.PurchaseOption> = []
            if let account = stamp.flatMap(UUID.init(uuidString:)) { options.insert(.appAccountToken(account)) }
            if !deal.isEmpty {
                // Never the plan at its full price in place of the offer they were shown.
                guard let taking = Self.taking(deal, of: product, signed: offer["signed"]?.objectValue) else { return .failed(Self.offerGone) }
                options.formUnion(taking)
            }
            switch try await confirm(product, options) {
            case .success(let result):
                guard let purchase = CmsPurchase(result) else { return .failed("The App Store couldn’t vouch for this payment. Tap Restore in a minute.") }
                return .bought(purchase)
            case .pending: return .waiting
            case .userCancelled: return .cancelled
            @unknown default: return .failed(Self.unfinished)
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch StoreKitError.networkError {
            return .failed("We couldn’t reach the App Store. Check your connection and try again.")
        } catch StoreKitError.notAvailableInStorefront {
            return .failed("This plan isn’t sold in your country’s App Store.")
        } catch let error as Product.PurchaseError {
            switch error {
            case .ineligibleForOffer: return .failed("The App Store says this offer isn’t for your account.")
            case .invalidOfferIdentifier, .invalidOfferPrice, .invalidOfferSignature, .missingOfferParameters: return .failed(Self.offerGone)
            default: return .failed(error.localizedDescription)
            }
        } catch {
            // StoreKit doesn't say why it turned a signature down: Apple's own alert has, and the error is an unknown one.
            return .failed(deal.isEmpty ? Self.unfinished : Self.offerGone)
        }
    }

    private static let unfinished = "The App Store didn’t finish this purchase. Try again in a minute."
    private static let offerGone = "The App Store didn’t take this offer. Close this page and open it again."

    /// What a purchase says to be at one of Apple's offers. A win-back needs no signature; Apple knows who is coming back.
    /// The server signs any other: as one text (`jws`), or in the four parts Apple took before it.
    private static func taking(_ deal: String, of product: Product, signed: CmsSubscriptions.Row?) -> [Product.PurchaseOption]? {
        guard let subscription = product.subscription else { return nil }
        if #available(iOS 18.0, macOS 15.0, *), let offer = subscription.winBackOffers.first(where: { $0.id == deal }) { return [.winBackOffer(offer)] }
        guard subscription.promotionalOffers.contains(where: { $0.id == deal }), let signed else { return nil }
        let jws = CmsSubscriptions.text(signed["jws"])
        if !jws.isEmpty { return Product.PurchaseOption.promotionalOffer(deal, compactJWS: jws) }
        guard let nonce = UUID(uuidString: CmsSubscriptions.text(signed["nonce"])), let time = signed["timestamp"]?.doubleValue ?? Double(CmsSubscriptions.text(signed["timestamp"])),
              let signature = Data(base64Encoded: CmsSubscriptions.text(signed["signature"])) else { return nil }
        return [.promotionalOffer(offerID: deal, keyID: CmsSubscriptions.text(signed["key_id"]), nonce: nonce, signature: signature, timestamp: Int(time))]
    }

    /// Apple's sheet, over the window the person is using.
    @MainActor
    private func confirm(_ product: Product, _ options: Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult {
        #if canImport(UIKit)
        if let scene = Self.scene { return try await product.purchase(confirmIn: scene, options: options) }
        #endif
        return try await product.purchase(options: options)
    }

    #if canImport(UIKit)
    @MainActor
    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
    #endif

    // MARK: Purchases

    public func open() async -> [CmsPurchase] {
        var found: [CmsPurchase] = []
        for await result in Transaction.unfinished {
            if let purchase = CmsPurchase(result) { found.append(purchase) }
        }
        return found
    }

    public func handedOver() -> AsyncStream<CmsPurchase> {
        AsyncStream { out in
            let hearing = Task {
                for await result in Transaction.updates {
                    if let purchase = CmsPurchase(result) { out.yield(purchase) }
                }
                out.finish()
            }
            out.onTermination = { _ in hearing.cancel() }
        }
    }

    public func owned(asking: Bool) async throws -> [CmsPurchase] {
        if asking { try await AppStore.sync() }
        var newest: [String: CmsPurchase] = [:]
        for await result in Transaction.currentEntitlements {
            guard let purchase = CmsPurchase(result) else { continue }
            let group = purchase.group ?? purchase.product
            if let other = newest[group], other.bought >= purchase.bought { continue }
            newest[group] = purchase
        }
        return newest.values.sorted { $0.bought > $1.bought }
    }

    public func close(_ purchase: CmsPurchase) async {
        // One handed over as the app opened isn't always on the unfinished list.
        for list in [Transaction.unfinished, Transaction.all] {
            for await result in list {
                guard case .verified(let transaction) = result, String(transaction.id) == purchase.id else { continue }
                return await transaction.finish()
            }
        }
    }

    @MainActor
    public func manage() async {
        #if canImport(UIKit)
        if let scene = Self.scene { try? await AppStore.showManageSubscriptions(in: scene) }
        #endif
    }

    @MainActor
    public func redeem() async {
        #if os(iOS)
        if let scene = Self.scene { try? await AppStore.presentOfferCodeRedeemSheet(in: scene) }
        #endif
    }
}

extension CmsPurchase {
    /// Nil for one Apple can't vouch for, and for anything that isn't a subscription.
    init?(_ result: VerificationResult<Transaction>) {
        guard case .verified(let transaction) = result, transaction.productType == .autoRenewable else { return nil }
        self.init(id: String(transaction.id), original: String(transaction.originalID), product: transaction.productID,
                  first: transaction.id == transaction.originalID, stamped: transaction.appAccountToken?.uuidString.lowercased(),
                  signed: result.jwsRepresentation,
                  ended: transaction.revocationDate != nil || transaction.isUpgraded || (transaction.expirationDate.map { $0 < Date() } ?? false),
                  bought: transaction.purchaseDate, group: transaction.subscriptionGroupID)
    }
}
