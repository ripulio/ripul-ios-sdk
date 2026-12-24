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
        var trial: String?, first: String?
        // Only what this person can still have: Apple gives each one offer per group, once.
        if let offer = subscription.introductoryOffer, let each = Self.unit(offer.period.unit), await subscription.isEligibleForIntroOffer {
            let lasts = CmsSubscriptions.spelled(each, offer.period.value * offer.periodCount)
            switch offer.paymentMode {
            case .freeTrial: trial = lasts
            case .payUpFront: first = "\(offer.displayPrice) for \(lasts)"
            case .payAsYouGo:
                let every = offer.period.value == 1 ? "a \(each.rawValue)" : "every \(CmsSubscriptions.spelled(each, offer.period.value))"
                first = "\(offer.displayPrice) \(every) for \(lasts)"
            default: break
            }
        }
        return .init(id: product.id, price: product.displayPrice, amount: Double("\(product.price)") ?? 0,
                     currency: product.priceFormatStyle.currencyCode, period: unit, periodCount: count,
                     perMonth: months > 1 ? (product.price / Decimal(months)).formatted(product.priceFormatStyle) : nil,
                     trial: trial, firstOffer: first, group: subscription.subscriptionGroupID)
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
        do {
            guard let product = try await Product.products(for: [product]).first else { return .failed("The App Store isn’t selling this plan at the moment.") }
            var options: Set<Product.PurchaseOption> = []
            if let account = stamp.flatMap(UUID.init(uuidString:)) { options.insert(.appAccountToken(account)) }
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
            return .failed(error.localizedDescription)
        } catch {
            return .failed(Self.unfinished)
        }
    }

    private static let unfinished = "The App Store didn’t finish this purchase. Try again in a minute."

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
