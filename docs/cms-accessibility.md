# Larger text and VoiceOver on a site's pages, on iPhone

Android follows the same rules for larger text: what differs is under [Android](#android).

## Larger text

Everything a site draws follows the person's text size (Settings → Accessibility → Display & Text Size). There are seven ordinary
sizes and five larger ones, the *accessibility sizes*, which are about two to three times the usual. Many people use an ordinary size
above the default, so look at both.

### What the engine does by itself

- **Words are drawn whole.** A few short words with too little room are drawn smaller before one of them is broken over two lines: no
  "Projecte" over "d", no "£1,874." over "84" (`CmsWholeWords`). Figures that follow one another ("56h 00m") share a line. They shrink
  to the width they have, never to a height: to 60%, or back to their size at the default setting where that is further. It covers
  text nodes with no `minScale` of their own and, from engine 0.10.35, those whose `lines` are enough for them ("Certificates" under a
  picture, with two lines to it, was "Certificate" over "s"), a card's figures and totals, a form's heading and, from engine 0.10.37,
  its Save button, beside a Cancel that keeps its own width ("Connec" over "t"). A paragraph, a long run
  with no space in it (an address, a code) and a script whose words have no spaces wrap as they always have. Ripul's own screens (the
  host theme) lay theirs out themselves.
- **A paragraph has all the lines it needs** wherever there is room for them (from engine 0.10.15, `CmsContentColumnLayout`). A row offers
  what is in it the height it asked for. SwiftUI's stack then shared that out, half of what was left to each of the last two, and a
  list under a heading that wraps lost the end of its one long line to "…", with the room for it empty underneath. That was at any
  text size: a heading of two lines and one long line under it were enough. A site can hold a text itself for older apps, with
  `lines` and `minScale` (8 and 0.99, say), and it is then drawn at its own height.
- **What scrolls over a pinned header has all the height it needs** (from engine 0.10.27). The layers that hold the two offered the page
  the height it had asked for, and its stacks shared that out in the same way: a home page of cards cut one off at its top and lost the
  end of the one above it. The page takes its own height there now (`CmsPinnedLayers`),
  and a stack of cards gives each card its own (`CmsContentColumnLayout`).
- **What stands side by side goes one under another at the accessibility sizes**: a card's figures, totals and buttons (its `equal` ones
  too, from engine 0.10.37), a breakdown's label over its amounts, a section's heading over its button, two dates or times in a form's
  row, a choice's name over what stands at the row's end, a form's heading over its chip.
- **A choice's name takes a second line** from the first size above the default.
- **A masthead scrolls away with the page** when it would leave too little of it, all but its row with Back
  ([A header too tall to stay](cms-masthead.md#a-header-too-tall-to-stay)). A tab's own page has done so from the start; the page a tab
  opens and a form do from engine 0.10.37, where the page had gone over the header's words.
- **A numbered card's circle is as large as its number**, and what stands at the end of its heading goes under it at the accessibility
  sizes (from engine 0.10.37).
- **A `buttonMenu`'s rows stop growing** at the largest ordinary size, since the menu has to fit the screen whole.

### What a site sets

| Property | On | What it does |
|---|---|---|
| `stackAtLargeText` | `row` | Its children go one under another at the accessibility sizes. A `width` in points on a `stack`, `row` or `text` is dropped then, because it was a column's. A picture keeps its own. So does a box (a `background` or `border`) with no `padding` at its sides, whose width is all the room its words have: give a button side padding and it grows with them. A row with a `minHeight`, which is a card's whole row, has the same room on every side then, the most of its `padding` at any (from engine 0.10.44) |
| `lines` with `minScale` | `text` | Held to that many lines, and drawn as small as `minScale` (0.5 to 1) to fit them. Before engine 0.10.0 such text also shrank when its stack was a point too short, at every text size, so look at it on the oldest app the site still serves |

A row with a name and an amount in it needs `stackAtLargeText` unless the name may wrap beside the amount.

### Looking

```bash
xcrun simctl ui <udid> content_size extra-extra-extra-large   # the largest ordinary size
xcrun simctl ui <udid> content_size accessibility-large       # the second of the five larger ones
xcrun simctl ui <udid> content_size large                     # back to the default
```

The app follows at once. On a phone: Control Centre → Text Size, which can also change one app alone.

### Limits

- A list in a form (`amountList`) works out its rows' heights before it draws them, so a long name there shrinks to 70% rather than
  taking another line, and is cut after that.
- The month's grid keeps its day numbers small, as iOS's own Calendar does. A day's details follow the text size.
- The web has no text-size setting to follow: a browser's own zoom does this work.

### Android

The same rules since 31 December 2026 (`CmsWholeWords.kt`, and `cmsReadsLarge` for "one under another", from 1.5 times the usual size):
words whole in text nodes, a card's figures, totals and buttons, a breakdown, a form's heading and the calendar's weekday names; a card's
figures and buttons, a breakdown, a choice's row and a numbered card's heading stacked, the circle of its number as large as the number; a tall
pinned block let go (`CmsPinnedLayers`), when the clock takes the page's own colours, and of a pushed page's header or a form's all but the row
with Back, which stays on the header's fill (1 January 2027); a title that shares Back's row (`titlePlacement`) under it, with the header to
itself; a floating button's menu held at 1.35. A tab's name grows to 1.3 and gives way before it is cut, since Material's
bar scales it where iOS's doesn't. An icon in a line of words grows with them (`Dp.withWords()`), as one sized by a text style does here. A
calendar's days grow to 1.15 and no further. A text with a `height` of its own is as tall as its words need: here one that is taller than
that is cut to "…". And no word is broken in a text with more words than it has `lines` for, which is only cut at its end: here
"Contracts – 2026" under a folder is "Contr" over "acts". An amount with a `minScale` and any number of lines is kept whole too: here it is broken
by the letter. `adb shell settings put system font_scale 2.0` is the largest there is.

## VoiceOver

- **A card is read as one thing** when its tap is all there is to press in its words: "Records, All 8 jobs, 1st to 31st December…,
  button", and the whole card is the target (`CmsCardParts.saysOneThing`). Its buttons stand apart and are read after it. A card with
  something else to press in its words (a node with a `tap`, a close button, an accessory, figures that open) is read piece by piece.
- **It is read in the order it is drawn.** Figures in columns come out column by column ("Worked, Projected, 56h, 70h"): give that row
  a `label` with them in order. A node's `label` replaces everything in it.
- **A button's `label` says what it is for** where several look alike: "Wac In at {name}", not five of "wac in".
- **A calendar's day** says its whole date, whether it is chosen, and what its markers stand for.
- A picture without a `label` isn't read.

Apple's own audit finds most of what is missing, from a UI test: `try app.performAccessibilityAudit { issue in … }`. It also lists what
is hidden from VoiceOver on purpose (the disc over the tab bar, the words inside a labelled button) and text behind the tab bar's glass.
