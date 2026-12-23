#if DEBUG
import Foundation
import CryptoKit

/// Local, versioned wire input; never uploaded by the rig. The hash covers both
/// the initial history and timed updates, so quiet/replay runs name one dataset.
struct NativeChatScrollRigInput {
    enum Invalid: Error { case format, emptyHistory, event, remoteMedia, incompleteCapture }
    let chatId: String
    let messages: [[String: Any]]
    let events: [(at: Double, wire: [String: Any])]

    init(data: Data) throws {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any], // main-thread-ok: debug input validation before rig warm-up
              value["schema"] as? Int == 1, let chat = value["chatId"] as? String, !chat.isEmpty,
              let rows = value["messages"] as? [[String: Any]],
              let updates = value["events"] as? [[String: Any]] else { throw Invalid.format }
        guard !rows.isEmpty else { throw Invalid.emptyHistory }
        guard value["captureTruncated"] as? Bool != true else { throw Invalid.incompleteCapture }
        var decoded: [(Double, [String: Any])] = []
        var previous = 0.0
        for update in updates {
            guard let at = update["at"] as? Double, at.isFinite, at >= previous, at <= 120,
                  let wire = update["wire"] as? [String: Any],
                  let kind = wire["kind"] as? String,
                  ["add", "update", "patch", "backfill"].contains(kind),
                  (wire["chatId"] as? String ?? chat) == chat,
                  (["patch", "backfill"].contains(kind)
                      ? wire["messages"] is [[String: Any]] : wire["message"] is [String: Any])
            else { throw Invalid.event }
            decoded.append((at, wire)); previous = at
        }
        // This first rig measures local text/code/tool rows. Refuse a dataset
        // needing remote assets instead of quietly measuring network fetches.
        func check(_ value: Any) throws {
            if let object = value as? [String: Any] {
                for (key, child) in object {
                    if ["imageAttachments", "videoAttachments"].contains(key),
                       let array = child as? [Any], !array.isEmpty { throw Invalid.remoteMedia }
                    if ["avatarUrl", "artefactRef"].contains(key), !(child is NSNull),
                       String(describing: child) != "" { throw Invalid.remoteMedia }
                    if key == "content", let text = child as? String,
                       text.range(of: #"!\[[^\]]*\]\(https?://"#, options: .regularExpression) != nil {
                        throw Invalid.remoteMedia
                    }
                    try check(child)
                }
            } else if let array = value as? [Any] { for child in array { try check(child) } }
        }
        try check(rows); try check(updates)
        chatId = chat; messages = rows; events = decoded
    }

    var data: Data {
        try! JSONSerialization.data(withJSONObject: ["schema": 1, "chatId": chatId, "messages": messages, // main-thread-ok: canonical input export, before measurement
            "events": events.map { ["at": $0.at, "wire": $0.wire] as [String: Any] }], options: [.sortedKeys])
    }
    var fingerprint: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    @MainActor
    static func fixture(_ name: String = "tools", copies: Int = 12) throws -> Self {
        let chat = "scroll-rig"
        let rows = NativeChatFixture.messages(name, chatId: chat, repeat: copies)
        let updates = (0..<24).map { index -> [String: Any] in
            let message: [String: Any] = ["messageId": "rig-live", "chatId": chat,
                "role": "assistant", "status": index == 23 ? "complete" : "streaming",
                "timestamp": 1_799_000_000_000.0,
                "content": (0...index).map { "Replay sentence \($0): identical content and cadence in each run." }.joined(separator: " ")]
            return ["at": 2.0 + Double(index) * 0.5,
                    "wire": ["kind": "patch", "chatId": chat, "messages": [message]]]
        }
        return try Self(data: JSONSerialization.data(withJSONObject: // main-thread-ok: opt-in deterministic rig input built once before warm-up
            ["schema": 1, "chatId": chat, "messages": rows, "events": updates]))
    }

    @MainActor
    static func apply(_ wire: [String: Any], to store: NativeChatMessageStore, chatId: String) {
        switch wire["kind"] as? String {
        case "backfill":
            store.applyBackfill(wire["messages"] as? [[String: Any]] ?? [],
                                truncatedCount: (wire["truncatedCount"] as? NSNumber)?.intValue ?? 0,
                                chatId: chatId,
                                historyWindowStart: (wire["historyWindowStart"] as? NSNumber)?.doubleValue)
        case "patch":
            store.applyPatch(wire["messages"] as? [[String: Any]] ?? [],
                             removedIds: wire["removedIds"] as? [String] ?? [],
                             truncatedCount: (wire["truncatedCount"] as? NSNumber)?.intValue ?? store.truncatedCount,
                             chatId: chatId,
                             historyWindowStart: (wire["historyWindowStart"] as? NSNumber)?.doubleValue)
        case "update": store.applyUpdate(wire["message"] as? [String: Any] ?? [:])
        case "add": store.applyAdd(wire["message"] as? [String: Any] ?? [:])
        default: break
        }
    }
}

/// Opt-in wire capture. Kept in memory during capture, serialized only when
/// stopped, and exported into this app's Documents/ChatScrollRig directory.
@MainActor
public enum NativeChatScrollRigCapture {
    private static var waitingForBackfill = false
    private static var history: [String: Any]?
    private static var events: [[String: Any]] = []
    private static var began = 0.0
    private static var enabled = false
    private static var truncated = false
    public static func start() {
        waitingForBackfill = true; history = nil; events = []; enabled = true; truncated = false
        PerfJournal.append("[SCROLLRIG] capture armed; reopen the chat to capture its backfill")
    }
    static func record(_ wire: [String: Any]) {
        guard enabled, let kind = wire["kind"] as? String else { return }
        if waitingForBackfill {
            guard kind == "backfill", let rows = wire["messages"] as? [[String: Any]], !rows.isEmpty,
                  let chat = wire["chatId"] as? String else { return }
            history = ["schema": 1, "chatId": chat, "messages": rows]
            waitingForBackfill = false; began = ProcessInfo.processInfo.systemUptime
        } else if let chat = history?["chatId"] as? String,
                  (wire["chatId"] as? String ?? (wire["message"] as? [String: Any])?["chatId"] as? String) == chat,
                  ["add", "update", "patch", "backfill"].contains(kind) {
            let at = ProcessInfo.processInfo.systemUptime - began
            guard at <= 120, events.count < 2_000 else { enabled = false; truncated = true; return }
            events.append(["at": at, "wire": wire])
        }
    }
    public static func finish() {
        enabled = false
        guard var value = history else { PerfJournal.append("[SCROLLRIG] capture failed: no backfill"); return }
        value["events"] = events
        value["captureTruncated"] = truncated
        // main-thread-ok: explicit debug export after capture, never during a scored sweep.
        do {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) // main-thread-ok: explicit capture export, never scored
            let input = try NativeChatScrollRigInput(data: data)
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] // main-thread-ok: explicit debug capture export
                .appendingPathComponent("ChatScrollRig", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) // main-thread-ok: explicit debug capture export
            try data.write(to: dir.appendingPathComponent("captured.json"), options: .atomic) // main-thread-ok: explicit debug capture export
            PerfJournal.append("[SCROLLRIG] captured sha256=\(input.fingerprint) messages=\(input.messages.count) events=\(input.events.count)")
        } catch { PerfJournal.append("[SCROLLRIG] capture export failed: \(error)") }
        history = nil; events = []
    }
}
#endif
