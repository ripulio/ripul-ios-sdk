import Foundation
import Security

// Signing in with a site's own accounts, for a native app: a site whose people are another system's, as
// WAC's are. The site key's `portalAuthOpaque.signIn` describes it (chrome-extension/docs/architecture/
// cmsSiteBackendSignIn.md), and this is the twin of the web's `src/auth/siteBackendSignIn.ts`, over the
// same worker route:
//
//   POST   /v1/portal/site-sign-in   {siteKey, fields}, then {siteKey, flow, answer} or {siteKey, flow, resend}
//                                    → {done, token, expiresAt, sub}, or {ask, flow} or {prompt, flow} to put to
//                                      the person, or {error}, with {prompt, flow} again when they may try once more
//   DELETE /v1/portal/site-sign-in   Bearer <token>
//
// Every one says it comes from the site's own address, which is where its people sign in: from anywhere else
// the server refuses it. Google and Apple tie their sign-ins to a website, so a site that uses them is signed in
// to on its own page, in the system's sign-in sheet, which sends the session back (siteAppHandoff.ts):
//
//   <the site>/?app-sign-in=<PKCE challenge>&redirect=ripul://site-sign-in   → ripul://site-sign-in?code=…
//   POST   /v1/portal/site-sign-in/app/exchange   Bearer <the app's own sign-in>   {siteKey, redirect, code, verifier}
//
// Ripul's server makes the calls to the site's own server and keeps what it answers with. The app holds a
// session token and no more: a Bearer on that site's portal routes, where every read and change is the
// person's own. (`CmsSiteSignIn` is the other kind: a site that emails its people a code.)

/// The form a site key describes: what is asked for first.
public struct CmsAccountSignInForm: Codable, Equatable, Sendable {
    public struct Field: Codable, Equatable, Sendable, Identifiable {
        public var name: String
        public var label: String
        /// "email", "tel", "text" or "password". Anything else is asked for as text.
        public var type: String?
        public var required: Bool?
        public var pattern: String?
        public var patternMessage: String?
        public var placeholder: String?
        public var helperText: String?

        public var id: String { name }

        public init(name: String, label: String, type: String? = nil, required: Bool? = nil, pattern: String? = nil,
                    patternMessage: String? = nil, placeholder: String? = nil, helperText: String? = nil) {
            (self.name, self.label, self.type, self.required, self.pattern) = (name, label, type, required, pattern)
            (self.patternMessage, self.placeholder, self.helperText) = (patternMessage, placeholder, helperText)
        }

        /// What is wrong with an answer, in the words the web uses (`signInFieldProblem`). Nil when it will do.
        public func problem(with answer: String) -> String? {
            let value = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { return required == false ? nil : "Enter your \(label.lowercased())." }
            if value.count > 300 { return "\(label) is too long." }
            // One that can't be read is no reason to refuse: the server checks it too.
            if let pattern, let rule = try? NSRegularExpression(pattern: pattern),
               rule.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) == nil {
                return patternMessage ?? "\(label) isn't in the expected form."
            }
            return nil
        }

        /// A code of so many digits, as a text message brings.
        public var isDigits: Bool { type != "tel" && (pattern.map { $0.contains("[0-9]") || $0.contains("\\d") } ?? false) }
    }

    /// Google or Apple. They sign in to one website, so an app opens that (`CmsAccountSignIn.visit`).
    public struct Provider: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var label: String?
    }

    public var title: String?
    public var submitLabel: String?
    public var fields: [Field]
    public var providers: [Provider]?

    public init(title: String? = nil, submitLabel: String? = nil, fields: [Field], providers: [Provider]? = nil) {
        (self.title, self.submitLabel, self.fields, self.providers) = (title, submitLabel, fields, providers)
    }

    private enum CodingKeys: String, CodingKey { case title, submitLabel, fields, providers }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decodeIfPresent(String.self, forKey: .title)
        submitLabel = try values.decodeIfPresent(String.self, forKey: .submitLabel)
        fields = try values.decodeIfPresent([Field].self, forKey: .fields) ?? []
        providers = try values.decodeIfPresent([Provider].self, forKey: .providers)
    }
}

/// What the site's server asks next, before it lets the person in.
public enum CmsAccountSignInChallenge: Equatable, Sendable {
    public struct Choice: Codable, Equatable, Sendable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { value }
    }

    public struct Prompt: Codable, Equatable, Sendable {
        public var message: String
        public var field: CmsAccountSignInForm.Field
        public var submitLabel: String?
        public var resendLabel: String?
        public var resendAfterSeconds: Double?
    }

    /// Welcome back, is this you?
    case ask(message: String, choices: [Choice])
    /// The code that was texted.
    case prompt(Prompt)
}

/// A person signed in on one site.
public struct CmsAccountSession: Codable, Equatable, Sendable {
    public var token: String
    /// ISO 8601, as the server writes it.
    public var expiresAt: String
    /// Who they are to the site, as its server knows them: `wac:64`.
    public var sub: String

    public init(token: String, expiresAt: String, sub: String) { (self.token, self.expiresAt, self.sub) = (token, expiresAt, sub) }

    public func isValid(now: Date = Date()) -> Bool {
        !token.isEmpty && !sub.isEmpty && (CmsSiteSession.date(expiresAt).map { $0 > now } ?? false)
    }
}

/// Where sessions are kept, by name. Off the main thread: it may be the Keychain.
public protocol CmsAccountSessionStore: Sendable {
    func load(_ name: String) async -> [CmsAccountSession]
    func save(_ sessions: [CmsAccountSession], _ name: String) async
}

/// The Keychain: readable while the device is unlocked, and never leaving it.
public actor CmsKeychainAccountSessionStore: CmsAccountSessionStore {
    private static let service = "io.ripul.cms.account-sign-in"
    private let owner: String?

    /// `owner` is whose app this is: somebody else signed in to it finds nothing. Nil keeps nothing.
    public init(owner: String?) { self.owner = owner }

    /// Every session kept, whoever for. For when the app's own person signs out.
    public static func forgetAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary) // main-thread-ok: its callers run it detached
    }

    private func query(_ name: String) -> [String: Any]? {
        owner.map { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: $0 + " " + name] }
    }

    public func load(_ name: String) -> [CmsAccountSession] {
        guard var asked = query(name) else { return [] }
        var item: CFTypeRef?
        asked[kSecReturnData as String] = true
        asked[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(asked as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return [] } // main-thread-ok: this actor's own thread
        return (try? JSONDecoder().decode([CmsAccountSession].self, from: data)) ?? [] // main-thread-ok: this actor's own thread
    }

    public func save(_ sessions: [CmsAccountSession], _ name: String) {
        guard var kept = query(name) else { return }
        SecItemDelete(kept as CFDictionary) // main-thread-ok: this actor's own thread
        guard !sessions.isEmpty, let data = try? JSONEncoder().encode(sessions) else { return } // main-thread-ok: this actor's own thread
        kept[kSecValueData as String] = data
        kept[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(kept as CFDictionary, nil) // main-thread-ok: this actor's own thread
    }
}

/// Signing in to one site with its own accounts: the question to put to the person, their session, and
/// signing out.
@MainActor
public final class CmsAccountSignIn: ObservableObject {
    /// Asked first, unless a challenge is up.
    public let form: CmsAccountSignInForm
    /// The site key's publishable key.
    public let siteKey: String

    @Published public private(set) var session: CmsAccountSession?
    @Published public private(set) var challenge: CmsAccountSignInChallenge?
    /// Why the last answer didn't do, in the server's words.
    @Published public private(set) var problem: String?
    @Published public private(set) var isBusy = false
    /// When a new code may be asked for. Nil when it may be now.
    @Published public private(set) var resendAt: Date?

    /// The site's own address, where its people sign in.
    private let site: URL?
    private let baseUrl: String
    private let store: CmsAccountSessionStore
    private let editor: @Sendable () async -> String?
    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private var flow: String?

    /// `editor` gives the token of whoever this app is signed in as, who has to be able to work on sites before a
    /// session is sent from the site's own page.
    public init(form: CmsAccountSignInForm, siteKey: String, site: URL?, baseUrl: String = RipulDomain.llmProxyURL,
                store: CmsAccountSessionStore, editor: @escaping @Sendable () async -> String? = { nil },
                send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }) {
        (self.form, self.siteKey, self.site, self.baseUrl, self.store, self.editor, self.send) = (form, siteKey, site, baseUrl, store, editor, send)
    }

    /// Whoever was signed in here before, if their session still stands.
    public func restore() async {
        await end(await store.load(endedName))
        guard session == nil, let kept = await store.load(siteKey).first else { return }
        guard kept.isValid() else { return await store.save([], siteKey) }
        session = kept
    }

    /// The token for this site's portal routes. Nil when nobody is signed in, or their session has run out.
    public func token() async -> String? {
        guard let session else { return nil }
        guard session.isValid() else { await forget(); return nil }
        return session.token
    }

    /// Send the form.
    public func start(_ answers: [String: String]) async {
        let given = answers.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        await working {
            // One at a time: the last one's session would live on where nobody sees it.
            if session != nil { await signOut() } else { await end(await store.load(endedName)) }
            await ask(["fields": .object(given.mapValues(CmsJSON.string))], afresh: true)
        }
    }

    /// One thing at a time, and nothing else to press meanwhile.
    private func working(_ work: () async -> Void) async {
        guard !isBusy else { return }
        (isBusy, problem) = (true, nil)
        await work()
        isBusy = false
    }

    // MARK: On the site's own page

    /// The site's page to open in the system's sign-in sheet, and what is needed to take what it sends back.
    public struct Visit: Equatable, Sendable {
        public let url: URL
        /// The page comes back on it.
        public let scheme: String
        let redirect: String, verifier: String
    }

    /// `scheme` is this app's own.
    public func visit(from scheme: String) -> Visit? {
        guard let site, var page = URLComponents(url: site, resolvingAgainstBaseURL: false) else { return nil }
        let verifier = CmsPKCE.verifier(), redirect = scheme + "://site-sign-in"
        page.path = "/"
        page.queryItems = [URLQueryItem(name: "app-sign-in", value: CmsPKCE.challenge(for: verifier)), URLQueryItem(name: "redirect", value: redirect)]
        return page.url.map { Visit(url: $0, scheme: scheme, redirect: redirect, verifier: verifier) }
    }

    /// Take the session the page sent `callback` with. It waits a minute and no longer, so whoever was signed in
    /// before is signed out after it is here, and not first.
    public func finish(_ visit: Visit, with callback: URL) async {
        let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        await working {
            guard callback.absoluteString.hasPrefix(visit.redirect + "?"), let code, let token = await editor() else {
                problem = "Signing in didn't finish; please try again."
                return
            }
            let last = session
            await ask(["redirect": .string(visit.redirect), "code": .string(code), "verifier": .string(visit.verifier)], at: "/app/exchange", as: token, afresh: true)
            if session != last { await end([last].compactMap { $0 } + (await store.load(endedName))) }
        }
    }

    // MARK: Its steps

    /// Answer the challenge: a choice's value, or what was typed.
    public func answer(_ value: String) async {
        guard let flow else { return }
        await working { await ask(["flow": .string(flow), "answer": .string(value.trimmingCharacters(in: .whitespacesAndNewlines))]) }
    }

    /// Have another code sent.
    public func resend() async {
        guard let flow else { return }
        await working { await ask(["flow": .string(flow), "resend": .bool(true)]) }
    }

    /// Back to the form.
    public func startAgain() {
        (challenge, flow, problem, resendAt) = (nil, nil, nil, nil)
    }

    /// Sign out here, on Ripul's server and on the site's own.
    public func signOut() async {
        guard let ended = session else { return }
        await forget()
        await end([ended] + (await store.load(endedName)))
    }

    private var endedName: String { siteKey + " ended" }

    /// Tell the server of sessions that were ended here. Any it can't be told of now are told the next time.
    private func end(_ sessions: [CmsAccountSession]) async {
        guard !sessions.isEmpty else { return }
        await store.save(sessions, endedName)
        var untold: [CmsAccountSession] = []
        for ended in sessions {
            guard let request = message("DELETE", as: ended.token) else { return }
            let status = ((try? await send(request))?.1 as? HTTPURLResponse)?.statusCode ?? 0
            if status == 0 || status >= 500 { untold.append(ended) }
        }
        await store.save(untold, endedName)
    }

    /// The server no longer takes the session: the site's own server ended it, or it ran out.
    public func forget() async {
        session = nil
        await store.save([], siteKey)
    }

    private func message(_ method: String, at path: String = "", as token: String? = nil) -> URLRequest? {
        guard let url = URL(string: baseUrl + "/v1/portal/site-sign-in" + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let site, let scheme = site.scheme, let host = site.host {
            request.setValue("\(scheme)://\(host)\(site.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private struct Reply: Decodable {
        struct Ask: Decodable { var message: String; var choices: [CmsAccountSignInChallenge.Choice] }
        var done: Bool?
        var token: String?
        var expiresAt: String?
        var sub: String?
        var ask: Ask?
        var prompt: CmsAccountSignInChallenge.Prompt?
        var flow: String?
        var error: String?
    }

    private func ask(_ body: [String: CmsJSON], at path: String = "", as token: String? = nil, afresh: Bool = false) async {
        guard var request = message("POST", at: path, as: token) else { return }
        let reply: Reply, isRefused: Bool
        do {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body.merging(["siteKey": .string(siteKey)]) { $1 }) // main-thread-ok: one small form, as it is sent
            let (data, response) = try await send(request)
            isRefused = !(200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
            reply = (try? JSONDecoder().decode(Reply.self, from: data)) ?? Reply() // main-thread-ok: one small answer, asked for by a tap
        } catch {
            problem = error.localizedDescription
            return
        }
        if isRefused {
            // The code was wrong and may be typed again; anything else starts over.
            if let prompt = reply.prompt, let next = reply.flow { put(.prompt(prompt), next) } else if !afresh { startAgain() }
            problem = reply.error ?? "Signing in failed; please try again."
        } else if reply.done == true, let token = reply.token, let expiresAt = reply.expiresAt, let sub = reply.sub {
            startAgain()
            let made = CmsAccountSession(token: token, expiresAt: expiresAt, sub: sub)
            await store.save([made], siteKey)
            session = made
        } else if let prompt = reply.prompt, let next = reply.flow {
            put(.prompt(prompt), next)
        } else if let asked = reply.ask, let next = reply.flow {
            put(.ask(message: asked.message, choices: asked.choices), next)
        } else {
            startAgain()
            problem = "Unexpected sign-in response; please try again."
        }
    }

    private func put(_ next: CmsAccountSignInChallenge, _ flow: String) {
        self.flow = flow
        challenge = next
        guard case .prompt(let prompt) = next, let wait = prompt.resendAfterSeconds, wait > 0 else { return }
        resendAt = Date().addingTimeInterval(wait)
    }
}
