import Foundation

/// Signing a Mac host in to Claude from the phone, and switching between the
/// Claude accounts that host holds.
extension AgentBridge {
    /// Auth state of a machine's `claude` CLI: who is signed in, on what plan,
    /// and whether a phone-driven sign-in is already in flight. `profile`
    /// probes one account profile; nil = the host's ACTIVE profile.
    public func fetchHostAuthStatus(machineId: String, profile: String? = nil, direct: Bool = false) async -> HostAuthStatusInfo {
        if direct {
            var params: [String: Any] = ["action": "authStatus"]
            if let profile, !profile.isEmpty { params["profile"] = profile }
            let dict = await directClaudeAccountCall(machineId: machineId, params: params)
            return HostAuthStatusInfo.from(dict: dict)
        }
        let reply = await hostAccountCall("__ripulRemoteHostAuthStatus", [machineId, profile],
                                          machineId: machineId, missing: "{ loggedIn: false, error: 'not ready' }")
        if let reason = reply.failure() { return HostAuthStatusInfo.from(dict: ["error": reason]) }
        return HostAuthStatusInfo.from(dict: reply.dictionary ?? ["error": "Unexpected result"])
    }

    private func directClaudeAccountCall(machineId: String, params: [String: Any]) async -> [String: Any] {
        do {
            let result = try await capabilityRouter.invoke(capability: "directMac", method: "request", args: [[
                "op": "machine",
                "action": "claude.accounts",
                "directHostId": machineId,
                "params": params,
            ]])
            return result as? [String: Any] ?? ["ok": false, "error": "Unexpected direct host response"]
        } catch {
            return ["ok": false, "loggedIn": false, "error": error.localizedDescription]
        }
    }

    /// One step of the owner's Claude approval for the Macs they rent, on the
    /// paired Mac that keeps it. See `RentedMacsClaudeSheet`.
    public func rentedMacsClaudeToken(machineId: String, step: RentedMacsClaudeStep) async -> RentedMacsClaudeInfo {
        var arguments: [Any?] = [machineId, step.name]
        if case .code(let sessionId, let code) = step { arguments += [sessionId, code] }
        let reply = await hostAccountCall("__ripulRemoteHostRentedMacsToken", arguments,
                                          machineId: machineId, missing: "{ ok: false, error: 'not ready' }")
        if let reason = reply.failure() { return .failed(reason) }
        guard let dict = reply.dictionary else { return .failed("Unexpected result") }
        let endsAbout = (dict["endsAbout"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return RentedMacsClaudeInfo(
            ok: dict["ok"] as? Bool ?? false,
            stored: dict["stored"] as? Bool ?? false,
            endsAbout: endsAbout,
            pendingSessionId: dict["pendingSessionId"] as? String,
            sessionId: dict["sessionId"] as? String,
            authUrl: dict["authUrl"] as? String,
            error: dict["error"] as? String
        )
    }

    /// One host sign-in or account callable. A thrown call goes to the bridge
    /// console with the machine it was for, which is where these have always
    /// been looked for.
    private func hostAccountCall(
        _ function: String, _ arguments: [Any?], machineId: String, missing: String, caller: String = #function
    ) async -> PageReply {
        let reply = await callPage(function, arguments, .ifMissing(missing), log: .none)
        if let error = reply.error {
            handleConsoleLog("LOG: [AgentBridge] \(caller.prefix { $0 != "(" })(\(machineId)) error: \(error.localizedDescription)")
        }
        return reply
    }

    /// Begin a Claude sign-in on a host machine. The returned authorize URL is
    /// opened on THIS device; the code it yields goes back via
    /// `submitHostAuthCode`. Safe to render as a link — it carries no secret.
    /// `profile` scopes the sign-in to one account profile; nil = active.
    public func beginHostAuth(machineId: String, profile: String? = nil, direct: Bool = false) async -> HostAuthBeginInfo {
        if direct {
            var params: [String: Any] = ["action": "loginBegin"]
            if let profile, !profile.isEmpty { params["profile"] = profile }
            let dict = await directClaudeAccountCall(machineId: machineId, params: params)
            return HostAuthBeginInfo(
                sessionId: dict["sessionId"] as? String,
                authUrl: dict["authUrl"] as? String,
                returnUrl: dict["returnUrl"] as? String,
                error: dict["error"] as? String
            )
        }
        let reply = await hostAccountCall("__ripulRemoteHostAuthBegin", [machineId, profile],
                                          machineId: machineId, missing: "{ error: 'not ready' }")
        if let reason = reply.failure() { return HostAuthBeginInfo(sessionId: nil, authUrl: nil, error: reason) }
        guard let dict = reply.dictionary else {
            return HostAuthBeginInfo(sessionId: nil, authUrl: nil, error: "Unexpected result")
        }
        return HostAuthBeginInfo(
            sessionId: dict["sessionId"] as? String,
            authUrl: dict["authUrl"] as? String,
            returnUrl: dict["returnUrl"] as? String,
            error: dict["error"] as? String
        )
    }

    /// Submit the code from the callback page to the host — VERBATIM. The page
    /// renders `<code>#<state>` and the CLI rejects a code split on '#'; the
    /// host strips whitespace itself. The code is single-use, so this is never
    /// retried at any layer (relay registers it single-attempt).
    /// `profile` must match the one passed to `beginHostAuth`.
    public func submitHostAuthCode(machineId: String, sessionId: String, code: String, profile: String? = nil, direct: Bool = false) async -> (ok: Bool, error: String?) {
        let dict: [String: Any]
        if direct {
            var params: [String: Any] = ["action": "loginCode", "sessionId": sessionId, "code": code]
            if let profile, !profile.isEmpty { params["profile"] = profile }
            dict = await directClaudeAccountCall(machineId: machineId, params: params)
        } else {
            let reply = await hostAccountCall("__ripulRemoteHostAuthSubmitCode", [machineId, sessionId, code, profile],
                                              machineId: machineId, missing: "{ ok: false, error: 'not ready' }")
            if let reason = reply.failure() { return (false, reason) }
            guard let parsed = reply.dictionary else { return (false, "Unexpected result") }
            dict = parsed
        }
        if dict["ok"] as? Bool == true, dict["pushesAccountChanges"] as? Bool != true {
            NotificationCenter.default.post(name: .ripulHostAccountsChanged, object: self, userInfo: ["machineId": machineId])
        }
        return (dict["ok"] as? Bool ?? false, dict["error"] as? String)
    }

    /// Cancel an in-flight sign-in on a host machine.
    public func cancelHostAuth(machineId: String, direct: Bool = false) async -> (ok: Bool, error: String?) {
        if direct {
            let dict = await directClaudeAccountCall(machineId: machineId, params: ["action": "loginCancel"])
            return (dict["ok"] as? Bool ?? false, dict["error"] as? String)
        }
        let reply = await hostAccountCall("__ripulRemoteHostAuthCancel", [machineId],
                                          machineId: machineId, missing: "{ ok: false, error: 'not ready' }")
        if let reason = reply.failure() { return (false, reason) }
        guard let dict = reply.dictionary else { return (false, "Unexpected result") }
        return (dict["ok"] as? Bool ?? false, dict["error"] as? String)
    }

    /// List a host machine's Claude account profiles and which is active.
    public func fetchClaudeAccounts(machineId: String, chatId: String? = nil, direct: Bool = false) async -> ClaudeAccountsListInfo {
        let dict: [String: Any]
        if direct {
            var params: [String: Any] = ["action": "list"]
            if let chatId, !chatId.isEmpty { params["chatId"] = chatId }
            dict = await directClaudeAccountCall(machineId: machineId, params: params)
        } else {
            let reply = await hostAccountCall("__ripulRemoteClaudeAccountsList", [machineId, chatId],
                                              machineId: machineId, missing: "{ accounts: [], active: 'default', error: 'not ready' }")
            if let reason = reply.failure() { return ClaudeAccountsListInfo(accounts: [], active: "default", error: reason) }
            guard let parsed = reply.dictionary else {
                return ClaudeAccountsListInfo(accounts: [], active: "default", error: "Unexpected result")
            }
            dict = parsed
        }
        if chatId != nil, dict["supportsChatAccounts"] as? Bool != true {
            return ClaudeAccountsListInfo(accounts: [], active: "default", error: "Update Ripul on this Mac to choose an account for this chat.")
        }
        let accounts = (dict["accounts"] as? [[String: Any]] ?? []).map { ClaudeAccountProfile.from(dict: $0) }
        return ClaudeAccountsListInfo(
            accounts: accounts,
            active: dict["active"] as? String ?? "default",
            error: dict["error"] as? String,
            followsDefault: dict["followsDefault"] as? Bool ?? true,
            cliAvailable: dict["cliAvailable"] as? Bool ?? true
        )
    }

    /// Create a new (not yet signed-in) account profile on the host. Follow
    /// with beginHostAuth(machineId:profile:) to sign it in.
    public func createClaudeAccount(machineId: String, name: String, direct: Bool = false) async -> (ok: Bool, slug: String?, name: String?, error: String?) {
        let dict: [String: Any]
        if direct {
            dict = await directClaudeAccountCall(machineId: machineId, params: ["action": "create", "name": name])
        } else {
            let reply = await hostAccountCall("__ripulRemoteClaudeAccountCreate", [machineId, name],
                                              machineId: machineId, missing: "{ ok: false, error: 'not ready' }")
            if let reason = reply.failure() { return (false, nil, nil, reason) }
            guard let parsed = reply.dictionary else { return (false, nil, nil, "Unexpected result") }
            dict = parsed
        }
        if dict["ok"] as? Bool == true, dict["pushesAccountChanges"] as? Bool != true {
            NotificationCenter.default.post(name: .ripulHostAccountsChanged, object: self, userInfo: ["machineId": machineId])
        }
        return (dict["ok"] as? Bool ?? false, dict["slug"] as? String, dict["name"] as? String, dict["error"] as? String)
    }

    /// Hot-swap the host's machine-global active account. Idle persistent CLI sessions recycle onto it immediately (--resume keeps the conversation);
    /// busy ones switch after their current turn.
    public func switchClaudeAccount(machineId: String, slug: String, chatId: String? = nil, direct: Bool = false) async -> ClaudeAccountSwitchInfo {
        func failed(_ error: String) -> ClaudeAccountSwitchInfo {
            ClaudeAccountSwitchInfo(ok: false, active: nil, recycledSessions: [], deferredBusySessions: [], error: error)
        }
        let dict: [String: Any]
        if direct {
            var params: [String: Any] = ["action": "switch", "slug": slug]
            if let chatId, !chatId.isEmpty { params["chatId"] = chatId }
            dict = await directClaudeAccountCall(machineId: machineId, params: params)
        } else {
            let reply = await hostAccountCall("__ripulRemoteClaudeAccountSwitch", [machineId, slug, chatId],
                                              machineId: machineId, missing: "{ ok: false, error: 'not ready' }")
            if let reason = reply.failure() { return failed(reason) }
            guard let parsed = reply.dictionary else { return failed("Unexpected result") }
            dict = parsed
        }
        if dict["ok"] as? Bool == true, dict["pushesAccountChanges"] as? Bool != true {
            NotificationCenter.default.post(name: .ripulHostAccountsChanged, object: self, userInfo: ["machineId": machineId])
        }
        return ClaudeAccountSwitchInfo(
            ok: dict["ok"] as? Bool ?? false,
            active: dict["active"] as? String,
            recycledSessions: dict["recycledSessions"] as? [String] ?? [],
            deferredBusySessions: dict["deferredBusySessions"] as? [String] ?? [],
            error: dict["error"] as? String
        )
    }

    /// Give a profile on the host a new display name. Only the label changes:
    /// the sign-in stays with the profile's directory. `needsUpdate`: that
    /// Mac's Ripul predates renaming.
    public func renameClaudeAccount(machineId: String, slug: String, name: String, direct: Bool = false) async -> (ok: Bool, name: String?, needsUpdate: Bool, error: String?) {
        let dict: [String: Any]
        if direct {
            dict = await directClaudeAccountCall(machineId: machineId, params: ["action": "rename", "slug": slug, "name": name])
        } else {
            let reply = await hostAccountCall("__ripulRemoteClaudeAccountRename", [machineId, slug, name],
                                              machineId: machineId, missing: "{ ok: false, needsUpdate: true, error: 'not ready' }")
            if let reason = reply.failure() { return (false, nil, false, reason) }
            guard let parsed = reply.dictionary else { return (false, nil, false, "Unexpected result") }
            dict = parsed
        }
        if dict["ok"] as? Bool == true, dict["pushesAccountChanges"] as? Bool != true {
            NotificationCenter.default.post(name: .ripulHostAccountsChanged, object: self, userInfo: ["machineId": machineId]) // theme-mapping: a notification name, not a font or colour
        }
        return (dict["ok"] as? Bool ?? false, dict["name"] as? String, dict["needsUpdate"] as? Bool ?? false, dict["error"] as? String)
    }

    /// Remove an account profile from the host (dir + manifest + best-effort Keychain entry). Deleting the ACTIVE profile switches the machine back to default first.
    /// The default profile itself can't be deleted — the host refuses that.
    public func deleteClaudeAccount(machineId: String, slug: String, direct: Bool = false) async -> (ok: Bool, active: String?, error: String?) {
        let dict: [String: Any]
        if direct {
            dict = await directClaudeAccountCall(machineId: machineId, params: ["action": "delete", "slug": slug])
        } else {
            let reply = await hostAccountCall("__ripulRemoteClaudeAccountDelete", [machineId, slug],
                                              machineId: machineId, missing: "{ ok: false, error: 'not ready' }")
            if let reason = reply.failure() { return (false, nil, reason) }
            guard let parsed = reply.dictionary else { return (false, nil, "Unexpected result") }
            dict = parsed
        }
        if dict["ok"] as? Bool == true, dict["pushesAccountChanges"] as? Bool != true {
            NotificationCenter.default.post(name: .ripulHostAccountsChanged, object: self, userInfo: ["machineId": machineId])
        }
        return (dict["ok"] as? Bool ?? false, dict["active"] as? String, dict["error"] as? String)
    }

    /// Check recent non-archived Claude chats on a Mac (last `sinceHours`, default 24h)
    /// that stopped on a rate/usage limit and follow the Mac's active subscription.
    public func fetchRateLimitedClaudeChats(machineId: String, sinceHours: Int = 24, direct: Bool = false) async -> ClaudeRateLimitedChatsInfo {
        let dict: [String: Any]
        if direct {
            dict = await directClaudeAccountCall(machineId: machineId, params: ["action": "rateLimitedChats", "sinceHours": sinceHours])
        } else {
            let reply = await hostAccountCall("__ripulRemoteClaudeRateLimitedChats", [machineId, sinceHours],
                                              machineId: machineId, missing: "{ ok: false, chats: [], error: 'not ready' }")
            if let reason = reply.failure() {
                return ClaudeRateLimitedChatsInfo(ok: false, sinceHours: sinceHours, activeAccount: nil, chats: [], error: reason)
            }
            guard let parsed = reply.dictionary else {
                return ClaudeRateLimitedChatsInfo(ok: false, sinceHours: sinceHours, activeAccount: nil, chats: [], error: "Unexpected result")
            }
            dict = parsed
        }
        let rawChats = (dict["chats"] as? [[String: Any]]) ?? (dict["sessions"] as? [[String: Any]]) ?? []
        let chats = rawChats.compactMap(ClaudeRateLimitedChat.from)
        return ClaudeRateLimitedChatsInfo(
            ok: dict["ok"] as? Bool ?? false,
            sinceHours: (dict["sinceHours"] as? NSNumber)?.intValue ?? sinceHours,
            activeAccount: dict["activeAccount"] as? String,
            chats: chats,
            error: dict["error"] as? String
        )
    }

    /// Nudge selected rate-limited Claude chats on a Mac to carry on under the
    /// Mac's newly active subscription.
    public func resumeRateLimitedClaudeChats(machineId: String, chatIds: [String]) async -> ClaudeResumeRateLimitedInfo {
        func failed(_ error: String) -> ClaudeResumeRateLimitedInfo {
            ClaudeResumeRateLimitedInfo(ok: false, resumed: [], skipped: [], failed: [], results: [], error: error)
        }
        let reply = await hostAccountCall("__ripulRemoteClaudeResumeRateLimitedChats", [machineId, chatIds],
                                          machineId: machineId, missing: "{ ok: false, resumed: [], skipped: [], failed: [], results: [], error: 'not ready' }")
        if let reason = reply.failure() { return failed(reason) }
        guard let dict = reply.dictionary else { return failed("Unexpected result") }
        return ClaudeResumeRateLimitedInfo(
            ok: dict["ok"] as? Bool ?? false,
            resumed: dict["resumed"] as? [String] ?? [],
            skipped: (dict["skipped"] as? [[String: Any]] ?? []).compactMap(ClaudeResumeRateLimitedOutcome.from),
            failed: (dict["failed"] as? [[String: Any]] ?? []).compactMap(ClaudeResumeRateLimitedOutcome.from),
            results: (dict["results"] as? [[String: Any]] ?? []).compactMap(ClaudeResumeRateLimitedOutcome.from),
            error: dict["error"] as? String
        )
    }
}
