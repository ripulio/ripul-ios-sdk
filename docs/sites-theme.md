# The theme editor in Sites

**Theme**, beside Blocks on the switch in [Sites](sites.md): change a CMS site's colours while looking at its real iPhone screens.

Peter, 22 December 2026: "We need a first class theme editor as part of the cms editor framework … The wac theme editor is good, but not great and not responsive for desktop … we can do a lot better in terms of ux especially when we have space on the desktop."

A site's colours are in three tiers ([cmsThemeTokens.md](../../chrome-extension/docs/architecture/cmsThemeTokens.md)): colours by name, meanings that link to them, and the parts the CMS draws by itself. This edits all three.

## Using it

- **Point at the thing, not its name.** Click any word, day, button or card on a phone and the panel says what colours it, what it is linked through and what it lies on. On a Mac the pointer names each thing as it passes.
- **See how far a change goes before making it.** Every choice is between changing *only this* and changing *the colour it has, everywhere*, each with the number of things and places. Point at a row in the list and the phones go dark but for what it colours.
- **Mix or choose.** *Only this* offers the theme's own colours, or a new one for it alone. The sliders are hue, strength and lightness as eyes see them, so an equal step looks equal.
- **Compare.** Four versions of the same screen at the same moment: as it is, deeper, softer, and like its nearest neighbour.
- **It says when words can't be read,** and offers the nearest shade that can.
- **Review in pictures.** Each change by itself, before and after, and undone by itself. They are this draft's own changes: it is compared with the site it was made from (`SiteEditor.beforeDraft()`), not with a live one that others may have changed since. *Hold to See Live* puts the theme people have now on every phone while it is held.

It shares the site's one draft, its undo and its Publish with Blocks. Nothing is live until Publish, which lists the colours in the same words (`SiteThemeChange.line`), and names a clash by the colour or what it is for (`SiteThemeWords.title(path:)`).

A phone in the dark edits the dark links: *only this* then changes the dark mode alone. The review has the changes of both modes whichever phone is in hand, and says which is which.

On an iPhone the panel comes up over the page's foot and the page slides, so that what was tapped stays in sight.

## The panel

It takes turns with a block's settings in the same place, so it is made to look like them ([sites.md](sites.md), *How the settings look*): the name of what is picked stays at the top, and under it are cards on the same ground. Both take their measures from `SitePanelRoom`, `SiteText`, `SiteRow` and `SiteShade`, so neither can drift from the other. A block's settings are a `List`; these cards (`SiteThemeCard`) are plain views, as a slider has what is in them drawn again at every step.

- **What to change and the site's colours come first.** On an iPhone, where the panel is low, both are there without scrolling.
- **A slider and the scroll.** On an iPhone the sliders can fill the panel. A finger going along one mixes, from wherever on it the finger is, and one going up or down scrolls (`SiteSlidePad`). A slider that took hold at the first touch, as a pointer's does on a Mac, changed the colour for whoever meant to scroll.
- **Typing.** Beside the page, on a phone opened out, the panel is told how much of it the keyboard covers (`SiteOverKeyboard`), and brings the box being typed in into the rest. *Hold to See Live* makes way for it.

## In the app itself

An app's [dev build](dev-and-prod-builds.md) has it too: **Theme**, in the menu of the bar over the app, and then a tap on anything. The one phone there is the app, with its own sign-in, its own rows and its own size of screen. Everything above works on it, comparing too: the four versions are pictures of the one screen. A theme tried on (*Hold to See Live*) reaches the app through `CmsSiteOverlay.theme`, as it reaches a phone on the desk through `SitePhone.theme`.

What opens over the page (a form, a menu) is a screen of its own there, and isn't read.

## How "what coloured this?" is answered

No block says what colours it. The editor finds out by looking:

1. `SiteColourKey` makes the site's theme again with every item in a flat colour of its own.
2. `SiteThemeCamera` puts that theme on the running phone, takes a picture and puts its own back, all in one turn of the run loop, under a still of the phone. So it is the same page, scrolled to the same place, with the same rows.
3. `SiteColourPicture` reads the picture into pieces: a line of words, a day, a badge, a card, each with the item that drew it.

A block added tomorrow is answered for too.

**Reading it.** A thin letter has hardly a pixel of its own colour: each is partly what is behind it. So a pixel is read against the last flat colour on its row, and the item is the one whose colour lies on the line from there through the pixel. A wash is the same thing over an area. White and black are on such lines too, for words on a fill and for shadows, and are nobody's. A site may cast its shadows in a colour of its own (WAC Next's cards do), so a faint mix is solved against those as well. The sums are done in the colour space the screen mixes in, which `SiteThemeCamera` measures once with a known colour: the gamut a screen claims doesn't say (a simulator claims P3 and mixes in sRGB).

**The flat colours** are a kept set of 61, found by a search and held to it by a test: far apart, none near a grey, and no soft edge between a likely background and any of them passes near a third or runs beside another's. A theme with more items than that shares some.

**The tab bar** is glass, so no pixel on it can be trusted. The selected tab is found through UIKit instead, and only what stands on the bar (a round button) is read.

**What it costs.** About 90 to 190 ms on a phone, once each time a page has settled, and 30 to 80 ms off the main thread (a debug build on the Mac Studio). `SiteThemeLens` keeps what it saw until something on the phone moves: it compares where every layer is, in one number. It is told when the site's rows change, when a page is scrolled, and when any block comes, goes or is laid out again (`SiteTool.moved`): pictures and late rows move a page after its data has settled, and every phone starts again on another page when somebody signs in. The driver's `again` and `fresh <phone>` check it.

## A slider at every frame

Drawing a page again in another colour takes a page's worth of work: 30 to 160 ms a phone in the Mac's unoptimised build, nearly all of it SwiftUI's, so three phones followed a slider four times a second.

`SiteColourTint` avoids it. The picture already says which pixels an item drew and how much of each is its colour, so each is split once into the items' share and the rest. Laid over any colour, the rest makes the pixel it would have been in that colour, soft edges, washes and all (a test holds it to within 4 of 255). `SiteThemeLens` keeps the two pictures on a layer over each phone, ready from the moment something is picked, and a step of the slider changes that layer's background: one value for the graphics chip.

The phones are drawn for real when the slider rests (`SiteThemeStudio.put`, the one in hand first), because some things follow a colour that aren't it: words on a fill turn dark when it gets light, and a shade worked out from it moves. The draft has the colour once the slider is let go, as one step of undo.

When a phone isn't ready (it has just scrolled, or something was picked an instant ago) the real drawing is used from the start. A phone in the other mode, light or dark, is left to the real drawing too: a thing may follow another link there.

## What it needs of the renderer

Changing a theme must not make a page again. A modifier that has one branch for a site that names a colour and another for one that doesn't does exactly that the first time the colour is named: SwiftUI builds everything inside it anew, scrolled to the top. `CmsTabBarTint`, `CmsTabPageTint` and `CmsPageBackground` did. Put the choice inside the modifier's value, not around `content`.

## Where it is

`Sources/RipulSites/Theme/`:

| File | What |
|---|---|
| `SiteThemeMap` | The theme from each colour to all that follows it, and what the site leaves to the CMS |
| `SiteThemeUses` | Where the site names each: pages, forms, styles, functions |
| `SiteThemeEdits` | Every change, on `SiteDocument`. Each says what it does, so it can be made again on a newer copy of the draft |
| `SiteThemeChange` | What a draft changed, one at a time, each to be seen or undone alone |
| `SiteThemeReading`, `SiteColour` | Whether words can be read; colours as eyes see them (OKLCH) |
| `SiteThemeShelf` | The list, and finding in it |
| `SiteColourKey`, `SiteColourPicture`, `SiteThemeCamera`, `SiteThemeLens` | Finding what coloured what, above |
| `SiteColourTint` | A screen with some items taken out, for a slider |
| `SiteThemeStudio` | What is picked, and every change to it. No drawing |
| `SiteThemeTool`, `SiteThemeList`, `SiteThemePanel`, `SiteColourControls`, `SiteThemeCompare` | The tool in Sites' slot, and its screens |
| `SiteThemeLooks` | The panel's cards, lines, chips and buttons |

**A slider's drag** settles what it is changing when it begins (`SiteThemeStudio.Aim`). Otherwise a colour dragged past another's exact value would take hold of that one too.

**New colours** are named after the one they came from (`lilac2`, `lilacDeep`). One this draft made and stopped using is taken away.

## Tests

- `Tests/RipulSitesTests/SiteThemeTests.swift`: all of it but the screens, on the Mac. The reader is tested on drawings: thin words, washes, shadows, glass, hair lines.
- `Tests/PhonePreview/run.sh theme …`: the editor on a public site, saving to memory only, driven by `-do` (the steps are in `App/ThemeHarness.swift`).
- `Tests/CmsAppViewHarness`, `DevToolsUITests/testTheThemeIsChangedInTheAppThatRunsIt`: the editor in the app that runs the site, a finger along a slider and one up it among it. `testWhatIsTypedBesideThePageIsInSight`: the exact colour, on a phone wide enough to have the panel beside the page.
- **On a real iPhone 15** (iOS 27.3, debug builds, 23 December 2026). In the running app: 12 taps of 12 heard and read, each in about a quarter of a second, and *Hold to See Live* put the live colours on and took them off. In Sites, on WAC Next's Profile page: a slider at 54 steps a second, and a word at the page's foot brought clear of the panel. The driver's `word <phone> <word>` taps as a finger does.
- The preview with `-server http://127.0.0.1:<port> -admin <token>`: saving to the server's own code on this Mac ([sites.md](sites.md), Tests, says how to start it). Its steps `saved`, `publish`, `back`, `discard`, `agent` (someone else changes a colour), `server` (what the server has), `report` (what Publish says) and `expect <n>` (how many changes it lists) take a theme through its whole life, and `-draft yes` opens it again on the draft it left. On WACNext's definition a publish changed the colours that were changed and nothing else, with every key in its place, and going back put it all back (22 December 2026). A definition read with a site's public key has no addresses in its `imageSources`, and the server won't save it until they are filled in.

## Not built

- Type, corners, and list, card and header styles. The model says when a draft changed them; the web's theme form and the agents' tools edit them.
- Adding a meaning, or changing what one says it is for.
- Colours written on a block. Clicking one says so, and opens the block.
- Colours written into a page that equal one of the theme's, and so don't follow it (`check_site` names them: `colour-fixed`).
