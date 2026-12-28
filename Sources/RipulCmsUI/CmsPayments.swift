import Foundation
import SwiftUI

/// Paying for an action before it runs (`action.payment`, chrome-extension/docs/architecture/cmsPayments.md). The server
/// works out what is due and answers a run with the payment; whatever ran it, a form, a button, a card or a swipe, waits
/// here until it is paid for, and goes on from what the action answered. No card details pass through the app: Stripe's own
/// page takes them, with Apple Pay on it.

/// What a run answers when it has to be paid for first (`CmsPaymentAsked` in cmsPayments.ts).
struct CmsPaymentAsked: Decodable, Equatable, Identifiable {
    struct Line: Decodable, Equatable { let label: String; let quantity: Int; let amountMinor: Int }
    let id: String
    let token: String
    let amountMinor: Int
    let currency: String
    let words: String
    let lines: [Line]
    /// Stripe's page. None on a site that only pretends.
    let page: String?
    let pretend: Bool?

    var amount: String { Self.words(amountMinor, currency) }

    /// "£12.50"
    static func words(_ minor: Int, _ currency: String) -> String {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.numberStyle = .currency
        format.currencyCode = currency.uppercased()
        // Yen has no smaller unit, and the formatter knows which currencies are like it.
        return format.string(from: NSNumber(value: Double(minor) / pow(10, Double(format.maximumFractionDigits)))) ?? "\(minor) \(currency)"
    }
}

/// How a payment stands.
struct CmsPaymentAnswer: Decodable, Equatable {
    enum Status: String, Decodable { case waiting, paid, done, refunded, cancelled, expired }
    let status: Status
    let result: CmsJSON?
    let message: String?
    /// Nothing more will happen to it.
    var isOver: Bool { ![.waiting, .paid].contains(status) }

    init(status: Status, result: CmsJSON? = nil, message: String? = nil) {
        (self.status, self.result, self.message) = (status, result, message)
    }
}

/// Thrown in place of a run's answer.
struct CmsPaymentNeeded: Error { let asked: CmsPaymentAsked }

/// Why a run that had to be paid for didn't go through, in words for whoever pressed.
struct CmsPaymentNotMade: LocalizedError {
    let errorDescription: String?
    init(_ answer: CmsPaymentAnswer) {
        errorDescription = answer.status == .cancelled ? "You haven’t paid, so nothing was saved."
            : answer.message ?? "It wasn’t paid for, so nothing was saved."
    }
}

extension CmsClient {
    enum PaymentStep: String { case status = "", cancel = "/cancel", pretend = "/pretend" }

    func payment(_ asked: CmsPaymentAsked, _ step: PaymentStep = .status) async throws -> CmsPaymentAnswer {
        let data = try await payments(path: "/v1/cms-payments/\(asked.id)\(step.rawValue)", method: step == .status ? "GET" : "POST", token: asked.token)
        return try JSONDecoder().decode(CmsPaymentAnswer.self, from: data) // main-thread-ok: a few words, and off the main actor
    }
}

extension CmsRuntime {
    /// A payment on screen, and who is waiting for it.
    struct Payment: Identifiable {
        let asked: CmsPaymentAsked
        let settle: (CmsPaymentAnswer) -> Void
        /// What a phone in Sites knows it by, on that phone.
        let layer = UUID()
        var id: String { asked.id }
    }

    /// Show the payment and wait: the action's own answer once it is paid for, else why not.
    func paid(for asked: CmsPaymentAsked) async throws -> CmsClient.MutationRunResult {
        let answer: CmsPaymentAnswer = await withCheckedContinuation { go in
            var once = Optional(go)
            payment = Payment(asked: asked) { [weak self] answer in
                guard let go = once else { return }
                once = nil
                self?.payment = nil
                go.resume(returning: answer)
            }
        }
        guard answer.status == .done else { throw CmsPaymentNotMade(answer) }
        let run = answer.result?.objectValue
        return CmsClient.MutationRunResult(affectedRows: Int(run?["affectedRows"]?.doubleValue ?? 0),
                                           warning: run?.string("warning").flatMap { $0.isEmpty ? nil : $0 }, result: run?["result"])
    }
}

/// What is being paid, and the way to pay it. One view for a site that takes real money and one that pretends.
struct CmsPaymentView: View {
    let payment: CmsRuntime.Payment
    let client: CmsClient
    let theme: CmsPortalTheme
    /// The page Stripe takes the card on. Handed out so that what presents this can put it in front.
    var open: (URL) -> Void
    var close: () -> Void

    @State private var saving = false
    @State private var following = false
    @State private var busy = false
    @State private var answer: CmsPaymentAnswer?
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var asked: CmsPaymentAsked { payment.asked }
    private var over: CmsPaymentAnswer? { answer.flatMap { $0.isOver && $0.status != .done ? $0 : nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(asked.words).font(theme.words(.headline)).foregroundStyle(theme.textSecondary)
                        Text(asked.amount).font(theme.words(.largeTitle, weight: .bold)).monospacedDigit().foregroundStyle(theme.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 12)
                    Button(action: giveUp) {
                        Image(systemName: "xmark").font(theme.words(.headline)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.textSecondary)
                    .disabled(busy || (saving && over == nil))
                    .accessibilityLabel(over == nil ? "Close without paying" : "Close")
                    .cmsInspectorID("Cms.payment.close")
                }
                if asked.lines.count > 1 { lines }
                if let over {
                    Text(over.message ?? "It wasn’t paid for, so nothing was saved.")
                        .font(theme.words(.body)).foregroundStyle(theme.textPrimary).fixedSize(horizontal: false, vertical: true)
                        .cmsInspectorID("Cms.payment.over")
                    big("OK", action: giveUp)
                } else if saving {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(answer?.message ?? "Paid. Saving it now…").font(theme.words(.body)).foregroundStyle(theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .cmsInspectorID("Cms.payment.saving")
                } else {
                    if asked.pretend == true {
                        Label("This site takes no real payments. Nothing is charged, and no card is needed.", systemImage: "info.circle")
                            .font(theme.words(.subheadline)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem {
                        Text(problem).font(theme.words(.subheadline)).foregroundStyle(theme.error).fixedSize(horizontal: false, vertical: true)
                    }
                    big(asked.pretend == true ? "Pretend to pay \(asked.amount)" : "Pay \(asked.amount)", action: pay)
                }
            }
            .padding(24)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(theme.background)
        .task(id: following) { if following { await follow() } }
        .cmsInspectorID("Cms.payment")
    }

    private var lines: some View {
        // At the largest text an amount goes under what it is for: beside it, both broke in half.
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 20))
        return VStack(spacing: 0) {
            ForEach(Array(asked.lines.enumerated()), id: \.offset) { i, line in
                if i > 0 { Divider() }
                row {
                    Text(line.quantity > 1 ? "\(line.quantity) × \(line.label)" : line.label)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Text(CmsPaymentAsked.words(line.amountMinor, asked.currency)).monospacedDigit().lineLimit(1).fixedSize()
                }
                .font(theme.words(.body)).foregroundStyle(theme.textPrimary).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
        .cmsInspectorID("Cms.payment.lines")
    }

    private func big(_ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(theme.primaryContrast) }
                Text(words).font(theme.words(.headline)).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 52)
            .background(theme.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(theme.primaryContrast)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy)
        .cmsInspectorID("Cms.payment.pay")
    }

    private func pay() {
        problem = nil
        if asked.pretend == true {
            busy = true
            Task {
                do { hear(try await client.payment(asked, .pretend)); following = answer?.isOver == false } catch { problem = "That didn’t work. Try again." }
                busy = false
            }
        } else if let page = asked.page.flatMap(URL.init(string:)) {
            following = true
            open(page)
        }
    }

    /// Asked every second or two while somebody pays: their own bank may take them somewhere else and back.
    private func follow() async {
        while !Task.isCancelled, over == nil, answer?.status != .done { // perf-ok: nothing tells the app when Stripe has the money; only while a payment is on screen
            if let next = try? await client.payment(asked) { hear(next) }
            try? await Task.sleep(for: .seconds(saving ? 1.5 : 2.5))
        }
    }

    private func hear(_ next: CmsPaymentAnswer) {
        answer = next
        if next.status == .paid || next.isOver, !saving { saving = true; close() }
        if next.status == .done { payment.settle(next) }
    }

    private func giveUp() {
        if let over { return payment.settle(over) }
        busy = true
        Task {
            // Paid at the last moment is paid.
            let last = (try? await client.payment(asked, .cancel)) ?? CmsPaymentAnswer(status: .cancelled)
            busy = false
            if last.status == .paid || last.status == .done { hear(last); following = true } else { payment.settle(last) }
        }
    }
}

#if os(iOS)
import SafariServices
import UIKit

/// Puts a payment in front of whatever asked for it, a form's own sheet included, which a SwiftUI sheet hung from the page
/// under it can't be.
struct CmsPaymentStep: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    @State private var stage = Stage()

    func body(content: Content) -> some View {
        content
            .background(Anchor(stage: stage).frame(width: 0, height: 0).accessibilityHidden(true))
            .onAppear { runtime.drawsPayments = true }
            .onChange(of: runtime.payment?.id) { _, id in
                if id != nil, let payment = runtime.payment { stage.show(payment, runtime) } else { stage.end(runtime) }
            }
    }

    private struct Anchor: UIViewRepresentable {
        let stage: Stage
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            stage.anchor = view
            return view
        }
        func updateUIView(_ view: UIView, context: Context) { stage.anchor = view }
    }

    @MainActor final class Stage {
        weak var anchor: UIView?
        private weak var sheet: UIViewController?
        private weak var safari: UIViewController?
        private var layered: UUID?

        func show(_ payment: CmsRuntime.Payment, _ runtime: CmsRuntime) {
            let view = CmsPaymentView(payment: payment, client: runtime.client, theme: runtime.theme,
                                      open: { [weak self] in self?.open($0) }, close: { [weak self] in self?.safari?.dismiss(animated: true) })
            // A phone in Sites has everything a site opens on that phone.
            if let layer = runtime.phoneLayer {
                layered = payment.layer
                layer.show(.init(id: payment.layer, slides: true, view: AnyView(view)) {
                    // The phone's site is being left with it open.
                    let client = runtime.client
                    Task { _ = try? await client.payment(payment.asked, .cancel) }
                    payment.settle(CmsPaymentAnswer(status: .cancelled))
                })
                return
            }
            let host = UIHostingController(rootView: view.preferredColorScheme(runtime.theme.isDark ? .dark : .light))
            // Swiped away it would leave the action waiting for ever.
            host.isModalInPresentation = true
            #if targetEnvironment(macCatalyst)
            host.preferredContentSize = CGSize(width: 480, height: 560)
            #else
            host.sheetPresentationController?.detents = [.medium(), .large()]
            #endif
            sheet = host
            present(host, over: { [weak self] in self?.anchor?.window?.rootViewController }, tries: 30)
        }

        /// In front of what is on screen, once nothing is on its way in or out: a question asked first may still be closing.
        private func present(_ host: UIViewController, over root: @escaping () -> UIViewController?, tries: Int) {
            var top = root()
            while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
            if let top, top.presentedViewController == nil, !top.isBeingPresented { top.present(host, animated: true); return }
            guard tries > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.sheet === host, host.presentingViewController == nil else { return }
                self.present(host, over: root, tries: tries - 1)
            }
        }

        private func open(_ page: URL) {
            #if targetEnvironment(macCatalyst)
            UIApplication.shared.open(page)
            #else
            var top = sheet ?? anchor?.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            let browser = SFSafariViewController(url: page)
            browser.dismissButtonStyle = .close
            safari = browser
            top?.present(browser, animated: true)
            #endif
        }

        func end(_ runtime: CmsRuntime) {
            if let layered { runtime.phoneLayer?.take(layered); self.layered = nil }
            guard let sheet else { return }
            // Safari is in front of it when the last word comes while its page is open.
            (sheet.presentingViewController ?? sheet).dismiss(animated: true)
        }
    }
}
#endif
