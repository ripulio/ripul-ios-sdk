import SwiftUI

/// Site addresses and Cloudflare domain onboarding, shared by iPhone and Mac Catalyst.
/// Powered by the `ripul-app` CMS `domains` page (`SiteDomainsCmsHostDataBuilder`),
/// keeping the native `SiteAddressEditor` sheet and `DomainZonesView` push cleanly
/// in the thin host adapter.
public struct SiteDomainsScreen: View {
    @StateObject private var model: SiteDomainsModel
    @State private var editing: AddressEditorChoice?
    @State private var removing: SiteDomainAddress?
    @State private var showingZones = false
    @ObservedObject private var cmsConfig = RipulFirstPartyCms.shared
    @Environment(\.openURL) private var openURL
    private let cmsId: String?

    public init(clientConfig: CmsClientConfig, cmsId: String? = nil) {
        _model = StateObject(wrappedValue: SiteDomainsModel(config: clientConfig))
        self.cmsId = cmsId
    }
    private struct AddressEditorChoice: Identifiable {
        let address: SiteDomainAddress?
        var id: String { address?.hostname ?? "new" }
    }
    public var body: some View {
        let hostData = SiteDomainsCmsHostDataBuilder.build(
            overview: model.overview,
            cmsId: cmsId,
            error: model.error,
            busy: model.busy
        )
        CmsPageView(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            pageSlug: "domains",
            clientConfig: cmsConfig.clientConfig(),
            visitorSiteKey: cmsConfig.siteKey,
            edgeSwipeEnabled: false,
            themeSource: .host,
            authReady: true,
            hostData: hostData,
            hostActionHandler: handleAction,
            onHostRefresh: { await model.act { try await model.refresh() } },
            scrollPerfPath: "domains",
            managesNavigationTitle: false,
            hidesTopEdgeEffect: true,
            bundledSnapshot: cmsConfig.bundledSnapshotData,
            enableOfflineSnapshotCache: true
        )
        .background(Color.ripul(.surfaceSunken))
        .navigationTitle("Domains")
        .navigationDestination(isPresented: $showingZones) {
            DomainZonesView(model: model)
        }
        .disabled(model.busy)
        .toolbar { ToolbarItem(placement: .primaryAction) {
            Button { Task { await model.act { try await model.refresh() } } } label: { Image(systemName: "arrow.clockwise") }
                .accessibilityLabel("Refresh domains")
        } }
        .task { await model.act { try await model.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: RipulSecureConnection.didSave)) { _ in
            Task { await model.act { try await model.refresh() } }
        }
        .ripulSheet(item: $editing) { choice in
            NavigationStack { SiteAddressEditor(model: model, address: choice.address, initialCmsId: cmsId) }
        }
        .ripulConfirmationDialog("Disconnect \(removing?.hostname ?? "address")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            if let address = removing {
                Button("Disconnect", role: .destructive) {
                    Task { await model.act {
                        let suffix = address.siteKeyId.map { "?siteKeyId=\(SiteDomainsClient.encode($0))" } ?? ""
                        try await model.client.perform("/addresses/\(SiteDomainsClient.encode(address.hostname))\(suffix)", method: "DELETE")
                        try await model.refresh()
                    } }
                }
            }
        } message: { Text("This removes its site connection and Cloudflare hosting address. The site's other addresses remain available.") }
    }

    private func handleAction(_ name: String, _ params: [String: CmsJSON]) {
        switch name {
        case "domains.enterToken":
            Task { await model.act {
                struct Capture: Decodable { let captureUrl: URL }
                let result: Capture = try await model.client.request("/credential", method: "POST", body: [:])
                if !RipulSecureConnection.open(result.captureUrl) { openURL(result.captureUrl) }
            } }

        case "domains.rowAction":
            switch params["action"]?.displayString ?? "" {
            case "connectAddress":
                editing = AddressEditorChoice(address: nil)
            case "manageDomains":
                showingZones = true
            default:
                break
            }

        case "domains.editAddress":
            let hostname = params["hostname"]?.displayString ?? ""
            if let addr = model.overview?.addresses.first(where: { $0.hostname == hostname }) {
                editing = AddressEditorChoice(address: addr)
            }

        case "domains.disconnectAddress":
            let hostname = params["hostname"]?.displayString ?? ""
            if let addr = model.overview?.addresses.first(where: { $0.hostname == hostname }) {
                removing = addr
            }

        default:
            break
        }
    }
}

private struct SiteAddressEditor: View {
    @ObservedObject var model: SiteDomainsModel
    let address: SiteDomainAddress?
    let initialCmsId: String?
    @State private var zone = ""
    @State private var label = ""
    @State private var site = ""
    @State private var key = ""
    @Environment(\.dismiss) private var dismiss
    private var keys: [DomainSiteChoice.Key] { model.overview?.sites.first { $0.id == site }?.keys ?? [] }
    private var hostname: String { address?.hostname ?? (label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? zone : "\(label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).\(zone)") }
    var body: some View {
        Form {
            if let error = model.error { Section { Text(error).foregroundStyle(.ripul(.danger)) } }
            Section {
                if address != nil { Text(hostname).textSelection(.enabled) }
                else {
                    RipulPicker("Domain", selection: $zone) {
                        ForEach(model.overview?.zones.filter { $0.status == "active" } ?? []) { Text($0.name).tag($0.name) }
                    }
                    TextField("Subdomain, e.g. bookings", text: $label)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.URL)
                        #endif
                    Text(hostname).font(.ripul(.footnote)).foregroundStyle(.ripul(.textSecondary))
                }
            } header: { Text("Address") } footer: { if address == nil { Text("Leave the subdomain blank to use the domain itself.") } }
            Section {
                RipulPicker("Site", selection: $site) { ForEach(model.overview?.sites ?? []) { Text($0.name).tag($0.id) } }
                if keys.count > 1 {
                    RipulPicker("Configuration", selection: $key) {
                        Text("Choose configuration").tag("")
                        ForEach(keys) { Text($0.name).tag($0.id) }
                    }
                }
            } footer: { if keys.count > 1 { Text("The configuration selects the site's sign-in and member settings.") } }
            if let old = address?.cmsId, old != site { Section { Text("Visitors to this address will open the newly selected site after you connect it.") } }
            Section {
                Button(model.busy ? "Connecting…" : "Connect") {
                    Task { await model.act {
                        var body: [String:CmsJSON] = ["hostname":.string(hostname), "cmsId":.string(site), "previousSiteKeyId":address?.siteKeyId.map(CmsJSON.string) ?? .null]
                        if !key.isEmpty { body["siteKeyId"] = .string(key) }
                        try await model.client.perform("/addresses", body: body)
                        try await model.refresh()
                        dismiss()
                    } }
                }.disabled(site.isEmpty || hostname.isEmpty || (keys.count > 1 && key.isEmpty))
            }
        }
        .disabled(model.busy)
        .dismissesKeyboardOnTapAway()
        .navigationTitle("Connect address")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.busy) } }
        .onAppear {
            model.error = nil
            zone = model.overview?.zones.first { $0.name == "ripul.io" }?.name ?? model.overview?.zones.first { $0.status == "active" }?.name ?? ""
            site = address?.cmsId ?? initialCmsId ?? model.overview?.sites.first?.id ?? ""
            key = address?.siteKeyId ?? (keys.count == 1 ? keys[0].id : "")
        }
        .onChange(of: site) { _, _ in key = keys.count == 1 ? keys[0].id : (keys.contains { $0.id == address?.siteKeyId } ? address?.siteKeyId ?? "" : "") }
    }
}
