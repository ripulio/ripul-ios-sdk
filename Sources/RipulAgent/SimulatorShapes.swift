import CoreGraphics
import Foundation
import RipulLiveStream

/// The shape each simulator was last seen in: its screen's size and its frame.
///
/// A viewer starts with no word from the Mac, and draws a frame until it has
/// one. It used to be a stand-in iPhone's, which flashed up each time a viewer
/// started again, as it did after every fold of an iPhone Duo: the closed
/// phone, another phone, the closed phone (Peter, 24 December 2026). The
/// simulator's own last shape is drawn instead, whichever viewer saw it.
@MainActor
public final class SimulatorShapes {
    public struct Shape: Equatable, Sendable {
        public var screen: CGSize
        public var chrome: SimulatorDisplayChrome?

        public init(screen: CGSize, chrome: SimulatorDisplayChrome?) {
            self.screen = screen
            self.chrome = chrome
        }
    }

    public static let shared = SimulatorShapes()

    private struct Waiter {
        let udid: String
        let action: String
        let before: Shape?
        let answer: CheckedContinuation<Bool, Never>
    }

    private var shapes: [String: Shape] = [:]
    /// What the live video of each last showed, apart from its still pictures.
    private var streamed: [String: Shape] = [:]
    private var waiting: [UUID: Waiter] = [:]

    init() {}

    func forgetAll() { shapes = [:]; streamed = [:] }

    public func last(_ udid: String) -> Shape? { shapes[udid.uppercased()] }

    /// A picture of the simulator came in this shape. `live` for one from its
    /// video, or from the relay's pictures standing in for it.
    public func note(_ udid: String, screen: CGSize, chrome: SimulatorDisplayChrome?, live: Bool) {
        guard screen.width > 0, screen.height > 0 else { return }
        let key = udid.uppercased(), shape = Shape(screen: screen, chrome: chrome)
        shapes[key] = shape
        guard live else { return }
        streamed[key] = shape
        for (id, waiter) in waiting where waiter.udid == key && Self.shows(shape, after: waiter.action, from: waiter.before) {
            finish(id, true)
        }
    }

    /// Runs `press`, a fold on the simulator's Mac, and says whether the live
    /// video now shows the screen it leads to. It follows by itself, so its
    /// viewer needn't start again; false, once `patience` has passed after the
    /// Mac's answer, is a Mac from before it did, whose viewer must.
    public func videoFollows(_ action: String, udid: String, patience: Duration, press: () async -> Bool) async -> Follow {
        let key = udid.uppercased(), before = streamed[key]
        guard await press() else { return .refused }
        if let now = streamed[key], Self.shows(now, after: action, from: before) { return .followed }
        let id = UUID()
        let followed = await withCheckedContinuation { answer in
            waiting[id] = Waiter(udid: key, action: action, before: before, answer: answer)
            Task { [weak self] in
                try? await Task.sleep(for: patience)
                self?.finish(id, false)
            }
        }
        return followed ? .followed : .stayed
    }

    public enum Follow: Equatable, Sendable {
        /// The Mac didn't fold it.
        case refused
        case followed
        /// Folded, and the video still shows the screen it was on.
        case stayed
    }

    private func finish(_ id: UUID, _ followed: Bool) {
        waiting.removeValue(forKey: id)?.answer.resume(returning: followed)
    }

    /// Whether `shape` is the screen that `action` (`open`, `halfOpen`, `close`)
    /// leads to: the Duo's cover has a hinge down one edge, its inner screen a
    /// crease. A device whose Mac describes no frame, an Android emulator, is
    /// told by its size having changed.
    static func shows(_ shape: Shape, after action: String, from before: Shape?) -> Bool {
        if let chrome = shape.chrome, chrome.hingeEdge != nil || chrome.foldCreaseAxis != nil {
            return action == "close" ? chrome.hingeEdge != nil : chrome.foldCreaseAxis != nil
        }
        guard let before else { return false }
        return before.screen != shape.screen
    }
}
