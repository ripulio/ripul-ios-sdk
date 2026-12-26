import Foundation

/// A queue-confined transport with no clocks, sockets, locks or scheduled work.
/// Pass monotonic seconds to every operation, send everything returned by poll,
/// and call poll no later than its absolute `wake` time. Callbacks may enqueue
/// pictures or messages; call poll after receiving a datagram or enqueueing work.
public final class LiveStreamDatagramLink {
    public struct Picture: Equatable {
        public let micros: UInt64
        public let follows: UInt64?
        public let refresh: Bool
        public let payload: Data
        public init(micros: UInt64, follows: UInt64?, refresh: Bool = false, payload: Data) {
            self.micros = micros; self.follows = follows; self.refresh = refresh; self.payload = payload
        }
    }

    public struct Statistics {
        public fileprivate(set) var smoothedRoundTrip: TimeInterval = 0.333
        public fileprivate(set) var minimumRoundTrip: TimeInterval = 0
        public fileprivate(set) var latestRoundTrip: TimeInterval = 0
        public fileprivate(set) var packetsSent: UInt64 = 0
        public fileprivate(set) var packetsLost: UInt64 = 0
        /// Taken for lost, and then acknowledged after all: they were only late.
        public fileprivate(set) var packetsMistaken: UInt64 = 0
        public fileprivate(set) var packetsRepaired: UInt64 = 0
        public fileprivate(set) var fractionLost: Double = 0
        /// The share of what goes out for pictures that is spare pieces (`LiveStreamDatagramSpares`).
        public fileprivate(set) var spareShare: Double = 0
        /// The viewer's end: pieces made from spares instead of being waited for.
        public fileprivate(set) var piecesMended: UInt64 = 0
        public fileprivate(set) var refreshesAsked: UInt64 = 0
        public fileprivate(set) var messagesWaiting: Int = 0
    }

    public var onPicture: ((Picture) -> Void)?
    public var onMessage: ((UInt8, Data) -> Void)?
    public var onNeedsRefresh: ((_ lastDelivered: UInt64?) -> Void)?
    public var onAcknowledgement: ((LiveStreamDatagramRate.Acknowledgement) -> Void)?
    public var pacingBitsPerSecond: Double = 20_000_000 {
        didSet { pacingBitsPerSecond = pacingBitsPerSecond.isFinite ? max(1, pacingBitsPerSecond) : 300_000 }
    }
    /// How fast it goes: `pacingBitsPerSecond`, or less where that much was thrown away on the way.
    var pace: Double { min(pacingBitsPerSecond, paced.limit) }
    /// What is sent on average, if that is known: a burst is paced for its own sake no slower than this.
    public var steadyBitsPerSecond: Double = 0
    public private(set) var lastHeard: TimeInterval?
    public private(set) var lastDelivered: UInt64?
    public private(set) var peerLastDelivered: UInt64?
    public private(set) var stats = Statistics()

    /// Payload bytes not sent even once, excluding protocol overhead and repairs.
    public var queuedBytes: Int {
        pictures.values.reduce(0) { $0 + max(0, $1.payload.count - $1.next * Self.pictureChunk) }
        + messages.values.reduce(0) { $0 + max(0, $1.payload.count - $1.next * Self.messageChunk) }
    }

    /// When the oldest packet that wants an answer and has had none went out. It is asked for again
    /// before long, so quiet long after this is an end that has gone.
    public var unansweredSince: TimeInterval? { flight.oldest?.packet.sent }

    /// Every message before this one has been handed to `onMessage`.
    public var nextMessageExpected: UInt64 { expectedMessage }

    /// Messages the other end hasn't said it has, oldest first: it may have them all the same.
    public var unacknowledgedMessages: [(identity: UInt64, kind: UInt8, payload: Data)] {
        messages.sorted { $0.key < $1.key }.map { ($0.key, $0.value.kind, $0.value.payload) }
    }

    private static let pictureChunk = 1000
    private static let messageChunk = 512
    private static let maximumPicture = 8 * 1024 * 1024
    private let seal: LiveStreamDatagramSeal
    private var pictures: [UInt64: Outgoing] = [:]
    private var messages: [UInt64: Outgoing] = [:]
    private var newestPicture: UInt64?
    private var nextMessage: UInt64 = 0
    private var receivingPictures: [UInt64: Incoming] = [:]
    private var receivingMessages: [UInt64: Incoming] = [:]
    private var expectedMessage: UInt64 = 0
    private var peerExpectedMessage: UInt64 = 0
    /// The last thousand or so: the source may go back to a picture from seconds ago.
    private var deliveredHistory: [UInt64] = []
    private static let longestHistory = 1024
    private var drainingPictures = false
    private var drainingMessages = false
    private var flight = LiveStreamDatagramFlight<Fragment>()
    private var forgotAt: TimeInterval = 0
    private var sentBytes: UInt64 = 0
    private var repairs: [Fragment] = []
    private var repairSet: Set<Fragment> = []
    private var ranges: [ClosedRange<UInt64>] = []
    private var largestArrival: TimeInterval = 0
    private var receivedBytes: UInt64 = 0
    private var acknowledgementDue: TimeInterval?
    private var lastAcknowledgement: TimeInterval = -.infinity
    private var largestAcknowledged: UInt64?
    private var roundTripVariation: TimeInterval = 0.333 / 2
    private var probeCount = 0
    /// How many later packets may be acknowledged before one counts as lost, and how much longer
    /// than a round trip it may take. RFC 9002 starts at three and an eighth; a link that delivers
    /// out of order makes both too few, and each mistake sends a piece twice and may ask for a
    /// whole picture, so they grow with each and shrink back after a while without one.
    private(set) var patience: UInt64 = 3
    private(set) var patientDelay = LiveStreamDatagramLink.leastPatientDelay
    private static let leastPatientDelay = 0.125
    private var mistakenAt: TimeInterval = 0
    private var lastElicitingSend: TimeInterval?
    private var lastSend: TimeInterval?
    private var lastPoll: TimeInterval?
    private var lastMessageRepeat: TimeInterval = -.infinity
    private var tokens: Double = 12_000
    private var paced = LiveStreamDatagramPace()
    private var refreshPending = false
    private var refreshReady: TimeInterval?
    /// What was lost, and what was answered, in the last second.
    private var lossEvents: [(time: TimeInterval, packet: UInt64)] = []
    private var answers: [(time: TimeInterval, count: Int)] = []
    private var answersInWindow = 0
    /// The loss spares are made for: up at once with what is seen, and down over ten seconds or so.
    private var expectedLoss = 0.0
    private var expectedLossAt: TimeInterval = 0
    /// Below this round trip a lost piece is back before anyone would notice, so none are spared.
    private static let quickRoundTrip: TimeInterval = 0.012

    private struct Fragment: Hashable { let kind: UInt8; let identity: UInt64; let index: Int }
    private final class Outgoing {
        let payload: Data
        let follows: UInt64?
        let refresh: Bool
        let kind: UInt8
        let count: Int
        var next = 0
        /// Spares each block of it is to have, made when its last piece has gone, and how many went.
        var sparesPerBlock = 0
        var spares: [Data] = []
        var nextSpare = 0
        var acknowledged: Set<Int> = []
        var lost: Set<Int> = []
        var fullySent: TimeInterval?
        init(payload: Data, follows: UInt64? = nil, refresh: Bool = false, kind: UInt8 = 0, chunk: Int) {
            self.payload = payload; self.follows = follows; self.refresh = refresh; self.kind = kind
            count = max(1, (payload.count + chunk - 1) / chunk)
        }
    }
    private final class Incoming {
        let total: Int
        let follows: UInt64?
        let refresh: Bool
        let kind: UInt8
        let count: Int
        var pieces: [Int: Data] = [:]
        /// By block, then row.
        var spares: [Int: [Int: Data]] = [:]
        var held = 0
        init(total: Int, follows: UInt64?, refresh: Bool, kind: UInt8, chunk: Int) {
            self.total = total; self.follows = follows; self.refresh = refresh; self.kind = kind
            count = max(1, (total + chunk - 1) / chunk)
        }
        var complete: Bool { pieces.count == count }
        /// Makes what a block still lacks once it has enough spares; how many pieces that was.
        func mend(block: Int, size: Int) -> Int {
            guard !complete, let spares = spares[block] else { return 0 }
            let blocks = LiveStreamDatagramSpares.blocks(pieces: count)
            guard let made = LiveStreamDatagramSpares.mend(pieces: pieces, spares: spares, block: block, blocks: blocks,
                                                           pieces: count, size: size), !made.isEmpty else { return 0 }
            for (index, piece) in made { pieces[index] = piece.prefix(min(size, total - index * size)) }
            held += made.values.reduce(0) { $0 + $1.count }
            return made.count
        }
        func payload() -> Data {
            var result = Data(capacity: total)
            for index in 0..<count { if let piece = pieces[index] { result.append(piece) } }
            return result
        }
    }
    private struct Acknowledgement {
        let largest: UInt64
        let held: TimeInterval
        let arrived: UInt64
        let bytes: UInt64
        let delivered: UInt64?
        let nextMessage: UInt64
        let ranges: [ClosedRange<UInt64>]
    }
    private enum Frame {
        case acknowledgement(Acknowledgement)
        case fragment(Fragment, total: Int, follows: UInt64?, refresh: Bool, kind: UInt8, data: Data)
        case ping
    }

    public init(key: Data, side: LiveStreamSeal.Side, initialRoundTrip: TimeInterval = 0.333) throws {
        seal = try LiveStreamDatagramSeal(key: key, side: side)
        let initial = initialRoundTrip.isFinite ? max(0.001, initialRoundTrip) : 0.333
        stats.smoothedRoundTrip = initial
        roundTripVariation = initial / 2
    }

    /// False means an invalid size, identity or dependency; nothing is queued.
    @discardableResult public func send(picture: Picture, now: TimeInterval) -> Bool {
        guard now.isFinite, picture.payload.count <= Self.maximumPicture,
              newestPicture.map({ picture.micros > $0 }) ?? true,
              peerLastDelivered.map({ picture.micros > $0 }) ?? true,
              picture.follows.map({ $0 < picture.micros }) ?? true else { return false }
        newestPicture = picture.micros
        if picture.follows == nil || picture.refresh {
            cancelPictures(olderThan: picture.micros)
            if refreshPending { refreshReady = nil }
        }
        let made = Outgoing(payload: picture.payload, follows: picture.follows,
            refresh: picture.refresh, chunk: Self.pictureChunk)
        expectLoss(now: now)
        if stats.smoothedRoundTrip > Self.quickRoundTrip {
            made.sparesPerBlock = LiveStreamDatagramSpares.count(pieces: made.count, loss: expectedLoss)
        }
        let spares = Double(made.sparesPerBlock * LiveStreamDatagramSpares.blocks(pieces: made.count))
        stats.spareShare = 0.9 * stats.spareShare + 0.1 * spares / (Double(made.count) + spares)
        pictures[picture.micros] = made
        return true
    }

    /// Messages have a bounded sending window; queued work is retained until
    /// acknowledged. False leaves responsibility with the caller (backpressure).
    @discardableResult public func send(message kind: UInt8, payload: Data, now: TimeInterval) -> Bool {
        guard now.isFinite, payload.count <= 65_536, nextMessage < UInt64.max,
              messages.count < 4096,
              messages.values.reduce(0, { $0 + $1.payload.count }) + payload.count <= 16 * 1024 * 1024 else { return false }
        messages[nextMessage] = Outgoing(payload: payload, kind: kind, chunk: Self.messageChunk)
        nextMessage += 1
        stats.messagesWaiting = messages.count
        return true
    }

    public func dropUnsent() {
        pictures = pictures.filter { $0.value.next > 0 }
    }

    public func cancelPictures(olderThan micros: UInt64) {
        pictures = pictures.filter { $0.key >= micros }
        discardUnwantedRepairs()
    }

    /// TCP delivery advances the same dependency history as UDP delivery.
    public func noteDelivered(micros: UInt64) {
        guard lastDelivered.map({ micros > $0 }) ?? true else { return }
        remember(micros)
        receivingPictures = receivingPictures.filter { $0.key > micros }
        acknowledgementDue = lastHeard ?? 0
        deliverPictures()
    }

    public func received(_ datagram: Data, now: TimeInterval) {
        guard now.isFinite, now >= 0, let opened = seal.open(datagram) else { return }
        lastHeard = now
        guard let frames = parse(opened.payload) else { return }
        receivedBytes &+= UInt64(datagram.count)
        let largest = ranges.first?.upperBound
        let reordered = largest.map { opened.number != $0 + 1 } ?? (opened.number != 0)
        if largest == nil || opened.number > largest! { largestArrival = now }
        insertRange(opened.number)
        var eliciting = false
        for frame in frames {
            switch frame {
            case .acknowledgement(let acknowledgement): acknowledge(acknowledgement, now: now)
            case .ping: eliciting = true
            case let .fragment(fragment, total, follows, refresh, kind, data):
                eliciting = true
                receive(fragment, total: total, follows: follows, refresh: refresh, kind: kind, data: data)
            }
        }
        if eliciting {
            let due = reordered ? now : min(now + 0.005, max(now, lastAcknowledgement + 0.005))
            acknowledgementDue = min(acknowledgementDue ?? due, due)
        }
        deliverPictures()
        deliverMessages()
    }

    public func poll(now: TimeInterval) -> (datagrams: [Data], wake: TimeInterval?) {
        guard now.isFinite, now >= 0 else { return ([], nil) }
        let elapsed = max(0, now - (lastPoll ?? now))
        lastPoll = now
        let pace = pace
        tokens = min(12_000, tokens + elapsed * pace / 8)
        updateLoss(now: now)
        detectLoss(now: now)
        requestRefreshIfNeeded(now: now)
        probeIfNeeded(now: now)
        var output: [Data] = []
        for _ in 0..<64 {
            var body = Data([1])
            var references: [Fragment] = []
            var repaired = false
            var eliciting = false
            let acknowledgement = acknowledgementDue.map { $0 <= now } ?? false
            if acknowledgement, !ranges.isEmpty { body.datagramFrame(1, acknowledgementBody(now: now)) }
            let canSend = tokens >= 1200
            if canSend {
                while let reference = repairs.first {
                    guard wanted(reference) else { repairs.removeFirst(); repairSet.remove(reference); continue }
                    if append(reference, to: &body) {
                        repairs.removeFirst(); repairSet.remove(reference)
                        references.append(reference); repaired = true
                    } else { break }
                }
                // New message pieces get a turn before video; spare room repeats
                // the oldest outstanding pieces to hide a lost input packet.
                if repairs.isEmpty, let reference = nextMessageFragment(), append(reference, to: &body) {
                    references.append(reference); advance(reference, now: now)
                }
                if repairs.isEmpty, let reference = nextPictureFragment(), append(reference, to: &body) {
                    references.append(reference); advance(reference, now: now)
                }
            }
            if acknowledgement || !references.isEmpty || (canSend && now - lastMessageRepeat >= 0.010) {
                for identity in activeMessageIdentities() {
                    guard let message = messages[identity] else { continue }
                    for index in 0..<message.next where !message.acknowledged.contains(index) {
                        let reference = Fragment(kind: 3, identity: identity, index: index)
                        if !references.contains(reference), append(reference, to: &body) { references.append(reference) }
                        if body.count > 1100 { break }
                    }
                    if body.count > 1100 { break }
                }
            }
            if !references.isEmpty { eliciting = true }
            if body.count == 1 && now - (lastSend ?? 0) >= 1 && canSend {
                body.datagramFrame(4, Data()); eliciting = true
            }
            guard body.count > 1 else { break }
            let number = seal.nextPacketNumber
            guard let datagram = try? seal.seal(body) else { break }
            if acknowledgement { acknowledgementDue = nil; lastAcknowledgement = now }
            if references.contains(where: { $0.kind == 3 }) { lastMessageRepeat = now }
            tokens = max(-1200, tokens - Double(datagram.count))
            lastSend = now
            stats.packetsSent += 1
            if repaired { stats.packetsRepaired += 1 }
            if eliciting { lastElicitingSend = now }
            sentBytes &+= UInt64(datagram.count)
            flight.sent(.init(number: number, bytes: datagram.count, sent: now, total: sentBytes),
                        fragments: references, wantsAnswer: eliciting)
            output.append(datagram)
        }
        // Late acknowledgements still retire repaired fragments, but ancient
        // packet records cannot accumulate through an arbitrarily long outage.
        if now - forgotAt > 0.1 {
            forgotAt = now
            flight.forget(before: now - 10, lostBefore: now - max(3, 4 * stats.smoothedRoundTrip))
        }
        var wake = (lastSend ?? now) + 1
        if let due = acknowledgementDue, !ranges.isEmpty { wake = min(wake, due) }
        if nextMessageFragment() != nil || nextPictureFragment() != nil || !repairs.isEmpty {
            wake = min(wake, now + max(0.000_001, (1200 - tokens) * 8 / pace))
        }
        if activeMessageIdentities().contains(where: { identity in
            guard let message = messages[identity] else { return false }
            return message.acknowledged.count < message.next
        }) {
            wake = min(wake, max(now + 0.000_001, lastMessageRepeat + 0.010, now + (1200 - tokens) * 8 / pace))
        }
        if let loss = lossDeadline { wake = min(wake, loss) }
        if let probe = probeDeadline { wake = min(wake, probe) }
        if !refreshPending {
            for picture in pictures.values {
                if let fullySent = picture.fullySent { wake = min(wake, fullySent + refreshAge) }
            }
        } else if let ready = refreshReady { wake = min(wake, ready) }
        return (output, max(now + 0.000_001, wake))
    }

    private func outgoing(_ fragment: Fragment) -> Outgoing? {
        fragment.kind == 3 ? messages[fragment.identity] : pictures[fragment.identity]
    }
    private func wanted(_ fragment: Fragment) -> Bool {
        // A lost spare has had its chance: by now what it stood in for is on its way again.
        guard fragment.kind != 5, let item = outgoing(fragment) else { return false }
        return !item.acknowledged.contains(fragment.index)
    }
    private func activeMessageIdentities() -> [UInt64] {
        messages.isEmpty ? [] : messages.keys.filter { $0 >= peerExpectedMessage && $0 - peerExpectedMessage < 128 }.sorted()
    }
    private func nextMessageFragment() -> Fragment? {
        for identity in activeMessageIdentities() {
            if let message = messages[identity], message.next < message.count { return Fragment(kind: 3, identity: identity, index: message.next) }
        }
        return nil
    }
    private func nextPictureFragment() -> Fragment? {
        for identity in pictures.keys.sorted() {
            guard let picture = pictures[identity] else { continue }
            if picture.next < picture.count { return Fragment(kind: 2, identity: identity, index: picture.next) }
            if picture.nextSpare < picture.spares.count {
                let blocks = LiveStreamDatagramSpares.blocks(pieces: picture.count)
                return Fragment(kind: 5, identity: identity, index: (picture.nextSpare % blocks) << 8 | picture.nextSpare / blocks)
            }
        }
        return nil
    }
    private func append(_ fragment: Fragment, to body: inout Data) -> Bool {
        guard let item = outgoing(fragment) else { return false }
        let chunk = fragment.kind == 3 ? Self.messageChunk : Self.pictureChunk
        let payload = fragment.kind == 5 ? item.spares[item.nextSpare] : item.payload.dropFirst(fragment.index * chunk).prefix(chunk)
        let overhead = fragment.kind == 3 ? 15 : 23
        guard body.count + 3 + overhead + payload.count <= 1176 else { return false }
        var value = Data()
        value.datagramAppend(fragment.identity)
        if fragment.kind != 3 {
            value.append((item.follows == nil ? 0 : 1) | (item.refresh ? 2 : 0))
            value.datagramAppend(item.follows ?? 0)
        } else { value.append(item.kind) }
        value.datagramAppend(UInt64(item.payload.count), bytes: 4)
        value.datagramAppend(UInt64(fragment.index), bytes: 2)
        value.append(payload)
        body.datagramFrame(fragment.kind, value)
        return true
    }
    private func advance(_ fragment: Fragment, now: TimeInterval) {
        guard let item = outgoing(fragment) else { return }
        if fragment.kind == 5 {
            item.nextSpare += 1
            return
        }
        item.next += 1
        if item.next == item.count {
            item.fullySent = now
            makeSpares(item)
            if fragment.kind == 2, refreshPending, item.refresh || item.follows == nil {
                refreshReady = now + max(0.100, 1.5 * stats.smoothedRoundTrip)
            }
        }
    }

    private func makeSpares(_ picture: Outgoing) {
        guard picture.sparesPerBlock > 0 else { return }
        let blocks = LiveStreamDatagramSpares.blocks(pieces: picture.count)
        let made = (0..<blocks).map {
            LiveStreamDatagramSpares.make(picture.payload, block: $0, blocks: blocks, pieces: picture.count,
                                          size: Self.pictureChunk, count: picture.sparesPerBlock)
        }
        // One of each block's in turn, so that packets lost in a row don't take one block's all.
        picture.spares = (0..<picture.sparesPerBlock).flatMap { row in made.map { $0[row] } }
    }
    private func expectLoss(now: TimeInterval) {
        let fading = expectedLoss * exp(-max(0, now - expectedLossAt) / 10)
        expectedLoss = max(fading, stats.fractionLost)
        expectedLossAt = now
    }

    private func parse(_ data: Data) -> [Frame]? {
        var reader = LiveStreamDatagramReader(data)
        guard reader.integer(1) == 1 else { return nil }
        var frames: [Frame] = []
        while reader.remaining > 0 {
            guard let type = reader.integer(1), let length = reader.integer(2), let value = reader.bytes(Int(length)) else { return nil }
            var fields = LiveStreamDatagramReader(value)
            switch type {
            case 1:
                guard let largest = fields.integer(8), largest < seal.nextPacketNumber,
                      let held = fields.integer(4), let arrived = fields.integer(8), let bytes = fields.integer(8),
                      let present = fields.integer(1), present <= 1, let delivered = fields.integer(8),
                      let nextMessage = fields.integer(8), nextMessage <= self.nextMessage,
                      let count = fields.integer(1), count > 0, count <= 32 else { return nil }
                var ranges: [ClosedRange<UInt64>] = []
                for _ in 0..<count {
                    guard let lower = fields.integer(8), let upper = fields.integer(8), lower <= upper,
                          upper <= largest, ranges.last.map({ upper < $0.lowerBound }) ?? (upper == largest) else { return nil }
                    ranges.append(lower...upper)
                }
                guard fields.remaining == 0 else { return nil }
                frames.append(.acknowledgement(.init(largest: largest, held: min(0.010, Double(held) / 1_000_000),
                    arrived: arrived, bytes: bytes, delivered: present == 1 ? delivered : nil, nextMessage: nextMessage, ranges: ranges)))
            case 2, 3, 5:
                let ofPicture = type != 3
                guard let identity = fields.integer(8), let flags = fields.integer(1) else { return nil }
                let dependency = ofPicture ? fields.integer(8) : nil
                if ofPicture && (dependency == nil || flags > 3) { return nil }
                let follows = ofPicture && flags & 1 == 1 ? dependency : nil
                guard follows.map({ $0 < identity }) ?? true,
                      let total = fields.integer(4), total <= (ofPicture ? Self.maximumPicture : 65_536),
                      let index = fields.integer(2) else { return nil }
                let chunk = ofPicture ? Self.pictureChunk : Self.messageChunk
                let count = max(1, (Int(total) + chunk - 1) / chunk)
                if type == 5 {
                    guard index >> 8 < LiveStreamDatagramSpares.blocks(pieces: count),
                          index & 255 < LiveStreamDatagramSpares.mostSpares, fields.remaining == chunk else { return nil }
                } else {
                    guard index < count, fields.remaining == min(chunk, Int(total) - Int(index) * chunk) else { return nil }
                }
                guard let payload = fields.bytes(fields.remaining) else { return nil }
                frames.append(.fragment(.init(kind: UInt8(type), identity: identity, index: Int(index)), total: Int(total),
                    follows: follows, refresh: ofPicture && flags & 2 == 2, kind: type == 3 ? UInt8(flags) : 0, data: payload))
            case 4: guard fields.remaining == 0 else { return nil }; frames.append(.ping)
            default: return nil
            }
        }
        return frames.isEmpty ? nil : frames
    }

    private func receive(_ fragment: Fragment, total: Int, follows: UInt64?, refresh: Bool, kind: UInt8, data: Data) {
        let isPicture = fragment.kind != 3
        if isPicture {
            if let lastDelivered, fragment.identity <= lastDelivered { return }
        } else {
            guard fragment.identity >= expectedMessage, fragment.identity - expectedMessage < 128 else { return }
        }
        let existing = isPicture ? receivingPictures[fragment.identity] : receivingMessages[fragment.identity]
        let item = existing ?? Incoming(total: total, follows: follows, refresh: refresh, kind: kind,
            chunk: isPicture ? Self.pictureChunk : Self.messageChunk)
        guard item.total == total, item.follows == follows, item.refresh == refresh, item.kind == kind else { return }
        let blocks = LiveStreamDatagramSpares.blocks(pieces: item.count)
        if fragment.kind == 5 {
            let block = fragment.index >> 8, row = fragment.index & 255
            if !item.complete, item.spares[block]?[row] == nil {
                item.spares[block, default: [:]][row] = data
                item.held += data.count
                stats.piecesMended += UInt64(item.mend(block: block, size: Self.pictureChunk))
            }
        } else if item.pieces[fragment.index] == nil {
            item.pieces[fragment.index] = data
            item.held += data.count
            if isPicture { stats.piecesMended += UInt64(item.mend(block: fragment.index % blocks, size: Self.pictureChunk)) }
        }
        if isPicture {
            receivingPictures[fragment.identity] = item
            var held = receivingPictures.values.reduce(0) { $0 + $1.held }
            while receivingPictures.count > 120 || held > 16 * 1024 * 1024 {
                guard let oldest = receivingPictures.keys.min(), let removed = receivingPictures.removeValue(forKey: oldest) else { break }
                held -= removed.held
            }
        } else { receivingMessages[fragment.identity] = item }
    }
    private func remember(_ identity: UInt64) {
        lastDelivered = identity
        deliveredHistory.append(identity)
        if deliveredHistory.count >= 2 * Self.longestHistory { deliveredHistory.removeFirst(Self.longestHistory) }
    }
    private func deliverPictures() {
        guard !drainingPictures else { return }
        drainingPictures = true
        defer { drainingPictures = false }
        while let identity = receivingPictures.keys.sorted().first(where: { identity in
            guard let picture = receivingPictures[identity], picture.complete else { return false }
            return picture.follows == nil || picture.follows == lastDelivered
                || (picture.refresh && picture.follows.map { deliveredHistory.contains($0) } == true)
        }), let picture = receivingPictures.removeValue(forKey: identity) {
            remember(identity)
            receivingPictures = receivingPictures.filter { $0.key > identity }
            onPicture?(Picture(micros: identity, follows: picture.follows, refresh: picture.refresh, payload: picture.payload()))
        }
    }
    private func deliverMessages() {
        guard !drainingMessages else { return }
        drainingMessages = true
        defer { drainingMessages = false }
        while let message = receivingMessages[expectedMessage], message.complete {
            receivingMessages.removeValue(forKey: expectedMessage)
            expectedMessage += 1
            onMessage?(message.kind, message.payload())
        }
    }

    private func insertRange(_ number: UInt64) {
        // The usual one: the next after the newest.
        if let newest = ranges.first, number == newest.upperBound + 1 {
            ranges[0] = newest.lowerBound...number
            return
        }
        var all = ranges + [number...number]
        all.sort { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<UInt64>] = []
        for range in all {
            if let last = merged.last, range.lowerBound <= last.upperBound + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        ranges = Array(merged.reversed().prefix(32))
    }
    private func acknowledgementBody(now: TimeInterval) -> Data {
        var body = Data()
        body.datagramAppend(ranges[0].upperBound)
        body.datagramAppend(UInt64(min(10_000, max(0, (now - largestArrival) * 1_000_000))), bytes: 4)
        body.datagramAppend(Self.micros(largestArrival))
        body.datagramAppend(receivedBytes)
        body.append(lastDelivered == nil ? 0 : 1)
        body.datagramAppend(lastDelivered ?? 0)
        body.datagramAppend(expectedMessage)
        body.append(UInt8(ranges.count))
        for range in ranges { body.datagramAppend(range.lowerBound); body.datagramAppend(range.upperBound) }
        return body
    }
    private static func micros(_ seconds: Double) -> UInt64 {
        UInt64(min(Double(UInt64.max / 2), max(0, seconds * 1_000_000)))
    }
    private func acknowledge(_ acknowledgement: Acknowledgement, now: TimeInterval) {
        peerExpectedMessage = max(peerExpectedMessage, acknowledgement.nextMessage)
        messages = messages.filter { $0.key >= peerExpectedMessage }
        if let delivered = acknowledgement.delivered,
           peerLastDelivered.map({ delivered > $0 }) ?? true {
            peerLastDelivered = delivered
            pictures = pictures.filter { $0.key > delivered }
        }
        let (had, mistaken) = flight.answered(acknowledgement.ranges)
        // Only the first answer that names a packet says how long it took.
        let largest = largestAcknowledged.map { acknowledgement.largest > $0 } ?? true ? flight.packet(acknowledgement.largest) : nil
        if let largest, !had.isEmpty {
            let sample = max(0.000_001, now - largest.sent)
            stats.latestRoundTrip = sample
            if stats.minimumRoundTrip == 0 {
                stats.minimumRoundTrip = sample; stats.smoothedRoundTrip = sample; roundTripVariation = sample / 2
            } else {
                stats.minimumRoundTrip = min(stats.minimumRoundTrip, sample)
                let adjusted = sample >= stats.minimumRoundTrip + acknowledgement.held ? sample - acknowledgement.held : sample
                roundTripVariation = 0.75 * roundTripVariation + 0.25 * abs(stats.smoothedRoundTrip - adjusted)
                stats.smoothedRoundTrip = 0.875 * stats.smoothedRoundTrip + 0.125 * adjusted
            }
        }
        for late in mistaken { mistook(late.packet.number, largest: acknowledgement.largest, now: now) }
        // A picture or message all of whose pieces have arrived is kept until the other end says
        // it has handed it on, in order.
        for packet in [mistaken, had].joined() {
            for fragment in packet.fragments {
                guard let item = outgoing(fragment) else { continue }
                item.acknowledged.insert(fragment.index)
                item.lost.remove(fragment.index)
            }
        }
        if !had.isEmpty || !mistaken.isEmpty { probeCount = 0 }
        for item in had { paced.note(item.packet.number, arrived: true, newest: seal.nextPacketNumber - 1) }
        largestAcknowledged = max(largestAcknowledged ?? 0, acknowledgement.largest)
        noteAnswers(had.count, now: now)
        stats.messagesWaiting = messages.count
        discardUnwantedRepairs()
        detectLoss(now: now)
        updateLoss(now: now)
        paced.judge(asked: pacingBitsPerSecond, steady: steadyBitsPerSecond, oldest: flight.oldest?.packet.number,
                    newest: seal.nextPacketNumber - 1, now: now)
        if let largest, !had.isEmpty {
            onAcknowledgement?(.init(largest: largest, arrivedMicros: acknowledgement.arrived,
                                     totalBytes: acknowledgement.bytes, lastDelivered: peerLastDelivered))
        }
    }

    /// A packet given up for lost has been acknowledged: wait longer next time, and don't let it
    /// count against the link.
    private func mistook(_ number: UInt64, largest: UInt64, now: TimeInterval) {
        stats.packetsMistaken += 1
        stats.packetsLost -= min(1, stats.packetsLost)
        // Correct this packet's event, if it is still in the rolling window.
        // A late acknowledgement must never subtract another packet's loss.
        lossEvents.removeAll { $0.packet == number }
        noteAnswers(1, now: now)
        patience = min(64, max(patience + 1, largest > number ? largest - number + 1 : 3))
        patientDelay = min(0.5, patientDelay + 0.05)
        mistakenAt = now
    }

    private var lossDelay: TimeInterval {
        max(0.001, (1 + patientDelay) * max(stats.latestRoundTrip, stats.smoothedRoundTrip))
    }
    private var lossDeadline: TimeInterval? {
        guard let largestAcknowledged, let oldest = flight.oldest, oldest.packet.number < largestAcknowledged else { return nil }
        return oldest.packet.sent + lossDelay
    }
    private var probeDeadline: TimeInterval? {
        guard let lastElicitingSend, flight.oldest != nil, lossDeadline == nil else { return nil }
        return lastElicitingSend + (stats.smoothedRoundTrip + max(0.001, 4 * roundTripVariation) + 0.010) * pow(2, Double(min(probeCount, 8)))
    }
    private func queueRepair(_ fragment: Fragment) {
        if wanted(fragment), repairSet.insert(fragment).inserted { repairs.append(fragment) }
    }
    private func discardUnwantedRepairs() {
        repairs = repairs.filter(wanted)
        repairSet = Set(repairs)
    }
    private func detectLoss(now: TimeInterval) {
        guard let largestAcknowledged else { return }
        if patience > 3 || patientDelay > Self.leastPatientDelay, now - mistakenAt > 5 {
            patience = max(3, patience / 2)
            patientDelay = max(Self.leastPatientDelay, patientDelay / 2)
            mistakenAt = now
        }
        // Numbers and times both go up, so the first that isn't lost ends it.
        while let item = flight.oldest, item.packet.number < largestAcknowledged,
              largestAcknowledged - item.packet.number >= patience || now >= item.packet.sent + lossDelay {
            flight.giveUpOldest()
            stats.packetsLost += 1; lossEvents.append((now, item.packet.number))
            paced.note(item.packet.number, arrived: false, newest: seal.nextPacketNumber - 1)
            for fragment in item.fragments {
                if fragment.kind == 2 { pictures[fragment.identity]?.lost.insert(fragment.index) }
                queueRepair(fragment)
            }
        }
    }
    private func probeIfNeeded(now: TimeInterval) {
        guard let deadline = probeDeadline, now >= deadline else { return }
        var again: [Fragment] = []
        flight.forEach { item in
            again += item.fragments.filter(wanted).prefix(2 - again.count)
            return again.count < 2
        }
        again.forEach(queueRepair)
        // An acknowledgement of delivery can be the lost packet, too. A ping
        // prompts a fresh delivery report even when every fragment was received.
        if again.isEmpty { lastSend = now - 1 }
        probeCount += 1
    }
    private var refreshAge: TimeInterval { max(0.120, 2.5 * stats.smoothedRoundTrip + 0.060) }
    private func requestRefreshIfNeeded(now: TimeInterval) {
        if refreshPending {
            guard let ready = refreshReady, now >= ready else { return }
            refreshPending = false; refreshReady = nil
        }
        let stale = pictures.values.contains { picture in
            picture.fullySent.map { now - $0 >= refreshAge } == true
                || (picture.count >= 12 && picture.lost.count * 3 > picture.count)
        }
        let backlog = repairs.filter { $0.kind == 2 }.count * Self.pictureChunk
        guard !pictures.isEmpty, stale || Double(backlog) * 8 > pace / 3 else { return }
        refreshPending = true
        stats.refreshesAsked += 1
        onNeedsRefresh?(peerLastDelivered)
    }
    private func noteAnswers(_ count: Int, now: TimeInterval) {
        guard count > 0 else { return }
        answersInWindow += count
        // Fifty to a second are enough to forget them by.
        if let last = answers.last, now - last.time < 0.020 { answers[answers.count - 1].count += count } else { answers.append((now, count)) }
    }
    private func updateLoss(now: TimeInterval) {
        while let first = answers.first, now - first.time > 1 { answersInWindow -= first.count; answers.removeFirst() }
        while let first = lossEvents.first, now - first.time > 1 { lossEvents.removeFirst() }
        // One lost of the first eight is no sign of a link that loses one in eight.
        stats.fractionLost = Double(lossEvents.count) / Double(max(100, lossEvents.count + answersInWindow))
    }
}
