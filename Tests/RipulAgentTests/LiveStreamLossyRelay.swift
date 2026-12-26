import Foundation
import RipulLiveStream

/// A bad network on this Mac: stands between the two ends of a datagram path
/// and loses, delays and holds back what crosses it, each way on its own.
/// macOS can only do that to a real interface as root. Also compiled into
/// `ripul-native-app/experiments/screen-probe` (`NETWORK=…`).
final class LiveStreamLossyRelay: @unchecked Sendable {
    struct Weather: Sendable {
        /// The share of packets lost, at random.
        var loss = 0.0
        /// Seconds each way.
        var delay = 0.0
        /// Up to this much more, at random; later packets can overtake.
        var jitter = 0.0
        /// Bits a second towards the viewer; 0 is as fast as it comes.
        var bandwidth = 0.0
        /// How long a packet may wait its turn before it is dropped instead.
        var queue = 0.15
        /// As two routers do that let nobody in: a packet towards an end crosses only once that end
        /// has sent one out.
        var strangersDropped = false
    }

    private let shared = DispatchQueue(label: "lossy.relay", qos: .userInteractive)
    private var towardsSource: LiveStreamDatagramSocket!
    private var towardsViewer: LiveStreamDatagramSocket!
    private var source: LiveStreamDatagramSocket.Address?
    private var viewer: LiveStreamDatagramSocket.Address?
    private var weather: Weather
    private var free = 0.0
    private(set) var carried = 0, lost = 0, dropped = 0
    /// Nothing crosses while set.
    private var cut = false
    private var sourceSent = false, viewerSent = false

    /// The port the viewer's end reaches the source at, and the source's the viewer.
    private(set) var portForViewer: UInt16 = 0, portForSource: UInt16 = 0

    init(_ weather: Weather) throws {
        self.weather = weather
        try shared.sync {
            towardsViewer = try LiveStreamDatagramSocket(queue: shared)
            towardsSource = try LiveStreamDatagramSocket(queue: shared)
            portForViewer = towardsViewer.localPort
            portForSource = towardsSource.localPort
            towardsViewer.onReceive = { [weak self] data, from in
                guard let self else { return }
                self.viewer = from
                self.viewerSent = true
                guard let source = self.source, self.sourceSent || !self.weather.strangersDropped else { return }
                self.carry(data, limited: false) { self.towardsSource.send(data, to: source) }
            }
            towardsSource.onReceive = { [weak self] data, from in
                guard let self else { return }
                self.source = from
                self.sourceSent = true
                guard let viewer = self.viewer, self.viewerSent || !self.weather.strangersDropped else { return }
                self.carry(data, limited: true) { self.towardsViewer.send(data, to: viewer) }
            }
        }
    }

    func change(_ next: Weather) { shared.async { self.weather = next } }
    func cut(_ value: Bool) { shared.async { self.cut = value } }

    /// Where the source listens, from its offer.
    func setSource(port: UInt16) { shared.async { self.source = LiveStreamDatagramSocket.Address(host: "127.0.0.1", port: port) } }
    func setViewer(port: UInt16) { shared.async { self.viewer = LiveStreamDatagramSocket.Address(host: "127.0.0.1", port: port) } }

    func close() { shared.async { self.towardsSource.close(); self.towardsViewer.close() } }

    private func carry(_ data: Data, limited: Bool, _ send: @escaping () -> Void) {
        if cut || Double.random(in: 0..<1) < weather.loss {
            lost += 1
            return
        }
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        var wait = weather.delay + (weather.jitter > 0 ? Double.random(in: 0..<weather.jitter) : 0)
        if limited, weather.bandwidth > 0 {
            let leaves = max(free, now) + Double(data.count * 8) / weather.bandwidth
            guard leaves - now <= weather.queue else {
                dropped += 1
                return
            }
            free = leaves
            wait += leaves - now
        }
        carried += 1
        if wait <= 0 { send() } else { shared.asyncAfter(deadline: .now() + wait, execute: send) }
    }
}
