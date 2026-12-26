import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// Every Native Chat Performance option's default, written out so a review sees each one and any
/// change to it (22 November 2026: ten options described as off until measured had been on for
/// days, because the defaults were "on unless listed"). `defaultsOn` is an exhaustive switch, so a
/// new option does not compile without a default; this table makes it fail here until it is
/// listed too, with the value its note promises.
final class NativeChatPerformanceDefaultsTests: XCTestCase {
    #if os(iOS) && !targetEnvironment(macCatalyst)
    private static let glassToolsDefault = false
    #else
    private static let glassToolsDefault = true
    #endif
    /// On: the new behaviour is what every phone runs. Off: proved on a phone first, or found to
    /// cost more than it saves.
    static let expected: [String: Bool] = [
        "slowLoops": true,
        "pacedSpinners": true,
        "incrementalRows": true,
        "leanForwarding": true,
        "nearPlacement": true,
        "gentleTrim": true,
        "glassToolButtons": glassToolsDefault,
        "coastTouchStops": true,
        "quietDrawer": true,
        "quietPageUnderChat": true,
        "composerOneGlass": true,
        "tabBarOneGlass": true,
        "moveOnlyNearRows": true,
        "pulsesFollowTab": true,
        "voiceStartOffMain": true,
        "composerFilledButtons": true,
        "chatLayerListPicture": true,
        "chatLayerListPictureHold": true,
        "fastObservationDates": true,
        "voiceModeLeaf": true,
        "prewarmListedChats": true,
        "coveredListIdle": true,
        "rowStrutCache": true,
        "sessionRowLayoutCache": false,
        "listPulseHalfRate": true,
        "shortChatsRestAtEnd": true,
        "groupBubbleCache": true,
        "tightWindow": true,
        "holdPassedRows": true,
        "topBarGlassGroup": true,
        "topBarNoOuterBlur": true,
        "agesPauseWhileScrolling": true,
        "layoutCheckRelayout": false,
        "switcherKeepsChatCover": true,
        "turnInsetsFromOwnPose": false,
        "chatCoverInPlace": true,
        "toolStripGlassGroup": true,
        "toolStripFramesByGeometryChange": true,
        "scrollButtonFadeOnly": true,
        "warmAroundTouches": false,
        "edgeExposureOncePerTouch": true,
        "consoleLogsWaitForRest": true,
        "screenShownLeaves": false,
        "chatLandTwoStep": false,
        "chatLayerListLiveWhenQuiet": false,
        "keepComposerChrome": false,
        "composerChromeKeptOffTab": false,
        "composerSpeechKept": false,
        "composerTurnLeaf": false,
        "foldKeepsBarMetrics": false,
        "parkedAgentPage": false,
        "composerRoomQuiet": false,
        "prebuildChatOnRest": false,
        "composerQuietGeometry": false,
        "liveSlides": false,
        "composerSkipsParent": false,
        "siriContextOffMain": false,
        "resignKeyboardOnEdgeTouch": false,
        "openTailBand": false,
        "agentSplitContainer": false,
        "sceneSizeHold": true,
        "listSkipsIdleUpdates": true,
        "parkedCoverDropsFarRows": false,
        "growthReachesOneSide": true,
        "hiddenChatHoldsGeometry": false,
        "turnSettlesChatChromeOnce": true,
        "turnPredictsShellMeasures": true,
        "hiddenScreensIgnoreKeyboard": true,
        "splitTallMessages": true,
        "groupBubbleMeasuresOnce": true,
        "keyboardReadByChatHost": true,
        "textDrawnOffMain": false,
    ]

    func testEveryOptionHasItsListedDefault() {
        for option in NativeChatPerformance.Option.allCases {
            guard let expected = Self.expected[option.rawValue] else {
                XCTFail("\(option.rawValue) has no listed default: add it to `expected` with the value its note promises")
                continue
            }
            XCTAssertEqual(option.defaultsOn, expected, "\(option.rawValue)'s default changed: update `expected` on purpose")
        }
    }

    func testNoListedOptionIsGone() {
        let names = Set(NativeChatPerformance.Option.allCases.map(\.rawValue))
        for name in Self.expected.keys {
            XCTAssertTrue(names.contains(name), "\(name) is listed but no longer an option")
        }
    }
}
