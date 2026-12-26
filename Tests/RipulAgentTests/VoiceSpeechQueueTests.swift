import XCTest
@testable import RipulAgentCore
@testable import RipulLiveStream

final class VoiceSpeechQueueTests: XCTestCase {
    func testAttributionFormatsBackgroundTitlesDeduplicatesConsecutiveAndRejectsRawIds() {
        let active = VoiceSpeechAttribution.spokenText(
            for: VoiceAgentSpeech(text: "Checking the logs.", callerChatId: "cli_active", callerTitle: "Active"),
            fromActiveChat: true,
            resolvedTitle: "Active",
            previousSpeakerKey: nil
        )
        XCTAssertEqual(active.text, "Checking the logs.")

        let bgFirst = VoiceSpeechAttribution.spokenText(
            for: VoiceAgentSpeech(text: "iOS build shipped.", callerChatId: "cli_build", callerTitle: "Build Monitor"),
            fromActiveChat: false,
            resolvedTitle: "Build Monitor",
            previousSpeakerKey: active.speakerKey
        )
        XCTAssertEqual(bgFirst.text, "From Build Monitor: iOS build shipped.")

        let bgSecond = VoiceSpeechAttribution.spokenText(
            for: VoiceAgentSpeech(text: "OTA verified.", callerChatId: "cli_build", callerTitle: "Build Monitor"),
            fromActiveChat: false,
            resolvedTitle: "Build Monitor",
            previousSpeakerKey: bgFirst.speakerKey
        )
        XCTAssertEqual(bgSecond.text, "OTA verified.", "Consecutive utterances from the same background chat should not repeat the prefix")

        let bgAlreadyPrefixed = VoiceSpeechAttribution.spokenText(
            for: VoiceAgentSpeech(text: "From Build Monitor: already prefixed.", callerChatId: "cli_build", callerTitle: "Build Monitor"),
            fromActiveChat: false,
            resolvedTitle: "Build Monitor",
            previousSpeakerKey: nil
        )
        XCTAssertEqual(bgAlreadyPrefixed.text, "From Build Monitor: already prefixed.")

        let rawIdFallback = VoiceSpeechAttribution.spokenText(
            for: VoiceAgentSpeech(text: "Done.", callerChatId: "cli_9999", callerTitle: "cli_9999"),
            fromActiveChat: false,
            resolvedTitle: "cli_9999",
            previousSpeakerKey: nil
        )
        XCTAssertEqual(rawIdFallback.text, "From another chat: Done.")
        XCTAssertNil(VoiceSpeechAttribution.cleanTitle("49dbc4de-1234-5678-9abc-def012345678"))
        XCTAssertNil(VoiceSpeechAttribution.cleanTitle("cli_49dbc4de"))
    }

    @MainActor
    func testReadBackPlaysTheAnswerOnceWithoutSubmittingAndListensAgain() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        var submissions: [String] = []
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) {
            submissions.append($0)
            return true
        }
        let previous = RipulVoiceModeRequest.readBack
        defer {
            controller.stop()
            RipulVoiceModeRequest.readBack = previous
        }
        RipulVoiceModeRequest.readBack = { words in
            guard words == "Read the last update" else { return nil }
            return VoiceModeController.replyForReadBack("<spoken>Short version.</spoken> The **tests** passed.")
        }
        try await sendUserTurn("Read the last update", into: controller, mic: mic)
        try await waitFor { controller.phase == .speaking && !tts.spoken.isEmpty }
        XCTAssertEqual(tts.spoken, ["The tests passed."])
        XCTAssertTrue(submissions.isEmpty)
        XCTAssertGreaterThanOrEqual(mic.stopCount, 1)
        tts.finishCurrent()
        try await waitFor { controller.phase == .listening && mic.starts.count == 2 }
        try await sendUserTurn("Run the tests again", into: controller, mic: mic)
        try await waitFor { !submissions.isEmpty }
        XCTAssertEqual(submissions, ["Run the tests again"])
    }

    @MainActor
    func testSpeakWhileListeningAndQuietClosesMicPlaysAndReopensMic() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer { controller.stop() }
        controller.beginListening(keepText: false)
        try await waitFor { !mic.starts.isEmpty && controller.phase == .listening }
        mic.starts.last?(.connectionReady)

        // Normal listening (NOT mid-task steer): incoming speech must close the
        // mic first, never play into a live capture, then reopen once done.
        XCTAssertFalse(controller.steer.listeningMidTask)
        let delivery = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Build finished.", callerChatId: "cli_active"))
        XCTAssertEqual(delivery, .spoken)
        XCTAssertEqual(controller.phase, .thinking)
        XCTAssertEqual(mic.stopCount, 1, "Mic must be stopped before playing TTS")
        try await waitFor { tts.spoken.count == 1 }
        XCTAssertEqual(tts.spoken, ["Build finished."])

        tts.finishCurrent()
        try await waitFor { controller.phase == .listening }
        XCTAssertEqual(mic.starts.count, 2, "Mic should reopen once queued speech finishes")
    }

    @MainActor
    func testSpeakWhileUserHasTranscriptTextQueuesWithoutInterruptingMicAndDrainsFIFOOnSend() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer { controller.stop() }
        controller.activeChatIdProbe = { ["cli_active"] }
        controller.beginListening(keepText: false)
        try await waitFor { !mic.starts.isEmpty && controller.phase == .listening }
        mic.starts.last?(.connectionReady)
        mic.starts.last?(.partial("Can you check the logs"))

        let first = controller.handleAgentSpeech(VoiceAgentSpeech(text: "First note.", callerChatId: "cli_active"))
        let second = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Second note.", callerChatId: "cli_build", callerTitle: "Build Monitor"))
        guard case .queued = first, case .queued = second else {
            return XCTFail("Both utterances should queue while the user is speaking, got \(first) and \(second)")
        }
        XCTAssertEqual(controller.phase, .listening)
        XCTAssertEqual(mic.stopCount, 0, "Mic must stay open while the user speaks")
        XCTAssertTrue(tts.spoken.isEmpty, "TTS must not play into an active microphone")
        XCTAssertEqual(controller.queuedAgentSpeechCount, 2)

        // User finishes speaking and sends -> enters thinking and drains both held items in FIFO order.
        mic.starts.last?(.committed("Can you check the logs"))
        controller.sendNow()
        try await waitFor { tts.spoken.count == 1 }
        XCTAssertEqual(controller.phase, .thinking)
        XCTAssertEqual(tts.spoken, ["First note."])

        tts.finishCurrent()
        try await waitFor { tts.spoken.count == 2 }
        XCTAssertEqual(tts.spoken, ["First note.", "From Build Monitor: Second note."])

        tts.finishCurrent()
        try await Task.sleep(nanoseconds: 150_000_000)
        // New turn is still running in `.thinking`, so mic stays shut waiting on the reply.
        XCTAssertEqual(controller.phase, .thinking)
    }

    @MainActor
    func testRecentMicEnergyProtectsEarlySpeechBeforeTranscriptArrivesAndDrainsOnceQuiet() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        var clock: TimeInterval = 100.0
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer { controller.stop() }
        controller.clockProbe = { clock }
        controller.beginListening(keepText: false)
        try await waitFor { !mic.starts.isEmpty && controller.phase == .listening }
        mic.starts.last?(.connectionReady)

        // Loud voice frame arrives before any STT partial text.
        mic.starts.last?(.audioLevel(0.08))
        clock = 100.4
        let delivery = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Heads up."))
        guard case .queued = delivery else {
            return XCTFail("Speech must queue while recent voice energy is present, got \(delivery)")
        }
        XCTAssertEqual(controller.phase, .listening)
        XCTAssertTrue(tts.spoken.isEmpty)

        // Still inside the 1.5 s grace window: evaluateSilence must keep holding it.
        clock = 101.0
        controller.evaluateSilence()
        XCTAssertEqual(controller.phase, .listening)
        XCTAssertTrue(tts.spoken.isEmpty)

        // Past the 1.5 s grace window with no transcript words: safe to close mic, play, and reopen.
        clock = 102.0
        controller.evaluateSilence()
        XCTAssertEqual(controller.phase, .thinking)
        try await waitFor { tts.spoken == ["Heads up."] }

        tts.finishCurrent()
        try await waitFor { controller.phase == .listening }
    }

    @MainActor
    func testConcurrentMultiAgentSpeakCallsSerializeFIFOAndNeverCutEachOtherOff() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer { controller.stop() }
        controller.activeChatIdProbe = { ["cli_active"] }
        try await sendUserTurn("Run the check", into: controller, mic: mic)
        try await waitFor { controller.phase == .thinking }

        let d1 = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Checking the diff.", callerChatId: "cli_active"))
        let d2 = controller.handleAgentSpeech(VoiceAgentSpeech(text: "iOS build shipped.", callerChatId: "cli_build", callerTitle: "Build Monitor"))
        let d3 = controller.handleAgentSpeech(VoiceAgentSpeech(text: "OTA verified.", callerChatId: "cli_build", callerTitle: "Build Monitor"))
        let d4 = controller.handleAgentSpeech(VoiceAgentSpeech(text: "All tests green.", callerChatId: "cli_tests", callerTitle: "Test Runner"))
        let d5 = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Diff looks good.", callerChatId: "cli_active"))

        XCTAssertEqual(d1, .spoken)
        for d in [d2, d3, d4, d5] {
            guard case .queued = d else { return XCTFail("Expected queued, got \(d)") }
        }

        let expected = [
            "Checking the diff.",
            "From Build Monitor: iOS build shipped.",
            "OTA verified.",
            "From Test Runner: All tests green.",
            "Diff looks good.",
        ]
        for (index, text) in expected.enumerated() {
            try await waitFor { tts.spoken.count == index + 1 }
            XCTAssertEqual(tts.spoken[index], text)
            XCTAssertEqual(tts.stopCount, 0, "Queued speech must never preempt an in-flight utterance")
            tts.finishCurrent()
        }
        XCTAssertEqual(tts.spoken, expected)
    }

    @MainActor
    func testBackgroundAgentNeverSetsActiveTurnSpokeOrResolvesActiveSteer() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer {
            controller.stop()
            VoiceModeCoordinator.shared.endSession()
        }
        controller.activeChatIdProbe = { ["cli_active"] }
        controller.agentRunningProbe = { true }
        controller.handleRunningChange(true)

        try await sendUserTurn("Quick question", into: controller, mic: mic)
        try await waitFor { controller.phase == .thinking }
        XCTAssertTrue(controller.steer.awaitingAnswer)
        XCTAssertFalse(VoiceModeCoordinator.shared.spokeThisTurn)

        // Background agent passes answer: true — must play attributed, but must NOT
        // mark spokeThisTurn or resolve the active chat's steer exchange.
        _ = controller.handleAgentSpeech(VoiceAgentSpeech(
            text: "Canary finished.",
            answer: true,
            callerChatId: "cli_bg",
            callerTitle: "Canary"
        ))
        try await waitFor { tts.spoken == ["From Canary: Canary finished."] }
        XCTAssertFalse(VoiceModeCoordinator.shared.spokeThisTurn)
        XCTAssertTrue(controller.steer.awaitingAnswer)
        tts.finishCurrent()
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(controller.phase, .thinking, "Background agent answer must not reopen the active chat's mic")
    }

    @MainActor
    func testTapToSkipAdvancesThroughQueueAndReopensMicAfterLast() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer { controller.stop() }
        controller.activeChatIdProbe = { ["cli_active"] }
        controller.beginListening(keepText: false)
        try await waitFor { !mic.starts.isEmpty && controller.phase == .listening }
        mic.starts.last?(.connectionReady)

        _ = controller.handleAgentSpeech(VoiceAgentSpeech(text: "First.", callerChatId: "cli_active"))
        _ = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Second.", callerChatId: "cli_active"))
        try await waitFor { tts.spoken == ["First."] }

        // First tap skips "First." and immediately starts "Second.".
        controller.handleTap()
        try await waitFor { tts.spoken == ["First.", "Second."] }

        // Second tap skips "Second." and reopens the mic since queue is now empty.
        controller.handleTap()
        try await waitFor { controller.phase == .listening }
    }

    @MainActor
    func testSpeakWhilePausedQueuesAndDrainsOnResume() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        defer { controller.stop() }
        controller.beginListening(keepText: false)
        try await waitFor { !mic.starts.isEmpty && controller.phase == .listening }
        mic.starts.last?(.connectionReady)

        controller.pauseConversation()
        try await waitFor { controller.phase == .paused }

        let delivery = controller.handleAgentSpeech(VoiceAgentSpeech(text: "Arrived while paused."))
        guard case .queued = delivery else { return XCTFail("Expected queued while paused, got \(delivery)") }
        XCTAssertTrue(tts.spoken.isEmpty)

        controller.resumeConversation()
        try await waitFor { tts.spoken == ["Arrived while paused."] }
        tts.finishCurrent()
        try await waitFor { controller.phase == .listening }
    }

    @MainActor
    func testSpeakToolReportsNotListeningSpokenAndQueuedThroughCoordinator() async throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip() }
        VoiceModeCoordinator.shared.endSession()
        let tool = SpeakTool()

        let inactive = try await tool.execute(args: ["text": "Hello"]) as? [String: Any]
        XCTAssertEqual(inactive?["spoken"] as? Bool, false)

        let mic = QueueStubSTT()
        let tts = QueueStubTTS()
        let controller = VoiceModeController(transcriptionProvider: mic, fallback: QueueStubSTT(), ttsProvider: tts) { _ in true }
        VoiceModeCoordinator.shared.beginSession { [weak controller] speech in
            controller?.handleAgentSpeech(speech) ?? .notListening
        }
        defer {
            controller.stop()
            VoiceModeCoordinator.shared.endSession()
        }
        controller.activeChatIdProbe = { ["cli_active"] }
        try await sendUserTurn("Go", into: controller, mic: mic)
        try await waitFor { controller.phase == .thinking }

        let first = try await tool.execute(args: [
            "text": "Starting now.",
            "_callerChatId": "cli_active",
            "_callerTitle": "Main Chat",
        ]) as? [String: Any]
        XCTAssertEqual(first?["spoken"] as? Bool, true)
        XCTAssertNil(first?["queued"])

        let second = try await tool.execute(args: [
            "text": "Deploy finished.",
            "_callerChatId": "cli_deploy",
            "_callerTitle": "Deploy Bot",
        ]) as? [String: Any]
        XCTAssertEqual(second?["spoken"] as? Bool, true)
        XCTAssertEqual(second?["queued"] as? Bool, true)

        try await waitFor { tts.spoken == ["Starting now."] }
        tts.finishCurrent()
        try await waitFor { tts.spoken == ["Starting now.", "From Deploy Bot: Deploy finished."] }
    }

    @available(iOS 26.0, macOS 26.0, *)
    @MainActor
    private func sendUserTurn(_ words: String, into controller: VoiceModeController, mic: QueueStubSTT) async throws {
        if controller.phase != .listening { controller.beginListening(keepText: false) }
        try await waitFor { !mic.starts.isEmpty && controller.phase == .listening }
        let callback = try XCTUnwrap(mic.starts.last)
        callback(.connectionReady)
        callback(.committed(words))
        controller.sendNow()
    }

    @MainActor
    private func waitFor(seconds: Double = 2, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
@MainActor
private final class QueueStubSTT: BufferedConversationSpeechProviding {
    let id = "stub-stt"
    var label: String { id }
    var starts: [(@MainActor (SpeechService.TranscriptionEvent) -> Void)] = []
    var stopCount = 0
    var bufferedConversationTranscription = true
    func finishBufferedTranscription() async throws {}
    func listVoices() async throws -> [SpeechService.Voice] { [] }
    func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {}
    func stopSpeaking() {}
    func pauseSpeaking() {}
    func resumeSpeaking() {}
    func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {
        starts.append(onEvent)
    }
    func stopTranscription() {
        stopCount += 1
        starts.last?(.ended)
    }
}

@available(iOS 26.0, macOS 26.0, *)
@MainActor
private final class QueueStubTTS: NativeSpeechProviding {
    let id = "stub-tts"
    var label: String { id }
    var spoken: [String] = []
    var stopCount = 0
    private var currentEnd: (@MainActor () -> Void)?

    func listVoices() async throws -> [SpeechService.Voice] { [] }
    func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {
        spoken.append(text)
        currentEnd = onPlaybackEnd
    }
    func finishCurrent() {
        let end = currentEnd
        currentEnd = nil
        end?()
    }
    func stopSpeaking() {
        stopCount += 1
        currentEnd = nil
    }
    func pauseSpeaking() {}
    func resumeSpeaking() {}
    func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {}
    func stopTranscription() {}
}
