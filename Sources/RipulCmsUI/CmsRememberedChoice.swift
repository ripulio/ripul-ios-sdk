import Foundation

/// What somebody left a choice list with, where the list says `remember`: kept on this phone from one opening to the next, for
/// one site and one person, and never sent anywhere.
struct CmsRememberedChoice: Equatable {
    /// The ticked or picked values, and every value there was then: one added since is told apart from one left out.
    var selection: [String]?
    var known: [String]?
    /// A period by its operator, and the two days somebody gave a `between`.
    var period: String?
    var from: String?
    var to: String?

    init(selection: [String]? = nil, known: [String]? = nil, period: String? = nil, from: String? = nil, to: String? = nil) {
        (self.selection, self.known, self.period, self.from, self.to) = (selection, known, period, from, to)
    }

    init(_ kept: [String: Any]) {
        self.init(selection: kept["selection"] as? [String], known: kept["known"] as? [String],
                  period: kept["period"] as? String, from: kept["from"] as? String, to: kept["to"] as? String)
    }

    var kept: [String: Any] {
        ["selection": selection as Any?, "known": known, "period": period, "from": from, "to": to].compactMapValues { $0 }
    }
}

extension CmsChoiceList {
    /// The choice to start with: what is gone since is dropped, and one added since is ticked where the list takes new ones.
    /// Nothing of it left: nil, and the list starts as it would for anybody.
    func restored(_ kept: CmsRememberedChoice?, _ options: [CmsChoiceOption]) -> [String]? {
        guard let chosen = kept?.selection else { return nil }
        let live = options.filter { !$0.placeholder && !$0.locked && $0.predicate == nil }.map(\.id)
        let next = selectNewOptions ? refreshed(chosen, previous: Set(kept?.known ?? live), available: live)
            : Array(chosen.filter(Set(live).contains).prefix(multi ? .max : 1))
        return next.count < max(minSelected, chosen.isEmpty ? 0 : 1) ? nil : next
    }

    /// The period to start with, while nothing else has set one: one of the list's own options, worked out again from today
    /// unless somebody gave its days.
    static func restoredPeriod(_ kept: CmsRememberedChoice?, _ props: [String: CmsJSON], parameter: CmsJSON?) -> CmsJSON? {
        guard period(of: parameter) == nil, let wanted = kept?.period,
              writtenOptions(props).contains(where: { $0.predicate == wanted && !$0.placeholder }) else { return nil }
        guard wanted == CmsRangePredicateOperator.between.rawValue else { return parameterValue(wanted) }
        guard let from = kept?.from, let to = kept?.to else { return nil }
        return parameterValue(wanted, range: (from, to))
    }
}

extension CmsRuntime {
    /// Whose choices they are: the person signed in with the site's own server, else the site's on this phone.
    private func choiceKey(_ slug: String) -> String {
        "io.ripul.cms.choice.\(client.launchSession?.scopeDigest ?? "site-\(cmsId)").\(slug)"
    }

    /// What was left in a list that remembers, read the first time it is asked for.
    func remembered(_ slug: String) -> CmsRememberedChoice? {
        if let known = rememberedChoices[slug] { return known }
        guard !client.keepsNothing else { return nil }
        let kept = UserDefaults.standard.dictionary(forKey: choiceKey(slug)).map(CmsRememberedChoice.init) // main-thread-ok: a few words, once as a list that remembers is first shown
        rememberedChoices[slug] = kept ?? .init()
        return kept
    }

    /// Called when somebody changes a list that remembers, never as the list fills itself in.
    func remember(_ choice: CmsRememberedChoice, in slug: String) {
        guard !client.keepsNothing, rememberedChoices[slug] != choice else { return }
        rememberedChoices[slug] = choice
        let key = choiceKey(slug), kept = choice.kept
        Task.detached(priority: .utility) { UserDefaults.standard.set(kept, forKey: key) }
    }
}
