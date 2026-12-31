import XCTest
@testable import RipulAgentCore

@available(iOS 26.0, macOS 26.0, *)
final class LocalStreamingSpeechTests: XCTestCase {

    @MainActor
    func testFactoryRoutesToRegisteredLocalSTTProviders() async throws {
        let oldStore = SpeechPreferences.store
        let suite = "local-stt-test-" + UUID().uuidString
        SpeechPreferences.store = UserDefaults(suiteName: suite)!
        defer {
            SpeechPreferences.store.removePersistentDomain(forName: suite)
            SpeechPreferences.store = oldStore
        }

        let dummyBackend = LocalSTTBackend(
            isInstalled: { true },
            ensureInstalled: { onStatus in
                onStatus(.downloading(0.5))
                onStatus(.loading)
            },
            startSession: { _, _, _ in
                LocalSTTSession(
                    feedSamples: { _ in },
                    finish: { "hello ripul" },
                    cancel: {}
                )
            }
        )

        LocalStreamingSpeechProvider.registerBackend(dummyBackend, for: LocalStreamingSpeechProvider.fluidAudioID)
        LocalStreamingSpeechProvider.registerBackend(dummyBackend, for: LocalStreamingSpeechProvider.voxtralID)

        SpeechPreferences.store.set(LocalStreamingSpeechProvider.fluidAudioID, forKey: SpeechPreferences.dictationProviderKey)
        XCTAssertEqual(NativeSpeechProviderFactory.dictation(tokenProvider: { nil }).id, LocalStreamingSpeechProvider.fluidAudioID)

        SpeechPreferences.store.set(LocalStreamingSpeechProvider.voxtralID, forKey: SpeechPreferences.dictationProviderKey)
        XCTAssertEqual(NativeSpeechProviderFactory.dictation(tokenProvider: { nil }).id, LocalStreamingSpeechProvider.voxtralID)

        // TTS calls on STT-only providers must fail cleanly rather than silently no-oping.
        do {
            try await LocalStreamingSpeechProvider.voxtral.speak(text: "hi", voiceId: nil, onPlaybackEnd: nil)
            XCTFail("Expected ttsUnsupported error")
        } catch LocalStreamingSpeechProvider.ProviderError.ttsUnsupported {
            // Expected
        }
    }

    @MainActor
    func testModelStoreTransitionsAndDeduplication() async throws {
        let store = LocalSTTModelStore(
            id: "test-stt",
            modelDisplayName: "Test STT",
            sizeHint: "~100 MB"
        )
        XCTAssertFalse(store.isAvailable)

        let counter = CallCounter()
        store.registerBackend(LocalSTTBackend(
            isInstalled: { false },
            ensureInstalled: { onStatus in
                await counter.increment()
                onStatus(.downloading(0.25))
                try? await Task.sleep(nanoseconds: 50_000_000)
                onStatus(.loading)
            },
            startSession: { _, _, _ in
                LocalSTTSession(feedSamples: { _ in }, finish: { "" }, cancel: {})
            }
        ))

        XCTAssertTrue(store.isAvailable)

        async let first: Void = store.ensureInstalled()
        async let second: Void = store.ensureInstalled()
        _ = try await (first, second)

        XCTAssertEqual(store.status, .ready)
        let calls = await counter.value
        XCTAssertEqual(calls, 1, "Concurrent ensureInstalled calls should deduplicate")
    }
}

private actor CallCounter {
    var value = 0
    func increment() { value += 1 }
}
