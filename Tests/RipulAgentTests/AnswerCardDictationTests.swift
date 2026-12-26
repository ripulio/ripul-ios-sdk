import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulLiveStream

@available(iOS 26.0, macOS 26.0, *)
@MainActor
private final class StubCardSpeechProvider: BufferedConversationSpeechProviding {
    let id: String
    var label: String { id }
    var starts: [@MainActor (SpeechService.TranscriptionEvent) -> Void] = []
    var stopCount = 0
    var emitEndedOnStop = true
    var startError: Error?
    var bufferedConversationTranscription = true
    var onStart: (() -> Void)?
    var onFinish: (() async throws -> Void)?

    init(_ id: String) { self.id = id }

    func listVoices() async throws -> [SpeechService.Voice] { [] }
    func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {}
    func stopSpeaking() {}
    func pauseSpeaking() {}
    func resumeSpeaking() {}

    func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {
        starts.append(onEvent)
        onStart?()
        if let startError { throw startError }
    }

    func finishBufferedTranscription() async throws {
        try await onFinish?()
    }

    func stopTranscription() {
        stopCount += 1
        if emitEndedOnStop {
            starts.last?(.ended)
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
@MainActor
private final class StubUnbufferedSpeechProvider: NativeSpeechProviding {
    let id: String
    var label: String { id }
    var starts: [@MainActor (SpeechService.TranscriptionEvent) -> Void] = []
    var stopCount = 0
    var onStart: (() -> Void)?

    init(_ id: String) { self.id = id }

    func listVoices() async throws -> [SpeechService.Voice] { [] }
    func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {}
    func stopSpeaking() {}
    func pauseSpeaking() {}
    func resumeSpeaking() {}

    func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {
        starts.append(onEvent)
        onStart?()
    }

    func stopTranscription() {
        stopCount += 1
        starts.last?(.ended)
    }
}

@MainActor
final class AnswerCardDictationTests: XCTestCase {
    func testStreamsLiveDraftPreservingExistingTypedText() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        var now: TimeInterval = 100
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand },
            clock: { now }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = ["card-1": "Use option B"]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.toggle(
            itemId: "card-1",
            existingText: drafts["card-1"] ?? "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.connectionReady)
        cb(.partial("because it is faster"))
        XCTAssertEqual(drafts["card-1"], "Use option B because it is faster")
        XCTAssertTrue(controller.captureLive)

        cb(.committed("because it is much faster."))
        XCTAssertEqual(drafts["card-1"], "Use option B because it is much faster.")

        cb(.partial("Also update the docs"))
        XCTAssertEqual(drafts["card-1"], "Use option B because it is much faster. Also update the docs")
        XCTAssertTrue(sent.isEmpty)
    }

    func testSendCommandAutoSendsAndStripsClosingPhraseAfterQuietGap() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        var now: TimeInterval = 100
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand },
            clock: { now }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.connectionReady)
        cb(.audioLevel(0.05))
        cb(.partial("Go with teal please. Send command."))
        XCTAssertEqual(drafts["card-1"], "Go with teal please. Send command.")

        // Still within the 0.7s gap: must not send yet.
        now = 100.4
        cb(.audioLevel(0.002))
        controller.evaluateSilenceNow()
        XCTAssertTrue(sent.isEmpty)

        // Quiet gap reached with fresh audio: drains buffered stream, strips phrase, sends.
        let sentExpectation = expectation(description: "Answer sent")
        provider.onFinish = {
            cb(.committed("Go with teal please. Send command."))
        }
        now = 100.8
        cb(.audioLevel(0.002))
        // Re-bind send notification cleanly via another test step or poll briefly after evaluateSilenceNow
        controller.evaluateSilenceNow()
        for _ in 0..<40 where sent.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        if !sent.isEmpty { sentExpectation.fulfill() }
        await fulfillment(of: [sentExpectation], timeout: 1)

        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.0, "card-1")
        XCTAssertEqual(sent.first?.1, "Go with teal please.")
        XCTAssertEqual(drafts["card-1"], "Go with teal please.")
        XCTAssertFalse(controller.isListening)
    }

    func testSendCommandModeDoesNotAutoSendOnPauseWithoutClosingPhrase() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        var now: TimeInterval = 50
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand },
            clock: { now }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.connectionReady)
        cb(.partial("Wait let me think about this"))
        now = 60
        cb(.audioLevel(0.001))
        controller.evaluateSilenceNow()

        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(controller.isListening(to: "card-1"))
        XCTAssertEqual(drafts["card-1"], "Wait let me think about this")
    }

    func testFalsePositivePartialClosingPhraseContinuesListeningAfterDrain() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        var now: TimeInterval = 200
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand },
            clock: { now }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        var sent: [(String, String)] = []

        let firstStart = expectation(description: "First capture")
        let restart = expectation(description: "Restart after false positive")
        provider.onStart = {
            if provider.starts.count == 1 { firstStart.fulfill() }
            if provider.starts.count == 2 { restart.fulfill() }
        }
        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [firstStart], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.connectionReady)
        cb(.partial("Keep the setting. Send command."))
        provider.onFinish = {
            // Authoritative final transcript revised the ending: no closing command.
            cb(.committed("Keep the setting and comment on the PR."))
        }
        now = 201.0
        cb(.audioLevel(0.001))
        controller.evaluateSilenceNow()

        await fulfillment(of: [restart], timeout: 1)
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(controller.isListening(to: "card-1"))
        XCTAssertEqual(drafts["card-1"], "Keep the setting and comment on the PR.")
    }

    func testAutomaticModeWaitsForSpokenWordalderbaysOnPause() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubUnbufferedSpeechProvider("apple")
        var now: TimeInterval = 10
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            sendMode: { .automatic },
            clock: { now }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = ["card-1": "Pre-typed"]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.start(
            itemId: "card-1",
            existingText: "Pre-typed",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        // Before speaking anything, silence must NOT auto-send the pre-typed draft.
        now = 15
        cb(.audioLevel(0.001))
        controller.evaluateSilenceNow()
        XCTAssertTrue(sent.isEmpty)

        // After speaking, a 1.8s pause sends the combined text.
        cb(.partial("answer"))
        now = 17.0
        cb(.audioLevel(0.001))
        controller.evaluateSilenceNow()
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.1, "Pre-typed answer")
        XCTAssertFalse(controller.isListening)
    }

    func testTappingMicAgainDrainsAndKeepsDraftWithoutSending() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.toggle(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.connectionReady)
        cb(.partial("Ship both apps"))
        provider.onFinish = {
            cb(.committed("Ship both apps today."))
        }

        // Second tap on mic stops and preserves the drained text without sending.
        controller.toggle(
            itemId: "card-1",
            existingText: drafts["card-1"] ?? "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        for _ in 0..<40 where controller.isListening {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertFalse(controller.isListening)
        XCTAssertEqual(drafts["card-1"], "Ship both apps today.")
        XCTAssertTrue(sent.isEmpty)
    }

    func testManualFinishAndSendDrainsAndPreservesFullText() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.connectionReady)
        cb(.partial("Run the send command"))
        provider.onFinish = {
            cb(.committed("Run the send command."))
        }

        controller.finishAndSend(for: "card-1", fallbackText: drafts["card-1"] ?? "")
        for _ in 0..<40 where sent.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.1, "Run the send command.")
        XCTAssertFalse(controller.isListening)
    }

    func testCancelStopsCaptureAndIgnoresLateCallbacks() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand }
        )

        var drafts: [String: String] = [:]
        var sent: [(String, String)] = []

        let started = expectation(description: "Capture starts")
        provider.onStart = { started.fulfill() }
        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { sent.append(($0, $1)) }
        )
        await fulfillment(of: [started], timeout: 1)

        let cb = try XCTUnwrap(provider.starts.last)
        cb(.partial("Draft so far"))
        controller.cancel()

        // Late events after cancel must not mutate drafts or send.
        cb(.committed("Stale words"))
        XCTAssertEqual(drafts["card-1"], "Draft so far")
        XCTAssertTrue(sent.isEmpty)
        XCTAssertFalse(controller.isListening)
        XCTAssertEqual(provider.stopCount, 1)
    }

    func testStartupFailureBeforeConnectionFallsBackToAppleOnce() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let cloud = StubCardSpeechProvider("elevenlabs")
        let apple = StubUnbufferedSpeechProvider("apple")
        let controller = AnswerCardDictationController(
            transcriptionProvider: cloud,
            fallback: apple,
            sendMode: { .sendCommand }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        let cloudStarted = expectation(description: "Cloud starts")
        cloud.onStart = { cloudStarted.fulfill() }
        let appleStarted = expectation(description: "Apple fallback starts")
        apple.onStart = { appleStarted.fulfill() }

        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { _, _ in }
        )
        await fulfillment(of: [cloudStarted], timeout: 1)
        cloud.starts.last?(.error("Connection refused"))

        await fulfillment(of: [appleStarted], timeout: 1)
        apple.starts.last?(.partial("Fallback works"))
        XCTAssertEqual(drafts["card-1"], "Fallback works")
        XCTAssertTrue(controller.isListening(to: "card-1"))
    }

    func testPostConnectionCloudFailureDoesNotFallBackAndKeepsDraft() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let cloud = StubCardSpeechProvider("elevenlabs")
        let apple = StubUnbufferedSpeechProvider("apple")
        let controller = AnswerCardDictationController(
            transcriptionProvider: cloud,
            fallback: apple,
            sendMode: { .sendCommand }
        )
        defer { controller.cancel() }

        var drafts: [String: String] = [:]
        let cloudStarted = expectation(description: "Cloud starts")
        cloud.onStart = { cloudStarted.fulfill() }

        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { drafts[$0] = $1 },
            onSend: { _, _ in }
        )
        await fulfillment(of: [cloudStarted], timeout: 1)

        let cb = try XCTUnwrap(cloud.starts.last)
        cb(.connectionReady)
        cb(.partial("Saved words"))
        cb(.error("Socket dropped"))

        XCTAssertTrue(apple.starts.isEmpty)
        XCTAssertFalse(controller.isListening)
        XCTAssertEqual(drafts["card-1"], "Saved words")
        XCTAssertNotNil(controller.errorNotice(for: "card-1"))
    }

    func testMicrophonePermissionErrorSurfacesWarningAndNeverStartsCapture() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let provider = StubCardSpeechProvider("elevenlabs")
        provider.startError = ElevenLabsNativeSpeechProvider.ProviderError.microphoneDenied
        let controller = AnswerCardDictationController(
            transcriptionProvider: provider,
            fallback: StubUnbufferedSpeechProvider("apple"),
            sendMode: { .sendCommand }
        )

        let started = expectation(description: "Attempted start")
        provider.onStart = { started.fulfill() }
        controller.start(
            itemId: "card-1",
            existingText: "",
            onDraftChange: { _, _ in },
            onSend: { _, _ in }
        )
        await fulfillment(of: [started], timeout: 1)
        for _ in 0..<20 where controller.microphoneWarning == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(controller.microphoneWarning, "Microphone permission denied")
        XCTAssertFalse(controller.isListening)
    }
}
