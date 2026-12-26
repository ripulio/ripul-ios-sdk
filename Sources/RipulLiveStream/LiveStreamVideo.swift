import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox
import QuartzCore

// MARK: - Codecs

/// What the pictures are coded in. H.264 unless the viewer says it takes HEVC.
public enum LiveStreamCodec: String, Sendable, CaseIterable {
    case h264
    case hevc
}

/// What a decoder needs before its first picture: an SPS and a PPS for H.264,
/// and a VPS before them for HEVC, in that order.
public struct LiveStreamParameterSets: Sendable, Equatable {
    public let codec: LiveStreamCodec
    public let sets: [Data]

    public init?(codec: LiveStreamCodec, sets: [Data]) {
        let least = codec == .h264 ? 2 : 3
        guard sets.count >= least, sets.count <= 8, sets.allSatisfy({ !$0.isEmpty && $0.count <= Int(UInt16.max) }) else {
            return nil
        }
        self.codec = codec
        self.sets = sets
    }
}

// MARK: - Encoding (the app's end)

/// One encoded picture, ready for `LiveStreamWire.video`.
public struct LiveStreamEncodedFrame: Sendable {
    public let keyframe: Bool
    public let presentationMicros: UInt64
    /// Length-prefixed (4-byte, big-endian) NAL units.
    public let avcc: Data
    /// Present on keyframes.
    public let parameters: LiveStreamParameterSets?
    /// This picture can be repaired from later, once the viewer has said it holds it
    /// (`LiveStreamEncoder.encode(_:micros:keyframe:acknowledged:refresh:)` takes the token back).
    public let longTermToken: Int?

    /// H.264 parameter sets, present on H.264 keyframes.
    public var parameterSets: (sps: Data, pps: Data)? {
        guard let parameters, parameters.codec == .h264 else { return nil }
        return (parameters.sets[0], parameters.sets[1])
    }
}

/// Video for a live picture: real time, no frame reordering (so nothing
/// waits on a later frame), low-latency rate control where the OS has it,
/// and a keyframe on request — a viewer joining or losing its place.
public final class LiveStreamEncoder: @unchecked Sendable {
    public let width: Int32
    public let height: Int32
    public let codec: LiveStreamCodec
    private var session: VTCompressionSession?
    private let output: @Sendable (LiveStreamEncodedFrame) -> Void
    private let dropped: (@Sendable (UInt64) -> Void)?
    private let lock = NSLock()
    private var inFlight = 0
    private var failed = 0
    private var produced = 0
    private var waitingSince: CFTimeInterval?

    /// Which encoder to ask for, and how. An encoder can take a picture and
    /// give none back: without hardware (the iOS Simulator has none) H.264
    /// encoders hold about 13 pictures before the first comes out, and a
    /// sender that waits for its picture never gives them that many. A sender
    /// that sees `stalledFor` grow moves on to the next kind.
    public enum Kind: String, Sendable, CaseIterable {
        /// Low-latency rate control: the one made for a live picture.
        case lowLatency
        /// Whatever encoder the system picks, in real time.
        case plain
        /// The system's pick, told after every picture to give back what it holds.
        case prompted
        /// No hardware, told the same.
        case software

        public var next: Kind? {
            switch self {
            case .lowLatency: .plain
            case .plain: .prompted
            case .prompted: .software
            case .software: nil
            }
        }

        /// Where to begin: a simulator has no hardware encoder to try.
        public static var first: Kind {
            #if targetEnvironment(simulator)
            .prompted
            #else
            .lowLatency
            #endif
        }

        /// After each picture, wait for the encoder to give back all it holds.
        /// About 9 ms a picture for the software encoder on a Mac, against
        /// nearly half a second of delay without.
        public var finishesEachPicture: Bool { self == .prompted || self == .software }

        fileprivate var specification: CFDictionary? {
            switch self {
            case .lowLatency: [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
            case .plain, .prompted: nil
            case .software:
                ["EnableHardwareAcceleratedVideoEncoder": false, "RequireHardwareAcceleratedVideoEncoder": false] as CFDictionary
            }
        }
    }

    /// The kind that was made: one later than asked for, if that one couldn't be.
    public private(set) var kind: Kind

    /// The quantiser's own range: how coarsely a picture is coded, from sharp to coarse.
    public static let finest = 1, coarsest = 51

    /// `output` is called on VideoToolbox's thread, once per encoded picture.
    ///
    /// HEVC is made only as the low-latency encoder: this throws where there is none, and the
    /// caller makes H.264 instead. `longTerm` asks for pictures the encoder can go back to
    /// (`LiveStreamEncodedFrame.longTermToken`).
    ///
    /// `dropped` is called with the time of a picture that won't come out. The low-latency encoder
    /// drops pictures to keep to its bitrate, and once it has felt short it drops every other one
    /// it is given, however far apart they come: a screen that changed once and stopped would
    /// never be seen. A sender gives it its newest picture again.
    public init(width: Int32, height: Int32, fps: Int, bitrate: Int, kind: Kind = .first,
                codec: LiveStreamCodec = .h264, longTerm: Bool = false,
                dropped: (@Sendable (UInt64) -> Void)? = nil,
                output: @escaping @Sendable (LiveStreamEncodedFrame) -> Void) throws {
        self.width = width
        self.height = height
        self.codec = codec
        self.output = output
        self.dropped = dropped
        self.kind = kind
        var created: VTCompressionSession?
        var status: OSStatus = -1
        var trying: Kind? = codec == .hevc ? .lowLatency : kind
        while let candidate = trying {
            status = VTCompressionSessionCreate(
                allocator: nil, width: width, height: height,
                codecType: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                encoderSpecification: candidate.specification, imageBufferAttributes: nil, compressedDataAllocator: nil,
                outputCallback: nil, refcon: nil, compressionSessionOut: &created)
            if status == noErr, created != nil {
                self.kind = candidate
                break
            }
            // Not everywhere (older OSes, some Macs): the next kind instead.
            trying = codec == .hevc ? nil : candidate.next
        }
        guard status == noErr, let created else {
            throw LiveStreamError.refused("No \(codec == .hevc ? "HEVC" : "H.264") encoder (\(status))")
        }
        session = created
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            // Give each picture back before taking the next. Hardware encoders
            // do anyway; the Simulator's hold a picture until they are given
            // more, which a sender that waits for its picture never does.
            kVTCompressionPropertyKey_MaxFrameDelayCount: 0,
            kVTCompressionPropertyKey_ProfileLevel: codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel
                                                                   : kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_ExpectedFrameRate: fps,
            kVTCompressionPropertyKey_AverageBitRate: bitrate,
            // Keyframes when asked (a viewer joining, or one whose decoder lost
            // its place), else rarely: the connection loses nothing, and on a
            // slow link each one is a burst that queues for a second.
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 20,
            // Written into the stream, so a viewer shows the colours the
            // senders capture in (sRGB) instead of guessing. Untagged, a
            // viewer's guess differed from the stills shown over the video, and
            // the picture brightened and dimmed as one replaced the other.
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_sRGB,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        for (key, value) in properties { VTSessionSetProperty(created, key: key, value: value as CFTypeRef) }
        if longTerm {
            // Not every encoder has them: without, a viewer that loses its place gets a keyframe.
            VTSessionSetProperty(created, key: kVTCompressionPropertyKey_EnableLTR, value: kCFBooleanTrue)
        }
        VTCompressionSessionPrepareToEncodeFrames(created)
    }

    deinit { invalidate() }

    /// Pictures handed to the encoder and not yet out.
    public var pending: Int { lock.withLock { inFlight } }

    /// The sender skips a capture rather than queue more than this many. Not
    /// one: an encoder that holds a picture until it is given the next would
    /// never give any back.
    public static let mostPending = 3

    /// Too many pictures are in it already: skip this capture.
    public var isBehind: Bool { pending >= Self.mostPending }

    /// Pictures the encoder turned away or couldn't encode.
    public var failures: Int { lock.withLock { failed } }

    /// Pictures it has given back.
    public var outputs: Int { lock.withLock { produced } }

    /// How long it has held a picture without giving one back; 0 when it holds none.
    public var stalledFor: TimeInterval {
        lock.withLock { waitingSince.map { CACurrentMediaTime() - $0 } ?? 0 }
    }

    /// `acknowledged` are the tokens of long-term pictures the viewer has said it holds, each
    /// passed once. `refresh` codes this picture from one of those alone, so a viewer that lost
    /// something since then can go on from here; with none acknowledged it comes as a keyframe.
    public func encode(_ buffer: CVPixelBuffer, micros: UInt64, keyframe: Bool,
                       acknowledged: [Int] = [], refresh: Bool = false) {
        guard let session else { return }
        lock.withLock {
            inFlight += 1
            if waitingSince == nil { waitingSince = CACurrentMediaTime() }
        }
        var options: [CFString: Any] = [:]
        if keyframe { options[kVTEncodeFrameOptionKey_ForceKeyFrame] = true }
        if refresh, !keyframe { options[kVTEncodeFrameOptionKey_ForceLTRRefresh] = true }
        if !acknowledged.isEmpty {
            options[kVTEncodeFrameOptionKey_AcknowledgedLTRTokens] = acknowledged.map { $0 as NSNumber }
        }
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: buffer, presentationTimeStamp: CMTime(value: CMTimeValue(micros), timescale: 1_000_000),
            duration: .invalid, frameProperties: options.isEmpty ? nil : options as CFDictionary, infoFlagsOut: nil
        ) { [weak self] status, _, sample in
            guard let self else { return }
            self.lock.withLock {
                self.inFlight -= 1
                self.waitingSince = self.inFlight > 0 ? CACurrentMediaTime() : nil
            }
            guard status == noErr, let sample, let frame = Self.frame(from: sample, micros: micros) else {
                self.lock.withLock { self.failed += 1 }
                self.dropped?(micros)
                return
            }
            self.lock.withLock { self.produced += 1 }
            self.output(frame)
        }
        if status != noErr {
            lock.withLock {
                inFlight -= 1
                failed += 1
                if inFlight == 0 { waitingSince = nil }
            }
            dropped?(micros)
        } else if kind.finishesEachPicture {
            VTCompressionSessionCompleteFrames(
                session, untilPresentationTimeStamp: CMTime(value: CMTimeValue(micros), timescale: 1_000_000))
        }
    }

    /// Changes the bitrate while encoding, from the next picture on: no new
    /// session and no keyframe, so a sender can follow its link several
    /// times a second.
    public func setBitrate(_ bitrate: Int) {
        guard let session else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
    }

    /// How coarse and how fine the next pictures may be; the whole range leaves it to the bitrate.
    ///
    /// A picture is no coarser than `coarsest` whatever that costs in bits. An encoder that can't
    /// keep to that and to its bitrate drops the picture, so a low limit goes with a high bitrate.
    /// Nor is it finer than `finest`: the encoder moves away from its last quality only gradually,
    /// so the first picture of movement after a sharp one would otherwise be as sharp, and huge.
    /// Encoders without the settings ignore them.
    public func setQuality(coarsest: Int = LiveStreamEncoder.coarsest, finest: Int = LiveStreamEncoder.finest) {
        guard let session else { return }
        let top = min(max(coarsest, Self.finest), Self.coarsest)
        // The two must never cross, even between the calls.
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MinAllowedFrameQP, value: Self.finest as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxAllowedFrameQP, value: top as CFNumber)
        if finest > Self.finest {
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MinAllowedFrameQP, value: min(finest, top) as CFNumber)
        }
    }

    /// How many pictures a second to share the bitrate between, from the next one on.
    public func setFrameRate(_ fps: Int) {
        guard let session else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: max(fps, 1) as CFNumber)
    }

    public func invalidate() {
        guard let session else { return }
        self.session = nil
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
    }

    static func frame(from sample: CMSampleBuffer, micros: UInt64) -> LiveStreamEncodedFrame? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let keyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        let token = (attachments?.first?[kVTSampleAttachmentKey_RequireLTRAcknowledgementToken] as? NSNumber)?.intValue
        let length = CMBlockBufferGetDataLength(block)
        var avcc = Data(count: length)
        let copied = avcc.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        let parameters = keyframe ? CMSampleBufferGetFormatDescription(sample).flatMap(LiveStreamVideoFormat.parameters) : nil
        return LiveStreamEncodedFrame(keyframe: keyframe, presentationMicros: micros, avcc: avcc,
                                      parameters: parameters, longTermToken: token)
    }
}

// MARK: - Decoding (a viewer's end)

/// Turns received `format` and `video` payloads into sample buffers a
/// display layer (or a decompression session) takes.
public enum LiveStreamVideoFormat {
    public static func description(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        LiveStreamParameterSets(codec: .h264, sets: [sps, pps]).flatMap(description)
    }

    public static func description(_ parameters: LiveStreamParameterSets) -> CMVideoFormatDescription? {
        var format: CMVideoFormatDescription?
        // One block holds every set, so the pointers stay good for the whole call.
        let bytes = [UInt8](parameters.sets.joined())
        let sizes = parameters.sets.map(\.count)
        let status = bytes.withUnsafeBufferPointer { block -> OSStatus in
            var pointers: [UnsafePointer<UInt8>] = []
            var offset = 0
            for size in sizes {
                pointers.append(block.baseAddress! + offset)
                offset += size
            }
            switch parameters.codec {
            case .h264:
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: sizes.count, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            case .hevc:
                return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: nil, parameterSetCount: sizes.count, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
            }
        }
        return status == noErr ? format : nil
    }

    /// The parameter sets in an encoder's own description of its pictures.
    static func parameters(_ format: CMFormatDescription) -> LiveStreamParameterSets? {
        let codec: LiveStreamCodec = CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC ? .hevc : .h264
        func set(_ index: Int, count: UnsafeMutablePointer<Int>?) -> Data? {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = codec == .hevc
                ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: count, nalUnitHeaderLengthOut: nil)
                : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: count, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let pointer else { return nil }
            return Data(bytes: pointer, count: size)
        }
        var count = 0
        guard let first = set(0, count: &count), count > 0 else { return nil }
        let rest = (1..<max(count, 1)).compactMap { set($0, count: nil) }
        guard rest.count == count - 1 else { return nil }
        return LiveStreamParameterSets(codec: codec, sets: [first] + rest)
    }

    /// The picture's size in pixels.
    public static func dimensions(_ format: CMVideoFormatDescription) -> (width: Int, height: Int) {
        let size = CMVideoFormatDescriptionGetDimensions(format)
        return (Int(size.width), Int(size.height))
    }

    /// A sample buffer marked for immediate display: a live picture is shown
    /// as soon as it's decoded, never scheduled against a clock.
    public static func sample(avcc: Data, micros: UInt64, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: avcc.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: avcc.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(micros), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var size = avcc.count
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
        ) == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
