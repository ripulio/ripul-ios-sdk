import Foundation
@testable import RipulCmsScreens
@testable import RipulCmsUI
import RipulCmsCore
@testable import RipulSites

/// A made-up site with a card for each job, drawn from a query and with a layout of its own, as WAC Next's Jobs page has
/// them. Then cards written out, and blocks that between them have every kind of setting there is. Its rows are made up
/// too, so nothing is asked of anybody's server.
enum JobsSite {
    @MainActor static func workspace() async -> SiteWorkspace? {
        guard let site = try? SiteJSON.decode(Data(json.utf8)).objectValue else { return nil }
        var config = CmsClientConfig(getToken: { "made up" }, baseUrl: "https://jobs.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [JobsServer.self]
        config.urlSession = URLSession(configuration: session)
        let document = SiteDocument(json: site), server = MemoryServer(live: document, visitorKey: "")
        return SiteWorkspace(editor: SiteEditor(site: document, server: server), catalogue: await SiteBlockCatalogue.bundled(), clientConfig: config, visitorKey: "")
    }

    static let rows = [["id": "101", "name": "KFC", "role_label": "Team Member", "status": "active"], ["id": "102", "name": "Harbour Café", "role_label": "Barista", "status": "active"],
                       ["id": "103", "name": "City Library", "role_label": "Assistant", "status": "active"]]

    private static let json = #"""
    {"id":"jobs-site","name":"Jobs","updatedAt":"2026-12-22T00:00:00.000Z","landingPageId":"p_jobs",
     "queries":[{"id":"q_jobs","slug":"my_job_totals","name":"my job totals"},{"id":"q_shifts","slug":"my_shifts","name":"my shifts"}],
     "mutations":[{"id":"m_archive","slug":"archive_job","name":"Archive a job","confirm":"Archive this job?"},{"id":"m_edit","slug":"edit_job","name":"Edit a job"}],
     "pages":[
      {"id":"p_jobs","slug":"jobs","title":"Jobs","bodyType":"blocks","body":"","blocks":{"layout":"list","items":[
        {"id":"b_jobs","slug":"my_jobs_cards","type":"cards","name":"My jobs (cards)","props":{"display":"stack","cardStyle":"elevated","items":[{"rows":{"query":"my_job_totals","key":"id","card":{
          "title":"{name}","body":"{role_label}",
          "layout":{"kind":"row","gap":"md","align":"center","children":[{"kind":"stack","gap":"xs","width":"fill","children":[
            {"kind":"text","id":"title","style":"headline","text":"{name}"},{"kind":"text","id":"body","style":"subheadline","color":"mutedText","text":"{role_label}"}]}]},
          "tap":{"open":{"page":"job"}},"swipe":{"trailing":[{"label":"Archive","icon":"archive","color":"warning","run":"archive_job","inputs":{"id":"{id}"}}]}}}}]}},
        {"id":"b_more","slug":"reminders","type":"cards","name":"Reminders","props":{"display":"stack","items":[
          {"card":{"id":"timing","title":"Shift timing","body":"How a shift is rounded","tone":"tint","from":"2026-12-01","buttons":[{"label":"Change","run":"edit_job"},{"label":"Not now","look":"plain"}]}},
          {"card":{"id":"alerts","title":"Clock-in reminders","body":"When to be told"}}]}},
        {"id":"b_words","slug":"note","type":"text","name":"Note","props":{"content":"Hours are kept for a year.","align":"center","typography":{"size":"18px","weight":600,"color":"color.primary"}}},
        {"id":"b_figures","slug":"figures","type":"kpiStrip","name":"Figures","props":{"items":[{"label":"Worked","value":"12h"},{"label":"Earned","value":"£140"}]}}]}},
      {"id":"p_job","slug":"job","title":"Job settings","bodyType":"blocks","body":"","blocks":{"layout":"list","items":[
        {"id":"b_grid","slug":"shifts","type":"agGrid","name":"Shifts","props":{"querySlug":"my_shifts"}}]}}]}
    """#
}

/// Answers a query with rows, and everything else with nothing.
private final class JobsServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path.contains("/queries/"), url.path.hasSuffix("/run"),
              let body = try? JSONSerialization.data(withJSONObject: ["ok": true, "rows": url.path.contains("my_job_totals") ? JobsSite.rows : []] as [String: Any]),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
