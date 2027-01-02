import Foundation

/// The unfinished forms on this phone, a file each, in a folder for one person on one site. All of it runs on one queue off
/// the main thread. Out of backups, and closed while the phone is locked, as what is in them can be anybody's details.
final class CmsKeptFormStore: @unchecked Sendable {
    static let shared = CmsKeptFormStore()
    /// Posted on the main queue with the shelf whose forms changed.
    static let changed = Notification.Name("io.ripul.cms.keptForms.changed")

    private let queue = DispatchQueue(label: "io.ripul.cms.keptForms", qos: .utility)
    private let root: URL?
    /// What a list needs of each, once a shelf has been read: without the answers, which can hold pictures.
    private var listed: [String: [String: CmsKeptForm]] = [:]

    init(root: URL? = nil) { self.root = root }

    func read(_ shelf: String, _ key: String) async -> CmsKeptForm? {
        await run { self.form(at: self.file(shelf, key)) }
    }

    func list(_ shelf: String) async -> [CmsKeptForm] {
        await run { Array(self.shelved(shelf).values) }
    }

    func write(_ shelf: String, _ form: CmsKeptForm) async {
        await run {
            let folder = self.folder(shelf)
            guard let data = try? JSONEncoder().encode(CmsJSON.object(form.json)) else { return } // main-thread-ok: on the store's own queue
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) // main-thread-ok: on the store's own queue
            var top = self.top, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? top.setResourceValues(values) // main-thread-ok: on the store's own queue
            #if os(iOS)
            try? data.write(to: self.file(shelf, form.key), options: [.atomic, .completeFileProtection]) // main-thread-ok: on the store's own queue
            #else
            try? data.write(to: self.file(shelf, form.key), options: .atomic) // main-thread-ok: on the store's own queue
            #endif
            _ = self.shelved(shelf)
            self.listed[shelf]?[form.key] = form.entry
        }
        tell(shelf)
    }

    func drop(_ shelf: String, _ key: String) async {
        await run {
            try? FileManager.default.removeItem(at: self.file(shelf, key)) // main-thread-ok: on the store's own queue
            self.listed[shelf]?[key] = nil
        }
        tell(shelf)
    }

    private func tell(_ shelf: String) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: shelf) }
    }

    private func run<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    // MARK: On the queue

    private var top: URL {
        root ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
            .appendingPathComponent("RipulCmsKeptForms", isDirectory: true)
    }
    private func folder(_ shelf: String) -> URL { top.appendingPathComponent(CmsCacheKey.digest([shelf]), isDirectory: true) }
    private func file(_ shelf: String, _ key: String) -> URL { folder(shelf).appendingPathComponent(CmsCacheKey.digest([key]) + ".json") }

    private func form(at url: URL) -> CmsKeptForm? {
        guard let data = try? Data(contentsOf: url) else { return nil } // main-thread-ok: on the store's own queue
        return CmsKeptForm(try? JSONDecoder().decode(CmsJSON.self, from: data)) // main-thread-ok: on the store's own queue
    }

    private func shelved(_ shelf: String) -> [String: CmsKeptForm] {
        if let known = listed[shelf] { return known }
        if listed.isEmpty { sweep() }
        var forms: [String: CmsKeptForm] = [:]
        for url in files(folder(shelf)) { if let form = form(at: url) { forms[form.key] = form.entry } }
        listed[shelf] = forms
        return forms
    }

    /// Whoever's they are, those that have run out go, once each time the app is started.
    private func sweep(now: Date = Date()) {
        for folder in files(top) {
            for url in files(folder) where form(at: url).map({ CmsKeptForms.hasRunOut($0.until, now: now) }) ?? damaged(url) {
                try? FileManager.default.removeItem(at: url) // main-thread-ok: on the store's own queue
            }
        }
    }
    /// One that can be read and isn't a form. A file that is closed to us now is nobody's to remove.
    private func damaged(_ url: URL) -> Bool { (try? Data(contentsOf: url)) != nil } // main-thread-ok: on the store's own queue

    private func files(_ folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] // main-thread-ok: on the store's own queue
    }
}

/// Unfinished forms for one site and whoever is on it: this phone's copies, the server's for somebody signed in, and the rows
/// of `host:kept_forms`. The website's `KeptForms.tsx`.
@MainActor
final class CmsKeptFormShelf {
    /// Whose they are: `name` is theirs alone on this phone, and `signedIn` says the server keeps them too.
    struct Owner: Equatable {
        let name: String
        let signedIn: Bool
        /// Whose turn it was when they were asked about (`putAway`).
        fileprivate var turn = 0
    }

    private weak var runtime: CmsRuntime?
    private let client: CmsClient
    private let site: String
    private let store: CmsKeptFormStore
    private var listed: [CmsKeptForm]?
    /// Keys the server is known not to have.
    private var notThere: Set<String> = []
    /// Keys finished with here that the server still has, and when it let go of the others, counted: an answer it was asked for
    /// before then may still have them, and put a form just saved back among the unfinished.
    private var ending: Set<String> = []
    private var ended: [String: Int] = [:]
    private var ends = 0
    private func isOver(_ key: String, askedAt: Int) -> Bool { ending.contains(key) || (ended[key] ?? 0) > askedAt }
    private var readAt: Date?
    private var asked = false
    /// Forms over the page. What is under them is drawn once they have gone, not with every pause in the typing.
    private var over = 0
    private var watching: NSObjectProtocol?
    /// Goes up by one as somebody else takes the site over. The list, and the server's copies, are only ever those of the one using it now.
    private var turn = 0
    private func isHere(_ owner: Owner) -> Bool { owner.turn == turn }

    init(runtime: CmsRuntime, store: CmsKeptFormStore = .shared) {
        (self.runtime, client, site) = (runtime, runtime.client, runtime.cmsId)
        self.store = store
    }
    deinit { if let watching { NotificationCenter.default.removeObserver(watching) } }

    /// Nil where nothing is kept: for a look at the site as somebody else, on a page being designed, and while nobody can say who it is.
    func owner() async -> Owner? {
        let turn = turn
        guard let runtime, !client.keepsNothing, client.readOnlyReason == nil, !runtime.isDesignMode,
              let caller = await client.keptFormsOwner(), self.turn == turn else { return nil }
        // What the app calls them stays the same as their sign-in is renewed.
        switch caller {
        case .visitor: return Owner(name: "", signedIn: false, turn: turn)
        case .member(let id): return Owner(name: runtime.person ?? id, signedIn: true, turn: turn)
        }
    }

    private func shelf(_ owner: Owner) -> String { site + "|" + owner.name }
    private func path(_ key: String? = nil) -> String {
        var path = "/v1/cms-definitions/\(site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? site)/kept-forms"
        if let key { path += "/" + (key.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) ?? key) }
        if let id = client.siteKeyId { path += "?siteKeyId=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id) }
        return path
    }

    // MARK: One form

    func here(_ key: String, _ owner: Owner) async -> CmsKeptForm? { await store.read(shelf(owner), key) }

    func there(_ key: String, _ owner: Owner) async -> CmsKeptForms.There {
        guard owner.signedIn else { return .unknown }
        let askedAt = ends
        do {
            guard let form = CmsKeptForm(try await client.json(path(key)).objectValue?["form"]) else { return .unknown }
            return isOver(key, askedAt: askedAt) ? .none : .form(form)
        } catch CmsClientError.http(404, _) {
            notThere.insert(key)
            return .none
        } catch { return .unknown }
    }

    /// On this phone, as it is typed.
    func keep(_ form: CmsKeptForm, _ owner: Owner) async { await store.write(shelf(owner), form) }

    /// Left to finish later: on the server too, for somebody signed in. Says how it went, and gives the copy as it stands.
    @discardableResult
    func leave(_ form: CmsKeptForm, _ owner: Owner) async -> CmsKeptForm {
        await keep(form, owner)
        guard owner.signedIn, isHere(owner) else { runtime?.showNotice("Kept on this device."); return form }
        do {
            let answer = try await client.json(path(form.key), method: "PUT", body: ["form": .object(CmsKeptForms.forServer(form).json)])
            guard let changedAt = answer.objectValue?.object("form")?.string("changedAt") else { throw URLError(.cannotParseResponse) }
            notThere.remove(form.key)
            ending.remove(form.key)
            var sent = form
            (sent.changedAt, sent.sentAt) = (changedAt, changedAt)
            // Typed in again since: that copy stands, and goes when it is left.
            if await here(form.key, owner)?.changedAt == form.changedAt { await keep(sent, owner) }
            guard isHere(owner) else { return sent }
            listed = [sent.entry] + (listed ?? []).filter { $0.key != form.key }
            await draw(owner)
            runtime?.showNotice("Kept to finish later.")
            return sent
        } catch {
            var words = "Kept on this device only."
            if case CmsClientError.http(let code, let body) = error, [409, 413].contains(code),
               let said = (try? JSONDecoder().decode([String: CmsJSON].self, from: Data(body.utf8)))?.string("error") { words += " " + said } // main-thread-ok: one line of a refusal
            runtime?.showWarning(words)
            return form
        }
    }

    /// Saved, discarded or started again.
    func drop(_ key: String, _ owner: Owner) async {
        // From here on, not from when the server is told: a page asks for its rows again the moment a form has saved.
        let there = owner.signedIn && isHere(owner) && notThere.insert(key).inserted
        if there { ending.insert(key) }
        if isHere(owner) { listed?.removeAll { $0.key == key } }
        await store.drop(shelf(owner), key)
        guard there else { return }
        do {
            _ = try await client.json(path(key), method: "DELETE")
            guard isHere(owner) else { return }
            ends += 1
            ended[key] = ends
            ending.remove(key)
        } catch { if isHere(owner) { notThere.remove(key) } }
    }

    /// Gone from this phone only: it was finished on another.
    func forget(_ key: String, _ owner: Owner) async { await store.drop(shelf(owner), key) }

    // MARK: The rows

    func opened() { over += 1 }
    func closed() {
        over = max(0, over - 1)
        if over == 0, asked { Task { await draw() } }
    }

    /// A page asks for the rows. This phone's come up at once, and the server's join them.
    func wanted(again: Bool = false) {
        guard again || readAt.map({ Date().timeIntervalSince($0) > 5 }) ?? true else { return }
        readAt = Date()
        if !asked {
            asked = true
            runtime?.setHostQueryWaiting(CmsKeptForms.query)
            watching = NotificationCenter.default.addObserver(forName: CmsKeptFormStore.changed, object: nil, queue: .main) { [weak self] note in // perf-ok: hears only this app's own saves, and only once a page shows the list
                let shelf = note.object as? String
                MainActor.assumeIsolated { self?.changed(shelf) }
            }
        }
        let turn = turn
        Task {
            guard let owner = await owner() else { return self.turn == turn ? publish([]) : () }
            if listed == nil { await draw(owner) }
            guard owner.signedIn, isHere(owner) else { return }
            let askedAt = ends
            if let answer = try? await client.json(path()), isHere(owner), let forms = answer.objectValue?["forms"]?.arrayValue {
                listed = forms.compactMap { CmsKeptForm($0) }.filter { !isOver($0.key, askedAt: askedAt) }
            }
            await draw(owner)
        }
    }

    /// Somebody else is using the site: nothing in the list is theirs. Theirs is read with the page's other rows (`CmsRuntime.personChanged`).
    func putAway() {
        turn += 1
        (listed, notThere, ending, ended) = (nil, [], [], [:])
        if asked { publish([]) }
    }

    private func changed(_ shelf: String?) {
        guard over == 0 else { return }
        Task { if let owner = await owner(), self.shelf(owner) == shelf { await draw(owner) } }
    }

    private func draw(_ known: Owner? = nil) async {
        guard asked, over == 0 else { return }
        let turn = turn
        var who = known
        if who == nil { who = await owner() }
        guard self.turn == turn, who?.turn ?? turn == turn else { return }
        guard let who else { return publish([]) }
        let here = await store.list(shelf(who))
        guard isHere(who) else { return }
        publish(CmsKeptForms.rows(here, who.signedIn ? listed : nil, now: Date()))
    }
    private func publish(_ rows: [CmsKeptForms.Row]) { runtime?.setHostQuery(CmsKeptForms.query, rows: rows) }
}

extension CmsClient {
    enum KeptFormsOwner: Equatable {
        case member(String)
        /// Nobody the site's server knows: what they leave stays on this phone.
        case visitor
    }

    /// Whom the server takes a request from this client for, by the credential it is sent with.
    func keptFormsOwner() async -> KeptFormsOwner? {
        guard let request = try? await credentials() else { return nil }
        if let bearer = request.value(forHTTPHeaderField: "Authorization")?.split(separator: " ").last.map(String.init) {
            return bearer == visitorSessionToken ? .visitor : .member(Self.subject(bearer) ?? CmsCacheKey.digest([bearer]))
        }
        if request.value(forHTTPHeaderField: "X-Site-Key") != nil { return .visitor }
        let own = (request.allHTTPHeaderFields ?? [:]).filter { $0.key != CmsPrimitives.capabilitiesHeader }
        return own.isEmpty ? nil : .member(CmsCacheKey.digest(own.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] }))
    }

    /// The `sub` of a token that is a JWT.
    private static func subject(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var body = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        guard let data = Data(base64Encoded: body) else { return nil }
        return (try? JSONDecoder().decode([String: CmsJSON].self, from: data))?.string("sub") // main-thread-ok: runs off it, and a token is a few hundred bytes
    }
}
