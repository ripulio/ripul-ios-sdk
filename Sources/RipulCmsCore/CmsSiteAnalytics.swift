import Foundation

/// Declarative client-side analytics, crash reporting, in-app messaging and install attribution
/// for a CMS site's native apps (`portalConfig.analytics`, docs/architecture/cmsAnalytics.md).
package struct CmsSiteAnalytics: Equatable {
    package struct AppConfig: Equatable {
        package var bundle: String
        /// Provider kind ("firebase", "appsflyer", "facebook", "customerio", "plotline") -> settings map.
        package var providers: [String: [String: CmsJSON]]
    }

    package struct TraitMapping: Equatable {
        package var name: String
        package var column: String
        package var provider: String?
    }

    package struct Identity: Equatable {
        package var query: String
        package var userIdColumn: String
        package var traits: [TraitMapping]
    }

    package struct EventRule: Equatable {
        package var event: String?
        package var screenName: String?
        package var providerEvents: [String: String]
        package var properties: [String: CmsJSON]
        package var onFailureEvent: String?
        package var onFailureProviderEvents: [String: String]
    }

    package struct IntentMarker: Equatable {
        package var keys: [String]
        package var value: String
        package var name: String
    }

    package struct Attribution: Equatable {
        package var referralKeys: [String]
        package var intentMarkers: [IntentMarker]
        package var installEvent: String?
        package var mediaSourceEvent: String?
        package var referLinkEvent: String?
    }

    package var apps: [AppConfig] = []
    package var identity: Identity?
    package var screens: [String: EventRule] = [:]
    package var mutations: [String: EventRule] = [:]
    package var attribution: Attribution?

    package init?(_ raw: CmsJSON?) {
        guard let o = raw?.objectValue else { return nil }
        apps = (o["apps"]?.arrayValue ?? []).compactMap { entry -> AppConfig? in
            guard let obj = entry.objectValue,
                  let bundle = obj.string("bundle"), !bundle.isEmpty,
                  let rawProviders = obj.object("providers") else { return nil }
            var providers: [String: [String: CmsJSON]] = [:]
            for (kind, value) in rawProviders {
                if let map = value.objectValue {
                    providers[kind.lowercased()] = map
                }
            }
            return AppConfig(bundle: bundle, providers: providers)
        }
        if let idObj = o.object("identity"), let query = idObj.string("query"), !query.isEmpty {
            let userIdColumn = idObj.string("userIdColumn").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
            let traits = (idObj["traits"]?.arrayValue ?? []).compactMap { item -> TraitMapping? in
                guard let m = item.objectValue,
                      let name = m.string("name"), !name.isEmpty,
                      let column = m.string("column"), !column.isEmpty else { return nil }
                return TraitMapping(name: name, column: column, provider: m.string("provider")?.lowercased())
            }
            identity = Identity(query: query, userIdColumn: userIdColumn, traits: traits)
        }
        screens = Self.parseRules(o.object("screens"))
        mutations = Self.parseRules(o.object("mutations"))
        if let attr = o.object("attribution") {
            let referralKeys = (attr["referralKeys"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty }
            let markers = (attr["intentMarkers"]?.arrayValue ?? []).compactMap { item -> IntentMarker? in
                guard let m = item.objectValue,
                      let value = m.string("value"), !value.isEmpty,
                      let name = m.string("name"), !name.isEmpty else { return nil }
                let keys = (m["keys"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty }
                guard !keys.isEmpty else { return nil }
                return IntentMarker(keys: keys, value: value.lowercased(), name: name)
            }
            attribution = Attribution(
                referralKeys: referralKeys,
                intentMarkers: markers,
                installEvent: attr.string("installEvent").flatMap { $0.isEmpty ? nil : $0 },
                mediaSourceEvent: attr.string("mediaSourceEvent").flatMap { $0.isEmpty ? nil : $0 },
                referLinkEvent: attr.string("referLinkEvent").flatMap { $0.isEmpty ? nil : $0 }
            )
        }
        guard !apps.isEmpty || identity != nil || !screens.isEmpty || !mutations.isEmpty || attribution != nil else { return nil }
    }

    private static func parseRules(_ object: [String: CmsJSON]?) -> [String: EventRule] {
        guard let object else { return [:] }
        var out: [String: EventRule] = [:]
        for (slug, value) in object {
            guard let r = value.objectValue else { continue }
            var providerEvents: [String: String] = [:]
            for (k, v) in r.object("providerEvents") ?? [:] {
                if let s = v.stringValue, !s.isEmpty { providerEvents[k.lowercased()] = s }
            }
            var failProviderEvents: [String: String] = [:]
            for (k, v) in r.object("onFailureProviderEvents") ?? [:] {
                if let s = v.stringValue, !s.isEmpty { failProviderEvents[k.lowercased()] = s }
            }
            out[slug] = EventRule(
                event: r.string("event").flatMap { $0.isEmpty ? nil : $0 },
                screenName: r.string("screenName").flatMap { $0.isEmpty ? nil : $0 },
                providerEvents: providerEvents,
                properties: r.object("properties") ?? [:],
                onFailureEvent: r.string("onFailureEvent").flatMap { $0.isEmpty ? nil : $0 },
                onFailureProviderEvents: failProviderEvents
            )
        }
        return out
    }

    /// Provider configurations matching the running app's bundle identifier.
    package func providers(for bundle: String?) -> [String: [String: CmsJSON]]? {
        guard let bundle, !bundle.isEmpty else { return nil }
        return apps.first { $0.bundle == bundle }?.providers
    }

    /// Extracts userId and per-provider traits from the identity query's first row.
    package func resolvedIdentity(from row: [String: CmsJSON]) -> (userId: String, shared: [String: Any], byProvider: [String: [String: Any]])? {
        guard let identity else { return nil }
        let userId = CmsPrimitives.text(row[identity.userIdColumn]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userId.isEmpty else { return nil }
        var shared: [String: Any] = [:]
        var byProvider: [String: [String: Any]] = [:]
        for mapping in identity.traits {
            guard let raw = row[mapping.column], raw != .null, let native = Self.nativeValue(raw) else { continue }
            if let provider = mapping.provider, !provider.isEmpty {
                byProvider[provider, default: [:]][mapping.name] = native
            } else {
                shared[mapping.name] = native
            }
        }
        return (userId, shared, byProvider)
    }

    /// Resolves static/templated event properties against optional source values.
    package static func resolveProperties(_ template: [String: CmsJSON], values: [String: CmsJSON] = [:]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, raw) in template {
            if case .string(let s) = raw, s.contains("{") {
                if let filled = CmsPrimitives.fill(s, valueOf: { name, _ in CmsPrimitives.text(CmsPrimitives.rowValue(values, name)) }) {
                    out[key] = filled
                }
            } else if let native = nativeValue(raw) {
                out[key] = native
            }
        }
        return out
    }

    package static func nativeValue(_ json: CmsJSON) -> Any? {
        switch json {
        case .null: return nil
        case .bool(let b): return b
        case .number(let n): return n == n.rounded() && abs(n) < 9e15 ? Int(n) : n
        case .string(let s): return s
        case .array(let items): return items.compactMap(nativeValue)
        case .object(let dict):
            var mapped: [String: Any] = [:]
            for (k, v) in dict { if let val = nativeValue(v) { mapped[k] = val } }
            return mapped
        }
    }
}
