import CoreMedia
import CoreVideo
import VideoToolbox
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulLiveStream

/// HEVC beside H.264, the limit that sharpens a resting screen, and going on
/// from an acknowledged picture after a loss.
final class LiveStreamCodecTests: XCTestCase {
    // MARK: On the wire

    func testParameterSetsRoundTripForBothCodecs() throws {
        let h264 = try XCTUnwrap(LiveStreamParameterSets(codec: .h264, sets: [Data([0x67, 1, 2]), Data([0x68, 3])]))
        let hevc = try XCTUnwrap(LiveStreamParameterSets(codec: .hevc, sets: [Data([0x40, 1]), Data([0x42, 1, 9]), Data([0x44, 1])]))
        for sets in [h264, hevc] {
            XCTAssertEqual(LiveStreamWire.parseParameters(LiveStreamWire.parameters(sets)), sets)
        }
    }

    func testUnreadableParameterSetsAreTurnedAway() throws {
        let good = LiveStreamWire.parameters(try XCTUnwrap(
            LiveStreamParameterSets(codec: .hevc, sets: [Data([1]), Data([2]), Data([3])])))
        XCTAssertNil(LiveStreamWire.parseParameters(Data()))
        XCTAssertNil(LiveStreamWire.parseParameters(good.dropLast()), "Cut short")
        XCTAssertNil(LiveStreamWire.parseParameters(good + Data([0])), "Trailing bytes")
        XCTAssertNil(LiveStreamWire.parseParameters(Data([9]) + good.dropFirst()), "A codec nobody has")
        XCTAssertNil(LiveStreamParameterSets(codec: .hevc, sets: [Data([1]), Data([2])]), "HEVC without its VPS")
        XCTAssertNil(LiveStreamParameterSets(codec: .h264, sets: [Data([1]), Data()]), "An empty set")
    }

    // MARK: Encoding

    func testHEVCPicturesCrossTheWireAndDecode() throws {
        let source = Screen(width: 640, height: 400)
        let frames = Frames()
        let encoder = try hevc(source, frames: frames)
        for index in 0..<6 { encoder.encode(source.picture(scrolled: index * 6), micros: UInt64(index + 1) * 33_000, keyframe: index == 0) }
        encoder.invalidate()
        let made = frames.all
        XCTAssertEqual(made.count, 6)
        let sets = try XCTUnwrap(made.first?.parameters)
        XCTAssertEqual(sets.codec, .hevc)
        XCTAssertNil(made.first?.parameterSets, "HEVC sets are never handed out as H.264's")
        let decoder = try Decoder(try XCTUnwrap(LiveStreamWire.parseParameters(LiveStreamWire.parameters(sets))))
        for frame in made {
            let image = try XCTUnwrap(decoder.decode(frame))
            XCTAssertEqual(CVPixelBufferGetWidth(image), 640)
            XCTAssertEqual(CVPixelBufferGetHeight(image), 400)
        }
    }

    /// A resting screen is encoded again with bits to spare under a lower and lower limit: every
    /// picture comes back, each closer to the screen, and movement then costs what it did.
    func testALowerLimitEachTimeSharpensThePictureAtRest() throws {
        let run = try Resting(limits: [36, 31, 27, 23])
        XCTAssertEqual(run.steps.count, 4, "A step was dropped")
        let errors = [run.moving.error] + run.steps.map(\.error)
        for (before, after) in zip(errors, errors.dropFirst()) { XCTAssertLessThan(after, before, "\(errors)") }
        XCTAssertLessThan(try XCTUnwrap(errors.last), run.moving.error / 3, "\(errors)")
        XCTAssertLessThan(try XCTUnwrap(run.after.map(\.bytes).max()), 60_000, "Movement went back to the bitrate")
        XCTAssertFalse(run.startedAgain, "Changing the limit must not start the picture again")
    }

    /// Where the link has room, the last limit straight away does nearly all of the work at once.
    func testTheLastLimitAtOnceSharpensInOneStep() throws {
        let gradual = try Resting(limits: [36, 31, 27, 23]), once = try Resting(limits: [23])
        XCTAssertEqual(once.steps.count, 1, "The step was dropped")
        XCTAssertLessThan(try XCTUnwrap(once.steps.first).error, try XCTUnwrap(gradual.steps.first).error)
        XCTAssertLessThan(try XCTUnwrap(once.steps.first).error, once.moving.error / 3)
        XCTAssertLessThan(try XCTUnwrap(once.after.map(\.bytes).max()), 60_000, "The limit went with the rest")
        XCTAssertFalse(once.startedAgain)
    }

    /// Text scrolls at a rate that leaves it soft, stops, is encoded once for each limit, and scrolls on.
    private struct Resting {
        typealias Reading = (bytes: Int, error: Double)
        var moving: Reading = (0, 0)
        var steps: [Reading] = []
        var after: [Reading] = []
        var startedAgain = false

        init(limits: [Int]) throws {
            let source = Screen(width: 1280, height: 800)
            let frames = Frames()
            // Soft, but not starved: with too few bits the encoder settles into dropping pictures.
            let rate = 1_500_000
            let encoder = try LiveStreamEncoder(width: 1280, height: 800, fps: 30, bitrate: rate) { frames.add($0) }
            try XCTSkipUnless(encoder.kind == .lowLatency, "No low-latency encoder here")
            var micros: UInt64 = 0
            func send(_ scrolled: Int, keyframe: Bool = false, gap: UInt64 = 33_000) {
                micros += gap
                encoder.encode(source.picture(scrolled: scrolled), micros: micros, keyframe: keyframe)
                usleep(UInt32(gap))
            }
            for index in 0..<20 { send(index * 12, keyframe: index == 0) }
            let stopped = micros
            encoder.setBitrate(40_000_000)
            for limit in limits {
                encoder.setQuality(coarsest: limit)
                send(19 * 12, gap: 60_000)
            }
            let rested = micros
            encoder.setQuality()
            encoder.setBitrate(rate)
            for index in 20..<30 { send(index * 12) }
            encoder.invalidate()

            let made = frames.all
            let decoder = try Decoder(try XCTUnwrap(made.first?.parameters))
            for frame in made {
                let error = source.error(of: try XCTUnwrap(decoder.decode(frame)), scrolled: 19 * 12)
                let reading = (bytes: frame.avcc.count, error: error)
                if frame.presentationMicros <= stopped { moving = reading }
                else if frame.presentationMicros <= rested { steps.append(reading) }
                else { after.append(reading) }
                if frame.keyframe, frame.presentationMicros > 33_000 { startedAgain = true }
            }
        }
    }

    /// Sharp at rest, then something else on the whole screen: the first picture of it stays small
    /// when told it needn't be as sharp as the last, and the encoder is free again afterwards.
    func testAFloorKeepsTheFirstPictureOfMovementSmall() throws {
        func jump(finest: Int) throws -> (first: Int, startedAgain: Bool) {
            let source = Screen(width: 1280, height: 800)
            let frames = Frames()
            let encoder = try LiveStreamEncoder(width: 1280, height: 800, fps: 30, bitrate: 2_000_000) { frames.add($0) }
            try XCTSkipUnless(encoder.kind == .lowLatency, "No low-latency encoder here")
            var micros: UInt64 = 0
            func send(_ scrolled: Int) {
                micros += 50_000
                encoder.encode(source.picture(scrolled: scrolled), micros: micros, keyframe: micros == 50_000)
                usleep(50_000)
            }
            send(0)
            encoder.setBitrate(40_000_000)
            for limit in [36, 31, 27, 23] {
                encoder.setQuality(coarsest: limit)
                send(0)
            }
            encoder.setBitrate(2_000_000)
            encoder.setQuality(finest: finest)
            // Further than the encoder looks for where things moved to: all of it is new.
            send(507)
            encoder.setQuality()
            encoder.invalidate()
            let made = frames.all
            return (try XCTUnwrap(made.last { $0.presentationMicros == micros }).avcc.count, made.dropFirst().contains(where: \.keyframe))
        }
        let free = try jump(finest: LiveStreamEncoder.finest), floored = try jump(finest: 38)
        XCTAssertLessThan(floored.first, free.first / 2, "\(floored.first) bytes, from \(free.first)")
        XCTAssertFalse(floored.startedAgain, "A floor must not start the picture again")
    }

    /// Short of bits, the encoder drops pictures: it says which, and every one given to it either
    /// comes out or is named, so that a sender can give the newest again.
    func testDroppedPicturesAreNamed() throws {
        let source = Screen(width: 1280, height: 800)
        let frames = Frames(), lock = NSLock()
        nonisolated(unsafe) var named: [UInt64] = []
        let encoder = try LiveStreamEncoder(width: 1280, height: 800, fps: 30, bitrate: 400_000,
                                            dropped: { micros in lock.withLock { named.append(micros) } }) { frames.add($0) }
        try XCTSkipUnless(encoder.kind == .lowLatency, "No low-latency encoder here")
        for index in 0..<24 {
            encoder.encode(source.picture(scrolled: index * 21), micros: UInt64(index + 1) * 33_000, keyframe: index == 0)
            usleep(33_000)
        }
        encoder.invalidate()
        let dropped = lock.withLock { named }
        XCTAssertFalse(dropped.isEmpty, "400 kbit/s should be too little for this")
        XCTAssertEqual(Set(dropped).union(frames.all.map(\.presentationMicros)), Set((1...24).map { UInt64($0) * 33_000 }))
        XCTAssertTrue(Set(dropped).isDisjoint(with: frames.all.map(\.presentationMicros)))
        XCTAssertEqual(encoder.failures, dropped.count)
    }

    /// Pictures lost on the way, and the next one coded from one the viewer has said it holds.
    func testAPictureCanGoOnFromAnAcknowledgedOne() throws {
        let source = Screen(width: 1280, height: 800)
        let frames = Frames()
        let encoder = try hevc(source, frames: frames, longTerm: true)
        var acknowledged: Set<Int> = []
        func send(_ index: Int, refresh: Bool = false) {
            // The viewer's word arrives three pictures late, and never for what it lost.
            let fresh = frames.all.filter { $0.presentationMicros <= UInt64(min(max(index - 3, 0), 20)) * 16_000 }
                .compactMap(\.longTermToken).filter { !acknowledged.contains($0) }
            acknowledged.formUnion(fresh)
            encoder.encode(source.picture(scrolled: index * 8), micros: UInt64(index) * 16_000, keyframe: index == 1,
                           acknowledged: fresh, refresh: refresh)
            usleep(16_000)
        }
        for index in 1...24 { send(index, refresh: index == 24) }
        encoder.invalidate()
        let made = frames.all
        try XCTSkipIf(made.allSatisfy { $0.longTermToken == nil }, "This encoder keeps no long-term pictures")
        let repair = try XCTUnwrap(made.first { $0.presentationMicros == 24 * 16_000 })
        let opening = try XCTUnwrap(made.first)
        XCTAssertFalse(repair.keyframe, "It had an acknowledged picture to go on from")
        XCTAssertLessThan(repair.avcc.count, opening.avcc.count, "A repair should cost less than starting again")
        let decoder = try Decoder(try XCTUnwrap(opening.parameters))
        // Pictures 21 to 23 never arrive.
        for frame in made where frame.presentationMicros <= 20 * 16_000 { XCTAssertNotNil(decoder.decode(frame)) }
        let image = try XCTUnwrap(decoder.decode(repair), "The viewer couldn't go on")
        XCTAssertLessThan(source.error(of: image, scrolled: 24 * 8), 12)
    }

    private func hevc(_ source: Screen, frames: Frames, longTerm: Bool = false) throws -> LiveStreamEncoder {
        do {
            return try LiveStreamEncoder(width: Int32(source.width), height: Int32(source.height), fps: 60, bitrate: 6_000_000,
                                         codec: .hevc, longTerm: longTerm) { frames.add($0) }
        } catch {
            throw XCTSkip("No low-latency HEVC encoder here: \(error.localizedDescription)")
        }
    }
}

// MARK: - A screen of text, and what a viewer makes of it

private final class Frames: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [LiveStreamEncodedFrame] = []
    func add(_ frame: LiveStreamEncodedFrame) { lock.withLock { frames.append(frame) } }
    var all: [LiveStreamEncodedFrame] { lock.withLock { frames.sorted { $0.presentationMicros < $1.presentationMicros } } }
    /// Once the encoder has given back what it was handed.
    func settled(_ encoder: LiveStreamEncoder) -> [LiveStreamEncodedFrame] {
        let deadline = Date().addingTimeInterval(2)
        while encoder.pending > 0, Date() < deadline { usleep(2_000) }
        return all
    }
}

/// Rows of letter-like marks on a dark ground: hard edges, as text has. Drawn once and copied a
/// row at a time, so pictures come as fast as a screen's do.
private final class Screen {
    let width: Int, height: Int
    private let page: [UInt32]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        let tall = height + 512
        var page = [UInt32](repeating: 0xFF1E_1E1E, count: width * tall)
        var seed: UInt64 = 7
        page.withUnsafeMutableBufferPointer { page in
            for row in stride(from: 4, to: tall - 12, by: 16) {
                for column in stride(from: 6, to: width - 8, by: 8) {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    guard seed >> 40 & 7 != 0 else { continue }
                    let marks = UInt32(truncatingIfNeeded: seed >> 20)
                    for y in 0..<10 { for x in 0..<6 where marks >> UInt32((y / 2) * 6 + x) & 1 == 1 {
                        page[(row + y) * width + column + x] = 0xFFE1_E1E1
                    } }
                }
            }
        }
        self.page = page
    }

    func picture(scrolled: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
        page.withUnsafeBufferPointer { page in
            for y in 0..<height { memcpy(base + y * stride, page.baseAddress! + (y + scrolled) * width, width * 4) }
        }
        return buffer
    }

    /// Mean difference from the screen as it was, 0 to 255, over a sample of its rows.
    func error(of image: CVPixelBuffer, scrolled: Int) -> Double {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(image)!, stride = CVPixelBufferGetBytesPerRow(image)
        var total = 0, count = 0
        page.withUnsafeBufferPointer { page in
            for y in Swift.stride(from: 3, to: height, by: 11) {
                let shown = (base + y * stride).assumingMemoryBound(to: UInt32.self)
                let truth = page.baseAddress! + (y + scrolled) * width
                for x in 0..<width { total += abs(Int(shown[x] >> 8 & 255) - Int(truth[x] >> 8 & 255)) }
                count += width
            }
        }
        return Double(total) / Double(count)
    }
}

private final class Decoder {
    private let format: CMVideoFormatDescription
    private var session: VTDecompressionSession?

    init(_ parameters: LiveStreamParameterSets) throws {
        format = try XCTUnwrap(LiveStreamVideoFormat.description(parameters))
        VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                     imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary,
                                     outputCallback: nil, decompressionSessionOut: &session)
    }

    deinit { if let session { VTDecompressionSessionInvalidate(session) } }

    func decode(_ frame: LiveStreamEncodedFrame) -> CVPixelBuffer? {
        guard let session, let sample = LiveStreamVideoFormat.sample(avcc: frame.avcc, micros: frame.presentationMicros,
                                                                     format: format) else { return nil }
        var made: CVPixelBuffer?
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            if status == noErr { made = image }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return made
    }
}
