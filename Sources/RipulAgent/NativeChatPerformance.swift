import Foundation

/// Switches for the native chat processor work of 27 October 2026, so the old
/// and new behaviour can be compared by feel on a phone: Settings > Debug >
/// Native Chat Performance. Each is on (the new behaviour) unless turned off,
/// and "All of it" off puts every one back to the old behaviour at once.
///
/// Read when used, so a change takes effect without a relaunch: the follow
/// scroll and the store read them on every use, the loops and spinners restart
/// on `changed`, and the chat asks the page again for its forwarding.
/// The DEBUG launch arguments (`-perfOff slowLoops` and the rest) still work
/// on top of these.
public enum NativeChatPerformance {
    public enum Option: String, CaseIterable, Identifiable, Sendable {
        /// The follow of a streaming tail asks for 60 frames a second; old: the display's rate.
        case followRate
        /// The composer's glow at 12 frames a second and its shimmer at 20; old: Working Animations.
        case slowLoops
        /// Spinners stepped by the render server at 8 a second, only while on screen; old: system spinners.
        case pacedSpinners
        /// The chat updates only the rows that changed; old: every row is rebuilt and compared.
        case incrementalRows
        /// The page stops its own chat pipeline and sends changes at most every 33 ms; old: both run.
        case leanForwarding
        /// In a chat of more than 80 rows the mounted band holds still during a fling and
        /// grows at rest; old: it moves with the scroll, mounting and dropping rows mid-fling.
        case steadyBand
        /// Following the end glides on a spring, at once and through layout passes, down
        /// as well as up, holding the first row on screen still (5 November 2026); old: a
        /// glide that set off at full speed, waited for layout passes, and went to the end
        /// at once when the end came up or the band shrank.
        case smoothFollow
        /// The chat drawn by a UIKit list with one owner of its scroll position (9 November
        /// 2026, `docs/plans/native-chat-viewport-owner.md`); old: the SwiftUI scroller with
        /// its band and coordinator. Read when a chat view is made.
        case ownedList
        /// Message text can be selected in place; old: none, so a finger landing on a
        /// message is offered to fewer recognizers. For measuring what selection costs a
        /// touch (10 November 2026). Read when a message is drawn.
        case textSelection
        /// The owned list places its rows once a layout, after its passes, and only those
        /// near the screen (11 November 2026); old: every mounted row placed in every pass.
        /// Read on every layout.
        case nearPlacement
        /// Past 200 mounted rows the owned list drops two a layout (11 November 2026);
        /// old: down to 160 at once, about 40 hosting controllers freed in one frame.
        case gentleTrim
        /// While the chat moves, a message far from the screen stays in the window, hidden
        /// and out of its view controller, and leaves it once the chat has rested half a
        /// second (12 November 2026). On a simulator, flinging chat-a, one came back in
        /// 0.1 ms against 1.8 ms taken out of the window and put back, where SwiftUI lays
        /// the whole row out again; long scrolls on the Duo brought back 165-204 rows
        /// each. At rest only near rows stay: hidden ones laid out again for the keyboard.
        /// Off by default since the evening of 12 November 2026: with it on, every one of
        /// Peter's real scrolls on the Duo ended in a 148-322 ms frame about a quarter of a
        /// second after the scroll stopped, all UIKit and its gesture system with none of
        /// our code on the stack (4 of 4); with it off, none did (0 of 8). Synthetic flings
        /// never showed it. Old: far messages leave the window at once. Read on every layout.
        case hiddenFarRows
        /// The bars and composer fold away as the chat scrolls and come back (the shell's
        /// `WorkspaceChromeScrollTracking`, a display link publishing their frame each
        /// frame). On the Duo, late frames in a fling were the main thread busy 16-21 ms
        /// with under 1 ms of the list's layout, and the 8 ms sampler found SwiftUI graph
        /// updates and the tracker's tick: off, for an A/B, they stay put. Read each frame.
        /// Off by default since 15 November 2026 until it is rebuilt: in Peter's own use (a
        /// busy chat opened cold and flicked through at once) the 17 Pro Max made 10-16
        /// late frames with it on and 1 with it off, each frame of a fold redrawing the
        /// shell's SwiftUI for 5-15 ms (Peter: "do what you need to do").
        case barsFollowScroll
        /// The buttons of a message's tool calls are Liquid Glass. On Peter's Duo (13 November
        /// 2026) a scroll through a chat full of tool calls missed a frame every second or two
        /// with the main thread idle, the GPU's frames: glass is redrawn from what lies behind
        /// it in every frame that moves, and such a chat shows dozens. Off, for an A/B: the
        /// bordered capsules from before iOS 26. Read when a message is drawn.
        case glassToolButtons
        /// A touch landing on a chat that is still coasting goes to the list, which stops,
        /// and not into the messages under the finger, as on the system's own lists. On the
        /// iPhone 17 Pro Max (14 November 2026) such a touch cost a 13-20 ms frame of SwiftUI
        /// finding what the finger is on, with the chat still moving. Old: every touch is
        /// tested against the messages. Read on each touch.
        case coastTouchStops
        /// The app's drawer, closed, is left out of SwiftUI's search for what a finger is on.
        /// On the iPhone 17 Pro Max (15 November 2026) every touch, a scroll's start included,
        /// held the main thread 5-9 ms in the window's hit test, most of it the root hosting
        /// view marking the positions of every view it holds dirty and finding them again,
        /// on Home as in a chat; the drawer is built behind the screen even while closed.
        /// Old: the closed drawer is searched like any view. Read when the shell is drawn.
        case quietDrawer
        /// The page's web view, under a native chat that covers it, is left out of the same
        /// search; old: every touch on the chat also searched the web view and its views.
        /// Read when the chat is drawn.
        case quietPageUnderChat
        /// For measuring only: the closed drawer is taken out of the view tree, and built
        /// when it starts to open. Off by default, as building it then costs the opening
        /// its first frames. Read when the shell is drawn.
        case closedDrawerOutOfTree
        /// A room's incoming bubble (`NativeAdaptiveGroupBubbleLayout`) keeps the sizes it
        /// measured for a width from its sizing to its placing. It measures its text at two
        /// widths to choose where the sender goes, in both passes, so four measurements of
        /// one text in each layout. That is part of why a row coming back into the window cost
        /// 3.1 ms in the room against 2 ms elsewhere (17 Pro Max, 15 November 2026, the room
        /// Peter found notably worse). On by default since 24 November 2026 under a `.on` key.
        /// Old: measured again when placing. Read in each layout.
        case groupBubbleCache
        /// The chat list keeps rows in the window within half a screen above and below what
        /// is shown, not a whole screen: about two screens of rows for the render server to
        /// prepare each frame instead of three. While a finger drags a chat, the render server
        /// took about 8 ms of a 120 Hz frame's 8.3, against 3 ms in the coast after (17 Pro
        /// Max, 15 November 2026), and its per-layer work grows with the rows in the window.
        /// A row still joins the window half a screen before it shows. On by default since
        /// 24 November 2026 under a `.on` key. Old: a screen above and below. Read in each layout.
        case tightWindow
        /// In one column, while a chat rests over the session list and covers it, the list
        /// is not drawn. Under the Central Command room on the 17 Pro Max it was 698 of the
        /// window's 1,716 layers in use, its glass panel included, which the render server
        /// prepared every frame though none of it showed (15 November 2026); in a scroll's
        /// first frames from rest the render server spent most of its time walking and
        /// clipping layers. The back swipe draws it again from its first frame. Off by default
        /// until measured. Old: drawn under the chat. Read when the columns are laid out.
        case hideCoveredList
        /// UIKit's own scroll edge effects on the chat list: the soft blur where messages
        /// pass under the status bar. On the 17 Pro Max the render server spent about a third
        /// of its time capturing what lies behind glass and blurs, and a scroll's frames
        /// ran short of time whenever its clock was low (15 November 2026). Off by default since
        /// 24 November 2026 under a `.off` key (`passes` & `render` median improved cleanly).
        /// Read at once.
        case scrollEdgeEffects
        /// The chat list asks the display for 120 Hz from a finger's start to the end of its
        /// coast, and stops at rest. With the blur under the status bar hidden, the room on the
        /// 17 Pro Max missed twice the frames and both the app and the render server took
        /// longer for the same work, as if the clocks dropped with the load (15 November
        /// 2026); a steady rate through the coast may keep them up. Off by default until
        /// measured. Read at once.
        case motion120
        /// The Agent screen reads its own place in the window (a GeometryReader's global
        /// frame) to hold the top bar still while the keyboard lifts the screen. Every touch's
        /// hit test marks the root's positions dirty and SwiftUI then works through what
        /// depends on them, 10-13 ms of a finger landing on a coasting chat on the 17 Pro Max
        /// (15 November 2026). Off, for an A/B of what that reader adds: it is not read, and
        /// the top bar does not hold still for the keyboard. On by default. Read at once.
        case keyboardStableReader
        /// The two-row composer is one glass surface: its plus, history, context and
        /// microphone buttons keep their icons but not a glass circle each inside the
        /// composer's glass, and its frosting is the glass's own (`.regular`), not a separate
        /// material under clear glass. Each glass shape is a backdrop the render server
        /// captures and blurs in every frame of a scroll: in the Central Command room on the
        /// 17 Pro Max the four circles were 8 and the material 3 of the frame's 47 offscreen
        /// passes (16 November 2026), and the room's render server ran close to its frame
        /// budget on the efficiency cores. The commit that made the two-row composer meant
        /// to suppress the inner glass (a62d81635) and passed nil, which draws clear glass.
        /// On by default since 17 November 2026: Peter had it on and said it made the
        /// difference; a clean-up that cleared it that day brought his scroll hitches back.
        /// Stored under a new key (`.oneGlass`) so every phone takes the default, the Duo whose
        /// old key was cleared included. The buttons keep their filled look over it
        /// (`composerFilledButtons` wins). Read at once.
        case composerOneGlass
        /// A message scrolled past is hidden where it is, at rest as while moving. Up to
        /// `NativeChatListScroller.heldRowsCap` of them stay in the window, the nearest the
        /// screen; past that the farthest leave, a few a frame at rest and, a little past the
        /// cap, two a layout while the list moves, so one long sweep holds no more. A message put back in the
        /// window is laid out and its text drawn again (its layers' contents go when it
        /// leaves), 6-11 ms each at a coast's leading edge in the Central Command room on the
        /// 17 Pro Max; shown again it costs about 0.1 ms. Held this way, the room's frames
        /// were late by about half as much once scrolled through (Frame Lifetimes, A B B A A B,
        /// 16 November 2026). `hiddenFarRows` was turned off on 12 November for a 150-320 ms
        /// stall at the end of Peter's real scrolls on the Duo with ~140 hidden rows in the
        /// window, never reproduced with synthetic touches: this holds fewer. On by default since
        /// 24 November 2026 under a `.on` key. Read in each layout.
        case holdPassedRows
        /// For measuring: the composer drawn with a solid fill, no glass and no frosting, and
        /// its buttons without glass of their own. With its glass and the status-bar blur
        /// hidden from a debugger, the room's frames shown late fell by about 90% on the 17
        /// Pro Max, but planned one-frame gaps rose (16 November 2026); this switch makes that
        /// comparison a proper one. Off by default; not a design. Read at once.
        case composerPlain
        /// The tab bar's own glass is the only glass under it while it is open. The workspace
        /// bar puts a glass capsule behind the system's tab bar so the bar can fold into the
        /// round button as a chat scrolls; open, the system bar keeps a platter of its own
        /// (`_UITabBarPlatterView`), and each glass is a backdrop the render server captures and
        /// blurs in every frame content moves under it. On, the capsule is there only while
        /// the bar folds. Over the session list the open bar is lighter and more see-through
        /// without it; on the 15 Pro Max the list's flicks had about 16% fewer late frames and
        /// about 18% less late time (44/42 to 38/34 a block; the session-list agent, 17 November
        /// 2026). Peter chose "Lighter, see-through" on 17 November 2026, so it is on by
        /// default, stored under a new key (`.lighter`) so every phone takes it. Read at once.
        case tabBarOneGlass
        /// The top bar's back button, title pill and menu button are one group of glass
        /// (`GlassEffectContainer`, spacing 0, so they never flow into each other), which the
        /// render server can sample as a group rather than once a shape. The container was
        /// taken away on 31 August for the title's morph, which now grows in one shape and
        /// needs none. On by default since 24 November 2026 under a `.on` key. Read at once.
        case topBarGlassGroup
        /// The top bar keeps its glass buttons and title pill but not the blurred capsule
        /// behind them (`GlassTopBarOuterBackground`, the pure zero-tint Gaussian blur capsule).
        /// Off by default: it changes how scrolling text blurs behind the bar. Read at once.
        case topBarNoOuterBlur
        /// A message's tool-call buttons are one group of glass (`GlassEffectContainer`,
        /// spacing 0), still pressable as before. On by default since 24 November 2026 under
        /// a `.on` key. Open the chat again after changing it.
        case toolStripGlassGroup
        /// A tool strip's buttons report their frames with `onGeometryChange`, not a
        /// `GeometryReader` under each button. A `GeometryReader` carries the row's place in
        /// the window, so every scroll frame re-evaluates it in every visible row (the rows'
        /// hosting views redraw on each `setBounds:` of the list); `onGeometryChange` only
        /// extracts the frame in the strip's own space, which a scroll does not change.
        /// Chat scroll on the 15 Pro Max spent 35% of its main thread in hosting views'
        /// layout (17 November 2026). On by default since 24 November 2026 under a `.on` key.
        /// Read when a strip is made.
        case toolStripFramesByGeometryChange
        /// The scroll-to-bottom button comes back by fading in alone, not fading and growing
        /// from 1%. Its glass is scaled through the whole 0.45 s ease after every scroll that
        /// stops away from the end, and the SwiftUI instrument on the 15 Pro Max (Central
        /// Command, 17 November 2026) put the glass container's scale and material
        /// animations at about 300 of the 574 ms of SwiftUI updates in 36 s of flicks.
        /// On by default since 24 November 2026 under a `.on` key. Read when the button draws.
        case scrollButtonFadeOnly
        /// The render server is kept warm around use: a finger landing anywhere in the window
        /// starts a tiny warmer changing twice a second, and it stops 25 s after the last
        /// finger lifts, when the app goes to the background, or under Low Power Mode
        /// (`TouchWarmer`). The first frame after a rest otherwise pays the render server's
        /// wake-up: on the 15 Pro Max (17 November 2026) 3 of 4 flicks after a 4 s rest had a
        /// cold first frame with nothing warming, none with a warmer always on (about 1.1 s of
        /// CPU a minute, idle or not). Off by default until Peter chooses. Read on a change.
        case warmAroundTouches
        /// The chat's left-edge strip asks once per touch whether the touch is on it. Both of
        /// its pans (the screen-edge pan and the stand-in) asked in `shouldReceive`, and each
        /// asking is a hit test of the whole window through SwiftUI's responders; on Peter's
        /// Duo (iOS 27.3, 18 November 2026) a back swipe spent about 20 ms of its main thread
        /// in hit tests. The second pan now takes the first's answer for the same touch. No
        /// change in what a touch reaches. On by default since 24 November 2026 under a `.on` key.
        /// Read per touch.
        case edgeExposureOncePerTouch
        /// The web page's console lines (`handleConsoleLog`) wait while a chat list or a slide
        /// moves and are handled together once it rests. Mid-scroll on the Duo they took the
        /// main thread in the frames of a coast. On by default since 24 November 2026 under a `.on`
        /// key. Read per line.
        case consoleLogsWaitForRest
        /// When the Agents screen changes parent (the chat's cover going up or down,
        /// `ChatOwnLayer.move`), only the chat list's on-screen rows join the window with it;
        /// the rest rejoin a few a frame half a second later (`NativeChatListMoves`). Every row
        /// in the list's tree joined at once and laid out its markdown in that commit: 372-1,605
        /// ms stalls at `presentCover` on Peter's Duo (18 November 2026). On by default (19 November
        /// 2026, Peter's own use of the Duo, about 60 moves): chats of 44-69 rows, 36-61 of them out
        /// of view and taken out, were free again 55-110 ms after a move, against 138-200 ms for 13-30
        /// rows without it and 345 ms for 80 rows; no rows failed to come back. Stored under a new
        /// key (`.on`), so a phone that stored it off during an A/B takes the default;
        /// `ripul://perf?nativeChat.moveOnlyNearRows=off` turns it off. Read at each move.
        case moveOnlyNearRows
        /// A session row's running pulse stops while its screen is not shown (`screenIsShown`: a
        /// tab behind another) and starts again when it is. With the shared workspace bar the
        /// Agents screen stays drawn under every tab (`keepsAgentReady`), and its rows' pulses
        /// kept a still Settings at 30 renders a second on the 17 Pro Max (18 November 2026).
        /// No change to the look: the rows cannot be seen. On by default (19 November 2026: a
        /// still Settings went from 30 renders a second, 73 ms of render server a second, to 0.9
        /// and 4 ms, and the pulses start again as soon as the Agent tab shows), stored under a
        /// new key (`.on`) so a phone that stored it off while it was measured takes the default.
        case pulsesFollowTab
        /// Voice mode's microphone (the audio session, the engine and its start) is brought up
        /// on a queue of its own, and the main actor waits for it without blocking; the
        /// session's deactivation when it stops runs on the same queue. On Peter's Duo the start
        /// held the main thread 116-245 ms each time voice mode began
        /// (`ElevenLabsNativeSpeechProvider.startTranscription`, AVFAudio in mach_msg). On the
        /// 15 Pro Max (19 November 2026, Speech Sandbox, ElevenLabs): off, 2 of 8 starts froze
        /// 111-283 ms and 6 of 8 stops 120-183 ms; on, none of 10 starts and 5 stops, the mic
        /// live after 103-119 ms either way. On by default, stored under a new key (`.on`).
        /// Not tested: a call or Siri interrupting capture, AirPods or another route connecting
        /// mid-capture, and a long conversation's first words (the tap and what it sends are
        /// unchanged). Peter is watching for clipped words or a mic that misbehaves after those;
        /// `ripul://perf?nativeChat.voiceStartOffMain=off` turns it off. Read at each start.
        case voiceStartOffMain
        /// The Agents screen, the session list, the chat and the columns that hold them read
        /// `screenIsShown` through a small tracker (`ScreenShownTracker`) instead of in their own
        /// bodies, so a tab switch re-runs only what must catch up on being shown. Each flip re-ran
        /// all four whole: 175-300 ms busy per switch on the 15 Pro Max (19 November 2026,
        /// `tabBench`). Off by default until measured. Read at each flip.
        case screenShownLeaves
        /// Every button and pill in the two-row composer (plus, history, context, microphone,
        /// pause, play, stop, send, note, the composer's actions and the recent @ pills) keeps its
        /// icon or text but not a glass shape of its own; the composer's own glass and frosting
        /// stay as they are. The March design for the left buttons (a62d81635 meant to suppress
        /// their nested glass and passed nil, which draws clear glass); Peter asked for every
        /// button to match (16 November 2026). Measured on the Duo in the Central Command room
        /// with the left four only: 36 offscreen passes a frame against 44, the same missed
        /// frames on flicks. Off by default until Peter has chosen between this, today's and
        /// `composerFilledButtons`. Read at once.
        case composerPlainButtons
        /// Every button and pill in the two-row composer keeps its circle or capsule, drawn as a
        /// translucent fill rather than glass: the shape stays, with no backdrop for the render
        /// server to capture as messages move under it. Measured on the Duo in the Central
        /// Command room with the @ pills showing: 35 offscreen passes a frame against 47 with
        /// each button in its own glass. Peter chose it over plain buttons and today's glass on
        /// 16 November 2026, so it is on by default, stored under a new key (`.filled`) so a
        /// phone that kept it off while it was measured takes the default. It wins over
        /// `composerPlainButtons`, `composerPlain` and `composerOneGlass` for the buttons, and
        /// those are cleared once at launch (`ComposerButtonLook.clearOldSwitchesOnce`). Read at once.
        case composerFilledButtons
        /// A running chat's stepping loops (the tool spinner, 8 steps a second, and the
        /// waiting glyph, about 7) ask the render server for the composer glow's frames (12
        /// a second, or the Working Animations rate) rather than their own. Each still steps
        /// at its own rate, on the glow's frames, so the screen is drawn about 12 times a
        /// second instead of about 29: on the 15 Pro Max a running chat drew 29 frames a
        /// second at 7.7 ms each, 221 ms of render server a second, the three loops falling
        /// on different frames (16 November 2026). Measured on and off on the 15 Pro Max
        /// (0b77c9681, a running chat, off-on-on-off): 23-27 frames a second either way,
        /// 147-164 ms of render server a second on against 161-233 off. The loops were not
        /// what drew the frames; the running chat's own content (streamed text, tool rows,
        /// the title pill following each tool) was. Off, and a candidate for removal.
        /// Loops started after the change take it.
        case sharedLoopFrames
        /// For measuring only: the workspace tab bar (`WorkspaceNativeTabBar`, with the
        /// system's own glass platter and lens) drawn at zero opacity, so the render server
        /// stops blurring what scrolls under it. The bar still takes its space and nothing
        /// moves; it cannot be pressed. `hideTabBar` hides the system tab bar, not this one
        /// (17 November 2026, asked by the session-list agent). Off by default. Read at once.
        case workspaceBarLeftOut
        /// The chat pane in a hosting controller of its own, and a picture of it slides instead
        /// of the chat: under the finger on a swipe back, through its landing, and through an
        /// open's slide in (`ChatPaneHost`). A SwiftUI slide moved and laid out the chat's
        /// views and redrew its glass every frame: 70-110 offscreen passes a frame on a swipe
        /// back on the 15 Pro Max against 7 at rest (17 November 2026). Measured with the
        /// slide bench on the 15 (352c14c7d, off-on-on-off-off, four rounds each): back swipes
        /// 76-80 ms late per swipe against 81-97 off, within noise, each keeping its one 55-75
        /// ms frame (the list re-attaching as the swipe starts); opens worse, 142-196 ms against
        /// 101-115, the fresh picture's `afterScreenUpdates: true` landing on the tap. Off, and
        /// a candidate for removal. Read at launch.
        case snapshotSlides
        /// A picture of the covered session list, taken as it hides, is what a swipe back
        /// reveals; the live list is shown again once the list is at rest (`DetachableHost`).
        /// Showing the hidden list on the swipe's first frame cost that frame 55-75 ms of main
        /// thread on the 15 Pro Max, growing with how long it was hidden (17 November 2026).
        /// On by default since 17 November 2026 (with `chatLayerListPictureHold`, the chat layer's
        /// edge touch and list root at rest: a back swipe's first move 3 ms and landing 21 ms
        /// late, against 10 and 66, with chat scrolling no worse). Read at each reveal.
        case chatLayerListPicture
        /// With `chatLayerListPicture`, the picture stays up for 0.5 s after the list has
        /// landed, while the bars finish switching to the list, and the live list comes back once
        /// nothing moves. The landing of a back swipe after 30 s in a chat was its worst frame on
        /// the 15 Pro Max, 54-112 ms (17 November 2026); with this, 21 ms. On by default.
        case chatLayerListPictureHold
        /// The landing of a back swipe in two steps: the bars switch to the list on one frame,
        /// the list's rows start their indicators on a later one (`landOnList`). Off by default
        /// until measured.
        case chatLandTwoStep
        /// The live list comes back under its picture when nothing moves (1.2 s after the
        /// swipe lands, not 0.5 s), or at once when a finger touches it. A quick swipe back
        /// landed its worst frame, 50-67 ms, about when the 0.5 s wait ended (the 15 Pro Max at
        /// a 10-40 ms finger rest, 17 November 2026). Off by default until measured.
        case chatLayerListLiveWhenQuiet
        /// The chat keeps its composer chrome while the list covers it, resting
        /// (`ComposerChromeRest`), instead of losing it and getting it back on every open. Off
        /// by default until measured.
        case keepComposerChrome
        /// The chat keeps its composer chrome when another tab is chosen, resting while the Agents
        /// screen is not shown (`ComposerChromeRest`), instead of the host dropping it and the
        /// composer's overlay replacing its root on every switch. Off by default until measured.
        case composerChromeKeptOffTab
        /// The composer keeps its dictation provider when it appears again (back on the Agents
        /// tab, a chat shown again) instead of making a new one in every `onAppear`, which
        /// changed the composer's state and re-ran `ChatComposer` and the input on each return
        /// (`ChatComposer: __speechProvider changed`, 22 November 2026). A changed provider
        /// preference or device key still makes a new one. Off by default until measured.
        case composerSpeechKept
        /// The composer's input follows the agent's turn flags through a reader of its own, and
        /// `ChatComposer` no longer observes them, so a turn starting, pausing or stopping
        /// rebuilds the input alone, not the composer's whole body with its dozens of closures
        /// (4 passes a turn under the chat on the 17's fixture, 22 November 2026). Off by default
        /// until measured. Read as the composer is made.
        case composerTurnLeaf
        /// The shell keeps the tab bar's measured metrics when only the tab view's width changes
        /// inside the same window (the Duo's rail appearing beside it as it folds or opens), since
        /// they were measured for the window. Cleared there, a fold ran ContentView once more for
        /// nothing (Duo simulator: 4 passes a fold, 22 November 2026). Off by default until
        /// measured. Read at each width change.
        case foldKeepsBarMetrics
        /// The bridge's page is owned by the app, not by the view showing it (`AgentPageIOS`):
        /// built once with WebKit told to keep it running out of a window, and parked in the
        /// window's 1×1 parking view, behind the window's content, while no shown view holds it,
        /// so the Agents tab leaving the window neither suspends nor reloads it
        /// (`docs/plans/agents-split-container.md`, "The web view"). Off by default until its
        /// timers are checked on Home and Settings and launch is measured. Read when the page is made.
        case parkedAgentPage
        /// The composer redraws for its own turn flags and the room's labels only, not for every
        /// phase change or a room's typing. Off by default until measured.
        case composerRoomQuiet
        /// A finger resting still on the session list for 45 ms lays the chat out off-screen
        /// before the tap (`ChatRestPrebuild`). Off by default until measured.
        case prebuildChatOnRest
        /// The composer reads its place in the window only while its @ or slash menu is open,
        /// so a slide doesn't lay it out in every frame. Off by default until measured.
        case composerQuietGeometry
        /// The chat pane, in a controller of its own, slides by a transform on the live pane
        /// (opens, swipes back and their settles), as `snapshotSlides` moves a picture. Read at
        /// launch. Off by default until measured.
        case liveSlides
        /// The composer redraws for its own inputs only, not every time the agent view's body
        /// runs. Off by default until measured.
        case composerSkipsParent
        /// The app's Siri context is kept in memory and written off the main thread a moment
        /// later, not decoded and written on every list/chat change. Off by default.
        case siriContextOffMain
        /// Observations' dates read by hand from the page's ISO form instead of through ICU's
        /// formatter on the main thread (a 71 ms stall listing them). On by default.
        case fastObservationDates
        /// The chat view owns voice mode's controller without observing it; the views that
        /// draw voice mode observe it, so its once-a-second ticks redraw only them. On by default
        /// since 20 November 2026: on the Test iPhone 12, with the ticker running, the chat view,
        /// the composer and its input each redrew 59 times a minute off and 0-9 on. Under a new
        /// key so an earlier explicit value doesn't stick.
        case voiceModeLeaf
        /// Wake the server objects of the list's first chats when the list shows or the app
        /// comes back (the page's `__ripulPrewarmSessions`; a cold object cost 0.4-1.2 s of an
        /// open). Waking at the tap was measured and gave nothing: the Mac's round trip is now
        /// 40-100 ms, so the wake left with the open's own catch-up (17 November 2026). On by
        /// default.
        case prewarmListedChats
        /// A finger landing on the left edge over a chat ends editing there, while nothing
        /// moves, instead of on the swipe back's first moving frame. Ending it cost 82-95 ms of
        /// main thread on that frame on Peter's Duo (18 November 2026). Off by default until
        /// measured: an edge touch with no swipe then also puts the keyboard away.
        case resignKeyboardOnEdgeTouch
        /// While a chat opens, from the tap through its slide in, the chat list mounts only the
        /// rows on the screen, none above or below it (`NativeChatList.opensAtTail`); the rest
        /// come one a frame once it rests. Opening a 44-row chat was a 244 ms stall on Peter's
        /// Duo, 198 ms of it the commit (19 November 2026). Off by default until measured.
        case openTailBand
        /// A session list whose host is hidden behind a chat on its own layer counts as unseen:
        /// it keeps its last arrangement and parks its rows until the host shows again, then
        /// catches up once. Covered, it counted itself seen and arranged 13-17 times a minute
        /// (71-95 ms, up to 10 ms each) with 300-430 row builds on the 15 Pro Max (19 November
        /// 2026). On by default since Peter's Duo (19 November 2026: 35 covered minutes in 70 all
        /// went unseen, against about 86 covered arranges in the 12 minutes before; the reveal
        /// stayed current), under a new key so an earlier "off" doesn't stick.
        case coveredListIdle
        /// A session row's single-line slots take the "Ag" strut's height from a cache kept per
        /// font, Dynamic Type size and bold text, instead of measuring the strut in every
        /// layout pass of every row (15 s of stalls in a day on Peter's Duo, 21 November 2026).
        /// On by default since 22 November 2026: on the Test iPhone 12, flicking the list, the
        /// strut cost 130 ms a minute off (11,378 measures) and 5 ms on, with the same rows.
        case rowStrutCache
        /// The Agents screen's list and chat as child controllers of one UIKit container, the
        /// list hidden while the chat covers it (`docs/plans/agents-split-container.md`,
        /// Step 1a). Read when the screen is made. Off by default until measured.
        case agentSplitContainer
        /// While the scene is in the background, the window's content keeps its size, size
        /// classes and appearance: iOS's switcher snapshots lay the window out at other sizes
        /// (678x466 for the upright Duo, then 669x951 again on return, 303-338 ms on Peter's
        /// Duo, 22 November 2026), and the light/dark pass. The real ones are applied once on
        /// return (`ActiveSceneSizeHold`; plan 1b′). Read when the window is made. On by default
        /// since 23 November 2026: on the Duo simulator, 20 returns a side, the snapshot pass
        /// while away (223 ms on every return) went, and the return's busy median fell from
        /// 415 to 379 ms.
        case sceneSizeHold
        /// The chat's list skips its layout pass when an update changes nothing it draws: the
        /// same rows, revisions, row states, header, insets and shared values. The chat view runs
        /// again on a tab switch (its screen shown or hidden) and handed the list the same content,
        /// and the pass laid out every mounted row again: 105-210 row passes, 11-17 ms, in each
        /// switch into or out of Agent on Peter's Duo (19 November 2026). On by default since
        /// 24 November 2026 under a `.on` key. Read at each update.
        case listSkipsIdleUpdates
        /// While the chat's cover is kept hidden for another tab, its list keeps only the rows on
        /// screen in the view tree (as `moveOnlyNearRows` does for a move) and brings the others
        /// back a few a frame once the cover shows again or is taken down. A tab switch changes the
        /// hidden cover's traits (iOS 26's glass, vibrancy and scroll-pocket traits, from the Agent
        /// tab's controller the rail cover is presented from), and the change reached every row
        /// in the tree: 67-152 row layouts a switch on Peter's Duo (19 November 2026). Off by
        /// default until measured. Read as the cover is hidden.
        case parkedCoverDropsFarRows
        /// A chat's growth at rest reaches as far as the cap on either side of the screen, not half
        /// of it each side: at the end of a chat, with nothing below, every row above up to 160 is
        /// mounted and measured before a read back through history needs it. With half each side,
        /// a 187-row chat kept 96 rows unmounted at its end, and a long read back mounted and
        /// measured each as it came (up to 22 ms each, layout passes of 37-45 ms, 3-10 hitches a
        /// sweep on the 17 Pro Max, 19 November 2026). On by default since 24 November 2026 under a
        /// `.on` key. Read as the chat grows.
        case growthReachesOneSide
        /// The next page of older history is asked for further ahead: six screens from the first
        /// row while the reader moves, two at rest (three and one before), and again as soon as
        /// the last page has landed rather than 1.5 s after asking. A fast read back reached the
        /// top before its page came, and the page then went in mid-scroll (worst frames 105-148
        /// ms on the Test iPhone 12, 20 November 2026). Measured there over 8 interleaved rounds of
        /// the history bench from a fresh launch: no difference (12.6 against 13.9 hitches, 398
        /// against 379 ms lost; the order of the arms mattered more), so it stays off. Read in
        /// each scroll.
        case olderPagesAskedEarly
        /// A chat on a hidden tab keeps its geometry (the bar's top chrome, the composer's
        /// clearance and resting lift) to itself until it is shown, instead of writing it into its
        /// state and running its body again. A turn of the 17 Pro Max with Home shown redrew the
        /// hidden chat's AgentView on `nativeScrollerTopChrome`, `composerRestingLift` and
        /// `chatNavigationInset`, and its composer and list with it; on Peter's Duo a fold did the
        /// same (21 November 2026). Measured on the 17 in 8 interleaved rounds that day: the hidden
        /// chat did not redraw on a turn with it off either, so nothing changed; kept off until a
        /// Duo's `pose` lines show the case. Peter's Duo showed it that evening: on folds with
        /// Home shown the hidden AgentView redrew on `composerRestingDrop` (about 0.75 a fold over
        /// 20 folds), so that is held too. Read as each value arrives.
        case hiddenChatHoldsGeometry
        /// The app's window skips a scene update that brings the same launch (a turn, a fold,
        /// coming back to the app): the scene hands it a new binding each time, which SwiftUI
        /// reports as `_launch changed` and answers by running the whole window from its root.
        /// Every turn of the 17 Pro Max did this, as did Peter's Duo on coming back (21 November
        /// 2026). Its own state and environment still update it. Measured on the 17 Pro Max (4
        /// rounds of turns, 21 November 2026): no effect. The window still ran on `_launch changed`
        /// every turn, since SwiftUI updates a scene's binding itself whatever `.equatable()` says,
        /// and that run is one small body (turns stayed 157-260 ms busy either way). Stays off.
        /// Read in each scene update.
        case windowSkipsSameLaunch
        /// A turn or fold settles the chat's chrome once: the bar's top chrome, the composer's
        /// clearance, resting drop and lift that arrive while the window changes size are held and
        /// the last of each applied when the change ends. On the 17 Pro Max a turn to portrait set
        /// the composer's lift 44, 30, 0, 49 then 0 and its clearance 0, 44, 49, replacing the
        /// composer's root five times (`[HOSTSTEPS]`); Peter's Duo rendered the chat chrome two or
        /// three times a fold, about 300 ms each (21 November 2026). Measured that evening on the 17,
        /// 4 interleaved rounds: the values were held, but the composer's root was still replaced
        /// two or three times a turn and every turn drew the same 22 or 28 bodies at the same busy
        /// time. The passes come from above: ContentView updates `_horizontalSizeClass`,
        /// `__navigationSpace` and `__nativeTabBarMetrics` in separate passes, each running
        /// AgentScreen, AgentView and the composer again. Measured again on 22 November 2026, after
        /// the default fallthrough had voided that run: on the 17 Pro Max with the fixture, 3
        /// interleaved rounds, a turn to portrait ran 34 bodies against 46 and 10 composer passes
        /// against 14 (313 against 335 ms busy), to landscape 40 against 48 (396 against 411 ms).
        /// Traced frame by frame on the Test iPhone 12 (`chromeTrace`, 3 valid rounds an arm): the
        /// top bar, composer and tab bar end where they do off, settle as soon, and never show a
        /// second visible copy. The default since then, under a new key. Read as each value
        /// arrives.
        case turnSettlesChatChromeOnce
        /// A turn or fold gives the shell one update: the tab bar's measurements and symbols, the
        /// window's top chrome and the session column's width last measured at the new width are
        /// set with the turn's size class and breakpoint, so the measurements that follow find
        /// nothing to change. On the 17 Pro Max ContentView ran three times a turn, the second for
        /// `sessionColumnWidth` and the third for the tab bar's measurements and the top chrome,
        /// each running the Agents screen, the chat and the composer again (`[HOSTSTEPS]`, 21
        /// November 2026). A width not seen yet is measured as before. Measured that evening on the
        /// 17 (4 interleaved rounds, each turn primed once): the prediction was applied, but turns
        /// stayed at 4 ContentView passes and 32 bodies to portrait, 250-260 ms busy either way. A
        /// turn to portrait lays the shell out at an in-between width first (832, 316, then 440:
        /// the rail leaves a layout after the size class changes), which clears and measures
        /// everything again whatever was predicted. That in-between width turned out to be UIKit's
        /// tab content beside the rail for one layout (the shell itself went 832 to 440), so a
        /// turn now keeps its predicted metrics through it (586c9b77): measured again on the 17,
        /// 4 rounds, both arms ran ContentView twice a turn with 20 bodies to portrait, 216 ms on
        /// and 222 ms off. No gain on the 17; kept off until a Duo's fold steps say otherwise.
        /// It had been on by accident until 22 November (743a30ceef), and its going off was
        /// part of rotate's regression in the nightly bench. Measured again on 23 November on the
        /// Test iPhone 12 with `chatCoverInPlace` on (2 rounds, 4 turns an arm): turns to portrait
        /// 341-384 ms busy against 440-493 off, to landscape about the same; traced frame by frame
        /// (`chromeTrace`) no frame showed a second visible bar or composer (the ghost bar of 21-22
        /// November), the one-frame second tab bar appearing off as well. The default since then,
        /// under a new key; the Duo's fold steps are still to be read from Peter's journal. Read
        /// at each turn.
        case turnPredictsShellMeasures
        /// A screen not shown keeps the keyboard's height to itself: its `KeyboardObserver` stops
        /// publishing and catches up when the screen is shown again. On Peter's Duo the composer's
        /// keyboard redrew the hidden browser (`BrowserScreen._keyboard`), its start page and the
        /// hidden chat's `AgentView._keyboard` with every focus; scrolls with keyboard or focus
        /// changes were 16% of the scroll time lost that day (21 November 2026). Measured on the 17
        /// Pro Max with the fixture and the browser visited first (22 November 2026, 9 rises an
        /// arm, explicit off against on): the hidden browser's pass went from 1 to 0 a rise and
        /// the bodies from 10-11 to 7-8, with the same busy time (about 190 ms up, 158 down).
        /// The default since then, under a new key. Read as each screen is shown or hidden.
        case hiddenScreensIgnoreKeyboard
        /// A very tall message is drawn as several rows of about a screen each, split at its
        /// Markdown blocks, so only the parts on screen are laid out and each part's layout stays
        /// near a frame. On the 17 Pro Max a 9,880 pt message laid out in 88 ms and a 6,888 pt one
        /// in 66 ms as a scroll reached them, the recording's two worst frames (150 and 200 ms
        /// late), and every message over about 800 pt cost a frame or more (22 November 2026).
        /// User-style rows only so far (relayed agent messages among them); assistant replies
        /// are whole as before, and so are messages with a reply quote. Measured on the Test
        /// iPhone 12 with the fixture (22 November 2026, off/on/on/off): a read back lost 335 and
        /// 502 ms to late frames against 569 and 885 off, about 40% less, the list's worst frame
        /// 110-114 ms against 146-155, and each part laid out in 8-17 ms where the whole message
        /// took 73-106 ms. Parts join with no seam (the fill reaches a point into the next part;
        /// the border stops at a join), a later part's actions sit inside it and act on the whole
        /// message, and code in a later part copies and wraps. The default since then, under a
        /// new key. Read as rows are built.
        case splitTallMessages
        /// An incoming group message (a relayed agent message, a teammate's) whose text is tall is
        /// measured once, underneath its sender, not also beside its avatar to choose between the
        /// two: tall text always comes out shorter underneath. With `groupBubbleCache` off as well,
        /// a layout measured the text at both widths twice, four MarkdownUI layouts a row; such a
        /// row cost 8-16 ms on the 17 Pro Max against 3-5 ms for its text alone (22 November 2026).
        /// On by default since 24 November 2026 under a `.on` key. Read as the row is measured.
        case groupBubbleMeasuresOnce
        /// The keyboard is read by the chat's host (`NativeChatHost`), not `AgentView`: a keyboard
        /// rise runs that leaf and the chat's clearance, and leaves the composer's root alone. On
        /// Peter's Duo each rise ran AgentView's body, and so ChatComposer and NativeChatInput, 5
        /// to 14 times through its own `KeyboardObserver` (22 November 2026). Measured that day on
        /// the 17 Pro Max with the fixture, explicit off against on: a rise ran 3 bodies instead of
        /// 7 and a fall 4 instead of 8 (composer passes 2 and 3 instead of 4 and 5), the same busy
        /// time and identical screenshots; 16 keyboard-up swipes back (`keyboardBench`) under Frame
        /// Lifetimes lost 3,018 and 2,449 ms against 2,993 and 3,105 off, with smaller stalls (worst
        /// 151 and 125 ms against 225 and 268). The default since then, under a new key. Read as
        /// AgentView is made.
        case keyboardReadByChatHost
        /// A message's paragraphs and headings are laid out off the main thread and drawn by a
        /// view of their own, not by MarkdownUI's SwiftUI text (`NativeChatDrawnText`,
        /// `docs/plans/chat-text-measured-off-main.md`); blocks it does not draw yet stay on
        /// MarkdownUI. Every Markdown row's first layout was over a 120 Hz frame on the 17 Pro
        /// Max, 8-17 ms for ordinary replies and 40-88 ms for very tall ones, the SwiftUI text's
        /// layout on the main thread (22 November 2026). Drawn text can't be selected in place
        /// yet. Off by default until measured. Read as a message is drawn.
        case textDrawnOffMain
        /// A chat's age in the lists and Home stops counting while any list scrolls and for a
        /// second after, then catches up. Peter's Duo (22 November 2026, Frame Lifetimes): the
        /// ages' once-a-second tick, landing while he scrolled Home, was followed each time by a
        /// frame the render server took about 85 ms over; at rest the same tick cost nothing.
        /// The Test iPhone 12 doesn't show it, so it is for Peter to judge on the Duo. Off by
        /// default. Followed live: flipping it in Settings takes effect at once.
        case agesPauseWhileScrolling
        /// When the layout check after a change of pose (`LayoutCheck`, debug builds) finds the
        /// layout wrong (an area left undrawn, the Agents screen the wrong width, rows under the
        /// rail, a bar outside the window), the window is laid out again from its root and the
        /// journal says whether that fixed it. On Peter's Duo some fold, turn and side-by-side
        /// sequences left a landscape-height layout in an upright window (23 November 2026). Off
        /// by default until proven. Read at each mismatch.
        case layoutCheckRelayout
        /// Tall incoming group messages (relayed agent messages, people, room posts) split into
        /// parts again, as before 86d3d9f490 kept them whole: their parts were laid out out of line
        /// with the avatar's column, so they stay whole by default. For measuring what keeping
        /// them whole costs (the nightly history bench's hitches rose the night it landed, 24
        /// November 2026). Off by default. Read as the chat's rows are built.
        case splitGroupMessages
        /// Pulling the screen switcher open leaves the chat on its own layer: a cover over the
        /// rail stays, a full-window one is hidden and shown again as the overview closes. Taken
        /// down, the chat moved back into the shell as the pull began, every row attached again:
        /// 446 ms on the Test iPhone 12 and 652 ms on Peter's Duo (22 November 2026). Measured
        /// with the overview opened and closed by `ripul://perf?switcher=`: off, a 594 ms stall
        /// opening and 376 ms closing; on, neither, and the overview and the chat after it look
        /// the same. The default since 23 November 2026, under a new key; Peter can turn it off
        /// in Settings at once. Read as the overview opens and closes.
        case switcherKeepsChatCover
        /// The Agents screen learns what a window size holds beside it (the Duo's rail) only from
        /// a width it measured at that size, and takes a width at a turn's end only from one. A
        /// screen that missed a turn's layout still ends the turn with the width it measured in
        /// the pose before: Peter's Duo (22 November 2026, 22:48-22:54) learned 282 and 366 for
        /// 951x669 that way (951 less upright widths), so later turns into that pose predicted
        /// 669 or 585 before the measurement put them right a second on. Off by default until
        /// his Duo's journal shows it. Read at each turn and each width measured.
        case turnInsetsFromOwnPose
        /// A chat covered over the Agent tab (one bar's cover, and the Duo's beside its rail) stays
        /// in its slot: the tab's other views are hidden around it and the shell's roots held, with
        /// no cover presented and no move. Every move between the slot and a cover under the tab
        /// bar controller's view gave the Agents screen a new SwiftUI identity, built again whole
        /// with its chat, list and composer, and the chat's page connected again: 410-490 ms of
        /// main thread on the 15 Pro Max, and every open, close and turn on Peter's Duo (23 November
        /// 2026, obs_mwsi7f67). The full-window cover still moves the screen. On by default since 23
        /// November 2026: on the Test iPhone 12's bench (job_3842, job_3860, two runs each) it cured
        /// the night's drawer, slide and tabs-agent regressions (drawer busy about 165 against 240,
        /// slide 260-360 against 775-809, tabs about 140 against 340), and on the 15 Pro Max a
        /// drawer move fell from 412-493 ms busy with a 270-427 ms stall to 141-202 ms with none.
        /// Off for an hour on 23 November 2026 (`.v3`): a launch onto Home on Peter's open Duo sat
        /// on "Preparing app…". The cause was the Agent tab's slot never being made there, so the
        /// screen had no root and was never parked; `ChatOwnLayerLaunchFeeder` (6321feb80d) gives
        /// it both, proven on his Duo (10:36 and 10:39 launches onto Home upright) and by the Test
        /// iPhone 12's launch matrix (Home, Settings, Browser and Agents last, with this on). On
        /// by default again under a new key (`.v4`), so the `.v3` off values don't stick;
        /// `ripul://perf?nativeChat.chatCoverInPlace=off` turns it off. Read as a cover goes up.
        case chatCoverInPlace
        /// A running chat's pulse in the session list (dim to full in 1.2 s and back) asks for 15
        /// frames a second instead of 30. While any agent runs, the pulse alone keeps the render
        /// server redrawing the whole screen at its rate with nothing else moving: 30 frames a
        /// second and 4-8 s of render-server work a minute at rest on the Agents list on the Test
        /// iPhone 12 (20 November 2026). A 0.65 change of opacity over 1.2 s on a 12 pt glyph
        /// steps by about 0.036 a frame at 15. On by default since 20 November 2026: on the Test
        /// iPhone 12, with agents running, 30 frames a second fell to about 15 and render-server work
        /// at rest on the list from 8.2 s to 5.2-5.7 s per 46 s (the pulses' own share about 40%
        /// less); a covered list draws none either way. Stored under a new key (`.on`), so a phone
        /// that stored it during the A/B takes the default; `ripul://perf?nativeChat.listPulseHalfRate=off`
        /// turns it off. Read as a pulse starts.
        case listPulseHalfRate

        public var id: String { rawValue }

        /// The setting when nobody has chosen, declared for every option: no option falls
        /// through to a default, so a new one does not compile until its default is written
        /// here. Before 22 November 2026 every option not listed as off was on, and ten added
        /// "off until measured" were on for days because nobody listed them
        /// (`NativeChatPerformanceDefaultsTests` lists every default for review).
        public var defaultsOn: Bool {
            switch self {
            case .sceneSizeHold, .followRate, .slowLoops, .pacedSpinners, .incrementalRows, .leanForwarding, .steadyBand,
                 .smoothFollow, .ownedList, .textSelection, .nearPlacement, .gentleTrim, .glassToolButtons,
                 .coastTouchStops, .quietDrawer, .quietPageUnderChat,
                 .keyboardStableReader, .composerOneGlass, .tabBarOneGlass, .moveOnlyNearRows,
                 .pulsesFollowTab, .voiceStartOffMain, .composerFilledButtons, .chatLayerListPicture,
                 .chatLayerListPictureHold, .fastObservationDates, .voiceModeLeaf, .prewarmListedChats,
                 .coveredListIdle, .rowStrutCache, .listPulseHalfRate, .hiddenScreensIgnoreKeyboard,
                 .keyboardReadByChatHost, .splitTallMessages,
                 .turnSettlesChatChromeOnce, .switcherKeepsChatCover, .chatCoverInPlace,
                 .turnPredictsShellMeasures, .agesPauseWhileScrolling,
                 .groupBubbleCache, .groupBubbleMeasuresOnce, .toolStripFramesByGeometryChange,
                 .listSkipsIdleUpdates, .edgeExposureOncePerTouch, .consoleLogsWaitForRest,
                 .growthReachesOneSide, .topBarGlassGroup, .toolStripGlassGroup,
                 .scrollButtonFadeOnly, .tightWindow, .holdPassedRows:
                return true
            case .hiddenFarRows, .barsFollowScroll, .closedDrawerOutOfTree,
                 .hideCoveredList, .motion120, .composerPlain, .scrollEdgeEffects,
                 .topBarNoOuterBlur,
                 .warmAroundTouches,
                 .screenShownLeaves, .composerPlainButtons, .sharedLoopFrames,
                 .workspaceBarLeftOut, .snapshotSlides, .chatLandTwoStep, .chatLayerListLiveWhenQuiet,
                 .keepComposerChrome, .composerChromeKeptOffTab, .composerSpeechKept, .composerTurnLeaf, .foldKeepsBarMetrics, .parkedAgentPage,
                 .composerRoomQuiet, .prebuildChatOnRest, .composerQuietGeometry, .liveSlides,
                 .composerSkipsParent, .siriContextOffMain, .resignKeyboardOnEdgeTouch, .openTailBand,
                 .agentSplitContainer, .parkedCoverDropsFarRows,
                 .olderPagesAskedEarly, .hiddenChatHoldsGeometry,
                 .windowSkipsSameLaunch,
                 .textDrawnOffMain, .layoutCheckRelayout, .splitGroupMessages,
                 .turnInsetsFromOwnPose:
                return false
            }
        }

        public var title: String {
            switch self {
            case .followRate: return "Follow at 60 fps"
            case .slowLoops: return "Slow composer glow"
            case .pacedSpinners: return "Paced spinners"
            case .incrementalRows: return "Update changed rows only"
            case .leanForwarding: return "Lean page forwarding"
            case .steadyBand: return "Steady band in long chats"
            case .smoothFollow: return "Smooth follow"
            case .ownedList: return "Owned chat list"
            case .textSelection: return "Select text in messages"
            case .nearPlacement: return "Place rows near the screen"
            case .gentleTrim: return "Drop rows a few at a time"
            case .hiddenFarRows: return "Hide far messages in place"
            case .barsFollowScroll: return "Bars follow the scroll"
            case .glassToolButtons: return "Glass tool buttons"
            case .coastTouchStops: return "A touch stops a coasting chat"
            case .quietDrawer: return "Leave the closed drawer out of touches"
            case .quietPageUnderChat: return "Leave the page under the chat out of touches"
            case .closedDrawerOutOfTree: return "Build the drawer only to open it"
            case .groupBubbleCache: return "Measure a room's bubble once"
            case .tightWindow: return "Fewer rows in the window"
            case .hideCoveredList: return "Leave the covered list undrawn"
            case .scrollEdgeEffects: return "Blur under the status bar"
            case .motion120: return "Hold 120 Hz while the chat moves"
            case .keyboardStableReader: return "Top bar holds still for the keyboard"
            case .composerOneGlass: return "One glass composer"
            case .holdPassedRows: return "Keep passed messages ready"
            case .composerPlain: return "Plain composer (measuring)"
            case .tabBarOneGlass: return "One glass under the tab bar"
            case .topBarGlassGroup: return "Top bar glass as one group"
            case .topBarNoOuterBlur: return "Top bar without its blurred capsule"
            case .toolStripGlassGroup: return "Tool buttons' glass as one group"
            case .toolStripFramesByGeometryChange: return "Tool button frames without a geometry reader"
            case .scrollButtonFadeOnly: return "Scroll-to-bottom button fades in only"
            case .warmAroundTouches: return "Keep the screen warm around touches"
            case .edgeExposureOncePerTouch: return "Edge swipe asks once per touch"
            case .consoleLogsWaitForRest: return "Page console lines wait for rest"
            case .moveOnlyNearRows: return "Only on-screen rows move with the chat"
            case .pulsesFollowTab: return "Row pulses stop on other tabs"
            case .voiceStartOffMain: return "Voice mode starts the mic off the main thread"
            case .screenShownLeaves: return "Tab switches re-run only what catches up"
            case .composerPlainButtons: return "Composer buttons without glass"
            case .composerFilledButtons: return "Composer buttons filled, not glass"
            case .sharedLoopFrames: return "Loops share frames"
            case .workspaceBarLeftOut: return "Tab bar left out (measuring)"
            case .snapshotSlides: return "Slide a picture of the chat"
            case .chatLayerListPicture: return "Reveal a picture of the list"
            case .chatLayerListPictureHold: return "Keep the list picture through the landing"
            case .chatLandTwoStep: return "Land a swipe back in two steps"
            case .chatLayerListLiveWhenQuiet: return "Bring the live list back when nothing moves"
            case .keepComposerChrome: return "Keep the composer's chrome under the list"
            case .composerChromeKeptOffTab: return "Keep the composer's chrome on other tabs"
            case .composerSpeechKept: return "Keep the composer's dictation on return"
            case .composerTurnLeaf: return "Composer input follows the turn alone"
            case .foldKeepsBarMetrics: return "Keep the bar's measures through a fold"
            case .parkedAgentPage: return "Park the chat's page in the window"
            case .composerRoomQuiet: return "Quiet composer in rooms"
            case .prebuildChatOnRest: return "Lay a chat out as a finger rests on its row"
            case .composerQuietGeometry: return "Composer still while chats slide"
            case .liveSlides: return "Slide chats by transform"
            case .composerSkipsParent: return "Composer redraws for its own changes"
            case .siriContextOffMain: return "Siri's context saved off the main thread"
            case .fastObservationDates: return "Read observation dates quickly"
            case .voiceModeLeaf: return "Voice mode redraws only itself"
            case .openTailBand: return "Open a chat at its last rows first"
            case .coveredListIdle: return "Covered session list does nothing"
            case .rowStrutCache: return "Session rows measure their line height once"
            case .agentSplitContainer: return "Agents screen as a UIKit container"
            case .sceneSizeHold: return "Keep the screen's size while away"
            case .listSkipsIdleUpdates: return "Chat list skips updates that change nothing"
            case .parkedCoverDropsFarRows: return "Hidden chat keeps only on-screen messages"
            case .growthReachesOneSide: return "Chat prepares all of its history above at rest"
            case .olderPagesAskedEarly: return "Older messages fetched further ahead"
            case .hiddenChatHoldsGeometry: return "Hidden chat waits to be shown to follow a turn"
            case .windowSkipsSameLaunch: return "Window ignores scene updates that change nothing"
            case .turnSettlesChatChromeOnce: return "A turn or fold lays the chat out once"
            case .turnPredictsShellMeasures: return "A turn or fold updates the shell once"
            case .hiddenScreensIgnoreKeyboard: return "Hidden screens ignore the keyboard"
            case .splitTallMessages: return "Very tall messages drawn in parts"
            case .groupBubbleMeasuresOnce: return "Tall group messages measured once"
            case .keyboardReadByChatHost: return "Keyboard read by the chat, not the whole screen"
            case .textDrawnOffMain: return "Message text laid out off the main thread"
            case .agesPauseWhileScrolling: return "Chat ages pause while scrolling"
            case .layoutCheckRelayout: return "Lay out again when a pose goes wrong"
            case .splitGroupMessages: return "Tall group messages drawn in parts"
            case .switcherKeepsChatCover: return "Screen switcher keeps the chat in place"
            case .turnInsetsFromOwnPose: return "Turns learn the rail's room only from that pose"
            case .chatCoverInPlace: return "An open chat stays in the Agent tab"
            case .listPulseHalfRate: return "Running pulse at 15 frames a second"
            case .prewarmListedChats: return "Wake the list's first chats"
            case .resignKeyboardOnEdgeTouch: return "Keyboard away as a finger lands on the edge"
            }
        }

        public var detail: String {
            switch self {
            case .followRate:
                return "Scrolling to new text while a reply streams asks for 60 frames a second. Off: the display's full rate, up to 120."
            case .slowLoops:
                return "The composer's glow breathes at 12 frames a second and its shimmer sweeps at 20. Off: they run at the Working Animations rate."
            case .pacedSpinners:
                return "Spinners step 8 times a second and stop when off screen. Off: the system's spinners, at the display's rate."
            case .incrementalRows:
                return "Each streamed change updates only the rows it touched. Off: every row is rebuilt, sorted and compared on each change."
            case .leanForwarding:
                return "While native chat shows, the page stops drawing its own chat and sends changes at most every 33 ms. Off: the page keeps its full chat pipeline running."
            case .steadyBand:
                return "In a chat of more than 80 rows, the rows kept ready hold still while you fling and are added a few at a time once it stops. Off: they move with the scroll, adding and dropping rows mid-fling."
            case .smoothFollow:
                return "A sent message and a streaming reply glide to the end on a spring, at once, and the chat comes down with the keyboard. Off: the glide waits for layout and the chat goes to the end at once when the keyboard drops."
            case .ownedList:
                return "The chat is a UIKit list with one owner of its scroll position: nothing on screen moves when messages land above it or the composer folds and unfolds. Off: the SwiftUI scroller from before 9 November 2026. Open the chat again after changing it."
            case .textSelection:
                return "Message text can be selected where it is. Off: it can't, and a finger landing on a message is offered to fewer gesture recognizers. Open the chat again after changing it."
            case .nearPlacement:
                return "Each layout moves the messages near the screen once. Off: every message kept ready is moved in every pass of a layout, up to six times a frame."
            case .gentleTrim:
                return "Past 200 messages kept ready, the farthest are dropped two a frame. Off: about 40 are dropped in one frame."
            case .hiddenFarRows:
                return "While you scroll, a message far from the screen is hidden where it is, so one scrolled back to shows again at once; it leaves the window once the chat rests. Off: it leaves the window at once, and coming back is laid out again in the frame it returns in."
            case .barsFollowScroll:
                return "The top bar and the composer fold away as you scroll and come back. Off: they stay where they are while you scroll."
            case .glassToolButtons:
                return "A message's tool-call buttons are Liquid Glass. Off: plain bordered capsules, which the GPU need not redraw from what lies behind them as the chat scrolls. Open the chat again after changing it."
            case .coastTouchStops:
                return "A finger landing on a chat that is still coasting stops it, without first finding which message it touched. Off: every touch is checked against the messages under it, a slow frame while the chat still moves."
            case .quietDrawer:
                return "While the drawer is closed, a touch does not look for what it landed on in the drawer behind the screen. Off: every touch searches the closed drawer too. Relaunch after changing it."
            case .quietPageUnderChat:
                return "While a chat is drawn natively, a touch does not look into the web page under it. Off: every touch on the chat searches the page's views too."
            case .closedDrawerOutOfTree:
                return "For measuring: the drawer is built only when it starts to open, not kept behind the screen. Its opening then starts with building it. Relaunch after changing it."
            case .groupBubbleCache:
                return "A room message's bubble keeps the sizes it measured when it is placed. Off: its text is measured at both widths again."
            case .tightWindow:
                return "Messages join the window half a screen before they show, and leave it half a screen after. Off: a whole screen."
            case .hideCoveredList:
                return "While a chat covers the session list, the list is not drawn under it; a back swipe draws it again. Off: it is drawn under the chat. Open the chat again after changing it."
            case .scrollEdgeEffects:
                return "Messages passing under the status bar are softly blurred by the system. Off: no blur there, so the render server skips its backdrop and blur each frame."
            case .motion120:
                return "While a finger or a coast moves the chat, the display is asked for 120 frames a second, through the end of the coast. Off: the system lowers the rate as the coast slows."
            case .keyboardStableReader:
                return "The Agent screen reads where it sits in the window, so its top bar stays put while the keyboard lifts the screen. Off: no reading, which every touch otherwise refreshes, and the bar moves with the screen."
            case .composerOneGlass:
                return "The composer's buttons sit on its glass without a glass circle each, and its frosting is the glass's own: fewer backdrops for the GPU to redraw as the chat scrolls. Off: each button has its own glass, over a blur under clear glass."
            case .holdPassedRows:
                return "Messages you scroll past stay hidden where they are, up to 60, so scrolling back only shows them. Off: they leave once the chat rests, and each one scrolled back is laid out and drawn again."
            case .composerPlain:
                return "For measuring: the composer is a solid card with plain buttons, no glass. Off: Liquid Glass."
            case .tabBarOneGlass:
                return "While the tab bar is open, only the system's own glass is drawn under it; the extra capsule shows only as it folds into the round button. Off: both are drawn."
            case .topBarNoOuterBlur:
                return "The top bar's buttons and title keep their glass, with no blurred capsule behind them. Off: the capsule blurs what scrolls under the bar."
            case .topBarGlassGroup:
                return "The top bar's buttons and title pill are drawn as one group of glass, which the GPU can redraw together as the chat scrolls. Off: each is drawn on its own."
            case .toolStripGlassGroup:
                return "A message's tool-call buttons are drawn as one group of glass. Off: each button is drawn on its own. Open the chat again after changing it."
            case .toolStripFramesByGeometryChange:
                return "Each tool button reports where it is without a geometry reader, so scrolling past a strip does not re-measure it. Off: a geometry reader under each button."
            case .scrollButtonFadeOnly:
                return "The button that jumps to the end of a chat fades in without growing, so its glass is not resized on every frame. Off: it fades and grows."
            case .warmAroundTouches:
                return "For 25 seconds after a touch the screen is kept ready to move, so the first frame of a scroll after a pause is not late. Off: the first frame after a rest can be late."
            case .edgeExposureOncePerTouch:
                return "A touch near the left edge is checked once for the swipe back, not once by each of its two recognisers. Off: each checks the whole window."
            case .consoleLogsWaitForRest:
                return "The web page's console lines are handled once a scrolling list or a slide comes to rest. Off: each is handled as it arrives."
            case .moveOnlyNearRows:
                return "When the chat's cover goes up or down, only the messages on screen join it; the others follow a few at a time. Off: every loaded message joins at once."
            case .pulsesFollowTab:
                return "A running chat's pulse in the Agents list stops while another tab is showing and starts again when you come back. Off: it pulses under every tab."
            case .voiceStartOffMain:
                return "Voice mode brings the microphone up on a queue of its own, so the screen keeps moving while it starts. Off: the screen waits for it."
            case .screenShownLeaves:
                return "Switching tabs re-runs the Agents screen, its list and the chat only where they must catch up on being shown. Off: each runs whole on every switch."
            case .composerPlainButtons:
                return "Every button and pill in the composer sits on its glass without a glass shape of its own; the composer keeps its frosting. Off: each has its own glass."
            case .composerFilledButtons:
                return "Every button and pill in the composer keeps its circle or capsule as a soft fill instead of glass; the composer keeps its frosting. Off: each has its own glass."
            case .chatLayerListPictureHold:
                return "The list's picture stays until the bars have finished switching to the list, then the live list comes back. Off: the live list comes back as the swipe lands."
            case .resignKeyboardOnEdgeTouch:
                return "A finger landing on the left edge over a chat puts the keyboard away then, before the swipe back moves. Off: it goes as the swipe starts to move."
            case .prewarmListedChats:
                return "When the list shows, its first chats are woken on the server, so opening one soon after doesn't wait for that. Off: a chat is woken by opening it."
            case .prebuildChatOnRest:
                return "A finger resting on a row lays the chat out out of sight, so its slide has nothing new to draw. Off: the chat is laid out as it slides."
            case .listPulseHalfRate:
                return "A running chat's pulse in the list redraws 15 times a second instead of 30, halving what the screen redraws while agents work. Off: 30 times a second."
            case .keyboardReadByChatHost:
                return "When the keyboard comes up, only the chat moves its last message clear of it; the screen around it, the message box included, isn't rebuilt. Off: the whole screen follows the keyboard."
            case .groupBubbleMeasuresOnce:
                return "A long message from another agent or teammate is measured once, at the width it is drawn at, instead of at two widths to choose a layout. Off: both are measured."
            case .textDrawnOffMain:
                return "Paragraphs and headings in messages are measured and laid out in the background and drawn ready, so a message joining the screen doesn't hold up a frame. Their text can't be selected in place yet. Off: SwiftUI lays out all message text as it draws. Open the chat again after changing it."
            case .splitTallMessages:
                return "A very long message is drawn as several pieces, so scrolling past it only lays out the piece on screen. Off: the whole message is laid out at once."
            case .switcherKeepsChatCover:
                return "Pulling down to switch screens leaves the open chat where it is instead of rebuilding it under the overview, so the pull starts without a pause. Off: the chat is moved back into the app as the pull begins."
            case .turnInsetsFromOwnPose:
                return "When the phone turns or the Duo folds, the Agents screen guesses its new width only from widths it measured in that same pose, so a guess can't carry the last pose's rail into the next one. Off: a turn can learn from a width measured in the pose before."
            case .chatCoverInPlace:
                return "An open chat stays where it is in the Agent tab and the tab's other views are hidden around it, so opening a chat, going back and turning or folding don't build the chat again. Off: the chat moves onto its own layer over the tab and back, and is built again each time."
            case .splitGroupMessages:
                return "Very tall messages from agents and people in a group are drawn in parts, as your own are. Their parts don't yet line up with the sender's picture, so this is for measuring. Off: they are drawn whole."
            case .layoutCheckRelayout:
                return "After the phone turns, folds or shares the screen, if the app finds its own layout wrong (part of the screen left empty, the list under the rail), it lays itself out again. Off: it only notes the mistake in its log."
            case .agesPauseWhileScrolling:
                return "A chat's age in the lists stops counting while you scroll and for a second after, then catches up. Off: it counts every second, scrolling or not. Takes effect at once."
            case .hiddenScreensIgnoreKeyboard:
                return "A screen behind another tab doesn't redraw as the keyboard comes and goes; it takes the keyboard's place when you come back to it. Off: every screen follows the keyboard."
            case .turnPredictsShellMeasures:
                return "A turn or fold uses the tab bar and column sizes the app last saw at the new size, so the screen is laid out once instead of two or three times. Off: they are measured again after each turn."
            case .turnSettlesChatChromeOnce:
                return "While the phone turns or the Duo folds, the message box and the bar over the chat wait for the final size and move once. Off: they follow each size on the way."
            case .windowSkipsSameLaunch:
                return "A turn, a fold or coming back to the app no longer rebuilds the whole window when nothing it shows has changed. Off: the window rebuilds from its root each time."
            case .hiddenChatHoldsGeometry:
                return "A chat behind another tab takes a turn or fold only when you come back to it, so a turn on Home doesn't redraw it. Off: it redraws with every turn."
            case .olderPagesAskedEarly:
                return "Scrolling back through a chat asks for older messages six screens before the top, and again as soon as each page arrives. Off: three screens before, and no sooner than 1.5 s after the last."
            case .growthReachesOneSide:
                return "At the end of a chat, the messages above are all prepared while it rests, up to 160, so scrolling back through history has nothing new to build. Off: up to 80 above are prepared."
            case .parkedCoverDropsFarRows:
                return "While another tab shows, the hidden chat keeps only the messages that were on screen; the rest come back a few at a time when you return. Off: every message stays and is restyled on each tab switch."
            case .listSkipsIdleUpdates:
                return "When the chat is handed the same messages again (switching tabs, say), it doesn't lay them all out again. Off: every update lays out every message on screen."
            case .sceneSizeHold:
                return "While Ripul is in the background, the screen keeps its size and appearance, so the pictures iOS takes for the app switcher don't lay it out again at other sizes; the real size is applied once on return. Off: each picture lays the whole screen out. Takes effect when the window is next made."
            case .agentSplitContainer:
                return "The agents list and the chat are two separate screens inside one container, and the list is hidden while a chat covers it. Off: one SwiftUI layout holds both. Takes effect when the Agents screen is next made."
            case .rowStrutCache:
                return "Each session row's line height is measured once per text size and reused, not measured again every time the list lays out. Off: measured on every layout."
            case .coveredListIdle:
                return "While a chat covers the session list, the list doesn't redraw or re-sort for agents' activity; it catches up once when it shows again. Off: it follows every change while covered."
            case .openTailBand:
                return "Opening a chat builds only the rows on screen, and the rows above come in one at a time once the chat has slid in. Off: a few rows beyond the screen are built as it opens too."
            case .voiceModeLeaf:
                return "While voice mode waits on the agent, its second-by-second count redraws only voice mode's own panel, not the chat and its message box. Off: the whole chat view redraws with it."
            case .fastObservationDates:
                return "Observation dates are read directly from the form the page sends, not through the system's date formatter on the main thread. Off: the formatter reads them."
            case .siriContextOffMain:
                return "What Siri knows of the screen is kept in memory and saved a moment later in the background, not read and written each time the screen changes. Off: read and written at once."
            case .composerSkipsParent:
                return "The composer and its input redraw when something they show changes, not every time the chat around them redraws. Off: they redraw with the chat."
            case .liveSlides:
                return "Opening a chat and swiping back move the live chat by a transform, so nothing in it is laid out in every frame. Off: SwiftUI moves the chat's frames. Relaunch after changing it."
            case .composerQuietGeometry:
                return "The composer looks at where it is in the window only while its @ or slash menu is open, so opening or swiping back from a chat doesn't lay it out in every frame. Off: it watches always."
            case .composerRoomQuiet:
                return "The composer and its input redraw only when the turn starts, pauses or stops, not at every step of an agent's turn or a room's typing. Off: they redraw at each."
            case .parkedAgentPage:
                return "The chat's web page belongs to the app and waits in a tiny spot in the window while the Agents tab isn't shown, so it keeps running and never reloads. Off: the page lives in the Agents tab and leaves the window with it. Relaunch after changing it."
            case .foldKeepsBarMetrics:
                return "A fold that only narrows the tab view inside the same window keeps the tab bar's measurements, so the shell isn't redrawn for them. Off: they are dropped and measured again."
            case .composerTurnLeaf:
                return "When the agent starts, pauses or stops, only the message box redraws, not the whole composer around it. Off: the whole composer redraws. Reopen the chat after changing it."
            case .composerSpeechKept:
                return "The composer keeps its dictation provider when it shows again, so coming back to a chat or the Agents tab doesn't redraw the composer. A changed dictation choice still takes effect. Off: a new provider is made each time it appears."
            case .composerChromeKeptOffTab:
                return "The chat keeps its composer's link to the tab bar while another tab shows, resting, so switching tabs changes nothing in the composer. Off: the link is dropped on every switch away and made again on the way back."
            case .keepComposerChrome:
                return "The chat keeps its composer's link to the tab bar while the list covers it, so opening a chat changes nothing in the composer. Off: the link is dropped under the list and made again on every open."
            case .chatLayerListLiveWhenQuiet:
                return "After a swipe back, the list's picture stays until nothing moves, or until you touch the list. Off: the live list comes back half a second after the swipe lands."
            case .chatLandTwoStep:
                return "A swipe back lands in two steps: the bars switch first, the list's rows a moment later. Off: both on the same frame."
            case .chatLayerListPicture:
                return "A swipe back from a chat reveals a picture of the session list, and the live list replaces it once the swipe has landed. Off: the live list is shown as the swipe starts."
            case .snapshotSlides:
                return "Opening a chat and swiping back move a picture of it, so nothing in it is laid out or redrawn under the finger. Off: the chat itself moves. Relaunch after changing it."
            case .workspaceBarLeftOut:
                return "For measuring: the tab bar is not drawn, so nothing is blurred under it; it cannot be pressed. Off: the tab bar as always."
            case .sharedLoopFrames:
                return "A running chat's spinner and waiting glyph step on the composer glow's frames, so the screen is drawn about 12 times a second. Off: each asks for its own frames, about 29 a second together."
            }
        }

        var key: String {
            switch self {
            // Made the default after phones had stored it off while it was measured.
            case .composerFilledButtons: return "ripul.nativeChatPerf.composerFilledButtons.filled"
            case .tabBarOneGlass: return "ripul.nativeChatPerf.tabBarOneGlass.lighter"
            case .composerOneGlass: return "ripul.nativeChatPerf.composerOneGlass.oneGlass"
            case .moveOnlyNearRows: return "ripul.nativeChatPerf.moveOnlyNearRows.on"
            case .coveredListIdle: return "ripul.nativeChatPerf.coveredListIdle.on"
            case .rowStrutCache: return "ripul.nativeChatPerf.rowStrutCache.on"
            case .voiceModeLeaf: return "ripul.nativeChatPerf.voiceModeLeaf.on"
            case .pulsesFollowTab: return "ripul.nativeChatPerf.pulsesFollowTab.on"
            case .voiceStartOffMain: return "ripul.nativeChatPerf.voiceStartOffMain.on"
            case .listPulseHalfRate: return "ripul.nativeChatPerf.listPulseHalfRate.on"
            case .hiddenScreensIgnoreKeyboard: return "ripul.nativeChatPerf.hiddenScreensIgnoreKeyboard.on"
            case .keyboardReadByChatHost: return "ripul.nativeChatPerf.keyboardReadByChatHost.on"
            case .splitTallMessages: return "ripul.nativeChatPerf.splitTallMessages.on"
            case .turnSettlesChatChromeOnce: return "ripul.nativeChatPerf.turnSettlesChatChromeOnce.on"
            case .switcherKeepsChatCover: return "ripul.nativeChatPerf.switcherKeepsChatCover.on"
            case .turnPredictsShellMeasures: return "ripul.nativeChatPerf.turnPredictsShellMeasures.on"
            case .chatCoverInPlace: return "ripul.nativeChatPerf.chatCoverInPlace.v4"
            case .groupBubbleCache: return "ripul.nativeChatPerf.groupBubbleCache.on"
            case .groupBubbleMeasuresOnce: return "ripul.nativeChatPerf.groupBubbleMeasuresOnce.on"
            case .toolStripFramesByGeometryChange: return "ripul.nativeChatPerf.toolStripFramesByGeometryChange.on"
            case .listSkipsIdleUpdates: return "ripul.nativeChatPerf.listSkipsIdleUpdates.on"
            case .edgeExposureOncePerTouch: return "ripul.nativeChatPerf.edgeExposureOncePerTouch.on"
            case .consoleLogsWaitForRest: return "ripul.nativeChatPerf.consoleLogsWaitForRest.on"
            case .growthReachesOneSide: return "ripul.nativeChatPerf.growthReachesOneSide.on"
            case .scrollEdgeEffects: return "ripul.nativeChatPerf.scrollEdgeEffects.off"
            case .topBarGlassGroup: return "ripul.nativeChatPerf.topBarGlassGroup.on"
            case .toolStripGlassGroup: return "ripul.nativeChatPerf.toolStripGlassGroup.on"
            case .scrollButtonFadeOnly: return "ripul.nativeChatPerf.scrollButtonFadeOnly.on"
            case .tightWindow: return "ripul.nativeChatPerf.tightWindow.on"
            case .holdPassedRows: return "ripul.nativeChatPerf.holdPassedRows.on"
            case .chatLayerListPicture: return "ripul.nativeChatPerf.chatLayerListPicture.default"
            case .chatLayerListPictureHold: return "ripul.nativeChatPerf.chatLayerListPictureHold.default"
            default: return "ripul.nativeChatPerf.\(rawValue)"
            }
        }
    }

    /// "All of it": off puts every option back to the old behaviour.
    public static let allKey = "ripul.nativeChatPerf.all"

    #if DEBUG
    /// `ripul://perf?list.overscanMoving=<n>`: how many rows beyond the screen the chat list
    /// mounts a layout while it moves, in place of its own number, for an A/B on a phone
    /// (`NativeChatListScroller.overscanMountsWhileMoving`). Nil keeps the list's.
    @MainActor public static var debugOverscanMountsWhileMoving: Int?
    /// `ripul://perf?motionMin=80`: the lowest rate `motion120` asks for while the chat moves,
    /// in place of 120, in case holding 120 Hz into a coast's slow tail costs frames of its
    /// own where the system would ease to 60 (Antigravity, 15 November 2026).
    @MainActor public static var debugMotionMinimumRate: Float = 120
    /// `ripul://perf?heldRowsCap=16`: how many hidden rows `holdPassedRows` keeps in the
    /// window, in place of 60, to size it by measurement (nil keeps 60).
    @MainActor public static var debugHeldRowsCap: Int?
    /// `ripul://perf?fold.composer=off` (also `fold.tabBar`, `fold.overlay`): one part of the
    /// bars' fold held still while the rest folds, to measure what each part costs a fling's
    /// frames (13 November 2026: a fold on the iPhone 15 Pro Max made 20 of 584 frames late,
    /// against 2 of 799 with the fold off). `composer`: its rows and buttons stay open.
    /// `tabBar`: the tab bar keeps its full shape. `overlay`: the composer's container is
    /// placed only at the fold's ends, not in every frame between.
    @MainActor public static var debugFoldPartsOff: Set<String> = []
    /// `ripul://perf?rows.swipe=off` (also `rows.tap`): a message's reply swipe or its tap
    /// for the toolbar left off, to measure what a message's gestures cost the touch that
    /// starts a scroll (14 November 2026: 16-24 ms, much of it SwiftUI's gesture system
    /// making the reply swipe's recogniser as the finger landed). Messages drawn after.
    @MainActor public static var debugRowGesturesOff: Set<String> = []
    #endif

    /// Whether one part of the bars' fold follows it (always, outside the A/B above).
    @MainActor public static func foldPartFollows(_ part: String) -> Bool {
        #if DEBUG
        return !debugFoldPartsOff.contains(part)
        #else
        return true
        #endif
    }

    /// Posted when a switch changes, so running loops, spinners and the page's
    /// forwarding take it at once.
    public static let changed = Notification.Name("RipulNativeChatPerformanceChanged")

    public static func key(_ option: Option) -> String { option.key }

    /// Whether the new behaviour is on for `option`. Answered from memory: the switches are
    /// read on hot paths (a chat list's layout, every row a scroll attaches), and reading
    /// UserDefaults there cost 58 ms of a chat scroll's main thread on the 15 Pro Max
    /// (17 November 2026). The answers are dropped whenever a switch changes (`changed`) or
    /// any default does (`UserDefaults.didChangeNotification`, which `@AppStorage` posts).
    public static func isEnabled(_ option: Option) -> Bool {
        switchCache.value(option) {
            let defaults = UserDefaults.standard
            if flag(defaults.object(forKey: allKey)) == false { return false }
            return flag(defaults.object(forKey: option.key)) ?? option.defaultsOn
        }
    }

    private static let switchCache = SwitchCache()

    /// The switches' answers, safe from any thread. A generation number keeps an answer read
    /// while a switch changed from being kept.
    private final class SwitchCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Option: Bool] = [:]
        private var generation: UInt64 = 0
        private var observers: [NSObjectProtocol] = []

        init() {
            let center = NotificationCenter.default
            for name in [NativeChatPerformance.changed, UserDefaults.didChangeNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    self?.clear()
                })
            }
        }

        func value(_ option: Option, read: () -> Bool) -> Bool {
            lock.lock()
            if let known = values[option] { lock.unlock(); return known }
            let seen = generation
            lock.unlock()
            let answer = read()
            lock.lock()
            if generation == seen { values[option] = answer }
            lock.unlock()
            return answer
        }

        func clear() {
            lock.lock()
            values.removeAll(keepingCapacity: true)
            generation &+= 1
            lock.unlock()
        }
    }

    /// A switch's value: a Bool from Settings, or the text of a launch argument
    /// (`-ripul.nativeChatPerf.ownedList NO`), which UserDefaults keeps as a string.
    /// Read as a Bool alone, a launch argument was ignored, and A/B tests that passed
    /// one ran the new behaviour on both sides (12 November 2026).
    private static func flag(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        guard let text = value as? String else { return nil }
        switch text.lowercased() {
        case "yes", "true", "1": return true
        case "no", "false", "0": return false
        default: return nil
        }
    }

    /// One `[SWITCHES]` line for the perf journal (`ripul://perf?switches=1`): every option this
    /// phone has a stored value for, starred where it differs from the option's default, and
    /// every other `ripul.` key holding a yes or no (the chat layer's, the Duo's, the rail's), so
    /// what is set on a phone is read rather than guessed (19 November 2026).
    public static func storedSwitchesReport() -> String {
        let defaults = UserDefaults.standard
        var options: [String] = []
        var optionKeys: Set<String> = [allKey]
        if let all = flag(defaults.object(forKey: allKey)) { options.append("all=\(all ? "on" : "off")") }
        for option in Option.allCases {
            optionKeys.insert(option.key)
            guard let stored = flag(defaults.object(forKey: option.key)) else { continue }
            options.append("\(option.rawValue)=\(stored ? "on" : "off")\(stored == option.defaultsOn ? "" : "*")")
        }
        // main-thread-ok: one read when the link is opened, never on a hot path.
        let others = defaults.dictionaryRepresentation()
            .filter { $0.key.hasPrefix("ripul.") && !optionKeys.contains($0.key) && $0.value is Bool }
            .map { "\($0.key)=\(($0.value as? Bool) == true ? "on" : "off")" }
            .sorted()
        return "[SWITCHES] options (* = not the default): "
            + (options.isEmpty ? "none stored" : options.joined(separator: " "))
            + " | other ripul. switches: " + (others.isEmpty ? "none" : others.joined(separator: " "))
    }

    /// Call after a switch changes (the settings screen writes the defaults).
    public static func notifyChanged() {
        NotificationCenter.default.post(name: changed, object: nil)
        // The loops listen for this already and restart at their new rate.
        NotificationCenter.default.post(name: PerfSwitch.loopRateChanged, object: nil)
    }
}
