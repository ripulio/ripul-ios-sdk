import Combine
import Foundation
import RipulCmsCore

/// One site being worked on: what it looks like now, how it got there, and where it is saved.
///
/// **Nothing here touches the live site until `publish`.** The first change makes a draft
/// (a branch on the server) and every save goes to it.
///
/// **A save never writes over someone else's.** Each says which copy it was made from, and the
/// server refuses one made from an older copy (an agent may be working on the same draft). The
/// newer copy is then read and the changes not yet saved are made again on it, which is why a
/// change is kept as what it does, not as the page it left behind.
@MainActor
public final class SiteEditor: ObservableObject {
    public enum SaveState: Equatable { case saved, waiting, saving, failed(String) }

    public let siteId: String
    /// The site the phones read their rows through. It stays the one the editor opened, so making a
    /// draft partway doesn't reload them.
    public let readsFrom: String
    /// Nil until the first change, when the live site was opened.
    @Published public private(set) var draft: SiteDraft?
    @Published public private(set) var document: SiteDocument
    @Published public private(set) var saveState = SaveState.saved
    /// The live site has been changed from here, by a publish or by going back to a version.
    @Published public private(set) var changedLiveSite = false
    /// Something the person should know that is not a failure ("2 of your changes no longer fit").
    @Published public var notice: String?
    @Published public var selection: SiteBlockRef? {
        didSet {
            guard selection != oldValue else { return }
            lastField = nil
            selectedPart = nil
        }
    }
    /// The one of the things in the selected block that was tapped: a card among its cards. Nil is the whole block.
    @Published var selectedPart: SitePart?
    /// That thing as it is now, while the block has it.
    var item: SiteItem? { selection.flatMap { SiteItem(selectedPart, in: document.block($0)) } }

    public var canUndo: Bool { !edits.isEmpty }
    public var canRedo: Bool { !undone.isEmpty }
    /// "Undo Move Title", for a menu.
    public var undoName: String? { edits.last?.name }
    public var redoName: String? { undone.last?.name }

    private struct Edit {
        let name: String
        var before: SiteDocument
        var changes: [(inout SiteDocument) -> Bool]

        func apply(to site: inout SiteDocument) -> Bool {
            var next = site
            for change in changes where !change(&next) { return false }
            site = next
            return true
        }
    }

    private let server: SiteServer
    private var edits: [Edit] = []
    private var undone: [Edit] = []
    /// How many of `edits` are in `saved`.
    private var savedCount = 0
    /// The site as the server has it.
    private var saved: SiteDocument
    /// The field being typed in: its keystrokes are one change.
    private var lastField: String?
    /// The pause before a save. Only this is ever cut short: a request made by a cancelled task is never sent.
    private var pause: Task<Void, Never>?
    /// The save under way: a task of its own, so that a screen that closes doesn't take it down.
    private var underWay: Task<Bool, Never>?
    private let saveDelay: Duration

    public init(site: SiteDocument, draft: SiteDraft? = nil, server: SiteServer, saveDelay: Duration = .seconds(1.5)) {
        siteId = draft?.siteId ?? site.id
        readsFrom = site.id
        self.draft = draft
        document = site
        saved = site
        self.server = server
        self.saveDelay = saveDelay
    }

    // MARK: - Changes

    /// Make a change. `field` names a value being typed or dragged: its changes in a row are one
    /// step of undo. A change that does nothing (or can't be made) leaves no step behind.
    @discardableResult
    public func change(_ name: String, field: String? = nil, _ change: @escaping (inout SiteDocument) -> Bool) -> Bool {
        var next = document
        guard change(&next), next != document else { return false }
        if let field, field == lastField, var last = edits.last, edits.count > savedCount {
            last.changes.append(change)
            edits[edits.count - 1] = last
        } else {
            edits.append(Edit(name: name, before: document, changes: [change]))
        }
        lastField = field
        undone = []
        document = next
        saveSoon()
        return true
    }

    public func undo() {
        guard let last = edits.popLast() else { return }
        undone.append(last)
        lastField = nil
        document = last.before.keepingIdentity(of: document)
        savedCount = min(savedCount, edits.count)
        saveSoon()
    }

    public func redo() {
        guard var next = undone.popLast() else { return }
        next.before = document
        var site = document
        guard next.apply(to: &site) else { undone = []; return }
        edits.append(next)
        lastField = nil
        document = site
        saveSoon()
    }

    // MARK: - Saving

    private func saveSoon() {
        stopPause()
        if underWay != nil { return }  // it looks again before it ends
        guard document != saved else { settle(); return }
        saveState = .waiting
        pause = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled, let self else { return }
            pause = nil
            await save()
        }
    }

    private func stopPause() {
        pause?.cancel()
        pause = nil
    }

    private func settle() { if saveState != .saved { saveState = .saved } }

    /// Save now, and say whether everything is on the server. Also a failed save's Try Again.
    @discardableResult
    public func save() async -> Bool {
        stopPause()
        while let underWay { _ = await underWay.value }
        guard document != saved else { settle(); return true }
        let save = Task { await sendChanges() }
        underWay = save
        return await save.value
    }

    private func sendChanges() async -> Bool {
        defer { underWay = nil }
        saveState = .saving
        var tries = 0
        do {
            while document != saved {
                let target: String
                if let draft { target = draft.id } else { target = try await startDraft() }
                let sending = document, count = edits.count
                let parts = sending.parts(differingFrom: saved)
                guard !parts.isEmpty else { saved = sending; savedCount = count; break }
                do {
                    let time = try await server.save(target, parts, base: saved.updatedAt)
                    saved = sending
                    saved.markSaved(at: time)
                    document.markSaved(at: time)
                    savedCount = min(count, edits.count)
                } catch SiteServerError.changedElsewhere where tries < 3 {
                    tries += 1
                    startAgain(from: try await server.site(target))
                }
            }
            saveState = .saved
            return true
        } catch {
            saveState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return false
        }
    }

    /// The draft is a copy of the live site as it is now, which may be newer than the one opened here.
    private func startDraft() async throws -> String {
        let open = try await server.drafts(of: siteId).filter { !$0.isPublished }
        let made = try await server.makeDraft(of: siteId, named: Self.draftName(taken: Set(open.map(\.name))))
        draft = made  // before it is read: if that fails, the next try finds it and doesn't make another
        startAgain(from: try await server.site(made.id))
        return made.id
    }

    /// Take a newer copy, and make the changes it doesn't have on it.
    private func startAgain(from latest: SiteDocument) {
        var site = latest
        var kept: [Edit] = [], lost: [String] = []
        for var edit in edits.dropFirst(savedCount) {
            edit.before = site
            if edit.apply(to: &site) { kept.append(edit) } else { lost.append(edit.name) }
        }
        // What came before belongs to a copy that is no longer the latest: undoing it would undo others' work too.
        edits = kept
        savedCount = 0
        undone = []
        saved = latest
        document = site
        if let selection, site.block(selection) == nil { self.selection = nil }
        if !lost.isEmpty {
            notice = lost.count == 1 ? "“\(lost[0])” no longer fits: that part was changed somewhere else."
                : "\(lost.count) of your changes no longer fit: those parts were changed somewhere else."
        }
    }

    /// "edits-22-dec", "edits-22-dec-2"…: lower case letters, digits and dashes, as the server asks.
    static func draftName(taken: Set<String>, on day: Date = Date()) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.dateFormat = "d-MMM"
        return SiteNames.free("edits-" + format.string(from: day).lowercased(), taken: taken, separator: "-")
    }

    // MARK: - Publishing

    /// The site people see now, to show beside the draft.
    public func live() async throws -> SiteDocument { try await server.site(siteId) }

    /// The site as it was when the draft was made, to say what the draft changes: the live one may have moved on since.
    public func beforeDraft() async throws -> SiteDocument {
        guard let version = draft?.startedFrom else { return try await live() }
        return try await server.site(siteId, asOf: version)
    }

    public func review() async throws -> SiteReview {
        guard let draft = try await savedDraft() else { return SiteReview(changes: [], conflicts: [], problems: []) }
        return try await server.review(draft)
    }

    /// What publishing would do, in the words the site's own lists use.
    func report(_ catalogue: SiteBlockCatalogue) async throws -> SiteReport {
        let review = try await review(), now = document
        var before: SiteDocument?
        if let version = review.startedFrom { before = try? await server.site(siteId, asOf: version) }
        return await Task.detached(priority: .userInitiated) { [before] in SiteReport(review, now: now, before: before, catalogue: catalogue) }.value
    }

    /// Put the draft on the live site. `keeping` says which to keep of what changed on both. Returns the version to go back to.
    public func publish(keeping: [String: SitePreference] = [:]) async throws -> SiteVersion? {
        guard let draft = try await savedDraft() else { return nil }
        let before = try await server.publish(draft, keeping: keeping)
        changedLiveSite = true
        await showLive()
        return before
    }

    public func versions() async throws -> [SiteVersion] { try await server.versions(of: siteId) }

    /// The site's drafts nobody has published, this one among them.
    public func drafts() async throws -> [SiteDraft] { try await server.drafts(of: siteId).filter { !$0.isPublished } }

    /// Throw the draft away and show the live site.
    public func discard() async throws {
        stopPause()
        if let underWay { _ = await underWay.value }  // landing afterwards, it would make the draft again
        if let draft { try await server.discard(draft) }
        await showLive()
    }

    /// Put the live site back as it was before a publish. A draft open here is put aside, whole.
    public func restore(_ version: SiteVersion) async throws {
        _ = try await savedDraft()
        try await server.restore(version, of: siteId)
        changedLiveSite = true
        await showLive()
    }

    private func savedDraft() async throws -> SiteDraft? {
        guard await save() else {
            if case .failed(let why) = saveState { throw SiteServerError.refused(why) }
            throw SiteServerError.unreachable
        }
        return draft
    }

    private func showLive() async {
        draft = nil
        edits = []
        undone = []
        savedCount = 0
        lastField = nil
        // What is on screen is already what was published, if the read fails.
        if let live = try? await server.site(siteId) { document = live }
        saved = document
        saveState = .saved
        if let selection, document.block(selection) == nil { self.selection = nil }
    }

    /// Back to it: someone else may have changed it, and a save that failed can be tried again. Unsaved changes stay.
    public func refresh() async {
        if case .failed = saveState { await save() }
        let target = draft?.id ?? siteId, known = saved.updatedAt
        guard underWay == nil, let latest = try? await server.site(target),
              // A save made since this was asked for has seen to it.
              underWay == nil, (draft?.id ?? siteId) == target, saved.updatedAt == known, latest.updatedAt != known else { return }
        startAgain(from: latest)
        saveSoon()
    }

    /// Keeps up with what others change, for as long as somebody looks on: an agent at work on it, say.
    func follow(every pause: Duration = .seconds(4)) async {
        while !Task.isCancelled { // perf-ok: nothing tells an app that an agent changed a site; one date is asked for, and only while a phone over the app is up
            let target = draft?.id ?? siteId, known = saved.updatedAt
            // A save of its own is a change as well, until it has been answered.
            if underWay == nil, let last = try? await server.lastChange(of: target), last != known, saved.updatedAt == known { await refresh() }
            try? await Task.sleep(for: pause)
        }
    }
}

extension SiteDocument {
    /// An earlier copy, as the same site: undo goes back to what the pages were, not to which draft it was.
    func keepingIdentity(of now: SiteDocument) -> SiteDocument {
        var out = now
        for key in Self.editedParts { out.set([.key(key)], to: json[key]) }
        return out
    }
}

// MARK: - The changes a person makes

extension SiteEditor {
    /// Put a new block after the selected one, or in `place`, or at the page's end. Selects it.
    @discardableResult
    public func add(_ type: SiteBlockCatalogue.BlockType, to page: String, in place: SitePlace? = nil, at index: Int? = nil) -> SiteBlockRef? {
        let block = type.make(taken: document.blockSlugs())
        guard let id = block.string("id"), let to = spot(page: page, place: place, index: index) else { return nil }
        guard change("Add \(type.label)", { $0.insert(block, in: to.place, at: to.index) }) else { return nil }
        let ref = SiteBlockRef(pageId: page, blockId: id)
        selection = ref
        return ref
    }

    private func spot(page: String, place: SitePlace?, index: Int?) -> (place: SitePlace, index: Int)? {
        if let place { return (place, index ?? document.count(in: place) ?? 0) }
        if let selection, selection.pageId == page, let at = document.place(of: selection) { return (at.place, at.index + 1) }
        // The page's own list; with regions, the main one.
        var lists: [(SitePlace, Int)] = []
        document.walk(page) { place, blocks in if place.blockId == nil { lists.append((place, blocks.count)) }; return true }
        return lists.first { $0.0.path.last == "main" } ?? lists.first
    }

    public func set(_ ref: SiteBlockRef, _ path: [SiteKey], to value: CmsJSON?, name: String) {
        let field = "\(ref.pageId)/\(ref.blockId)/\(path)"
        change(name, field: field) { $0.set(ref, path, to: value) }
    }

    /// The same in each place it is kept, as one change.
    func set(_ ref: SiteBlockRef, _ paths: [[SiteKey]], to value: CmsJSON?, name: String) {
        guard let first = paths.first else { return }
        change(name, field: "\(ref.pageId)/\(ref.blockId)/\(first)") { site in paths.reduce(false) { site.set(ref, $1, to: value) || $0 } }
    }

    /// The same words in each place they are kept, as one change. `isTyped`: a letter of several, which are undone together.
    func set(_ ref: SiteBlockRef, _ paths: [[SiteKey]], to text: String, name: String, isOfRow: Bool = false, isTyped: Bool = true) {
        guard let first = paths.first else { return }
        change(name, field: isTyped ? "\(ref.pageId)/\(ref.blockId)/\(first)" : nil) { site in
            paths.reduce(false) { site.say(ref, $1, text, isOfRow: isOfRow) || $0 }
        }
    }

    // MARK: The things in a block

    private func changeItem(_ name: String, _ change: @escaping (inout [CmsJSON], _ index: Int) -> Bool) -> Bool {
        guard let selection, let path = selectedPart?.path, case .index(let index)? = path.last else { return false }
        let list = Array(path.dropLast())
        return self.change(name) { site in
            guard var items = site.block(selection).flatMap({ CmsJSON.object($0)[list] })?.arrayValue, items.indices.contains(index), change(&items, index) else { return false }
            return site.set(selection, list, to: .array(items))
        }
    }

    /// Pick the one `step` places on.
    private func followItem(by step: Int) {
        guard var path = selectedPart?.path, case .index(let index)? = path.last else { return }
        path[path.count - 1] = .index(index + step)
        selectedPart?.path = path
    }

    func canMoveItem(by step: Int) -> Bool {
        guard let selection, let path = selectedPart?.path, case .index(let index)? = path.last, let block = document.block(selection) else { return false }
        return CmsJSON.object(block)[Array(path.dropLast())]?.arrayValue?.indices.contains(index + step) ?? false
    }

    func moveItem(by step: Int, called title: String) {
        let moved = changeItem("Move \(title)") { items, index in
            guard items.indices.contains(index + step) else { return false }
            items.swapAt(index, index + step)
            return true
        }
        if moved { followItem(by: step) }
    }

    /// One of a block's own list to another place in it, whatever is picked. What is stays picked.
    func moveItem(of ref: SiteBlockRef, from: Int, to: Int, called title: String) {
        let list: [SiteKey] = ["props", "items"]
        guard from != to, let was = document.block(ref).flatMap({ CmsJSON.object($0)[list] })?.arrayValue, was.indices.contains(from), was.indices.contains(to) else { return }
        let moved = change("Move \(title)") { site in
            // Made again on a newer copy of the site it has to be the same thing that moves.
            guard var items = site.block(ref).flatMap({ CmsJSON.object($0)[list] })?.arrayValue, items.indices.contains(from), items.indices.contains(to), items[from] == was[from] else { return false }
            items.insert(items.remove(at: from), at: to)
            return site.set(ref, list, to: .array(items))
        }
        guard moved, selection == ref, var path = selectedPart?.path, path.count > 2, path.starts(with: list), case .index(let picked) = path[2] else { return }
        path[2] = .index(picked == from ? to : from < picked && picked <= to ? picked - 1 : to <= picked && picked < from ? picked + 1 : picked)
        selectedPart?.path = path
    }

    func duplicateItem(called title: String) {
        guard let item else { return }
        let copy = SiteDocument.freshItem(item.json)  // made once: made again on a newer copy it must be the same card
        if changeItem("Duplicate \(title)", { items, index in items.insert(copy, at: index + 1); return true }) { followItem(by: 1) }
    }

    /// What held it is what is selected then.
    func removeItem(called title: String) {
        if changeItem("Delete \(title)", { items, index in items.remove(at: index); return true }) { selectedPart = nil }
    }

    // MARK: Blocks

    public func remove(_ ref: SiteBlockRef, called title: String) {
        let next = neighbour(of: ref)
        guard change("Delete \(title)", { $0.remove(ref) != nil }) else { return }
        selection = next
    }

    /// What is selected once a block has gone: the one after it, else the one before, else what held it.
    private func neighbour(of ref: SiteBlockRef) -> SiteBlockRef? {
        guard let at = document.place(of: ref) else { return nil }
        var ids: [String] = []
        document.walk(ref.pageId) { place, blocks in
            if place == at.place { ids = blocks.compactMap { $0.objectValue?.string("id") } }
            return ids.isEmpty
        }
        let next = ids.indices.contains(at.index + 1) ? ids[at.index + 1] : at.index > 0 ? ids[at.index - 1] : at.place.blockId
        return next.map { SiteBlockRef(pageId: ref.pageId, blockId: $0) }
    }

    @discardableResult
    public func duplicate(_ ref: SiteBlockRef, called title: String) -> SiteBlockRef? {
        // Made once, here: made again on a newer copy it must be the same block.
        guard let block = document.kept(ref) else { return nil }
        let copy = SiteDocument.fresh(block, taken: document.blockSlugs())
        guard let id = copy.string("id") else { return nil }
        guard change("Duplicate \(title)", { site in
            guard let at = site.place(of: ref) else { return false }
            return site.insert(copy, in: at.place, at: at.index + 1)
        }) else { return nil }
        let new = SiteBlockRef(pageId: ref.pageId, blockId: id)
        selection = new
        return new
    }

    @discardableResult
    public func move(_ ref: SiteBlockRef, to place: SitePlace, at index: Int, called title: String) -> Bool {
        change("Move \(title)") { $0.move(ref, to: place, at: index) }
    }

    /// One place up or down among its neighbours.
    public func nudge(_ ref: SiteBlockRef, by step: Int, called title: String) {
        guard let at = document.place(of: ref) else { return }
        move(ref, to: at.place, at: step < 0 ? at.index - 1 : at.index + 2, called: title)
    }

    public func canNudge(_ ref: SiteBlockRef, by step: Int) -> Bool {
        guard let at = document.place(of: ref), let count = document.count(in: at.place) else { return false }
        return step < 0 ? at.index > 0 : at.index < count - 1
    }

    @discardableResult
    public func addPage(called title: String, after: String?) -> String? {
        var site = document
        let id = site.addPage(title: title, after: after)
        return insertPage(id, from: site, name: "Add \(title)", after: after)
    }

    @discardableResult
    public func duplicatePage(_ page: String, called title: String? = nil) -> String? {
        var site = document
        guard let id = site.copyPage(page, title: title) else { return nil }
        return insertPage(id, from: site, name: title.map { "Add \($0)" } ?? "Duplicate \(document.page(page)?.string("title") ?? "page")", after: page)
    }

    private func insertPage(_ id: String, from made: SiteDocument, name: String, after: String?) -> String? {
        guard let page = made.page(id) else { return nil }
        return change(name) { site in site.insertMade(page, after: after) } ? id : nil
    }

    public func removePage(_ page: String) {
        let title = document.page(page)?.string("title") ?? "page"
        if selection?.pageId == page { selection = nil }
        change("Delete \(title)") { $0.removePage(page) }
    }
}
