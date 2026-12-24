import Darwin
import Foundation

/// A datagram path beside a session's channel: a socket, the places each end
/// might be reached at, the link's packets between them, and the timer the
/// link asks for. One class serves both ends.
///
/// A session always has its channel first (TLS over TCP, or a sealed relay
/// room), and nothing waits for this. The source offers a path over the
/// channel, with a key made for it alone; the viewer answers with where it
/// might be reached; and each sends its first packets to every place the other
/// named until one answers. Only then is the path open, and pictures and input
/// move to it. When it goes quiet it closes, and they go back to the channel.
///
/// What the ends tell each other is the JSON of `LiveStreamMessage.datagram`:
/// `{offer: {key, port, addresses}}` from the source, `{answer: {port,
/// addresses}}` from the viewer, `{candidate: {host, port}}` from either as a
/// server says how the internet sees it, and `{closed: reason}` from either.
///
/// Everything happens on `queue`; the methods may be called from anywhere.
public final class LiveStreamDatagramPath: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case opening
        /// Both ends have heard each other: where the other one is.
        case open(String)
        case closed(String)

        public var isOpen: Bool { if case .open = self { true } else { false } }
    }

    /// How the path is doing, for whoever sends on it and for the log.
    public struct Reading: Sendable {
        public var isOpen = false
        /// Bytes given to the path that have not gone out once.
        public var queuedBytes = 0
        public var roundTrip: TimeInterval = 0
        /// The quickest there has been: the way itself, with nothing waiting on it.
        public var quickestRoundTrip: TimeInterval = 0
        /// The one-way delay over the least it has been lately: a queue somewhere on the way.
        public var queueing: TimeInterval = 0
        /// The bits a second the link is taken to carry (the source's end).
        public var target = 0.0
        public var sent: UInt64 = 0
        public var lost: UInt64 = 0
        public var repaired: UInt64 = 0
        public var refreshes: UInt64 = 0
        public var fractionLost = 0.0
        /// The share of what goes out for pictures that is spare pieces (the source's end).
        public var spareShare = 0.0
        /// Pieces made from spares instead of being waited for (the viewer's end).
        public var mended: UInt64 = 0
    }

    /// The kind of message the ends send to prove a path. It carries nothing.
    private static let probe: UInt8 = 0
    /// How long the ends look for each other before giving up.
    static let openingTime: TimeInterval = 6
    static let probeInterval: TimeInterval = 0.12
    /// Nothing heard for this long: the path has gone. A keep-alive comes every second.
    static let silence: TimeInterval = 3
    /// The same once something that wants an answer has gone, which is asked for again four or five
    /// times in this.
    static let silenceWhenAsked: TimeInterval = 0.8
    static let mostCandidates = 16
    /// The internet's view of each end, asked for only when the session goes through a relay room.
    public static let stunHost = "stun.cloudflare.com"
    public static let stunPort: UInt16 = 3478

    public let queue: DispatchQueue
    public let side: LiveStreamSeal.Side
    private let key: Data
    private let tell: @Sendable ([String: Any]) -> Void
    /// Reach out through a server that says how the internet sees this end, for two networks that
    /// have nothing else in common.
    private let asksOutside: Bool

    // On `queue`.
    public var onState: ((State) -> Void)?
    public var onPicture: ((LiveStreamDatagramLink.Picture) -> Void)?
    public var onMessage: ((UInt8, Data) -> Void)?
    /// The source's end: the viewer can't go on from what it has; the picture it last had.
    public var onNeedsRefresh: ((UInt64?) -> Void)?
    /// The source's end: the viewer has every picture up to this one that it will ever have.
    public var onDelivered: ((UInt64) -> Void)?
    /// The source's end: what there is for pictures, bits a second, has changed by enough to matter:
    /// what the link carries, less headers and spare pieces.
    public var onTarget: ((Double) -> Void)?

    /// Once closed, messages given to this end that the other may not have: whoever sent them
    /// finishes the job over the channel, saying which they were, so that none is taken twice.
    public private(set) var unfinished: [(identity: UInt64, kind: UInt8, payload: Data)] = []

    private var state = State.opening
    private var socket: LiveStreamDatagramSocket?
    private let link: LiveStreamDatagramLink?
    private var rate: LiveStreamDatagramRate?
    private var toldTarget = 0.0
    /// Headers and seals are about a twentieth of what goes out.
    private static let pictureShare = 0.95
    private var moving = false
    private var resting = false
    /// How fast the link has shown a burst may go out, if it has.
    private var burstPace: Double?
    private var candidates: [LiveStreamDatagramSocket.Address] = []
    private var peer: LiveStreamDatagramSocket.Address?
    private var peerHeardAt: TimeInterval = 0
    private var stun: [LiveStreamDatagramSocket.Address: Data] = [:]
    private var told: Set<String> = []
    private var timer: DispatchSourceTimer?
    private var prober: DispatchSourceTimer?
    private var startedAt: TimeInterval = 0
    private var delivered: UInt64?
    private let readingLock = NSLock()
    private var published = Reading()

    /// The source's end makes the path and its key; `answering` is the viewer's.
    public init(side: LiveStreamSeal.Side = .source, key: Data = LiveStreamTLS.newKey(), asksOutside: Bool,
                queue: DispatchQueue = DispatchQueue(label: "io.ripul.livestream.datagrams", qos: .userInteractive),
                tell: @escaping @Sendable ([String: Any]) -> Void) {
        self.side = side
        self.key = key
        self.asksOutside = asksOutside
        self.queue = queue
        self.tell = tell
        link = try? LiveStreamDatagramLink(key: key, side: side)
    }

    /// The viewer's end of the path a source offered in `message`; nil if it offers none that can be read.
    public static func answering(_ message: [String: Any], asksOutside: Bool, queue: DispatchQueue,
                                 tell: @escaping @Sendable ([String: Any]) -> Void) -> LiveStreamDatagramPath? {
        guard let offer = message["offer"] as? [String: Any], let encoded = offer["key"] as? String,
              let key = Data(base64Encoded: encoded), key.count == 32 else { return nil }
        let path = LiveStreamDatagramPath(side: .viewer, key: key, asksOutside: asksOutside, queue: queue, tell: tell)
        path.heard(message)
        return path
    }

    /// How the path was a moment ago; from any thread.
    public var reading: Reading { readingLock.withLock { published } }

    // MARK: Opening

    /// Opens a socket and starts looking for the other end. `known` are addresses already proven to
    /// lead there (the one the channel took), tried first.
    public func start(known: [String] = []) {
        queue.async { self.open(known: known) }
    }

    private var knownHosts: [String] = []

    private func open(known: [String]) {
        guard case .opening = state, socket == nil else { return }
        guard let link else { return finish("its key can't be used") }
        knownHosts = known
        startedAt = Self.now()
        do {
            let made = try LiveStreamDatagramSocket(queue: queue)
            socket = made
            made.onReceive = { [weak self] data, from in self?.received(data, from: from) }
            made.onBatch = { [weak self] in self?.pump() }
            link.onPicture = { [weak self] in self?.onPicture?($0) }
            link.onMessage = { [weak self] kind, payload in
                if kind != Self.probe { self?.onMessage?(kind, payload) }
            }
            link.onNeedsRefresh = { [weak self] in self?.onNeedsRefresh?($0) }
            link.onAcknowledgement = { [weak self] in self?.acknowledged($0) }
            var addresses = LiveStreamAddresses.current().map(\.address)
            // A viewer on the same Mac, or a simulator there.
            addresses.append("127.0.0.1")
            let here: [String: Any] = ["port": Int(made.localPort), "addresses": addresses]
            if side == .source {
                var offer = here
                offer["key"] = key.base64EncodedString()
                tell(["offer": offer])
            } else {
                tell(["answer": here])
            }
            waiting.forEach(addCandidates)
            waiting = []
            if asksOutside { askOutside(made) }
        } catch {
            finish("no socket: \(error.localizedDescription)")
            return
        }
        // perf-ok: a router opens to the other end only while packets keep going out to it, and nothing says when one got through but an answer; ends with that answer, or after six seconds
        let prober = DispatchSource.makeTimerSource(queue: queue)
        prober.schedule(deadline: .now(), repeating: Self.probeInterval)
        prober.setEventHandler { [weak self] in self?.probe() }
        self.prober = prober
        prober.resume()
    }

    /// Places named before the socket was open.
    private var waiting: [[String: Any]] = []

    /// What the other end said over the channel.
    public func heard(_ message: [String: Any]) {
        queue.async {
            if let reason = message["closed"] as? String { return self.finish(reason, tellPeer: false) }
            for key in ["offer", "answer", "candidate"] {
                guard let place = message[key] as? [String: Any] else { continue }
                if self.socket == nil { self.waiting.append(place); continue }
                let known = self.candidates.count
                self.addCandidates(place)
                // Somewhere new to try: now, rather than at the next look.
                if self.candidates.count > known { self.probe() }
            }
        }
    }

    private func addCandidates(_ place: [String: Any]) {
        guard let number = (place["port"] as? NSNumber)?.intValue, let port = UInt16(exactly: number), port > 0 else { return }
        var hosts = place["addresses"] as? [String] ?? []
        if let host = place["host"] as? String { hosts.append(host) }
        // The address the channel took leads there for certain.
        for host in knownHosts where place["addresses"] != nil && !hosts.contains(host) { hosts.insert(host, at: 0) }
        for host in hosts where candidates.count < Self.mostCandidates {
            // Only addresses: a name from the other end is never looked up.
            guard Self.isAddress(host), let address = LiveStreamDatagramSocket.Address(host: host, port: port),
                  !candidates.contains(address) else { continue }
            candidates.append(address)
        }
    }

    static func isAddress(_ host: String) -> Bool {
        var four = in_addr(), six = in6_addr()
        return inet_pton(AF_INET, host, &four) == 1 || inet_pton(AF_INET6, host, &six) == 1
    }

    private func probe() {
        guard case .opening = state, let link else { return }
        if Self.now() - startedAt > Self.openingTime {
            finish(candidates.isEmpty ? "the other end never answered" : "no way through")
            return
        }
        guard !candidates.isEmpty else { return }
        link.send(message: Self.probe, payload: Data(), now: Self.now())
        pump()
    }

    // MARK: How the internet sees this end

    private func askOutside(_ socket: LiveStreamDatagramSocket) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // One of each family, where there is one: a home with IPv6 needs no way through a router.
            let servers = [AF_INET, AF_INET6].compactMap { Self.resolve(Self.stunHost, port: Self.stunPort, family: $0) }
            self?.queue.async {
                guard let self, case .opening = self.state else { return }
                for server in servers { self.stun[server] = Data() }
                self.askServers(tries: 4)
            }
        }
    }

    private func askServers(tries: Int) {
        guard case .opening = state, tries > 0, let socket, !stun.isEmpty else { return }
        for server in stun.keys {
            let (message, transaction) = LiveStreamSTUN.request()
            stun[server] = transaction
            socket.send(message, to: server)
        }
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.askServers(tries: tries - 1) }
    }

    private static func resolve(_ host: String, port: UInt16, family: Int32) -> LiveStreamDatagramSocket.Address? {
        var hints = addrinfo()
        hints.ai_family = family
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(first) }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(first.pointee.ai_addr, first.pointee.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0
        else { return nil }
        return LiveStreamDatagramSocket.Address(host: String(cString: name), port: port)
    }

    // MARK: Packets

    private func received(_ data: Data, from: LiveStreamDatagramSocket.Address) {
        if case .closed = state { return }
        if let transaction = stun[from] {
            if let mine = LiveStreamSTUN.mappedAddress(in: data, transaction: transaction),
               told.insert("\(mine.host)|\(mine.port)").inserted {
                stun[from] = nil
                tell(["candidate": ["host": mine.host, "port": Int(mine.port)]])
            }
            return
        }
        guard let link else { return }
        let now = Self.now(), before = link.lastHeard
        link.received(data, now: now)
        // Only a packet sealed with this path's key counts as the other end's.
        guard link.lastHeard != before else { return }
        settle(on: from, now: now)
    }

    /// The first place the other end answers from is the quickest way there. One on the same
    /// network takes over while the path is young, and a new one once the old has gone quiet: a
    /// router that forgot, or a phone that changed networks.
    private func settle(on address: LiveStreamDatagramSocket.Address, now: TimeInterval) {
        if let peer, peer != address {
            let better = Self.rank(address) < Self.rank(peer) && now - startedAt < 1.5
            guard better || now - peerHeardAt > 0.5 else { return }
        }
        if peer != address { peer = address }
        peerHeardAt = now
        // Heard, and answered: the round trip is measured from an acknowledgement of our own packet.
        if case .opening = state, (link?.stats.minimumRoundTrip ?? 0) > 0 {
            prober?.cancel()
            prober = nil
            state = .open(address.host)
            publish()
            onState?(state)
        }
    }

    private static func rank(_ address: LiveStreamDatagramSocket.Address) -> Int {
        let host = address.host.hasPrefix("::ffff:") ? String(address.host.dropFirst(7)) : address.host
        if host.hasPrefix("127.") { return 0 }
        switch LiveStreamAddresses.route(for: host) {
        case .lan: return 1
        case .tailnet: return 3
        case nil: return 2
        }
    }

    private func transmit(_ datagram: Data) {
        guard let socket else { return }
        if let peer {
            socket.send(datagram, to: peer)
        } else {
            for candidate in candidates { socket.send(datagram, to: candidate) }
        }
    }

    /// Sends what the link has to send now, and comes back when it says.
    private func pump() {
        if case .closed = state { return }
        guard let link else { return }
        let now = Self.now()
        if side == .source, let rate {
            // Fast enough for the target in any case.
            var pace = max(burstPace.map { max($0, rate.target * 1.25) } ?? rate.target * 2.5, 2_500_000)
            // Faster than the link is known to go, packets would only wait on the way, or be thrown away.
            if let known = rate.known(now: now) { pace = min(pace, max(known, rate.target) * 1.25) }
            link.pacingBitsPerSecond = pace
            link.steadyBitsPerSecond = rate.target * 1.25
        }
        let (datagrams, wake) = link.poll(now: now)
        datagrams.forEach(transmit)
        noteDelivered()
        publish()
        if case .open = state {
            let asked = link.unansweredSince
            let quiet = now - max(link.lastHeard ?? startedAt, asked ?? 0)
            let limit = asked == nil ? Self.silence : max(Self.silenceWhenAsked, 6 * link.stats.smoothedRoundTrip)
            if quiet > limit { return finish("nothing heard for \(Int(quiet * 1000)) ms") }
        }
        // Never later than its next keep-alive, a second off, so a path gone quiet is noticed too.
        schedule(at: wake ?? now + 1, now: now)
    }

    private func schedule(at time: TimeInterval, now: TimeInterval) {
        let timer = self.timer ?? {
            // perf-ok: one shot, set for the moment the link next has something to do (a paced packet, a loss, a keep-alive a second); ends with the path, which ends with the screen being watched
            let made = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            made.setEventHandler { [weak self] in self?.pump() }
            made.resume()
            self.timer = made
            return made
        }()
        timer.schedule(deadline: .now() + max(0.000_05, time - now), leeway: .microseconds(100))
    }

    // MARK: Using it

    /// The source's end: how fast it may go to begin with, and the most it may ever.
    public func pace(from initial: Double, ceiling: Double) {
        queue.async {
            if let rate = self.rate {
                rate.ceiling = ceiling
            } else {
                self.rate = LiveStreamDatagramRate(initialBitsPerSecond: initial, ceilingBitsPerSecond: ceiling)
            }
            self.toldTarget = self.forPictures
        }
    }

    /// The source's end: a step that crossed in a known time showed the link to carry this much.
    public func raise(to bitsPerSecond: Double) {
        queue.async {
            self.rate?.raise(to: bitsPerSecond)
            self.toldTarget = self.forPictures
        }
    }

    /// The source's end: whether the picture is moving, and how fast a burst (the first picture of
    /// movement, a step of sharpening) may go out, if the link has shown what it carries: more than it
    /// takes would only be thrown away. A burst at rest measures the link but doesn't judge it.
    public func now(moving: Bool, burst: Double? = nil) {
        queue.async {
            self.moving = moving
            self.resting = !moving
            self.burstPace = burst
        }
    }

    public func send(_ picture: LiveStreamDatagramLink.Picture) {
        queue.async {
            guard self.state.isOpen, let link = self.link else { return }
            link.send(picture: picture, now: Self.now())
            self.pump()
        }
    }

    /// A small message, delivered once and in order. Called on `queue`; false when the path isn't
    /// open or can't take more, and then it hasn't been sent.
    @discardableResult
    public func send(message kind: UInt8, payload: Data) -> Bool {
        guard state.isOpen, let link, link.send(message: kind, payload: payload, now: Self.now()) else { return false }
        pump()
        return true
    }

    /// Closes this end and says how many messages it has handed on: those from here on, the sender
    /// has to send again.
    public func closeCountingMessages() async -> UInt64 {
        await withCheckedContinuation { continuation in
            queue.async {
                self.finish("input went back to the channel", tellPeer: false)
                continuation.resume(returning: self.link?.nextMessageExpected ?? 0)
            }
        }
    }

    /// The viewer's end: this picture came over the channel, and has been shown. On `queue`.
    public func noteShown(_ micros: UInt64) { noteShown([micros]) }

    /// These have been shown, oldest first, by whatever way they came. A path is told all it can be
    /// when it is made: the source may code from any of them.
    public func noteShown(_ micros: [UInt64]) {
        dispatchPrecondition(condition: .onQueue(queue))
        micros.forEach { link?.noteDelivered(micros: $0) }
        pump()
    }

    /// The source's end: pictures from before this one are no longer wanted.
    public func forgetPictures(olderThan micros: UInt64) {
        queue.async { self.link?.cancelPictures(olderThan: micros) }
    }

    public func close(_ reason: String) {
        queue.async { self.finish(reason) }
    }

    /// For tests: this end stops sending and hearing, and says nothing, so that both have to notice.
    public func vanish() {
        queue.async {
            self.socket?.close()
            self.socket = nil
        }
    }

    /// The same at once, for a caller already on `queue`, which can read `unfinished` straight after.
    public func closeNow(_ reason: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        finish(reason)
    }

    private func finish(_ reason: String, tellPeer: Bool = true) {
        if case .closed = state { return }
        state = .closed(reason)
        unfinished = link?.unacknowledgedMessages.filter { $0.kind != Self.probe } ?? []
        timer?.cancel()
        timer = nil
        prober?.cancel()
        prober = nil
        socket?.close()
        socket = nil
        publish()
        if tellPeer { tell(["closed": reason]) }
        onState?(state)
    }

    // MARK: What the other end says

    private func acknowledged(_ acknowledgement: LiveStreamDatagramRate.Acknowledgement) {
        guard let link, let rate else { return }
        rate.acknowledged(acknowledgement, now: Self.now(), lossFraction: link.stats.fractionLost, moving: moving, resting: resting)
        // A few per cent either way is not worth an encoder's while.
        let next = forPictures
        if abs(next - toldTarget) > toldTarget * 0.03 {
            toldTarget = next
            onTarget?(next)
        }
    }

    private var forPictures: Double { (rate?.target ?? 0) * Self.pictureShare * (1 - (link?.stats.spareShare ?? 0)) }

    private func noteDelivered() {
        guard side == .source, let now = link?.peerLastDelivered, now != delivered else { return }
        delivered = now
        onDelivered?(now)
    }

    private func publish() {
        guard let link else { return }
        var made = Reading()
        made.isOpen = state.isOpen
        made.queuedBytes = link.queuedBytes
        made.roundTrip = link.stats.smoothedRoundTrip
        made.quickestRoundTrip = link.stats.minimumRoundTrip
        made.queueing = rate?.queueing ?? 0
        made.target = rate?.target ?? 0
        made.sent = link.stats.packetsSent
        made.lost = link.stats.packetsLost
        made.repaired = link.stats.packetsRepaired
        made.refreshes = link.stats.refreshesAsked
        made.fractionLost = link.stats.fractionLost
        made.spareShare = link.stats.spareShare
        made.mended = link.stats.piecesMended
        readingLock.withLock { published = made }
    }

    static func now() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
}
