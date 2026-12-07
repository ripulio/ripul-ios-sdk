# Native chat Markdown

`NativeChatMarkdown.swift` is the shared renderer for user and assistant messages,
thinking, questions and Markdown tabs. It parses one complete `MarkdownContent`
per source string, with a bounded cache, then applies a chat theme. Never split
fences before parsing: that loses list/quote nesting and reference definitions.

Sent user messages enable `NativeChatContextMentions`: serialized `[context: ...]`
tokens display as literal `@Title` text, and chat mentions become inline links.
CommonMark source positions restrict the transformation to prose; code, existing
links/images and escaped tokens remain examples. The message and its Copy action
retain the original token. Select text uses the readable display. Cache entries
include the mention mode so assistant examples cannot inherit user formatting.
Chat links send `openChatReference` through the existing native chat action bridge
to the web's shared navigator, including same-Mac, remote and direct-host routing.
This keeps navigation inside the active app when both Ripul and Alice are installed.

The theme follows the web chat's compact spacing in
`chrome-extension/src/logging/components/markdownThemeStyles.ts`: 8-point paragraph
gaps, modest headings, quote rules, table borders and row shading. Colours use
Ripul's semantic roles. MarkdownUI scales the base text with Dynamic Type.
`markdownSoftBreakMode(.lineBreak)` matches the web renderer's `breaks: true`.
Tables use the fork's opt-in adaptive column layout. The actual scroll viewport
width is measured, so tables also adapt inside quotes/lists and after rotation
or window resizing. A subtle width icon at the table's top-right corner offers
**Fit**, **Balanced** (default) and **Wide**, targeting 1, 1.5 and 2.5 times that
viewport. Short columns retain
their natural width; prose columns wrap to fit the selected budget. If readable
minimums cannot fit, columns wrap at those minimums and scroll only as far as
needed. Fit uses 44/320-point minimum/maximum column widths, Balanced 80/400,
and Wide 96/640. These limits include padding and scale with Dynamic Type.
The icon overlaps the top border within the existing table margin, without adding
a control row. On iPhone, its 44-point touch area covers the existing margin and
header; the visible capsule is only 28 by 18 points. It stays pinned while the
content scrolls and follows the actual table edge when a short table does not
fill the viewport. VoiceOver names the control "Table width" and announces the
current choice. Its `NativeRowState` value uses the fork's document-local
`markdownBlockPath`, preserving independent choices
across streaming and chat-row recycling, with height-cache invalidation.
Alignment follows
the Markdown column delimiters, text starts at the top of each row, and header
and alternate-row shading covers full cells.

On iOS 18 and later (including Catalyst), `NativeReplySwipeGesture` rejects
touches originating inside an enabled horizontal scroller before the message
can move or arm a reply. It checks the touched UIKit ancestry up to the gesture's
own view, including horizontal bounce and content insets. Both scroll limits
remain owned by the table; an edge drag never becomes a reply. This also covers
horizontally scrolling code. Normal message text and vertical scrolling keep
their existing gesture behavior. Cancelled or failed reply gestures reset the
message without triggering a reply.

Code blocks use `NativeToolCodeBlock` with compact chrome and unmodified source
for Copy. Language, content and nested position come from the Markdown parser.
The complete position scopes Wrap/Show more independently in the chat row's state
registry. Existing tool-result code panels keep their current presentation and
terminal cleaning. Highlighting still uses the bounded HighlightSwift engine.

## Streaming a block at a time (`-perfOn mdBlocks`, off by default)

An assistant message (its prose and its markdown tabs) can be drawn a top-level block at a time, so a streamed change lays out only the block that grew instead of the whole message. Launch a DEBUG build with `-perfOn mdBlocks` to switch it on; release builds and launches without it draw the whole message as one document, as before.

`NativeChatMarkdownBlocks.split` (in `NativeChatMarkdown.swift`) cuts the source only at a blank line where a cut cannot change what the whole message shows: outside a fence, display maths (`$$`, `\[`) and an unfinished HTML block, before a line at the left margin, and never between two items of one list. Anything uncertain stays in one block. Reference definitions apply to the whole message, so a block that may use one is parsed with all of them, and a block of definitions alone is not drawn. A block's text ends at its last non-blank line, so it is the same string once the text after it arrives: the parse cache returns the same tree and the block's equatable view is not drawn again. Spacing between blocks comes from the same margin table the theme uses (`NativeChatMarkdownBlocks.margins`). Code blocks and tables keep their state under a `block:<n>` scope, since each block's own block paths start from zero.

`NativeChatMarkdownBlocksTests` checks that the blocks render the same HTML as the whole message across fences, loose lists, indented continuations, maths, HTML comments, reference links, tables and setext headings, and that every block before the growing one is already final at each character of a streamed message.

## Maintained dependency

The SDK pins `ripulio/swift-markdown-ui` by commit SHA (`ripul` `be6c280` in
`Package.swift`, including `2.5.0` and the iOS list-link selection fix). The
fork starts at upstream
2.4.1 and keeps its MIT licence. `RIPUL.md` in that repository describes the patch:
stable block-view positions during streaming, a nested `blockPath` on code-block
configuration, correct language extraction from a fence's info string,
adaptive table layout with cell alignment exposed to the theme, a minimum-width
overflow policy, read-only access to the current block path, the always-on
single-pass layout and compact rendering passes documented below, and disabling
iOS `.textSelection` on lists whose links sit above another item or block (which
otherwise hit-test into the next item's ±16 pt `TextSelectionInteractionView`
dead zone).
App-specific styling lives here rather than in the fork.

## Checks

- `NativeChatMarkdownTests`: nested and longer fences, continued list numbering,
  reference links across code, an incomplete streaming fence, the parsed table
  tree, and real macOS scroller widths in a 320-point message.
- `NativeChatTableLayoutTests`: the real app theme in hosted macOS views, covering
  a compact numeric column alongside wrapping prose, resizing, a long code path,
  wide-table scrolling and larger rendered text. macOS hosted tests increase
  the font directly; check iOS Dynamic Type categories on the phone.
  The native macOS menu is exercised directly to verify the three layouts,
  row-height invalidation and independent nested-table choices after streaming
  and unmount/remount.
- Fork `ChatDocumentTests` and `StreamingCodeBlockTests`: parser edge cases and
  real macOS SwiftUI view reuse while nested and top-level code changes.
- Fork `AdaptiveTableTests`: measured cell and text bounds, left/center/right
  alignment, row heights, wide tables, empty/header-only tables and RTL order.
- `ripul-native-app/Tests/ReplySwipe`: UIKit touch routing, real SwiftUI scroll
  hit-testing, rightward direction filtering and cancellation handling. These
  checks do not replace a physical table-scroll/reply trial on the phone.
- The full iPhone build checks the production SwiftUI integration. On the phone,
  compare a native message with its web version in light/dark appearance: headings,
  single newlines, nested lists/quotes, tables, code Copy/Wrap and streamed replies.

The custom `mermaid`, `report` and `steps` fences use the native components
described below. Arbitrary HTML layouts are not rendered.

## Feedback regression pass, October 2026

The fork is pinned to `2.4.2-ripul.5` (`70101ea`). It fixes spaces lost after
styled spans at line starts, avoids deeply nested SwiftUI Text concatenation,
and bounds very long paragraphs at existing rendered line breaks. The latter
also addresses a measured accessibility snapshot stall with 1,200 linked lines.
Mixed image paragraphs now flow real image views. The app opts into
`markdownInlineImageFlow()` for headings and cells too, retaining image links,
alt labels and fitting widths even inside nested emphasis.

Tap a message's **Select** action to open one continuous native text view. Its
source is a value snapshot, so a streamed update cannot invalidate the selection.
Selection crosses paragraphs, lists and tables; table cells copy as tabs.
**Copy** publishes plain text and RTF (including bold, italic, code and links).
**Reply** uses the selected text with the existing reply excerpt limit. **Select
all** is explicit because the read-only UIKit context menu does not consistently
offer it. The ordinary message Copy action still copies the original Markdown.

Inline `$…$` / `\(…\)` and display `$$…$$` / `\[…\]` math use native
[SwiftMath](https://github.com/mgriebling/SwiftMath), exactly version 1.7.3, with
its MIT notice bundled. Delimiters are protected before the whole document is
parsed; fenced/indented code, code spans, image alt text, link destinations,
escaped dollars and ordinary prices remain literal. Unclosed streaming math
stays visible; unsupported or excessive expressions show their original notation.
The raster cache is bounded, follows font size and semantic colour, and checks
formula dimensions before allocating a bitmap. Long formulas scroll within the
message instead of reducing the font size. Their accessibility label is the
original notation, not a semantic spoken-maths translation.

Verification uses two standalone apps: the fork's `Examples/RegressionLab`
(6 UI checks, including actual image/link taps and Dynamic Type) and this repo's
`ripul-native-app/Tests/MarkdownFeatures` (6 hosted checks and 2 UI checks for
cross-paragraph selection, RTF round trips, reply, math parsing/rendering and
actual equation bounds). The original 15 SDK Markdown/table/state checks and
68 applicable fork checks pass; the previously reproduced upstream Font equality
failures remain excluded. The seven-level nested-list fixture did not reproduce
the reported freeze. No screenshots or physical VoiceOver approval are claimed.

Textual was evaluated but not adopted: its current minimum platforms exceed
this SDK's iOS 17 / macOS 14 support. Retaining MarkdownUI also keeps the tested
per-table state, native code controls and horizontal gesture ownership.

## Native fenced extensions

`NativeMarkdownFencedBlock` dispatches parsed code blocks by language; it does
not split the Markdown source. All extensions retain the original fence's full
`blockPath` scope, so nested and identical blocks have independent UI state.
Ordinary and unrecognized languages keep the existing Copy/Wrap/Show more panel.

- **Mermaid:** MermaidKit 2.9.0 (MIT notice bundled) parses, lays out and draws
  natively. A serialized worker coalesces streamed changes, renders off the main
  thread and caches by source, semantic colours and Dynamic Type scale. The
  vector size preflight limits bitmap allocations before rendering. A bounded
  inline preview opens the shared UIKit image viewer for pinch, double
  tap and pan; the Mac has a zoom slider. Source and Copy remain available.
  An open sheet holds a snapshot while the original message streams. Unsupported
  input, parser diagnostics for dropped flowchart statements and excessive input
  remain readable as source. The engine covers core Mermaid syntax, not every
  mermaid.js feature: styling/click directives are ignored in favour of the app
  theme, and no diagram-supplied script or network request runs. VoiceOver gets
  the engine's diagram description. This is native-app support; the web chat
  still renders Mermaid as code.
- **Report:** the web report JSON contract becomes native headings, statistics,
  proportional bars, notes and a full data table. Normalization uses the same
  limits and scales amount-only bars against the report's maximum. JSON work
  runs on a serialized worker and streamed edits are coalesced. Streaming
  reports show only completed JSON values, with no export controls until
  complete; invalid payloads fall back to source. Chat previews are bounded;
  the full report uses reusable List cells and the table uses lazy rows.
  Export shares the complete CSV or a printable, escaped HTML document through
  the system share UI. `download: false` hides export controls. The web's
  optional WAC host to-do/auto-add hooks are not part of Ripul's chat and are
  not invoked by viewing a native report.
- **Steps:** a native disclosure labelled “How this is worked out”, initially
  closed, with literal selectable text matching the web contract. Its expanded
  state uses `NativeRowState`, survives streaming/remount and invalidates the
  chat row's cached height.

`ripul-native-app/Tests/MarkdownExtensions` is the standalone simulator app for
these production components. It exercises rendering and actual controls without
screenshot comparisons; see its README for the build and test command.

## Layout and first-pass height performance (November 2026)

Owned-list row sizing (`UIHostingController.sizeThatFits` as a child view
controller in the window) originally suffered two compounding costs: almost every
Markdown row measured before its `BlockMarginsPreference` and `GeometryReader`
table width settled (causing mid-scroll/idle `[LISTCORR]` height corrections of
up to 285 pt), and per-block/per-item/per-cell SwiftUI wrapper views plus
`AttributedString` dictionary bridging made tall messages take 19–30 ms to settle.

Passes 1–7 (`c3f0df90f`..`f369e15b6`, fork `perf/lighter-blocks` `97cd258`..`ad7867f`)
run unconditionally by default with no runtime A/B switches, eliminating height
corrections and cutting layout time by 4–6× while keeping SwiftUI's native `Text`
and byte-identical rendered pixels:

### Always-on layout and rendering passes

- **Passes 1–3 (`97cd258`..`c1bf001`):** `markdownBlockMargins(NativeChatMarkdownBlocks.blockMargins)` computes top-level and nested block spacing from the parsed AST on pass 1 (skipping `BlockMarginsPreference`); `BulletedListView` and single-item `NumberedListView` skip `ColumnWidthPreference`; and `NativeChatMarkdownTable` uses `NativeTableViewportLayout` + tap-deferred `NativeTableWidthControl` instead of an eager `SwiftUI.Menu`.
- **Pass 4 (`c6d0fcc`):** Declarative `.paragraph(lineSpacing: .em(0.2))`, `MarkdownTableCellStyle`, pre-collected `textStyleAttributes`, single-pass inline font resolution, flattened stateless `InlineText` / single-child `BlockSequence`, and non-overlapping `Shape`-batched table backgrounds and borders.
- **Passes 5–6 (`942cb35`..`68dd3f9`):** `Equatable` on `Theme`/`BlockStyle`/`InlineTextStyles` so unrelated UIKit environment updates do not re-evaluate `Markdown` subtrees; `BulletedListLayout` + `BulletProbeMetricsCache` + 6-slot `BulletedListLayout.Cache` without per-item `Label`/`HStack`s; bare `Text` cells in `AdaptiveTableLayout`; `ParagraphStackLayout`; and `DirectTextStyle` `Text(verbatim:)` balanced concatenation (skipping `Foundation.AttributedString` and `AttributedStringTextStorage` bridging for plain/strong/emphasis runs).
- **Pass 7 (`f53b0d5`..`ad7867f`, SDK `f369e15b6`):** Declarative `.headings(fontWeight: .semibold, fontSize: .em(1.1), lineSpacing: .em(0.15))`, `DirectBlockSequenceView` + `BlockSpacedStackLayout` for mixed top-level replies (skipping `VStack`, `_PaddingLayout`, `BlockNode` switch chains, `HeadingView` `AnyView`s, and `.id(kebabCased())`), `StaticViewBatch` binary tuple unrolling (`< 32` items), `InlineAttributesCache`, `MarkdownContent.hasImages`, zero-allocation `hasMultipleTextChunks`, and `sizedAtAvailableWidth` tracking so dual-width container layouts (`NativeAdaptiveGroupBubbleLayout`) re-measure tables cleanly at `placedWidth`.

### Device benchmarks on iPhone 15 Pro Max (`ripul://perf?bench=markdown`)

`NativeChatMarkdownBench` compares Markdown (`selectable` and `markdown`) directly
against plain `SwiftUI.Text` (`plainSelectable` and `plain`) as child view controllers:

- **Real-list height corrections (`[LISTCORR]`):** Scrolling a long chat before
  Passes 1–3 produced **19 height corrections** (up to `−285 pt` on replies with
  tables; `1031 → 951 pt` on a thinking block). With Passes 1–7 active, **0
  corrections** occur across newly mounted and idle-built rows, at identical
  drawn heights.
- **Child view controller `sizeThatFits` (`400 pt`, 5-round medians in `[MDBENCH]`):**
  - Pass 4 (`d680802ef`, thermal fair, non-selectable): against old settled
    layout (`first + settle`), `reply` dropped `28.9 → 10.9 ms` (`selectable`
    `17.2 → 10.8`), `list` `22.8 → 10.5`, `table` `30.1 → 7.3`, `paragraphs`
    `6.3 → 3.0`, `notice` `3.8 → 1.7`, `code` `8.1 → 2.4`, with identical
    heights (`818, 394, 39, 504, 603, 485, 617` pt).
  - Pass 5 (`e445d4d61`, thermal nominal, selectable): against Pass 4 alone,
    `list` `10.1 → 5.9 ms`, `reply` `9.8 → 7.2`, `table` `6.7 → 5.0`,
    `paragraphs` `2.8 → 2.8`, `code` `2.6 → 3.1`.
  - Pass 6 (`8d3b59b39`, fork `83cd82d`, thermal nominal, 5 rounds):

| Sample (`400 pt`) | Morning settled | Pass 4 (selectable) | Pass 5 (selectable) | Pass 6 (selectable) | Pass 6 (non-selectable) | Plain `SwiftUI.Text` (non-selectable) |
|---|---:|---:|---:|---:|---:|---:|
| `reply` | 22.2 ms | 9.0 ms | 7.2 ms | **5.4 ms** | **5.5 ms** | 7.5 ms |
| `list` | 19.0 ms | 9.3 ms | 5.9 ms | **4.1 ms** | **3.8 ms** | 4.6 ms |
| `table` | 21.9 ms | 6.3 ms | 5.0 ms | **3.6 ms** | — | — |
| `paragraphs` | — | 2.8 ms | 2.8 ms | **2.0 ms** | — | — |
| `code` | — | 2.4 ms | 3.1 ms | **2.4 ms** | — | — |

  - Pass 7 (`f369e15b6`, fork `ad7867f`): adds a further 3–12% reduction on mixed
    top-level replies (`8.12 → 7.49 ms` selectable, `5.54 → 4.99 ms`
    non-selectable on iOS Simulator at `400 pt`), with replay verification on the
    full 158-row `"Train yard Mac builds"` chat showing `78,381 pt` settled
    height and `0` idle layout calls.

### Remaining cost floor in `reply`

Time Profiler (`xctrace`) on Pass 7 shows MarkdownUI's own Swift code is under
**4%** of `reply`'s `sizeThatFits`. The remaining cost is SwiftUI/CoreText/UIKit
work required for faithful rendering and interaction:

- **27 separate `SwiftUI.Text` views + CoreText + inline `code` background runs
  (~61%):** Each block, bullet item, and table cell needs its own `Text` view
  (and `.textSelection(.enabled)` adds ~0.09 ms per `Text` responder). Runs of
  paragraphs cannot be merged into one `Text` without changing pixels or
  corrupting selection copy because `SwiftUICore` (`Text.ResolvedProperties.Paragraph`)
  constructs one uniform `NSParagraphStyle` from `EnvironmentValues.lineSpacing`
  (`3 pt`) and overwrites per-run `AttributedString` `paragraphStyle`.
- **Table `ScrollView(.horizontal)`, width control, and cell measures (~19%,
  ~1.0 ms total on 15 Pro Max):** `AdaptiveTableLayout` already sets
  `canReuseUnwrappedCellHeights = true` so unwrapped cells are measured once, and
  `ScrollView(.horizontal)` is required for horizontal overflow and
  `NativeReplySwipeGesture` touch ownership.
- **`NativeToolCodeBlock` (~12%, ~0.65 ms in `reply`, 2.4 ms for a 30-line `code`
  message on 15 Pro Max)** and **6 bullet SF Symbol `Image`s (~8%)**: neither has
  a ≥ 1 ms per-message saving available without removing required controls
  (`ScrollView`, `Copy`, or `Wrap`).

### Cross-revision parity tests and rules for future changes

- **Mandatory parity checks before changing Markdown layout or theme code:**
  1. `NativeChatMarkdownParityTests/testDefaultConfigurationMatchesForkC6d0fccBaseline`
     (iOS Simulator, iOS 27 @ 3x): verifies all **35 UIKit PNG SHA-256 digests**,
     byte counts, first-pass heights, and settled heights (7 corpus documents ×
     widths `320`/`400` × `selectable` `false`/`true`, plus all 7 `[MDBENCH]`
     samples) against the baseline captured at `e1b1eb1ed` (fork `c6d0fcc`).
  2. `NativeChatMarkdownParityTests/testStaticMarginsMatchHeightsAndRenderedPixelsAcrossCorpus`
     and `testBenchSamplesFirstPassStaticEqualsSettledDynamic` (macOS and iOS).
  3. Fork `swift test --skip FontPropertiesTests` (80 tests, including
     `LightweightBlocksTests` and `StaticBlockMarginsTests` byte-for-byte TIFF
     comparisons).
- **What is safe vs unsafe to change:**
  - **Keep `NativeChatMarkdownBlocks.blockMargins` and `NativeChatMarkdownBlocks.margins(_:)`
    in lockstep with `NativeChatMarkdownTheme`:** static first-pass heights only
    match dynamic `.markdownMargin(...)` preferences when both tables agree.
  - **Keep `NativeTableViewportLayout.explicitAlignment` returning `nil`:** the
    default implementation queries child alignment guides before `availableWidth`
    is seeded, causing a redundant narrow table measurement pass.
  - **Keep `Theme.==` exhaustive in the fork:** omitting any stored style or
    revision causes SwiftUI's `Equatable` short-circuit to drop theme changes.
  - **Keep `BlockSpacedStackLayout` gated to `listLevel == 0` and proposing
    `proposalWidth` in `placeSubviews`:** nested multi-block list items rely on
    `VStack`'s `.firstTextBaseline` inside `Label`, and proposing `itemSize.width`
    instead of `proposalWidth` invalidates width-keyed caches in
    `BulletedListLayout` and `AdaptiveTableLayout`.
  - **Keep `ScrollView(.horizontal)` on tables and code blocks:** removing or
    deferring the `UIScrollView` breaks `NativeReplySwipeGesture`'s ancestry check
    for horizontal pan ownership.
  - **Never schedule `onViewportResize()` from `NativeTableViewportLayout.sizeThatFits`:**
    dual-width parent layouts (`NativeAdaptiveGroupBubbleLayout` probing `291 pt`
    beside and `373 pt` underneath in the same pass) hit `ScrollView(.horizontal)`'s
    cached height on the second probe and would schedule `resizeRevision &+= 1`
    every RunLoop turn; pin `placedWidth` in `placeSubviews` and check
    `NativeChatMarkdownParityTests/testPass6BulletListStreamingAndIdleConvergence`.
