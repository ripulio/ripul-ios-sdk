import SwiftUI
import RipulCmsCore

/// Pure host-data adapter translating `SiteDomainsOverview` into `host:domains_*`
/// datasets for the `ripul-app` CMS `domains` page.
package enum SiteDomainsCmsHostDataBuilder {
    package static func build(
        overview: SiteDomainsOverview?,
        cmsId: String?,
        error: String?,
        busy: Bool
    ) -> [String: [[String: CmsJSON]]] {
        let isLoading = overview == nil && error == nil
        let showConnectionCard = overview.map { !$0.configured || $0.connectionError != nil } ?? false
        let stateRow: [String: CmsJSON] = [
            "loading": .string(isLoading ? "true" : "false"),
            "error": .string(error ?? ""),
            "hasError": .string(!(error ?? "").isEmpty ? "true" : "false"),
            "showConnectionCard": .string(showConnectionCard ? "true" : "false"),
            "connectionError": .string(overview?.connectionError ?? ""),
        ]

        var rows: [[String: CmsJSON]] = []
        if let data = overview {
            let canConnect = data.configured && data.connectionError == nil && !busy
            rows.append([
                "id": .string("__connect_address__"),
                "sectionId": .string("addresses"),
                "sectionTitle": .string("Site addresses"),
                "sectionFooter": .string(""),
                "rowKind": .string("action"),
                "rowAction": .string("connectAddress"),
                "sfIcon": .string("plus"),
                "materialIcon": .string("add"),
                "iconColor": .string("primary"),
                "title": .string("Connect address"),
                "titleColor": .string("primary"),
                "showChevron": .string("false"),
                "isDisabled": .string(canConnect ? "false" : "true"),
                "testId": .string("Domains.connectAddress"),
                "statusLabel": .string(""),
            ])

            let filtered = data.addresses.filter { cmsId == nil || $0.cmsId == cmsId }
            for address in filtered {
                let statusLabel = (!data.configured && address.status == "pending") ? "Not checked" : address.statusTitle
                let statusColor = address.status == "live" ? "success" : "mutedText"
                let siteLabel = data.sites.first(where: { $0.id == address.cmsId })?.name
                    ?? (address.protected ? "Ripul platform" : "No site connected")
                let openUrl = address.status == "live" ? "https://\(address.hostname)" : ""
                let canDisconnect = !address.protected && (address.siteKeyId != nil || address.managed) && address.status != "disconnected"
                rows.append([
                    "id": .string("addr:\(address.hostname)"),
                    "sectionId": .string("addresses"),
                    "sectionTitle": .string("Site addresses"),
                    "sectionFooter": .string(""),
                    "rowKind": .string("address"),
                    "title": .string(address.hostname),
                    "hostname": .string(address.hostname),
                    "statusLabel": .string(statusLabel),
                    "statusColor": .string(statusColor),
                    "siteLabel": .string(siteLabel),
                    "message": .string(address.message ?? ""),
                    "openUrl": .string(openUrl),
                    "canEdit": .string(!address.protected ? "true" : "false"),
                    "editLabel": .string(address.status == "live" ? "Change site" : "Connect / retry"),
                    "actionsDisabled": .string(canConnect ? "false" : "true"),
                    "canDisconnect": .string(canDisconnect ? "true" : "false"),
                    "disconnectDisabled": .string((data.configured && !busy) ? "false" : "true"),
                ])
            }

            rows.append([
                "id": .string("__manage_domains__"),
                "sectionId": .string("manage"),
                "sectionTitle": .string(""),
                "sectionFooter": .string("Connect addresses on ripul.io or add another domain you own."),
                "rowKind": .string("action"),
                "rowAction": .string("manageDomains"),
                "sfIcon": .string("globe"),
                "materialIcon": .string("language"),
                "iconColor": .string("primary"),
                "title": .string("Manage domains"),
                "titleColor": .string("text"),
                "showChevron": .string("true"),
                "isDisabled": .string((data.configured && !busy) ? "false" : "true"),
                "testId": .string("Domains.manageDomains"),
                "statusLabel": .string(""),
            ])
        }

        return [
            "host:domains_state": [stateRow],
            "host:domains_rows": rows,
        ]
    }
}
