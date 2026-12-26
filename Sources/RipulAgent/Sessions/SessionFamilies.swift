import Foundation
import SwiftUI

/// Chats kept under another chat: the ones an agent started, under the chat
/// that started them, and the ones a person put there by hand.
///
/// A person's own choice comes first. It can put any chat under any other (a
/// chat used as a container for a piece of work), and it can take a started
/// chat out from under its starter.
///
/// The list is otherwise one row a chat, most recent first, so an agent and
/// the agents it started drifted apart as each did its own work, and a started
/// chat had to say where it came from in its title. A family moves as one: it
/// sits where its most recently active member would, the starter first and the
/// chats it started indented beneath it.
package struct SessionFamilies: Equatable {
    /// A control drawn after a row: the family it ends has more started chats
    /// than are shown, or is showing all of them and can be folded again.
    struct Fold: Equatable, Hashable {
        /// The chat at the head of the family, whose started chats these are.
        let parentId: String
        /// How many started chats the fold holds.
        let count: Int
        let isOpen: Bool
    }

    /// What the chat at the head of a family shows about the chats under it.
    struct Head: Equatable {
        /// Every chat under it, however deep.
        let started: Int
        /// The person has put its started chats away.
        let isClosed: Bool
        /// Closed, with a chat under it that is working or asking.
        let needsLooking: Bool
        /// Closed: the chats under it, in family order. Their rows are not
        /// there, so the head's row says for them what theirs would: that one
        /// is mid-turn, and when one of them was last active.
        let putAway: [UnifiedSession]
    }

    /// Reference-counted backing storage so capturing `SessionFamilies` across
    /// `GlassRichList`'s closures retains one pointer instead of ten collections,
    /// and releasing the last reference on main hands the bulk deallocation of
    /// hundreds of `UnifiedSession` structs to a background utility queue.
    private final class Collections: @unchecked Sendable {
        let all: [UnifiedSession]
        let visible: [UnifiedSession]
        let depth: [String: Int]
        let folds: [String: Fold]
        let foldsByParentId: [String: Fold]
        let heads: [String: Head]
        let under: [String: [UnifiedSession]]
        let above: [String: UnifiedSession]
        let sharesFolder: Set<String>
        let sharesBranch: Set<String>
        let groupSlices: [String: GlassRowGroupSlice]

        init(all: [UnifiedSession], visible: [UnifiedSession], depth: [String: Int],
             folds: [String: Fold], foldsByParentId: [String: Fold], heads: [String: Head],
             under: [String: [UnifiedSession]], above: [String: UnifiedSession],
             sharesFolder: Set<String>, sharesBranch: Set<String>,
             groupSlices: [String: GlassRowGroupSlice]) {
            self.all = all
            self.visible = visible
            self.depth = depth
            self.folds = folds
            self.foldsByParentId = foldsByParentId
            self.heads = heads
            self.under = under
            self.above = above
            self.sharesFolder = sharesFolder
            self.sharesBranch = sharesBranch
            self.groupSlices = groupSlices
        }
    }

    private final class Storage: @unchecked Sendable {
        private static let deallocQueue = DispatchQueue(label: "io.ripul.sessionFamilies.dealloc", qos: .utility)
        private static let empty = Collections(
            all: [], visible: [], depth: [:], folds: [:], foldsByParentId: [:],
            heads: [:], under: [:], above: [:], sharesFolder: [], sharesBranch: [], groupSlices: [:]
        )
        private var box: Collections?
        let contents: Int

        var collections: Collections { box ?? Self.empty }

        init(box: Collections, contents: Int) {
            self.box = box
            self.contents = contents
        }

        deinit {
            guard pthread_main_np() != 0, let detached = box else { return }
            box = nil
            Self.deallocQueue.async {
                withExtendedLifetime(detached) {}
            }
        }
    }

    private let storage: Storage

    /// Every row in family order, including those folded away.
    var all: [UnifiedSession] { storage.collections.all }
    /// The rows to draw.
    var visible: [UnifiedSession] { storage.collections.visible }
    /// How far a row is indented: 1 for a started chat, 2 for a chat that one
    /// started. A row by itself, or at the head of a family, has no entry.
    var depth: [String: Int] { storage.collections.depth }
    /// By the id of the row each control follows.
    var folds: [String: Fold] { storage.collections.folds }
    /// By the id of each chat that has started others.
    var heads: [String: Head] { storage.collections.heads }
    /// By the id of each chat that has started others, at any depth: every
    /// chat under it, in family order. What goes with it when it is archived.
    var under: [String: [UnifiedSession]] { storage.collections.under }
    /// By the id of each chat that sits under another: that chat.
    var above: [String: UnifiedSession] { storage.collections.above }
    /// Started chats in the same folder as the chat they sit under. The row
    /// above already names it, so only a chat working somewhere else says where.
    var sharesFolder: Set<String> { storage.collections.sharesFolder }
    /// Of those, the ones on the same branch too. A branch is only the same
    /// branch in the same folder: `main` in another repository is not.
    var sharesBranch: Set<String> { storage.collections.sharesBranch }
    /// Where each visible row sits in an expanded family card: `.top` for the
    /// head, `.middle` for intermediate children, `.bottom` for the last shown
    /// child. A standalone chat or a closed family head has no entry.
    var groupSlices: [String: GlassRowGroupSlice] { storage.collections.groupSlices }

    init(all: [UnifiedSession], visible: [UnifiedSession], depth: [String: Int], folds: [String: Fold],
         heads: [String: Head], under: [String: [UnifiedSession]], above: [String: UnifiedSession],
         sharesFolder: Set<String>, sharesBranch: Set<String>, groupSlices: [String: GlassRowGroupSlice]) {
        var foldsByParentId: [String: Fold] = [:]
        if !folds.isEmpty {
            foldsByParentId.reserveCapacity(folds.count)
            for fold in folds.values {
                foldsByParentId[fold.parentId] = fold
            }
        }
        // The chats' own fields once, from `all`, which holds every chat the
        // rest names; the rest by the chats' ids without allocating temporary
        // arrays or dictionaries.
        var hasher = Hasher()
        hasher.combine(all.count)
        for session in all { session.hashDisplayedFields(into: &hasher) }
        hasher.combine(visible.count)
        for session in visible { hasher.combine(session.id) }
        hasher.combine(depth)
        hasher.combine(folds)

        var headsHash = 0
        for (key, head) in heads {
            var entry = Hasher()
            entry.combine(key)
            entry.combine(head.started)
            entry.combine(head.isClosed)
            entry.combine(head.needsLooking)
            entry.combine(head.putAway.count)
            for item in head.putAway { entry.combine(item.id) }
            headsHash ^= entry.finalize()
        }
        hasher.combine(heads.count)
        hasher.combine(headsHash)

        var underHash = 0
        for (key, list) in under {
            var entry = Hasher()
            entry.combine(key)
            entry.combine(list.count)
            for item in list { entry.combine(item.id) }
            underHash ^= entry.finalize()
        }
        hasher.combine(under.count)
        hasher.combine(underHash)

        var aboveHash = 0
        for (key, item) in above {
            var entry = Hasher()
            entry.combine(key)
            entry.combine(item.id)
            aboveHash ^= entry.finalize()
        }
        hasher.combine(above.count)
        hasher.combine(aboveHash)

        hasher.combine(sharesFolder)
        hasher.combine(sharesBranch)
        hasher.combine(groupSlices)
        let box = Collections(
            all: all, visible: visible, depth: depth, folds: folds,
            foldsByParentId: foldsByParentId, heads: heads, under: under,
            above: above, sharesFolder: sharesFolder, sharesBranch: sharesBranch,
            groupSlices: groupSlices
        )
        storage = Storage(box: box, contents: hasher.finalize())
    }

    /// Two arrangements are equal when everything in them hashes the same.
    ///
    /// SwiftUI compares the families a list's row closure holds once a row on
    /// every update of the list. Compared field by field (every chat, several
    /// times over) that was 29% of the main thread while a family opened and
    /// closed with 165 rows (23 October 2026), and paid again on every tool
    /// event that redrew the list. Hashed once, it is one comparison.
    package static func == (lhs: SessionFamilies, rhs: SessionFamilies) -> Bool {
        lhs.storage === rhs.storage || lhs.storage.contents == rhs.storage.contents
    }

    /// Quiet started chats shown under a parent before the rest fold away. One
    /// that is working, or has stopped to ask something, is always shown.
    static let quietShown = 3
    static let deepest = 2

    /// Resolve each session's immediate parent index within `sessions`, honoring
    /// explicit `placedUnder` choices first and falling back to `startedBy`,
    /// breaking any cycles. Shared by `arrange` and descendant-preserving filters.
    private static func resolveParents(
        in sessions: [UnifiedSession],
        placedUnder: (UnifiedSession) -> String?
    ) -> [Int?] {
        // Who is under whom. Only a list with a started or a placed chat pays for the index,
        // and only keys actually named as a parent are indexed (avoiding ~1,200 `[Int]` heap
        // array allocations across 350 chats when only a handful are parents).
        var parent = [Int?](repeating: nil, count: sessions.count)
        let chosen = sessions.map(placedUnder)
        var wantedKeys = Set<String>()
        for (index, session) in sessions.enumerated() {
            if let under = chosen[index] {
                if !under.isEmpty {
                    wantedKeys.insert(under)
                    wantedKeys.insert(UnifiedSession.canonicalKey(under))
                }
                continue
            }
            guard let starter = session.startedBy else { continue }
            if let row = starter.sessionId { wantedKeys.insert(row) }
            if let other = SessionFamilies.onAnotherMac(starter.agentId) {
                wantedKeys.insert(other.id)
            } else {
                wantedKeys.insert(starter.agentId)
            }
        }
        guard !wantedKeys.isEmpty else { return parent }

        // A chat moved between Macs leaves its id on both, so an id can name several rows.
        var rowsByKey: [String: [Int]] = [:]
        rowsByKey.reserveCapacity(wantedKeys.count)
        @inline(__always)
        func registerKey(_ key: String, index: Int) {
            guard wantedKeys.contains(key) else { return }
            if rowsByKey[key]?.last != index {
                rowsByKey[key, default: []].append(index)
            }
        }
        for (index, session) in sessions.enumerated() {
            registerKey(session.id, index: index)
            registerKey(session.metadataKey, index: index)
            for key in session.matchKeys {
                registerKey(key, index: index)
            }
        }
        for (index, session) in sessions.enumerated() {
            // The person's choice comes first, and is theirs across Macs:
            // a chat they named, or by itself. A chat they named that is
            // not in the list leaves this one by itself too.
            if let under = chosen[index] {
                guard !under.isEmpty else { continue }
                parent[index] = [under, UnifiedSession.canonicalKey(under)].lazy
                    .compactMap { rowsByKey[$0]?.first { $0 != index } }.first
                continue
            }
            guard let starter = session.startedBy else { continue }
            // An id means something on the Mac that issued it and nothing on
            // another: the starter is looked for on this chat's own Mac, or,
            // when another Mac's agent started it, on the Mac its id names.
            var wanted: [(key: String, machineId: String?)] = []
            if let row = starter.sessionId { wanted.append((row, session.machineId)) }
            if let other = SessionFamilies.onAnotherMac(starter.agentId) {
                wanted.append((other.id, other.machineId))
            } else {
                wanted.append((starter.agentId, session.machineId))
            }
            parent[index] = wanted.lazy.compactMap { want in
                rowsByKey[want.key]?.first { found in
                    guard found != index else { return false }
                    // A row with no Mac, or a chat with none, cannot be told apart by one.
                    guard let here = want.machineId, let there = sessions[found].machineId else { return true }
                    return here == there
                }
            }.first
        }
        // Two chats naming each other would each wait for the other to be placed.
        for index in sessions.indices {
            guard var above = parent[index] else { continue }
            var seen: Set<Int> = [index]
            while true {
                if !seen.insert(above).inserted { parent[index] = nil; break }
                guard let next = parent[above] else { break }
                above = next
            }
        }
        return parent
    }

    /// Keep every session in `sessions` matching `matches`, plus all descendants
    /// of any matching session (at any depth, using the same `placedUnder` and
    /// `startedBy` hierarchy that `arrange` builds). Preserves the input order.
    static func filterKeepingDescendants(
        in sessions: [UnifiedSession],
        placedUnder: (UnifiedSession) -> String? = { _ in nil },
        where matches: (UnifiedSession) -> Bool
    ) -> [UnifiedSession] {
        guard !sessions.isEmpty else { return [] }
        var kept = [Bool](repeating: false, count: sessions.count)
        var anyMatched = false
        for (index, session) in sessions.enumerated() where matches(session) {
            kept[index] = true
            anyMatched = true
        }
        guard anyMatched else { return [] }

        let parent = resolveParents(in: sessions, placedUnder: placedUnder)
        var children = [[Int]](repeating: [], count: sessions.count)
        for index in sessions.indices {
            if let above = parent[index] {
                children[above].append(index)
            }
        }

        var stack: [Int] = []
        for index in sessions.indices where kept[index] && !children[index].isEmpty {
            stack.append(index)
        }
        while let current = stack.popLast() {
            for child in children[current] where !kept[child] {
                kept[child] = true
                if !children[child].isEmpty {
                    stack.append(child)
                }
            }
        }

        var result: [UnifiedSession] = []
        result.reserveCapacity(sessions.count)
        for (index, session) in sessions.enumerated() where kept[index] {
            result.append(session)
        }
        return result
    }

    /// Splits a search query into lowercase non-empty terms for multi-word AND matching.
    static func searchQueryTerms(_ rawQuery: String) -> [String] {
        rawQuery.split(whereSeparator: \.isWhitespace)
            .map { String($0).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// Classifies how directly `session` matches whitespace-split lowercase `terms`:
    /// - `3`: every term appears in `title`
    /// - `2`: every term appears across `title`, `projectName`, `gitBranch`, with at least one in `title`
    /// - `1`: every term appears across `projectName` / `gitBranch` (none in `title`)
    /// - `0`: message-body match (`hasMessageHit == true`, only when "In messages" is enabled)
    /// - `nil`: no direct match
    static func searchMatchTier(
        for session: UnifiedSession,
        terms: [String],
        hasMessageHit: Bool = false
    ) -> Int? {
        guard !terms.isEmpty else { return nil }
        let titleLower = session.title.lowercased()
        let projectLower = session.projectName?.lowercased() ?? ""
        let branchLower = session.gitBranch?.lowercased() ?? ""
        var allInTitle = true
        var anyInTitle = false
        var allInMetadata = true
        for term in terms {
            if titleLower.contains(term) {
                anyInTitle = true
            } else {
                allInTitle = false
                if !projectLower.contains(term) && !branchLower.contains(term) {
                    allInMetadata = false
                    break
                }
            }
        }
        if allInMetadata {
            if allInTitle { return 3 }
            return anyInTitle ? 2 : 1
        }
        return hasMessageHit ? 0 : nil
    }

    /// - Parameters:
    ///   - open: Heads of families whose folds the person has opened.
    ///   - closed: Heads of families whose started chats the person has put away.
    ///   - folds: False ignores `closed` and `open` folding and shows every row flat.
    ///   - priority: Optional relevance tier (larger comes first; lifted across family members).
    ///     Used during search so title matches always rank above repo/branch and body hits.
    ///   - recency: A row's place in time; larger is more recent. Called once a row.
    ///   - mustShow: A started chat that may not be folded away. Called once a started chat.
    ///   - mustReveal: A started chat that must also auto-open a closed parent branch (e.g., a
    ///     child that directly matches a search query). Called once a started chat.
    ///   - placedUnder: Where the person has put a chat: the key of the chat it is under,
    ///     "" for by itself, nil when they have made no choice. Called once a row.
    ///   - maxConversations: When set, lifts and sorts all root conversations first, then
    ///     evaluates `mustShow`, places, and hashes only the first `maxConversations` heads.
    static func arrange(
        _ sessions: [UnifiedSession],
        open: Set<String> = [],
        closed: Set<String> = [],
        folds foldsFamilies: Bool = true,
        isPinned: (UnifiedSession) -> Bool = { _ in false },
        priority: (UnifiedSession) -> Int = { _ in 0 },
        recency: (UnifiedSession) -> Int,
        mustShow: (UnifiedSession) -> Bool = { _ in false },
        mustReveal: (UnifiedSession) -> Bool = { _ in false },
        heldOrder: [String]? = nil,
        placedUnder: (UnifiedSession) -> String? = { _ in nil },
        maxConversations: Int? = nil
    ) -> SessionFamilies {
        let pinned = sessions.map(isPinned)
        let ownPriority = sessions.map(priority)
        let ownRecency = sessions.map(recency)
        let parent = resolveParents(in: sessions, placedUnder: placedUnder)

        var children = [[Int]](repeating: [], count: sessions.count)
        var heads: [Int] = []
        for index in sessions.indices {
            if let above = parent[index] { children[above].append(index) } else { heads.append(index) }
        }

        // A family sits where its highest-priority / most recently active member would.
        var priorityOfFamily = ownPriority
        var recencyOfFamily = ownRecency
        var lastUsedOfFamily = sessions.map(\.lastUsed)
        func lift(_ index: Int) {
            for child in children[index] {
                lift(child)
                priorityOfFamily[index] = max(priorityOfFamily[index], priorityOfFamily[child])
                recencyOfFamily[index] = max(recencyOfFamily[index], recencyOfFamily[child])
                lastUsedOfFamily[index] = max(lastUsedOfFamily[index], lastUsedOfFamily[child])
            }
        }
        heads.forEach(lift)
        // Compare siblings only, so freezing order never separates a family.
        let heldRanks = Dictionary((heldOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        func heldComparison(_ a: Int, _ b: Int) -> Bool? {
            guard heldOrder != nil else { return nil }
            let ra = heldRanks[sessions[a].id] ?? Int.max
            let rb = heldRanks[sessions[b].id] ?? Int.max
            return ra == rb ? nil : ra < rb
        }
        heads.sort { a, b in
            if let held = heldComparison(a, b) { return held }
            if priorityOfFamily[a] != priorityOfFamily[b] { return priorityOfFamily[a] > priorityOfFamily[b] }
            if pinned[a] != pinned[b] { return pinned[a] }
            if recencyOfFamily[a] != recencyOfFamily[b] { return recencyOfFamily[a] > recencyOfFamily[b] }
            return lastUsedOfFamily[a] > lastUsedOfFamily[b]
        }

        let placedHeads = maxConversations.map { Array(heads.prefix(max(0, $0))) } ?? heads

        // A started chat stays in sight while it must be shown (or revealed), or a
        // chat under it must: folding it away would take that one with it. Any
        // descendant needing reveal also auto-opens a closed parent branch.
        // A pinned child (or one holding a pinned descendant) also stays out of
        // the "N more" fold without flagging a closed parent as needing attention.
        var staysShown = [Bool](repeating: false, count: sessions.count)
        var staysUnfolded = [Bool](repeating: false, count: sessions.count)
        var headRevealsChild = [Bool](repeating: false, count: sessions.count)
        @discardableResult
        func mark(_ index: Int) -> (stays: Bool, unfolded: Bool, reveals: Bool) {
            let revealHere = mustReveal(sessions[index])
            var stays = revealHere || mustShow(sessions[index])
            var unfolded = stays || pinned[index]
            var reveals = revealHere
            for child in children[index] {
                let sub = mark(child)
                if sub.stays { stays = true }
                if sub.unfolded { unfolded = true }
                if sub.reveals { reveals = true }
            }
            staysShown[index] = stays
            staysUnfolded[index] = unfolded
            return (stays, unfolded, reveals)
        }
        for head in placedHeads {
            for child in children[head] {
                if mark(child).reveals { headRevealsChild[head] = true }
            }
        }

        var all: [UnifiedSession] = []
        var visible: [UnifiedSession] = []
        var depth: [String: Int] = [:]
        var folds: [String: Fold] = [:]
        var headsById: [String: Head] = [:]
        var under: [String: [UnifiedSession]] = [:]
        var above: [String: UnifiedSession] = [:]
        var sharesFolder: Set<String> = []
        var sharesBranch: Set<String> = []
        var groupSlices: [String: GlassRowGroupSlice] = [:]
        let initialCapacity = maxConversations == nil ? sessions.count : min(sessions.count, placedHeads.count * 4)
        all.reserveCapacity(initialCapacity)
        visible.reserveCapacity(initialCapacity)

        /// Places a chat and everything under it. Returns how many chats are under it.
        @discardableResult
        func place(_ index: Int, level: Int, shown: Bool) -> Int {
            let session = sessions[index]
            all.append(session)
            let firstUnder = all.count
            let headVisibleIndex = visible.count
            if shown { visible.append(session) }
            if level > 0 { depth[session.id] = min(level, deepest) }

            let started = children[index].sorted { a, b in
                if let held = heldComparison(a, b) { return held }
                if priorityOfFamily[a] != priorityOfFamily[b] { return priorityOfFamily[a] > priorityOfFamily[b] }
                if pinned[a] != pinned[b] { return pinned[a] }
                return recencyOfFamily[a] != recencyOfFamily[b] ? recencyOfFamily[a] > recencyOfFamily[b] : lastUsedOfFamily[a] > lastUsedOfFamily[b]
            }
            guard !started.isEmpty else { return 0 }

            // Put away by the person, unless a directly matching child must be revealed.
            let isClosed = level == 0 && foldsFamilies
                && !headRevealsChild[index]
                && (closed.contains(session.id) || closed.contains(session.metadataKey))

            // Only the head of a family folds: one control a family, after its last row.
            var folded: Set<Int> = []
            var fold: Fold?
            if level == 0 && foldsFamilies && !isClosed {
                let quiet = started.filter { !staysUnfolded[$0] }
                let beyond = Array(quiet.dropFirst(quietShown))
                // A control costs a row: it has to hide at least two to earn it.
                if beyond.count >= 2 {
                    let isOpen = open.contains(session.id)
                    if !isOpen { folded = Set(beyond) }
                    fold = Fold(parentId: session.id, count: beyond.count, isOpen: isOpen)
                }
            }
            var count = 0
            for child in started {
                above[sessions[child].id] = session
                if sessions[child].projectName == session.projectName {
                    sharesFolder.insert(sessions[child].id)
                    if sessions[child].gitBranch == session.gitBranch { sharesBranch.insert(sessions[child].id) }
                }
                count += 1 + place(child, level: level + 1, shown: shown && !isClosed && !folded.contains(child))
            }
            // Everything placed since this chat is under it.
            let chatsUnder = Array(all[firstUnder...])
            under[session.id] = chatsUnder
            if let fold, shown, let last = visible.last { folds[last.id] = fold }
            if level == 0 {
                headsById[session.id] = Head(started: count, isClosed: isClosed,
                                             needsLooking: isClosed && started.contains { staysShown[$0] },
                                             putAway: isClosed ? chatsUnder : [])
                if shown, visible.count - headVisibleIndex >= 2 {
                    groupSlices[visible[headVisibleIndex].id] = .top
                    for middleIndex in (headVisibleIndex + 1)..<(visible.count - 1) {
                        groupSlices[visible[middleIndex].id] = .middle
                    }
                    groupSlices[visible[visible.count - 1].id] = .bottom
                }
            }
            return count
        }
        for head in placedHeads { place(head, level: 0, shown: true) }

        return SessionFamilies(all: all, visible: visible, depth: depth, folds: folds, heads: headsById, under: under,
                               above: above, sharesFolder: sharesFolder, sharesBranch: sharesBranch, groupSlices: groupSlices)
    }
}

extension SessionFamilies {
    /// Whether one chat may be put under another: not under itself, and not
    /// under a chat that is under it, which would make a ring of them.
    func canPlace(_ id: String, under target: String) -> Bool {
        id != target && !(under[id]?.contains { $0.id == target } ?? false)
    }

    /// Whether all of the carried chats may be put under `target`.
    func canPlace(_ ids: [String], under target: String) -> Bool {
        !ids.isEmpty && ids.allSatisfy { canPlace($0, under: target) }
    }

    /// What a session row carries when it is dragged. A prefix of our own, so
    /// text dragged in from elsewhere is not taken for a chat.
    static func dragPayload(for session: UnifiedSession) -> String { dragPrefix + session.id }

    /// What a set of selected session rows carries when one of them is dragged.
    static func dragPayload(for sessions: [UnifiedSession]) -> String {
        sessions.map { dragPrefix + $0.id }.joined(separator: "\n")
    }

    /// Every chat id a drag carries, in order, or empty for anything else.
    package static func draggedSessionIds(_ payload: String) -> [String] {
        var seen = Set<String>()
        var ids: [String] = []
        for line in payload.split(whereSeparator: \.isNewline) {
            guard line.hasPrefix(dragPrefix) else { return [] }
            let id = String(line.dropFirst(dragPrefix.count))
            guard !id.isEmpty else { return [] }
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }

    /// The id of the first chat a drag carries, or nil for anything else.
    static func draggedSessionId(_ payload: String) -> String? {
        draggedSessionIds(payload).first
    }

    private static let dragPrefix = "ripul-session:"
}

extension SessionListStore {
    /// Whether a chat is mid-turn, as far as this device can tell. One open
    /// here as a tab has a live phase. One that is not has only what its own
    /// Mac said when its list was last read, and a chat an agent has just
    /// started is nearly always one nobody has opened here.
    func isRunning(_ session: UnifiedSession, observed: Bool = true) -> Bool {
        guard let chatId = session.ripulSession?.sourceChatId else { return session.runningOnHost }
        return turnPhase(for: chatId, observed: observed) == .running
    }

    /// Mid-turn, or stopped to ask its person something: what a list must not fold out of sight.
    func isWorkingOrAsking(_ session: UnifiedSession) -> Bool {
        guard let chatId = session.ripulSession?.sourceChatId else { return session.runningOnHost }
        return isWorkingOrAsking(chatId)
    }

    /// Unobserved variant for `SessionFamilies.arrange`, paired with `workingOrAskingRevision`.
    func isWorkingOrAskingUnobserved(_ session: UnifiedSession) -> Bool {
        guard let chatId = session.ripulSession?.sourceChatId else { return session.runningOnHost }
        return isWorkingOrAskingUnobserved(chatId)
    }
}

extension SessionFamilies {
    /// An agent on another Mac, as the Mac that was told of it names it:
    /// `machine-608A…/cli_<uuid>` (the web app's `remoteAgents.ts`). Chat ids
    /// and machine ids hold no slash, so no id of the Mac itself has this form.
    static func onAnotherMac(_ id: String) -> (machineId: String, id: String)? {
        let prefix = "machine-"
        guard id.hasPrefix(prefix), let cut = id.firstIndex(of: "/") else { return nil }
        let machineId = id[..<cut], local = id[id.index(after: cut)...]
        guard machineId.count > prefix.count, !local.isEmpty else { return nil }
        return (String(machineId), String(local))
    }

    /// Resolve ancestor parent keys (up to 8 levels, cycle-safe) for `keys`,
    /// preferring explicit `placements` and falling back to `startedByByKey`.
    /// An explicit empty placement (`""`, placed by itself) stops the walk.
    ///
    /// Used when building host `?include=` lists and hydrating missing pinned
    /// chats so a pinned child's older parent stays loaded alongside it instead
    /// of leaving the child orphaned at the top level.
    static func ancestorKeys(
        for keys: [String],
        placements: [String: String],
        startedByByKey: [String: SessionStartedBy] = [:]
    ) -> [String] {
        guard !keys.isEmpty, !placements.isEmpty || !startedByByKey.isEmpty else { return [] }

        func lookupAliases(_ raw: String) -> [String] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            let canon = UnifiedSession.canonicalKey(trimmed)
            var out: [String] = [trimmed]
            if canon != trimmed { out.append(canon) }
            if let colon = canon.firstIndex(of: ":") {
                let suffix = String(canon[canon.index(after: colon)...])
                if !suffix.isEmpty, suffix != canon { out.append(suffix) }
            }
            let uuid = UnifiedSession.cliUuid(for: out.last ?? canon)
            if !out.contains(uuid) { out.append(uuid) }
            return out
        }

        var normalizedPlacements: [String: String] = [:]
        if !placements.isEmpty {
            normalizedPlacements.reserveCapacity(placements.count * 2)
            for (k, v) in placements {
                for alias in lookupAliases(k) where normalizedPlacements[alias] == nil {
                    normalizedPlacements[alias] = v
                }
            }
        }

        var normalizedStartedBy: [String: SessionStartedBy] = [:]
        if !startedByByKey.isEmpty {
            normalizedStartedBy.reserveCapacity(startedByByKey.count * 2)
            for (k, v) in startedByByKey {
                for alias in lookupAliases(k) where normalizedStartedBy[alias] == nil {
                    normalizedStartedBy[alias] = v
                }
            }
        }

        func nextParent(for key: String) -> String? {
            let aliases = lookupAliases(key)
            for alias in aliases {
                if let placed = normalizedPlacements[alias] {
                    // Explicit "" means "by itself": do not fall back to startedBy.
                    return placed.isEmpty ? nil : placed
                }
            }
            for alias in aliases {
                if let starter = normalizedStartedBy[alias] {
                    if let sessionId = starter.sessionId, !sessionId.isEmpty {
                        return sessionId
                    }
                    let agentId = onAnotherMac(starter.agentId)?.id ?? starter.agentId
                    if !agentId.isEmpty { return agentId }
                }
            }
            return nil
        }

        var emitted = Set<String>()
        var ancestors: [String] = []
        for start in keys {
            var visited = Set(lookupAliases(start))
            var current = start
            for _ in 0..<8 {
                guard let parent = nextParent(for: current) else { break }
                let parentAliases = lookupAliases(parent)
                guard !parentAliases.isEmpty, visited.isDisjoint(with: parentAliases) else { break }
                visited.formUnion(parentAliases)
                if emitted.isDisjoint(with: parentAliases) {
                    emitted.formUnion(parentAliases)
                    ancestors.append(parent)
                }
                current = parent
            }
        }
        return ancestors
    }

    /// The chats these ids name, and every chat the list puts under one of them,
    /// as deep as a chain goes (spawn_agent's eight levels): put there by the
    /// person, or, with no choice of theirs, started by it. What
    /// `RipulSessionsPresentation.only` drew until 25 November 2026, when it
    /// came to draw only the chats it names (a project's own).
    /// - Parameters:
    ///   - keys: every id a chat is known by (the list's attention keys).
    ///   - placedUnder: as `arrange` takes it: a key, "" for by itself, nil for no choice.
    static func named(_ ids: Set<String>, in sessions: [UnifiedSession],
                      keys: (UnifiedSession) -> [String],
                      placedUnder: (UnifiedSession) -> String? = { _ in nil }) -> [UnifiedSession] {
        let named = Set(ids.map(UnifiedSession.canonicalKey))
        guard !named.isEmpty else { return [] }
        var taken = Set<String>()
        var takenKeys = Set<String>()
        func take(_ session: UnifiedSession, _ sessionKeys: [String]) {
            taken.insert(session.id)
            takenKeys.insert(session.id)
            for key in sessionKeys { takenKeys.insert(UnifiedSession.canonicalKey(key)) }
        }
        var waiting: [(session: UnifiedSession, parents: [String])] = []
        for session in sessions {
            let sessionKeys = keys(session)
            if sessionKeys.contains(where: { named.contains(UnifiedSession.canonicalKey($0)) }) {
                take(session, sessionKeys)
                continue
            }
            var parents: [String] = []
            if let under = placedUnder(session) {
                if !under.isEmpty { parents.append(under) }
            } else if let starter = session.startedBy {
                if let row = starter.sessionId { parents.append(row) }
                parents.append(onAnotherMac(starter.agentId)?.id ?? starter.agentId)
            }
            if !parents.isEmpty { waiting.append((session, parents.map(UnifiedSession.canonicalKey))) }
        }
        for _ in 0..<8 where !waiting.isEmpty {
            let before = waiting.count
            waiting.removeAll { entry in
                guard entry.parents.contains(where: { takenKeys.contains($0) }) else { return false }
                take(entry.session, keys(entry.session))
                return true
            }
            if waiting.count == before { break }
        }
        return sessions.filter { taken.contains($0.id) }
    }
}

extension SessionFamilies {
    /// The start of the id of a family's fold control as a row of its own.
    static let foldRowPrefix = "family-fold:"

    /// The rows to draw, each family's fold control in a row of its own after
    /// the last chat it shows. In the chat's own row it moved from one chat to
    /// another as the fold opened and closed, and the chat's row changed height
    /// on the frame the rows round it began to move (22 October 2026). In a row
    /// of its own it moves down and up with the chats it opens and closes.
    ///
    /// The row is named for the family, not for the chat it follows, so it is
    /// the same row whichever chat that is.
    func rowsWithFolds(_ rows: [UnifiedSession]) -> [UnifiedSession] {
        let folds = storage.collections.folds
        guard !folds.isEmpty else { return rows }
        var result: [UnifiedSession] = []
        result.reserveCapacity(rows.count + folds.count)
        for row in rows {
            result.append(row)
            if let fold = folds[row.id] {
                result.append(Self.foldRow(of: fold, after: row))
            }
        }
        return result
    }

    /// The list's first `limit` conversations as rows, for a screen that shows a
    /// few of them (`RipulSessionsPresentation.recent`, Ripul's Home). A
    /// conversation is a chat by itself or the head of a family, and it brings
    /// what the list shows under it: its started chats while it is open, and its
    /// fold control. So opening one there makes room for the chats under it
    /// (Peter, 2 November 2026), and closing it gives the room back. `leaving`
    /// takes rows out first (invitations).
    func recentRows(conversations limit: Int, leaving left: (UnifiedSession) -> Bool = { _ in false }) -> [UnifiedSession] {
        var rows: [UnifiedSession] = []
        var conversations = 0
        let depth = storage.collections.depth
        for row in rowsWithFolds(visible) where !left(row) {
            if fold(ofRow: row.id) == nil && (depth[row.id] ?? 0) == 0 {
                if conversations == limit { break }
                conversations += 1
            } else if conversations == 0 {
                continue
            }
            rows.append(row)
        }
        return rows
    }

    /// The fold a row of `rowsWithFolds` is the control of, or nil for a chat.
    func fold(ofRow id: String) -> Fold? {
        let foldsByParentId = storage.collections.foldsByParentId
        guard !foldsByParentId.isEmpty, id.hasPrefix(Self.foldRowPrefix) else { return nil }
        let parentId = String(id.dropFirst(Self.foldRowPrefix.count))
        return foldsByParentId[parentId]
    }

    /// The fold a row of `rowsWithFolds` was made for, read from the row
    /// itself: a row on its way out, its family closed, still draws as the
    /// control it was.
    static func foldDrawn(by row: UnifiedSession) -> Fold? {
        guard row.id.hasPrefix(foldRowPrefix) else { return nil }
        return Fold(parentId: String(row.id.dropFirst(foldRowPrefix.count)), count: row.messageCount ?? 0,
                    isOpen: row.title == Self.openFoldTitle)
    }

    private static let openFoldTitle = "open"

    /// Where a row of `rowsWithFolds` sits in its family's border: the fold
    /// control closes the border, so the chat before it does not.
    func groupSlice(ofRow id: String) -> GlassRowGroupSlice? {
        if id.hasPrefix(Self.foldRowPrefix) { return fold(ofRow: id) == nil ? nil : .bottom }
        let slice = groupSlices[id]
        return slice == .bottom && folds[id] != nil ? .middle : slice
    }

    /// The chat a fold control follows, which draws no divider above it: the
    /// control reads as the end of that chat's family, not as another chat.
    func isJoinedToFold(_ id: String) -> Bool {
        folds[id] != nil
    }

    private static func foldRow(of fold: Fold, after row: UnifiedSession) -> UnifiedSession {
        UnifiedSession(
            id: foldRowPrefix + fold.parentId, title: fold.isOpen ? openFoldTitle : "",
            lastUsed: row.lastUsed, hasKnownActivity: false,
            gitBranch: nil, messageCount: fold.count, projectName: nil, provider: nil, providerLabel: nil,
            machineName: nil, matchKeys: [], cachedIsOpen: false, ripulSession: nil)
    }
}

/// The control at the end of a family that has more started chats than it
/// shows, in a row of its own.
struct SessionFamilyFoldButton: View {
    let fold: SessionFamilies.Fold
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(fold.isOpen ? "Show fewer" : "\(fold.count) more", systemImage: fold.isOpen ? "chevron.up" : "ellipsis")
                .font(.ripul(.caption, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
                // In line with the started chats above it.
                .padding(.leading, 6)
                .padding(.bottom, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fold.isOpen ? "Show fewer chats under it" : "Show \(fold.count) more chats under it")
        .uiKitIdentifier("GlassSessionsList.sessions.familyFold")
    }
}
