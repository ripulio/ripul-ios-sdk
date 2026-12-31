import Foundation
import WebKit

/// Work that happens on a paired Mac: listing machines and their chats,
/// forking and moving a chat, working directories, actions and commands.
extension AgentBridge {
    /// Fork a CLI session into a new independent conversation.
    /// Returns the new chatId on success, or nil on failure.
    public func forkSession(sourceChatId: String, displayName: String?) async -> (success: Bool, newChatId: String?, error: String?) {
        let reply = await callPage("__ripulForkSession", [sourceChatId, displayName], .orElse("{success:false, error:'not ready'}"))
        if let reason = reply.failure() { return (false, nil, reason) }
        guard reply.succeeded, let dict = reply.dictionary else { return (false, nil, reply.dictionary?["error"] as? String) }
        let newChatId = dict["newChatId"] as? String
        NSLog("[AgentBridge] forkSession: forked %@ → %@", sourceChatId, newChatId ?? "?")
        return (true, newChatId, nil)
    }

    public struct MigrateProviderOutcome: Sendable {
        public let success: Bool
        public let mode: String
        public let newChatId: String?
        public let targetProvider: String?
        public let targetModelId: String?
        public let transferredTurns: Int?
        public let seamMessage: String?
        public let error: String?
    }

    /// Move (in place) or fork a CLI conversation onto a different CLI provider
    /// (`claude-cli`, `codex-shared-cli`, or `antigravity-cli`) on the same Mac.
    public func migrateChatProvider(
        sourceChatId: String,
        targetProvider: String,
        targetModelId: String? = nil,
        mode: String = "move",
        displayName: String? = nil,
        sourceMachineId: String? = nil,
        sourceProvider: String? = nil
    ) async -> MigrateProviderOutcome {
        let reply = await callPage(
            "__ripulMigrateChatProvider",
            [sourceChatId, targetProvider, targetModelId, mode, displayName, sourceMachineId, sourceProvider],
            .orElse("{success:false, error:'not ready'}")
        )
        if let reason = reply.failure() {
            return MigrateProviderOutcome(
                success: false, mode: mode, newChatId: nil, targetProvider: targetProvider,
                targetModelId: targetModelId, transferredTurns: nil, seamMessage: nil, error: reason
            )
        }
        let dict = reply.dictionary ?? [:]
        let ok = reply.succeeded
        let outcome = MigrateProviderOutcome(
            success: ok,
            mode: (dict["mode"] as? String) ?? mode,
            newChatId: (dict["newChatId"] as? String) ?? (dict["chatId"] as? String),
            targetProvider: (dict["targetProvider"] as? String) ?? targetProvider,
            targetModelId: dict["targetModelId"] as? String,
            transferredTurns: (dict["transferredTurns"] as? NSNumber)?.intValue,
            seamMessage: dict["seamMessage"] as? String,
            error: ok ? nil : (dict["error"] as? String ?? "Provider move failed")
        )
        if outcome.success {
            NSLog("[AgentBridge] migrateChatProvider (%@): %@ → %@ (chat=%@)",
                  outcome.mode, sourceChatId, targetProvider, outcome.newChatId ?? sourceChatId)
        }
        return outcome
    }

    /// Move a CLI session from its machine to a different one. Once the target
    /// holds it, the original is removed from its Mac. `progressId` names the
    /// move so `moveProgress(id:)` can read where it is while this awaits.
    public func moveSession(
        sourceChatId: String,
        targetMachineId: String,
        displayName: String?,
        sourceMachineId: String? = nil,
        progressId: String? = nil
    ) async -> MoveSessionOutcome {
        let reply = await callPage("__ripulMoveSession", [sourceChatId, targetMachineId, displayName, sourceMachineId, progressId],
                                   .orElse("{success:false, error:'not ready'}"))
        if let reason = reply.failure() { return MoveSessionOutcome(error: reason) }
        let dict = reply.dictionary ?? [:]
        let outcome = MoveSessionOutcome(
            success: reply.succeeded,
            newChatId: dict["newChatId"] as? String,
            effectiveCwd: dict["effectiveCwd"] as? String,
            cwdFallback: (dict["cwdFallback"] as? Bool) ?? false,
            targetMachineName: dict["targetMachineName"] as? String,
            sourceMachineName: dict["sourceMachineName"] as? String,
            error: reply.succeeded ? nil : (dict["error"] as? String),
            failedStep: (dict["failedStep"] as? String).flatMap(MoveChatProgress.Step.init(rawValue:)),
            sourceRemoved: (dict["sourceRemoved"] as? Bool) ?? false,
            sourceRemoveError: dict["sourceRemoveError"] as? String
        )
        if outcome.success {
            NSLog("[AgentBridge] moveSession: moved %@ → %@ (new=%@)", sourceChatId, targetMachineId, outcome.newChatId ?? "?")
        }
        return outcome
    }

    /// Where the move started with `progressId` is. Nil before its first report.
    public func moveProgress(id: String) async -> MoveChatProgress? {
        let reply = await callPage("__ripulGetMoveProgress", [id], log: .none)
        guard let dict = reply.dictionary,
              let step = (dict["step"] as? String).flatMap(MoveChatProgress.Step.init(rawValue:)) else { return nil }
        return MoveChatProgress(
            step: step,
            fraction: (dict["fraction"] as? Double) ?? 0,
            detail: (dict["detail"] as? String) ?? ""
        )
    }

    /// Set the working directory for a CLI session via the web app's relay.
    /// Pass nil to reset to the host's default.
    @discardableResult
    public func setWorkingDirectory(sessionId: String, directory: String?) async -> Bool {
        await callPage("__ripulSetWorkingDirectory", [sessionId, directory], .orElse("{success:false}")).succeeded
    }

    /// A live, session-scoped response. An empty list is valid; failures throw.
    public struct FavoriteDirectories {
        public let directories: [String]
        public let current: String?
        public let sessionDirectory: String?
    }

    public func getFavoriteDirectories(sessionId: String) async throws -> FavoriteDirectories {
        let reply = await callPage("__ripulGetFavoriteDirectories", [sessionId],
                                   .orElse("{error:'Chat is still connecting. Try again.'}"), log: .none)
        if reply.isDetached {
            throw NSError(domain: "RipulDirectories", code: 1, userInfo: [NSLocalizedDescriptionKey: "Chat is still connecting. Try again."])
        }
        if let error = reply.error { throw error }
        guard let dict = reply.dictionary, let dirs = dict["directories"] as? [String], dict["error"] == nil else {
            let message = reply.dictionary?["error"] as? String ?? "Could not read directories from this conversation’s host."
            throw NSError(domain: "RipulDirectories", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return FavoriteDirectories(directories: dirs, current: dict["current"] as? String, sessionDirectory: dict["sessionDirectory"] as? String)
    }

    /// Discover remote actions available on a specific host machine.
    /// Returns an array of action descriptor dictionaries.
    public func discoverRemoteActions(machineId: String) async -> [[String: Any]] {
        guard attachedWebView != nil else { return [] }
        for attempt in 1...3 {
            let reply = await callPage("__ripulDiscoverRemoteActions", [machineId], .orElse("{actions:[]}"), log: .none)
            if let error = reply.error {
                handleConsoleLog("[AgentBridge] discoverRemoteActions error (attempt \(attempt)): \(error.localizedDescription)")
            } else if let dict = reply.dictionary, let actions = dict["actions"] as? [[String: Any]] {
                if let error = dict["error"] as? String, !error.isEmpty {
                    handleConsoleLog("[AgentBridge] discoverRemoteActions warning: \(error)")
                }
                return actions
            }
            if attempt < 3 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        return []
    }

    /// Execute a remote action on a specific host machine.
    /// Returns the result dictionary from the host.
    public func executeRemoteAction(machineId: String, actionId: String, params: [String: Any] = [:]) async -> [String: Any] {
        guard let webView = attachedWebView else { return ["status": "error", "error": "webView is nil"] }
        do {
            let paramsData = try JSONSerialization.data(withJSONObject: params)
            let paramsJson = String(data: paramsData, encoding: .utf8) ?? "{}"
            let result = try await webView.callAsyncJavaScript(
                "return await window.__ripulExecuteRemoteAction?.(machineId, actionId, JSON.parse(paramsJson)) ?? {success:false, error:'not ready'};",
                arguments: ["machineId": machineId, "actionId": actionId, "paramsJson": paramsJson],
                contentWorld: .page
            )
            return Self.remoteActionOutput(result)
        } catch {
            handleConsoleLog("[AgentBridge] executeRemoteAction error: \(error.localizedDescription)")
            return ["status": "error", "error": error.localizedDescription]
        }
    }

    /// Web bridge returns an envelope {success, output?, error?}. Unwrapped so
    /// callers receive the provider's own result dict (which carries
    /// status/outputSchema/fields for native rendering).
    nonisolated static func remoteActionOutput(_ result: Any?) -> [String: Any] {
        guard let dict = result as? [String: Any] else { return ["status": "error", "error": "Unexpected result type"] }
        guard let success = dict["success"] as? Bool else { return dict }
        if success, let output = dict["output"] as? [String: Any] { return output }
        return ["status": "error", "error": dict["error"] as? String ?? "Action failed"]
    }

    /// `executeRemoteAction` for a check nobody is waiting on: only the parts of
    /// the answer it reads, and nothing of it under a moving finger.
    ///
    /// `executeRemoteAction` hands its answer over as objects, which WebKit
    /// builds one by one on the main thread whenever the Mac happens to reply:
    /// `trainyard:overview` is 6,660 values, of which Home reads one key, and it
    /// can land seconds after Home opens, mid-scroll (December 2026). Here the
    /// page keeps `keys` (with `status` and `error`) and answers in one string,
    /// decoded off the main thread.
    ///
    /// With `atRest`, it is asked once no slide or scroll is running, and
    /// returns once none is. A task cancelled before asking asks nothing.
    public func executeRemoteActionQuietly(
        machineId: String, actionId: String, params: [String: Any] = [:],
        keys: [String], atRest: Bool = true
    ) async -> [String: Any] {
        if atRest {
            await Self.scrollRest()
            if Task.isCancelled { return ["status": "error", "error": "Cancelled"] }
        }
        let reply = await runPage(Self.quietRemoteActionScript, arguments: [
            "machineId": machineId, "actionId": actionId, "params": params, "keys": keys,
        ], log: .console)
        if let failure = reply.failure() { return ["status": "error", "error": failure] }
        let text = reply.value as? String
        let answer = await Task.detached(priority: .utility) { RemoteActionAnswer(text) }.value
        if atRest { await Self.scrollRest() }
        return answer.output
    }

    /// Runs the action in the page, keeps the parts asked for, and answers in text.
    static let quietRemoteActionScript = """
        const reply = await window.__ripulExecuteRemoteAction?.(machineId, actionId, params) ?? {success:false, error:'not ready'};
        const output = reply.output;
        if (!output || typeof output !== 'object') return JSON.stringify(reply);
        const kept = {};
        for (const key of ['status', 'error', ...keys]) if (key in output) kept[key] = output[key];
        return JSON.stringify({...reply, output: kept});
        """

    /// An answer decoded away from the main thread and handed to it whole:
    /// nothing keeps or changes it on the way.
    private struct RemoteActionAnswer: @unchecked Sendable {
        let output: [String: Any]
        nonisolated init(_ text: String?) {
            let value = text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: .fragmentsAllowed) }
            output = AgentBridge.remoteActionOutput(value)
        }
    }

    /// Until no slide or scroll is running. Another may have begun by the time this resumes.
    private static func scrollRest() async {
        #if canImport(UIKit)
        while ChatSlideProbe.isHolding { await ChatSlideProbe.waitForScrollRest() }
        #endif
    }

    /// What is in a Mac's relay room: every connection, whose it is, and what
    /// that Mac may do with it (the web's `roomDescription.ts`). The owner's
    /// Macs only. Returns `["room": …]` or `["error": …]`.
    public func describeRoom(machineId: String) async -> [String: Any] {
        guard let webView = attachedWebView else { return ["error": "webView is nil"] }
        do {
            let result = try await webView.callAsyncJavaScript(
                "return await window.__ripulDescribeRoom?.(machineId) ?? {error: 'This page cannot ask a Mac about its room yet. Reload it.'};",
                arguments: ["machineId": machineId],
                contentWorld: .page
            )
            return result as? [String: Any] ?? ["error": "The Mac's answer could not be read."]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    /// Run a shell command on a host machine through the web app's typed
    /// `agent:execCommand` relay command. Every exec is a fresh `zsh -lc` on
    /// the host — no session state survives; callers track cwd themselves and
    /// pass it per call. With `background: true` the host launches the command
    /// as a managed job and returns immediately with `jobId` (plus `pid`),
    /// which is then tailed/stopped via `controlRemoteJob`.
    ///
    /// Returns the host's result dict: `exitCode/stdout/stderr/timedOut/
    /// truncated/durationMs/cwd` for foreground, `background/jobId/pid` when
    /// backgrounded, or `error`.
    public func execRemoteCommand(machineId: String, command: String, cwd: String? = nil, timeoutMs: Int? = nil, background: Bool = false) async -> [String: Any] {
        // Every key referenced in the body MUST be present: callAsyncJavaScript
        // turns the dictionary into the wrapper function's named parameters, so
        // an omitted key is an undeclared identifier — a ReferenceError, not
        // `undefined`. Nil optionals therefore go as NSNull() (→ JS `null`),
        // never as an absent key and never as a boxed `nil as Any`.
        let arguments: [String: Any] = [
            "machineId": machineId,
            "command": command,
            "background": background,
            "cwd": cwd.map { $0 as Any } ?? NSNull(),
            "timeoutMs": timeoutMs.map { $0 as Any } ?? NSNull(),
        ]
        let reply = await runPage(
            """
            // The phone restores its web view across app relaunches to keep
            // chat state, so the running bundle can predate the console
            // callables even though the server serves the current build.
            // GetMachines registers in the same pass as the console
            // callables — if IT exists and they don't, this build is stale:
            // reload to the current bundle so the retry lands.
            if (typeof window.__ripulGetMachines === 'function' && typeof window.__ripulConsoleExec !== 'function') {
                try { location.reload(); } catch (e) {}
                return {error:'console-reloading'};
            }
            if (typeof window.__ripulConsoleExec !== 'function') return {error:'not ready'};
            // `?? undefined` so a nil Swift optional reaches the callable as an
            // absent argument, exactly as before — the web side forwards these
            // straight onto the relay payload, where null !== omitted.
            return await window.__ripulConsoleExec(machineId, command, cwd ?? undefined, timeoutMs ?? undefined, background);
            """,
            arguments: arguments, log: .console)
        if let reason = reply.failure() { return ["error": reason] }
        return reply.dictionary ?? ["error": "Unexpected result type"]
    }

    /// List, tail, or stop a background command job started by
    /// `execRemoteCommand(..., background: true)` on a host machine.
    /// `output` returns the bytes written since `offset` plus `nextOffset`,
    /// so callers tail incrementally instead of re-reading the whole log.
    public func controlRemoteJob(machineId: String, action: String, jobId: String? = nil, offset: Int? = nil) async -> [String: Any] {
        // Keys are always present — see the note in execRemoteCommand.
        let arguments: [String: Any] = [
            "machineId": machineId,
            "action": action,
            "jobId": jobId.map { $0 as Any } ?? NSNull(),
            "offset": offset.map { $0 as Any } ?? NSNull(),
        ]
        let reply = await runPage(
            """
            if (typeof window.__ripulGetMachines === 'function' && typeof window.__ripulConsoleJobControl !== 'function') {
                try { location.reload(); } catch (e) {}
                return {error:'console-reloading'};
            }
            if (typeof window.__ripulConsoleJobControl !== 'function') return {error:'not ready'};
            return await window.__ripulConsoleJobControl(machineId, action, jobId ?? undefined, offset ?? undefined);
            """,
            arguments: arguments, log: .console)
        if let reason = reply.failure() { return ["error": reason] }
        return reply.dictionary ?? ["error": "Unexpected result type"]
    }

    /// List sessions available on a remote machine via the relay discovery protocol.
    /// The machine registry as the web app currently knows it.
    ///
    /// Preferred over the native REST fetch: the web app polls the registry with
    /// a live token, whereas the native copy silently retains its last cache
    /// whenever its own fetch cannot run. A retained cache ages past
    /// `RemoteMachine.isOnline`'s 5-minute TTL, at which point every machine
    /// reads offline and `RemoteSessionScan` returns nothing at all — the
    /// session list then shows only orphan local tabs, dated by when each tab
    /// was opened rather than by conversation activity.
    public func listMachines() async -> [RemoteMachine] {
        let reply = await callPage("__ripulGetMachines", [], .ifMissing("{machines: [], error: 'not ready'}"))
        if reply.isDetached { NSLog("[AgentBridge] listMachines: webView is nil") }
        guard reply.failure() == nil else { return [] }
        guard let dict = reply.dictionary, let raw = dict["machines"] as? [[String: Any]] else {
            NSLog("[AgentBridge] listMachines: unexpected result type: %@", String(describing: reply.value))
            return []
        }
        if let error = dict["error"] as? String, !error.isEmpty {
            NSLog("[AgentBridge] listMachines: JS error: %@", error)
        }
        let parsed = raw.compactMap { item -> RemoteMachine? in
            guard let machineId = item["machineId"] as? String,
                  let displayName = item["displayName"] as? String,
                  let roomId = item["roomId"] as? String,
                  let lastSeenAt = item["lastSeenAt"] as? String else {
                return nil
            }
            return RemoteMachine(
                machineId: machineId,
                displayName: displayName,
                userId: item["userId"] as? String ?? "",
                roomId: roomId,
                registeredAt: item["registeredAt"] as? String ?? lastSeenAt,
                lastSeenAt: lastSeenAt,
                meta: item["meta"] as? [String: String],
                teamId: item["teamId"] as? String,
                teamName: item["teamName"] as? String,
                teamRole: item["teamRole"] as? String,
                shared: item["shared"] as? Bool,
                teamAccess: item["teamAccess"] as? [String: String]
            )
        }
        NSLog("[AgentBridge] listMachines: %d machines from web registry", parsed.count)
        return parsed
    }

    /// Posted (object: the bridge) when a host announces a chat was archived;
    /// userInfo carries `sessionId` (`claude-cli:<uuid>`) and `chatId` (`cli_<uuid>`).
    public static let remoteSessionArchivedNotification = Notification.Name("ripulRemoteSessionArchived")

    /// Posted (object: the bridge) when a Mac says one of its chats changed
    /// state and this device's copy of that Mac's list does not show it: a
    /// chat started there that this device has no row for, or a chat it has
    /// never opened starting or stopping. The session list reads the Macs'
    /// lists again. Before this a new chat on another machine appeared only
    /// when something else made the list refresh.
    public static let remoteSessionsChangedNotification = Notification.Name("ripulRemoteSessionsChanged")

    /// Posted (object: the bridge) when a Mac's active simulator leases change;
    /// userInfo carries `roomId` and `simulatorsByChat` (`[chatKey: {platform, family, name?}]`).
    public static let remoteSimulatorsChangedNotification = Notification.Name("ripulRemoteSimulatorsChanged")

    /// Outcome of scanning one Mac's remote sessions over the relay bridge.
    public struct RemoteSessionsScanAnswer: Sendable, Equatable {
        public let sessions: [RemoteSessionInfo]
        public let answered: Bool
        /// CLI providers whose local bridge errored or timed out on the host
        /// during this scan (empty on a clean scan or older host).
        public let failedProviders: Set<String>

        public init(sessions: [RemoteSessionInfo], answered: Bool, failedProviders: Set<String> = []) {
            self.sessions = sessions
            self.answered = answered
            self.failedProviders = failedProviders
        }
    }

    public func listRemoteSessions(machineId: String) async -> [RemoteSessionInfo] {
        await listRemoteSessionsAnswer(machineId: machineId).sessions
    }

    /// The machine's session list, and whether the machine actually gave it.
    /// A failed scan (relay down, machine not found, JS not ready) comes back as
    /// an empty list too; `answered` is what tells an empty machine from one
    /// that couldn't be asked. The host lists every session it has, so an
    /// answered scan is authoritative about what exists there.
    public func listRemoteSessionsAnswer(machineId: String, include: [String] = []) async -> (sessions: [RemoteSessionInfo], answered: Bool) {
        let result = await listRemoteSessionsResult(machineId: machineId, include: include)
        return (result.sessions, result.answered)
    }

    /// Full scan result including any `failedProviders` reported by the host on
    /// a partial scan so clients preserve cached rows for degraded providers.
    public func listRemoteSessionsResult(machineId: String, include: [String] = []) async -> RemoteSessionsScanAnswer {
        // The phone and Catalyst lists end with Older Chats, so a Mac may leave
        // out the chats quiet for two weeks. The Mac host's own window has no
        // such row and is sent every chat.
        #if os(iOS)
        let olderPages = true
        #else
        let olderPages = false
        #endif
        let boundedInclude = Array(include.prefix(200))
        // Return a single JSON string instead of a raw JS dictionary graph so WebKit
        // doesn't allocate thousands of ObjC NSDictionary/NSString objects on MainActor
        // when a Mac returns 300+ sessions (11–13 ms mid-scroll spikes on Duo, 21 Dec 2026).
        let reply = await runPage(
            """
            if (!window.__ripulListRemoteSessions) return JSON.stringify({sessions:[], error:'not ready'});
            const opts = (olderPages || includeIds.length > 0)
                ? { ...(olderPages ? { olderPages: true } : {}), ...(includeIds.length > 0 ? { include: includeIds } : {}) }
                : undefined;
            const result = await window.__ripulListRemoteSessions(machineId, opts);
            if (!result.sessions || result.sessions.length === 0) {
                console.log('[listRemoteSessions] empty for ' + machineId +
                    ', error=' + (result.error || 'none'));
            }
            return JSON.stringify(result);
            """,
            arguments: ["machineId": machineId, "olderPages": olderPages, "includeIds": boundedInclude], caller: "listRemoteSessions")
        if reply.isDetached { NSLog("[AgentBridge] listRemoteSessions: webView is nil") }
        guard reply.failure() == nil else { return RemoteSessionsScanAnswer(sessions: [], answered: false) }
        let decoded: DecodedRemoteSessionsReply?
        if let jsonString = reply.value as? String {
            decoded = await Task.detached(priority: .utility) {
                Self.decodeRemoteSessionsJSON(jsonString, defaultMachineId: machineId)
            }.value
        } else if let dict = reply.dictionary {
            decoded = Self.decodeRemoteSessionsDict(dict, defaultMachineId: machineId)
        } else {
            NSLog("[AgentBridge] listRemoteSessions: unexpected result type: %@", String(describing: reply.value))
            return RemoteSessionsScanAnswer(sessions: [], answered: false)
        }
        guard let decoded else {
            NSLog("[AgentBridge] listRemoteSessions: malformed payload for %@", machineId)
            return RemoteSessionsScanAnswer(sessions: [], answered: false)
        }
        // Log relay timeline from JS side
        if let timeline = decoded.timeline {
            let joined = timeline.joined(separator: " | ")
            handleConsoleLog("LOG: [relay] debug_timeline listRemoteSessions(\(machineId)): \(joined)")
        }
        if let error = decoded.errorText, !error.isEmpty {
            NSLog("[AgentBridge] listRemoteSessions error from JS: %@", error)
            handleConsoleLog("LOG: [AgentBridge] listRemoteSessions(\(machineId)) JS error: \(error)")
        }
        NSLog("[AgentBridge] listRemoteSessions: %d sessions on %@", decoded.sessions.count, machineId)
        return RemoteSessionsScanAnswer(
            sessions: decoded.sessions,
            answered: decoded.errorText?.isEmpty ?? true,
            failedProviders: decoded.failedProviders
        )
    }

    internal struct DecodedRemoteSessionsReply: Sendable {
        let sessions: [RemoteSessionInfo]
        let errorText: String?
        let timeline: [String]?
        let failedProviders: Set<String>
    }

    nonisolated internal static func decodeRemoteSessionsJSON(_ jsonString: String, defaultMachineId: String) -> DecodedRemoteSessionsReply? {
        guard let data = jsonString.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return decodeRemoteSessionsDict(dict, defaultMachineId: defaultMachineId)
    }

    nonisolated private static func decodeRemoteSessionsDict(_ dict: [String: Any], defaultMachineId: String) -> DecodedRemoteSessionsReply? {
        guard let rawSessions = dict["sessions"] as? [[String: Any]] else { return nil }
        let errorText = dict["error"] as? String
        let timeline = dict["timeline"] as? [String]
        let failedProviders = Set(
            (dict["failedProviders"] as? [Any])?
                .compactMap { $0 as? String }
                .filter { !$0.isEmpty } ?? []
        )
        let parsed = remoteSessions(from: rawSessions, defaultMachineId: defaultMachineId)
        return DecodedRemoteSessionsReply(
            sessions: parsed,
            errorText: errorText,
            timeline: timeline,
            failedProviders: failedProviders
        )
    }

    /// Result of searching one Mac's `HostChatSearch` SQLite FTS5 index.
    public struct RemoteSearchResult {
        public let sessions: [RemoteSessionInfo]
        /// Best matched transcript snippet per session id (present for full-text hits).
        public let snippetsById: [String: String]
        /// Session ids that are currently archived on this Mac.
        public let archivedIds: Set<String>
        public let error: String?
    }

    /// Search a Mac host's incremental SQLite index across titles, repos,
    /// branches, and (when `includeMessages` is true) full message text, or run
    /// a fast metadata-only lookup by `projectName` or `ids`.
    public func searchRemoteSessions(
        machineId: String,
        query: String? = nil,
        projectName: String? = nil,
        ids: [String]? = nil,
        includeArchived: Bool = false,
        includeMessages: Bool = false,
        limit: Int = 50
    ) async -> RemoteSearchResult {
        var opts: [String: Any] = [
            "includeArchived": includeArchived,
            "includeMessages": includeMessages,
            "limit": limit,
        ]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            opts["query"] = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let projectName, !projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            opts["projectName"] = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ids, !ids.isEmpty {
            opts["ids"] = Array(ids.prefix(200))
        }
        let reply = await callPage("__ripulSearchRemoteSessions", [machineId, opts],
                                   .ifMissing("{ sessions: [], error: 'not ready' }"), log: .none)
        if let failure = reply.failure() {
            return RemoteSearchResult(sessions: [], snippetsById: [:], archivedIds: [], error: failure)
        }
        guard let dict = reply.dictionary, let rawSessions = dict["sessions"] as? [[String: Any]] else {
            return RemoteSearchResult(sessions: [], snippetsById: [:], archivedIds: [], error: "unexpected reply")
        }
        if let error = dict["error"] as? String, !error.isEmpty {
            return RemoteSearchResult(sessions: [], snippetsById: [:], archivedIds: [], error: error)
        }
        var snippetsById: [String: String] = [:]
        if let rawSnippets = dict["snippetsById"] as? [String: Any] {
            for (sessionId, value) in rawSnippets {
                if let list = value as? [[String: Any]],
                   let first = list.first,
                   let text = first["text"] as? String, !text.isEmpty {
                    snippetsById[sessionId] = text
                }
            }
        }
        let archivedIds = Set((dict["archivedIds"] as? [Any])?.compactMap { $0 as? String } ?? [])
        return RemoteSearchResult(
            sessions: Self.remoteSessions(from: rawSessions, defaultMachineId: machineId),
            snippetsById: snippetsById,
            archivedIds: archivedIds,
            error: nil
        )
    }

    /// Result of querying the cross-Mac Cloudflare D1 chat catalog (`/v1/chat-catalog`).
    public struct CatalogQueryResult {
        public let sessions: [RemoteSessionInfo]
        public let archivedIds: Set<String>
        public let next: Date?
        public let error: String?
    }

    /// Query the cross-Mac D1 chat catalog (works even when a Mac is asleep or offline).
    public func queryChatCatalog(
        query: String? = nil,
        project: String? = nil,
        tag: String? = nil,
        ids: [String]? = nil,
        machineId: String? = nil,
        includeArchived: Bool = false,
        before: Date? = nil,
        limit: Int = 50
    ) async -> CatalogQueryResult {
        var params: [String: Any] = ["limit": limit]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            params["q"] = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let project, !project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            params["project"] = project.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let tag, !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            params["tag"] = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ids, !ids.isEmpty {
            params["ids"] = Array(ids.prefix(200))
        }
        if let machineId, !machineId.isEmpty {
            params["machineId"] = machineId
        }
        if includeArchived {
            params["includeArchived"] = true
        }
        if let before {
            params["before"] = (before.timeIntervalSince1970 * 1000).rounded(.down)
        }
        let reply = await callPage("__ripulQueryChatCatalog", [params],
                                   .ifMissing("{ sessions: [], next: null, error: 'not ready' }"), log: .none)
        if let failure = reply.failure() {
            return CatalogQueryResult(sessions: [], archivedIds: [], next: nil, error: failure)
        }
        guard let dict = reply.dictionary, let rawSessions = dict["sessions"] as? [[String: Any]] else {
            return CatalogQueryResult(sessions: [], archivedIds: [], next: nil, error: "unexpected reply")
        }
        if let error = dict["error"] as? String, !error.isEmpty {
            return CatalogQueryResult(sessions: [], archivedIds: [], next: nil, error: error)
        }
        var archivedIds: Set<String> = []
        for item in rawSessions {
            if item["archived"] as? Bool == true, let id = item["id"] as? String {
                archivedIds.insert(id)
            }
        }
        let next = (dict["next"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return CatalogQueryResult(
            sessions: Self.remoteSessions(from: rawSessions, defaultMachineId: nil),
            archivedIds: archivedIds,
            next: next,
            error: nil
        )
    }

    /// A page of a machine's chats last active before some time, newest first.
    public struct OlderSessionsPage {
        public let sessions: [RemoteSessionInfo]
        /// Where the next page starts; nil when the machine has nothing older.
        public let next: Date?
        /// Why there is no page: the machine could not be asked, or its host
        /// cannot list older chats yet. Nil when the page came back.
        public let error: String?
    }

    /// A page of a machine's chats older than `before`: the chats past the
    /// newest ones its ordinary list carries. Nothing is pinned into it.
    public func listOlderRemoteSessions(machineId: String, before: Date, limit: Int) async -> OlderSessionsPage {
        let beforeMs = (before.timeIntervalSince1970 * 1000).rounded(.down)
        let reply = await callPage("__ripulListOlderRemoteSessions", [machineId, beforeMs, limit],
                                   .ifMissing("{ sessions: [], next: null, error: 'not ready' }"))
        if let failure = reply.failure() { return OlderSessionsPage(sessions: [], next: nil, error: failure) }
        guard let dict = reply.dictionary, let rawSessions = dict["sessions"] as? [[String: Any]] else {
            return OlderSessionsPage(sessions: [], next: nil, error: "unexpected reply")
        }
        if let error = dict["error"] as? String, !error.isEmpty {
            handleConsoleLog("LOG: [AgentBridge] listOlderRemoteSessions(\(machineId)) error: \(error)")
            return OlderSessionsPage(sessions: [], next: nil, error: error)
        }
        let next = (dict["next"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return OlderSessionsPage(sessions: Self.remoteSessions(from: rawSessions, defaultMachineId: machineId), next: next, error: nil)
    }

    nonisolated private static func remoteSessions(from rawSessions: [[String: Any]], defaultMachineId: String?) -> [RemoteSessionInfo] {
        rawSessions.compactMap { item -> RemoteSessionInfo? in
            guard let id = item["id"] as? String,
                  let sourceChatId = item["sourceChatId"] as? String,
                  let displayName = item["displayName"] as? String,
                  let createdAt = item["createdAt"] as? Double else {
                return nil
            }
            let isRunning = item["isRunning"] as? Bool ?? false
            let lastModifiedMs = item["lastModified"] as? Double
            let rawModel = (item["model"] as? String) ?? (item["modelOverride"] as? String)
            let inferredProvider = rawModel.flatMap { ProviderConstants.byModelId($0) }
            let rawProvider = (item["provider"] as? String) ?? (item["modelType"] as? String) ?? inferredProvider?.providerKey
            let rawProviderLabel = (item["providerLabel"] as? String) ?? inferredProvider?.label
            let itemMachineId = (item["machineId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? defaultMachineId
            return RemoteSessionInfo(
                id: id,
                sourceChatId: sourceChatId,
                displayName: displayName,
                createdAt: Date(timeIntervalSince1970: createdAt / 1000),
                lastModified: lastModifiedMs.map { Date(timeIntervalSince1970: $0 / 1000) },
                isRunning: isRunning,
                projectName: item["projectName"] as? String,
                cwd: item["cwd"] as? String,
                gitBranch: item["gitBranch"] as? String,
                messageCount: item["messageCount"] as? Int,
                provider: rawProvider,
                providerLabel: rawProviderLabel,
                model: rawModel,
                hostChatId: item["hostChatId"] as? String,
                machineId: itemMachineId,
                teamVisibility: item["teamVisibility"] as? String,
                creatorUserId: item["creatorUserId"] as? String,
                startedBy: SessionStartedBy(wire: item["startedBy"]),
                customTitle: item["customTitle"] as? String,
                customTitleRenamedAt: item["customTitleRenamedAt"] as? Double,
                aiTitle: item["aiTitle"] as? String,
                activeSimulator: SessionActiveSimulator(wire: item["activeSimulator"])
            )
        }
    }

    /// Fetch Claude Code CLI account info from a remote machine via the relay bridge.
    public func fetchCliAccount(machineId: String) async -> CliAccountInfo? {
        let reply = await callPage("__ripulGetRemoteCliAccount", [machineId], .ifMissing("{ account: null, error: 'not ready' }"))
        if reply.isDetached { NSLog("[AgentBridge] fetchCliAccount: webView is nil") }
        guard reply.failure() == nil else { return nil }
        guard let dict = reply.dictionary else {
            NSLog("[AgentBridge] fetchCliAccount: unexpected result type: %@", String(describing: reply.value))
            return nil
        }
        return CliAccountInfo.from(dict: dict)
    }
}
