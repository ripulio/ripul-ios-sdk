import SwiftUI
@testable import RipulAgentCore
@testable import RipulUI
@testable import RipulCmsScreens
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// `-mode sitesflow -server <address> -admin <token> -member <token> -runout <token> -out <folder>`:
/// `-forms 1`: only a form's, on a site that has one.
/// a site's whole working life through the real client, against the server's own code
/// (`chrome-extension/packages/api/src/cmsDefinitions/__tests__/sitesServer.test.ts`), with no hands
/// on it. Each step reads the server for what happened, not the editor.
struct SitesFlow: View {
    var body: some View {
        ProgressView().task {
            do { if setting("forms").isEmpty { try await run() } else { try await forms() } } catch { say("FAILED stopped: \(error)") }
            say("END")
        }
    }

    private func client(_ token: String, fresh: String? = nil) -> SitesClient {
        let token = setting(token), new = fresh.map { setting($0) }
        return SitesClient(config: CmsClientConfig(getToken: { token }, baseUrl: setting("server")), freshToken: new.map { new in { new } })
    }

    private func check(_ what: String, _ ok: Bool, _ found: @autoclosure () -> Any = "") { say(ok ? "ok      \(what)" : "FAILED  \(what) \(found())") }

    private func refusal(_ work: () async throws -> Void) async -> Error? { do { try await work(); return nil } catch { return error } }

    /// The site's own words, for its key order to be compared outside.
    private func keep(_ id: String, as name: String) async throws {
        var request = URLRequest(url: URL(string: "\(setting("server"))/admin/cms-definitions/\(id)")!)
        request.setValue("Bearer \(setting("admin"))", forHTTPHeaderField: "Authorization")
        request.setValue(CmsBlockRegistry.capabilities.joined(separator: ","), forHTTPHeaderField: CmsPrimitives.capabilitiesHeader)
        try await URLSession.shared.data(for: request).0.write(to: URL(fileURLWithPath: setting("out")).appendingPathComponent("\(name).json"))
    }

    @MainActor
    private func run() async throws {
        let server = client("admin")
        let sites = try await server.sites()
        guard let site = sites.first else { return say("FAILED no site") }
        let id = site.id
        check("the list names it", site.name == "Playground" && site.pageCount > 10 && site.isApp, site)

        // Who may
        let member = await refusal { _ = try await client("member").sites() }
        check("a member is told they can't", member as? SiteServerError == .notAllowed, member as Any)
        let gone = await refusal { _ = try await client("runout").sites() }
        check("a sign-in that ran out is said", gone as? SiteServerError == .signedOut, gone as Any)
        check("or changed for a new one", try await client("runout", fresh: "admin").sites().count == sites.count)

        // A change saves by itself, to a draft
        try await keep(id, as: "0-before")
        let editor = SiteEditor(site: try await server.site(id), server: server)
        guard let (page, ref) = firstText(editor.document) else { return say("FAILED no text block") }
        func text(_ site: SiteDocument) -> String? { site.block(ref)?.object("props")?.string("content") }
        func write(_ words: String) { editor.set(ref, ["props", "content"], to: .string(words), name: "Change Text") }
        func settled() async { for _ in 0..<80 where editor.saveState != .saved { try? await Task.sleep(for: .milliseconds(100)) } }
        let first = text(editor.document) ?? ""
        write("Changed on the phone")
        await settled()
        check("it saved by itself", editor.saveState == .saved, editor.saveState)
        guard let draft = editor.draft else { return say("FAILED no draft") }
        check("into a draft", text(try await server.site(draft.id)) == "Changed on the phone")
        check("and not the live site", text(try await server.site(id)) == first)
        let madeFrom = try await editor.beforeDraft()
        check("the draft knows what it was made from", draft.startedFrom != nil && text(madeFrom) == first, draft)
        check("the list counts the draft", try await server.sites().first { $0.id == id }?.draftCount == 1)

        // An agent at work on the same draft
        let other = client("admin")
        var theirs = try await other.site(draft.id)
        theirs.setPage(page, ["title"], to: .string("Renamed by an agent"))
        _ = try await other.save(draft.id, theirs.parts(differingFrom: try await other.site(draft.id)), base: theirs.updatedAt)
        write("Changed again")
        await settled()
        let both = try await server.site(draft.id)
        check("two at once both keep their change", text(both) == "Changed again" && both.page(page)?.string("title") == "Renamed by an agent", editor.saveState)
        check("and the editor shows both", editor.document.page(page)?.string("title") == "Renamed by an agent")

        // Publishing, and going back
        let catalogue = await SiteBlockCatalogue.bundled()
        let report = try await editor.report(catalogue)
        check("Publish says what changed, and no more", report.changes.count == 1 && report.changes.first?.title == "Renamed by an agent" && report.changes.first?.details.count == 2
              && report.clashes.isEmpty && report.problems.isEmpty, report)
        for change in report.changes { say("        \(change.kind) \(change.title): \(change.details.joined(separator: " | "))") }
        let before = try await editor.publish()
        try await keep(id, as: "1-published")
        check("published", text(try await server.site(id)) == "Changed again")
        check("the draft has gone", try await server.drafts(of: id).filter { !$0.isPublished }.isEmpty && editor.draft == nil)
        let versions = try await editor.versions()
        for version in versions { say("        \(version.title)") }
        check("a version was kept", before != nil && versions.contains { $0.id == before?.id }, versions)
        guard let before else { return }
        try await editor.restore(before)
        try await keep(id, as: "2-back")
        check("gone back", text(try await server.site(id)) == first && text(editor.document) == first)

        // The same thing changed on both
        // (Going back from each leaves the live site as it was before that publish: with theirs.)
        for (preference, mine, theirs) in [(SitePreference.mine, "Mine", "Theirs"), (.live, "Mine too", "Theirs too")] {
            let kept = preference == .mine ? mine : theirs
            write(mine)
            _ = await editor.save()
            var live = try await server.site(id)
            live.set(ref, ["props", "content"], to: .string(theirs))
            _ = try await server.save(id, live.parts(differingFrom: try await server.site(id)), base: live.updatedAt)
            let clash = try await editor.report(catalogue).clashes.first
            check("both changed it", clash?.mine == "“\(mine)”" && clash?.live == "“\(theirs)”", clash as Any)
            if let clash { say("        \(clash.title), on \(clash.place ?? "-"): yours \(clash.mine), the live site's \(clash.live)") }
            let asked = await refusal { _ = try await editor.publish() }
            if case .conflicts(let list)? = asked as? SiteServerError { check("so it asks", list.count == 1) } else { check("so it asks", false, asked as Any) }
            let back = try await editor.publish(keeping: [clash?.id ?? "": preference])
            let now = text(try await server.site(id))
            check("and keeps \(preference == .mine ? "mine" : "theirs")", now == kept, now as Any)
            if let back { try await editor.restore(back) }
        }

        // The everyday things, as the server checks them
        let types = catalogue.types
        var made: [String] = []
        let new = editor.addPage(called: "Made here", after: page)!
        for type in types { if editor.add(type, to: new) != nil { made.append(type.type) } }
        let copy = editor.duplicatePage(page)!
        editor.change("Colour") { $0.set(["theme", "palette", "primary"], to: .string("#224466")); return true }
        let saved = await editor.save()
        check("every kind of block saves (\(made.count))", saved && made.count == types.count, editor.saveState)
        let all = try await editor.report(catalogue)
        check("and the server has nothing against them", all.problems.isEmpty, all.problems)
        for change in all.changes { say("        \(change.kind) \(change.title): \(change.details.prefix(3).joined(separator: " | "))") }
        _ = try await editor.publish()
        let live = try await server.site(id)
        check("all published", live.page(new) != nil && live.page(copy) != nil && CmsJSON.object(live.json)[["theme", "palette", "primary"]] == .string("#224466"))
        try await keep(id, as: "3-more")

        // Throwing one away
        write("Never mind")
        _ = await editor.save()
        let last = editor.draft
        try await editor.discard()
        check("thrown away", try await server.drafts(of: id).filter { !$0.isPublished }.isEmpty && editor.draft == nil && last != nil)
        let missing = await refusal { _ = try await server.site(last?.id ?? "") }
        check("and gone from the server", missing != nil, "it is still there")
    }

    /// A form is kept with what it saves, and that has to come back from the server as it went but for what was changed.
    @MainActor
    private func forms() async throws {
        let server = client("admin"), catalogue = await SiteBlockCatalogue.bundled()
        guard let id = try await server.sites().first?.id else { return say("FAILED no site") }
        try await keep(id, as: "forms-0-before")
        let live = try await server.site(id), editor = SiteEditor(site: live, server: server)
        let all = (live.json["mutations"]?.arrayValue ?? []).compactMap { $0.objectValue?.string("slug") }
        var tried = 0
        for slug in all {
            let ref = SiteBlockRef(form: slug, over: live.pageIds.first ?? "")
            guard let block = live.block(ref), let part = SiteForm.parts(of: block).first(where: { $0.kind == .box }) else { continue }
            tried += 1
            // Its first box by another name, and moved to another place where it has one.
            editor.set(ref, part.path + ["label"], to: .string("Renamed \(tried)"), name: "Rename")
            if let to = SiteForm.step(part, by: 1, in: block), let next = SiteForm.moving(part, to: to, in: editor.document.block(ref) ?? [:]) { editor.change("Move") { $0.changeForm(slug) { $0 = next.block } } }
        }
        check("there are forms to change", tried > 0)
        let saved = await editor.save()
        check("\(tried) forms are saved", saved, editor.saveState)
        guard let draft = editor.draft else { return say("FAILED no draft") }
        let kept = try await server.site(draft.id)
        check("each as it was changed", kept.json["mutations"] == editor.document.json["mutations"])
        check("and not on the live site", try await server.site(id).json["mutations"] == live.json["mutations"])
        // Everything that is no form of theirs is as it was.
        func rest(_ site: SiteDocument) -> [CmsJSON] { (site.json["mutations"]?.arrayValue ?? []).map { $0.setting(["action", "inputs"], to: nil)?.setting(["action", "form"], to: nil) ?? $0 } }
        check("with what they save as it was", rest(kept) == rest(live))
        let report = try await editor.report(catalogue)
        check("Publish names each of them", report.changes.count == tried && report.changes.allSatisfy { $0.title.hasPrefix("Form “") && !$0.details.isEmpty }, report.changes.map(\.title))
        check("and the server has nothing against them", report.problems.isEmpty && report.clashes.isEmpty, report.problems)
        for change in report.changes.prefix(6) { say("        \(change.title): \(change.details.joined(separator: " | "))") }
        let before = try await editor.publish()
        check("published", try await server.site(id).json["mutations"] == kept.json["mutations"])
        guard let before else { return say("FAILED no version") }
        try await editor.restore(before)
        try await keep(id, as: "forms-1-back")
        check("gone back", try await server.site(id).json["mutations"] == live.json["mutations"])

        // Two at once, on two forms.
        let two = all.filter { slug in live.form(slug).map { SiteForm.parts(of: $0).contains { $0.kind == .box } } ?? false }.prefix(2)
        guard two.count == 2, let first = two.first, let last = two.last else { return }
        func name(_ slug: String, _ words: String, on editor: SiteEditor) {
            let ref = SiteBlockRef(form: slug, over: "p")
            guard let part = editor.document.block(ref).flatMap({ SiteForm.parts(of: $0).first { $0.kind == .box } }) else { return }
            editor.set(ref, part.path + ["label"], to: .string(words), name: "Rename")
        }
        name(first, "Mine", on: editor)
        _ = await editor.save()
        guard let mine = editor.draft else { return say("FAILED no second draft") }
        let other = SiteEditor(site: try await server.site(mine.id), draft: mine, server: client("admin"))
        name(last, "Theirs", on: other)
        _ = await other.save()
        name(first, "Mine again", on: editor)
        _ = await editor.save()
        let both = String(data: try SiteJSON.encode(try await server.site(mine.id).json["mutations"] ?? .null), encoding: .utf8) ?? ""
        check("two people on two forms both keep their change", both.contains("\"Mine again\"") && both.contains("\"Theirs\""), editor.saveState)
        try await editor.discard()
    }

    private func firstText(_ site: SiteDocument) -> (String, SiteBlockRef)? {
        for page in site.pageIds {
            var found: SiteBlockRef?
            site.walk(page) { _, blocks in
                found = blocks.lazy.compactMap(\.objectValue).first { $0.string("type") == "text" && $0.object("props")?.string("content") != nil }?.string("id").map { SiteBlockRef(pageId: page, blockId: $0) }
                return found == nil
            }
            if let found { return (page, found) }
        }
        return nil
    }
}
