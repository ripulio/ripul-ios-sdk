import Foundation
@testable import RipulCmsScreens
@testable import RipulCmsUI
import RipulCmsCore
@testable import RipulSites

/// A made-up site with a card for each job, drawn from a query and with a layout of its own, as WAC Next's Jobs page has
/// them. Then cards written out, and blocks that between them have every kind of setting there is. Its rows are made up
/// too, so nothing is asked of anybody's server.
enum JobsSite {
    @MainActor static func workspace() async -> SiteWorkspace? { await workspace(of: Data(json.utf8), rows: ["my_job_totals": rows, "my_roles": roles, "job_open": [open]]) }

    /// A site kept in a file (`-site <path>`), with the rows its queries answer with in another (`-rows <path>`: by the query's
    /// name). Any site can be looked at so, a customer's too, and nothing leaves this Mac.
    @MainActor static func kept() async -> SiteWorkspace? {
        guard let site = FileManager.default.contents(atPath: setting("site")) else { return nil }
        let rows = FileManager.default.contents(atPath: setting("rows")).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [[String: Any]]] }
        return await workspace(of: site, rows: rows ?? [:])
    }

    @MainActor private static func workspace(of data: Data, rows: [String: [[String: Any]]]) async -> SiteWorkspace? {
        // In a box with a line under it an answer has a colour of its own, as WAC Next's have.
        let data = setting("tabs").isEmpty ? data : Data(String(decoding: data, as: UTF8.self).replacing(#""label":"Workplace","#, with: #""label":"Workplace","look":"underline","#).utf8)
        guard var site = try? SiteJSON.decode(data).objectValue else { return nil }
        if !setting("tabs").isEmpty, let frame = try? SiteJSON.decode(Data(tabs.utf8)) {
            site["pages"] = .array((site["pages"]?.arrayValue ?? []) + [frame])
            site["shellPageId"] = .string("p_app")
            // Back and the title on one line in the bar, light on the brand's colour.
            if let look = try? SiteJSON.decode(Data(##"{"defaultMasthead":"pageHeader","primitives":{"plum":"#6F2D80","lilac":"#A17AB1","teal":"#12CEA8","deepTeal":"#067768","orange":"#E67B19","ink":"#373635","grey":"#878686","white":"#FFFFFF","mist":"#EFEFEF"},"palette":{"primary":"plum","accent":"teal","success":"accent","text":"ink","mutedText":"grey","paper":"white","background":"mist"},"components":{"form.value":"accent","form.selected":"accent","tabBar.selected":"accent"},"formPresentation":{"default":"page"},"mastheads":{"pageHeader":{"overlap":24,"cut":"straight","subtitleSize":16,"height":44,"lightStatusBar":true,"titleWeight":700,"text":"color.onBrand","padding":24,"fill":"gradient","scroll":"under","align":"leading","titleSize":32,"barTitleLeading":true}}}"##.utf8)).objectValue {
                site["theme"] = .object((site["theme"]?.objectValue ?? [:]).merging(look) { $1 })
            }
        }
        JobsServer.rows = rows
        var config = CmsClientConfig(getToken: { "made up" }, baseUrl: "https://jobs.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [JobsServer.self]
        config.urlSession = URLSession(configuration: session)
        let document = SiteDocument(json: site), server = MemoryServer(live: document, visitorKey: "")
        return SiteWorkspace(editor: SiteEditor(site: document, server: server), catalogue: await SiteBlockCatalogue.bundled(), clientConfig: config, visitorKey: "")
    }

    /// As a list of jobs with their totals has them: what people read, what only the site does, and one that has earned nothing.
    static let rows: [[String: Any]] = [
        ["id": 101, "user_id": "u_1", "name": "KFC", "job_logo": "https://jobs.invalid/k.png", "color": "#C2410C", "role_label": "Team Member", "shifts": 12, "hours": 96.5, "pay": 1103.2, "last_shift": "2026-12-27T17:30:00"],
        ["id": 102, "user_id": "u_1", "name": "Harbour Café", "job_logo": NSNull(), "color": "#0F766E", "role_label": "Barista", "shifts": 4, "hours": 31, "pay": 412, "last_shift": "2026-12-20T09:00:00"],
        ["id": 103, "user_id": "u_1", "name": "City Library", "job_logo": NSNull(), "color": "#6D28D9", "role_label": "Assistant", "shifts": 0, "hours": 0, "pay": NSNull(), "last_shift": NSNull()],
    ]

    /// One job's roles, as WAC Next's Job settings has them: a design for each kind, two of them alike.
    static let roles: [[String: Any]] = [
        ["id": 1, "job_name": "Tesco", "how_many": "3 roles", "name": "Accountant", "rate": 20, "status": "active", "is_default": true, "has_rules": false, "can_add": true],
        ["id": 2, "job_name": "Tesco", "how_many": "3 roles", "name": "Bar manager", "rate": 12, "status": "active", "is_default": false, "has_rules": true, "can_add": true],
        ["id": 3, "job_name": "Tesco", "how_many": "3 roles", "name": "Barista", "rate": 11.5, "status": "archived", "is_default": false, "has_rules": false, "can_add": true],
    ]

    /// The job that was opened. Only the header of its page reads it.
    static let open: [String: Any] = ["id": 1, "job_name": "Tesco", "how_many": "3 roles", "name": "Accountant", "rate": 20]

    private static func role(_ tap: String) -> String {
        #"""
        {"title":"{name}",\#(tap)"layout":{"kind":"stack","gap":"sm","children":[
          {"kind":"row","gap":"sm","align":"center","children":[{"kind":"text","id":"title","style":"headline","text":"{name}"},{"kind":"badge","id":"default","text":"Default","look":"filled","when":{"column":"is_default","equals":true}}]},
          {"kind":"row","gap":"sm","align":"center","children":[{"kind":"text","id":"rate","style":"subheadline","color":"mutedText","text":"{rate|£#,##0.00}/hr"},
            {"kind":"badge","id":"conditions","text":"Overtime rules added","when":{"column":"has_rules","equals":true}},
            {"kind":"badge","id":"plain","text":"No overtime rules","look":"neutral","when":{"column":"has_rules","equals":false}}]}]}}
        """#
    }

    /// A form as WAC Next's are: cards with a box on each, one that shows only for some answers, two side by side, and a sum.
    private static let editJob = #"""
    {"enabled":true,"operation":"update","inputs":[
       {"name":"id","type":"integer","hidden":true},
       {"name":"name","type":"string","label":"Workplace","required":true,"placeholder":"e.g. KFC"},
       {"name":"kind","type":"string","label":"Job type","choiceStyle":"inline","options":{"strict":true,"choices":[{"value":"full_time","label":"Full-time"},{"value":"part_time","label":"Part-time"},{"value":"Casual"}]}},
       {"name":"hours","type":"integer","label":"Hours a week","showWhen":{"input":"kind","in":["full_time"]}},
       {"name":"starts","type":"time","label":"Starts"},{"name":"ends","type":"time","label":"Ends"},
       {"name":"rate","type":"float","label":"Hourly rate","prefix":"£","description":"Before tax"}],
     "form":{"title":"{name}","style":"cards","presentation":"page","titlePlacement":"navigationBar","computed":{"week":"rate * 40"},"sections":[
       {"items":["name"]},{"items":["kind","hours"]},{"heading":"Your day","items":[{"row":["starts","ends"]}]},
       {"heading":"Your pay","items":["rate",{"summary":[{"label":"An hour","amount":"{rate|£0.00}"}],"total":{"label":"A full week","amount":"{week|£#,##0.00}"}}]}]}}
    """#

    /// `-tabs 1`: under a tab bar of its own, which goes away on a page further in, and with the title beside Back, both as WAC Next has them.
    private static let tabs = #"""
    {"id":"p_app","slug":"app","title":"Frame","bodyType":"blocks","body":"","blocks":{"layout":"list","items":[{"id":"b_outlet","type":"pageOutlet","props":{}},
      {"id":"b_tabs","slug":"tabs","type":"tabBar","name":"Tabs","props":{"hideOnPush":true,"items":[{"icon":"home","actionType":"link","targetPageSlug":"jobs","label":"Jobs","visibility":"everyone"},{"icon":"calendar","actionType":"link","targetPageSlug":"roles","label":"Roles","visibility":"everyone"}]}}]}}
    """#

    private static let json = #"""
    {"id":"jobs-site","name":"Jobs","updatedAt":"2026-12-22T00:00:00.000Z","landingPageId":"p_jobs",
     "queries":[{"id":"q_jobs","slug":"my_job_totals","name":"my job totals"},{"id":"q_shifts","slug":"my_shifts","name":"my shifts"},{"id":"q_roles","slug":"my_roles","name":"my roles"},{"id":"q_open","slug":"job_open","name":"the open job"}],
     "mutations":[{"id":"m_archive","slug":"archive_job","name":"Archive a job","confirm":"Archive this job?"},{"id":"m_edit","slug":"edit_job","name":"Edit a job","action":\#(editJob)}],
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
      {"id":"p_job","slug":"job","title":"Job settings","masthead":{"style":"standard","title":"Job settings","record":{"querySlug":"job_open","titleColumn":"job_name","subtitleColumn":"how_many"}},"bodyType":"blocks","body":"","blocks":{"layout":"list","items":[
        {"id":"b_grid","slug":"shifts","type":"agGrid","name":"Shifts","props":{"querySlug":"my_shifts"}}]}},
      {"id":"p_roles","slug":"roles","title":"Roles","bodyType":"blocks","body":"","blocks":{"layout":"list","items":[
        {"id":"b_roles","slug":"roles_cards","type":"cards","name":"Role cards","props":{"display":"stack","items":[
          {"rows":{"query":"my_roles","key":"id","cardsBy":{"column":"status","cards":{
            "active":\#(role(#""tap":{"open":{"page":"job"}},"#)),"single":\#(role("")),
            "archived":{"title":"{name}","layout":{"kind":"stack","children":[{"kind":"text","style":"footnote","text":"Archived role"},{"kind":"text","style":"headline","text":"{name}"}]}}}}}},
          {"card":{"id":"add","title":"Add a role","query":"my_roles","when":{"column":"can_add","equals":true}}},
          {"card":{"id":"fixed","title":"Fixed income","body":"Paid the same each month","query":"my_roles","when":{"column":"salary","equals":true}}},
          {"card":{"id":"photo","title":"Add a photo","variants":[{"name":"done","title":"Photo added","when":{"column":"has_photo","equals":true}}]}}]}},
        {"id":"b_banner","slug":"banner","type":"cards","name":"Banner","props":{"display":"first","items":[{"card":{"id":"failed","title":"Payment failed","query":"my_roles","when":{"column":"failed","equals":true}}}]}},
        {"id":"b_closed","slug":"closed","type":"section","name":"Closed for now","props":{"visibleWhen":{"querySlug":"my_roles","column":"closed","equals":"true"}},
         "children":{"layout":"list","items":[{"id":"b_closed_words","slug":"closed_words","type":"text","name":"Closed words","props":{"content":"We are closed today."}}]}}]}}]}
    """#
}

/// Answers a query with rows, and everything else with nothing.
private final class JobsServer: URLProtocol {
    nonisolated(unsafe) static var rows: [String: [[String: Any]]] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path.contains("/queries/"), url.path.hasSuffix("/run"),
              let body = try? JSONSerialization.data(withJSONObject: ["ok": true, "rows": Self.rows[url.deletingLastPathComponent().lastPathComponent] ?? []] as [String: Any]),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
