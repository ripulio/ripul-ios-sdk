# The theme editor in Sites

**Theme**, beside Blocks on the switch in [Sites](sites.md): change a CMS site's colours while looking at its real iPhone screens.

Peter, 22 December 2026: "We need a first class theme editor as part of the cms editor framework … The wac theme editor is good, but not great and not responsive for desktop … we can do a lot better in terms of ux especially when we have space on the desktop."

A site's colours are in three tiers ([cmsThemeTokens.md](../../chrome-extension/docs/architecture/cmsThemeTokens.md)): colours by name, meanings that link to them, and the parts the CMS draws by itself. This edits all three.

## Using it

- **Point at the thing, not its name.** Click any word, day, button or card on a phone and the panel says what colours it, what it is linked through and what it lies on. On a Mac the pointer names each thing as it passes.
- **See how far a change goes before making it.** Every choice is between *just this* and *everything* in the colour it had when it was picked, each saying what else that is. A colour already given goes along from one choice to the other (`SiteThemeReach`). Point at a row in the list and the phones go dark but for what it colours.
- **Mix or choose.** *Only this* offers the theme's own colours, or a new one for it alone. The sliders are hue, strength and lightness as eyes see them, so an equal step looks equal.
- **Size and weight, once for all that have the name** (Peter, 30 December 2026, of WAC's 258 cards, each with sizes of its own: they had "drifted from being theme controlled"). A name with words in it has a line for them: a number with − and +, and a weight. One that follows another says whose it has ("From “Row title”"), and gets its own when it is changed. They go to whatever is chosen above, as a colour does, but a colour or one of the 13 has none to give. A colour put back, or given to more, leaves them as they are (`SiteDocument.recolour(from:)`).
- **Compare.** Four versions of the same screen at the same moment: as it is, deeper, softer, and like its nearest neighbour.
- **It says when words can't be read,** and offers the nearest shade that can.
- **Review in pictures.** Each change by itself, before and after, and undone by itself. They are this draft's own changes: it is compared with the site it was made from (`SiteEditor.beforeDraft()`), not with a live one that others may have changed since. *Hold to See Live* puts the theme people have now on every phone while it is held.

- **Show names** (the tag button: in the strip under an iPhone's phones, on the bar over an app, and by the panel's name) puts a tag beside each thing: `Job name → Row title` next to "Tesco". Peter took a drawing of it for the real thing, 29 December 2026: "What happened to this idea ?" It is on until somebody turns it off, a tap on a tag picks that thing, and a slider or *Hold to See Live* takes them away for as long as it lasts. `SiteThemeTags` says where they go: one for each name, never over each other, and over other words only without room beside them. A photo can come near a name's test colour, so a name the site has on other pages and not on this one gets no tag, nor does one that only colours shadows.

It shares the site's one draft, its undo and its Publish with Blocks. Nothing is live until Publish, which lists the colours in the same words (`SiteThemeChange.line`), and names a clash by the colour or what it is for (`SiteThemeWords.title(path:)`).

A phone in the dark edits the dark links: *only this* then changes the dark mode alone. The review has the changes of both modes whichever phone is in hand, and says which is which.

On an iPhone the panel comes up over the page's foot and the page slides, so that what was tapped stays in sight.

## The panel

It takes turns with a block's settings in the same place, so it is made to look like them ([sites.md](sites.md), *How the settings look*): the name of what is picked stays at the top, and under it are cards on the same ground. 
**All of it is pages of Ripul's own CMS site** ([sites.md](sites.md#what-it-is-drawn-with)), changed there with the CMS's tools:

| Page | What it is |
|---|---|
| `site_theme_list` | Every colour, and under each what follows it |
| `site_theme_open` | What is picked, at the panel's larger size |
| `site_theme_head`, `site_theme`, `site_theme_foot` | What is picked: its name, everything that can be done with it, and what stands under that once there are changes. `site_theme_mac` is the same with a pointer's measures |
| `site_theme_versions`, `site_theme_changes` | Comparing four versions, and the review in pictures |

What a page can't do is a block of the app's own in its place there: the sliders (`theme.mix`), whether it can be read (`theme.reads`), the colour beside the name (`theme.now`), what a pointer is over (`theme.under`), the button that is held (`theme.hold`), and the pictures (`theme.version`, `theme.beforeAndAfter`).

- **Rows are made from what the studio had when the last slider was let go** (`SiteThemeRows`, from `listed` and `pickedRow`), never from `map` or `pick`. Those change at each step of a slider, 54 a second on an iPhone 15, and `title(of:)`, `css(of:)` and `colour` all read them: asked for while the rows are made, they would have every row made again each time. What has to keep up is one of the blocks above, which asks for itself.
- **A colour nobody named goes by its value** (`Colour.id`), so what is picked has another name at every step. The page starts again at its top for a new `studio.turn`, and never for `pick` or a colour's id. Sliders made again under a finger are never let go of: the colour would be on the phones and not in the draft. A slider that does go under a finger now lets go by itself (`SiteColourSlider`). WAC Next can't show any of this, as all its colours have names; the Control Playground can.
- **Nothing over the sliders changes its height while one is in hand.** What can't be read comes and goes as a colour is mixed, so it stands under them.
- **The foot stays while the live theme is looked at**, typing or not: letting go of its button is what puts the draft back on the phones.
- **Pages are given colours, never the site's names for them.** `color.primary` on one of these pages is Ripul's own. A link that leads nowhere has none, and is an empty square.
- **Where the panel stands beside the page and never goes, the list is its other side** (`siteTurnsOver`: an open Duo, a large iPhone on its side, an iPad), as the outline is of a block's settings ([sites.md](sites.md#the-outline)). Peter, 30 December 2026, once that was there: "I think the outline for the theme should work the same way". The button that turns it over and the one for the names are where a block has its button and its …, on both sides (`SiteThemeRows.head(isList:)`). Picking a row turns it back, and so do a tap on the page and the bar's Outline. The heading and the foot stay, and with nothing picked the list is there by itself. The heading is as tall on both sides, so that the button is still under the finger that pressed it. On a phone on its side a keyboard leaves hardly any room, and the heading makes way while something is looked for.
- **What is picked is brought into sight in the list** unless somebody is searching it, and again when it is let go of in another family (`SitesPage.turn`): it stands somewhere else.
- **The two sheets are real sheets**, over the panel. Something that opens in the app's own window makes a Mac's phones step aside, and the pictures would come back empty.
- **What to change and the site's colours come first.** On an iPhone, where the panel is low, both are there without scrolling.
- **A slider and the scroll.** On an iPhone the sliders can fill the panel. A finger going along one mixes, from wherever on it the finger is, and one going up or down scrolls (`SiteSlidePad`). A slider that took hold at the first touch, as a pointer's does on a Mac, changed the colour for whoever meant to scroll.
- **Typing.** Beside the page, on a phone opened out, the panel is told how much of it the keyboard covers (`SiteOverKeyboard`), and brings the box being typed in into the rest. *Hold to See Live* makes way for it.

### Its larger size

Peter, 29 December 2026, of a tap on a filled-in answer: "In what world does “from ACCENT TEAL on CARD PAGE” make sense", and then: "couldn't popover do dual duty, a more expansive editor that also explains what it does?"

The square of colour by the name opens the panel up, and so does pulling it up on an iPhone. It is **one panel at two sizes** (`SiteThemeStudio.isOpen`, the page `site_theme_open`): the names, the order and the controls are the same, and the larger one adds pictures and a line on what each thing means.

- **What should change is chosen by a picture**: the part of the open page where the choices differ, wearing each (`SiteThemeStudio.lookAtEach`, by the camera). With no other colour yet they would look alike, so lines are drawn round what each would change.
- **There are as many choices as the way to the colour has steps** (`SiteThemeReach.choices`), and one that changes no more than the one before it isn't there. A theme may be flat or deep: Peter's example is a stop message that is the brand's warning that is orange. They are about the colour a thing had when it was picked, and a colour given goes along from one to another. An undo keeps them as they were (`keepScope`).
- **A colour is pointed at, and never painted over.** Teal made red would still be called teal (Peter, 29 December 2026). The sliders change a colour itself, and say so ("Adjust teal"), only where everything that uses it, in light and in dark, is among what was chosen (`own`). Else they make a new one.
- **A shade that is another colour by now says so** ("This isn't teal any more", `hasDrifted`: 42 degrees of hue, or into grey or out of it), and can be saved under a name that fits.
- **What links to what is folded** under *How it's wired*, and nowhere on the small panel.
- **On an iPhone it covers most of the page**, so it fades while a slider is in hand (`SiteTool.isPanelQuiet`).

## In the app itself

An app's [dev build](dev-and-prod-builds.md) has it too: **Theme**, in the menu of the bar over the app, and then a tap on anything. The one phone there is the app, with its own sign-in, its own rows and its own size of screen. Everything above works on it, comparing too: the four versions are pictures of the one screen. A theme tried on (*Hold to See Live*) reaches the app through `CmsSiteOverlay.theme`, as it reaches a phone on the desk through `SitePhone.theme`.

What opens over the page (a form, a menu) is a screen of its own there, and isn't read.

## How "what coloured this?" is answered

No block says what colours it. The editor finds out by looking:

1. `SiteColourKey` makes the site's theme again with every item in a flat colour of its own.
2. `SiteThemeCamera` puts that theme on the running phone, takes a picture and puts its own back, all in one turn of the run loop, under a still of the phone. So it is the same page, scrolled to the same place, with the same rows.
3. `SiteColourPicture` reads the picture into pieces: a line of words, a day, a badge, a card, each with the item that drew it.

A block added tomorrow is answered for too.

**Reading it.** A thin letter has hardly a pixel of its own colour: each is partly what is behind it. So a pixel is read against the last flat colour on its row, and the item is the one whose colour lies on the line from there through the pixel. A wash is the same thing over an area. White and black are on such lines too, for words on a fill and for shadows, and are nobody's. On a fade, which is another colour every pixel or two, letters are read against the fade right beside them. The space between a paragraph's lines, and past the end of its last, is the paragraph's. A site may cast its shadows in a colour of its own (WAC Next's cards do), so a faint mix is solved against those as well. The sums are done in the colour space the screen mixes in, which `SiteThemeCamera` measures once with a known colour: the gamut a screen claims doesn't say (a simulator claims P3 and mixes in sRGB).

**The flat colours** are a kept set of 61, found by a search and held to it by a test: far apart, none near a grey, and no soft edge between a likely background and any of them passes near a third or runs beside another's. A theme can have more names than that (WAC Next's has 73), and a page uses few of them. So each phone gets a set of its own: what fills areas on its page first, then the 13 and the names its page and the styles use, then the CMS's parts. A name that is left without a colour is grey, which reads as nobody's: no answer, never another's name. `run.sh`'s bench says what each word on a page is found to be (`-mode pages -names 1`).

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
| `SiteThemeReach` | How far a change goes: the two choices, in words and on the theme |
| `SiteThemeUses` | Where the site names each: pages, forms, styles, functions |
| `SiteThemeEdits` | Every change, on `SiteDocument`. Each says what it does, so it can be made again on a newer copy of the draft |
| `SiteThemeChange` | What a draft changed, one at a time, each to be seen or undone alone |
| `SiteThemeReading`, `SiteColour` | Whether words can be read; colours as eyes see them (OKLCH) |
| `SiteThemeShelf` | The list, and finding in it |
| `SiteColourKey`, `SiteColourPicture`, `SiteThemeCamera`, `SiteThemeLens` | Finding what coloured what, above |
| `SiteThemeTags` | Where the name of each thing goes, for *Show names* |
| `SiteColourTint` | A screen with some items taken out, for a slider |
| `SiteThemeStudio` | What is picked, and every change to it. No drawing |
| `SiteThemeTool`, `SiteThemeList`, `SiteThemePanel`, `SiteThemeCompare` | The tool in Sites' slot, and its pages |
| `SiteThemeRows` | What the pages are given to draw |
| `SiteColourControls`, `SiteThemeLooks` | The sliders, and the cards and lines of what the app still draws |

**A slider's drag** settles what it is changing when it begins (`SiteThemeStudio.Aim`). Otherwise a colour dragged past another's exact value would take hold of that one too.

**New colours** are named after the one they came from (`lilac2`, `lilacDeep`). One this draft made and stopped using is taken away.

## Tests

- `Tests/RipulSitesTests/SiteThemeTests.swift`: all of it but the screens, on the Mac. The reader is tested on drawings: thin words, washes, shadows, glass, hair lines.
- `Tests/PhonePreview/run.sh theme …`: the editor on a public site, saving to memory only, driven by `-do` (the steps are in `App/ThemeHarness.swift`).
- `Tests/CmsAppViewHarness`, `DevToolsUITests/testTheThemeIsChangedInTheAppThatRunsIt`: the editor in the app that runs the site, a finger along a slider and one up it among it. `testWhatIsTypedBesideThePageIsInSight`: the exact colour, on a phone wide enough to have the panel beside the page. `SitesUITests/testTheThemesListIsTheOtherSideOfItsPanel`: there and back, on an open Duo or a Pro Max on its side. `testThePanelGoesBesideThePageAndBack`: the phone turned with a panel up.
- **On a real iPhone 15** (iOS 27.3, debug builds, 23 December 2026). In the running app: 12 taps of 12 heard and read, each in about a quarter of a second, and *Hold to See Live* put the live colours on and took them off. In Sites, on WAC Next's Profile page: a slider at 54 steps a second, and a word at the page's foot brought clear of the panel. The driver's `word <phone> <word>` taps as a finger does.
- The preview with `-server http://127.0.0.1:<port> -admin <token>`: saving to the server's own code on this Mac ([sites.md](sites.md), Tests, says how to start it). Its steps `saved`, `publish`, `back`, `discard`, `agent` (someone else changes a colour), `server` (what the server has), `report` (what Publish says) and `expect <n>` (how many changes it lists) take a theme through its whole life, and `-draft yes` opens it again on the draft it left. On WACNext's definition a publish changed the colours that were changed and nothing else, with every key in its place, and going back put it all back (22 December 2026). A definition read with a site's public key has no addresses in its `imageSources`, and the server won't save it until they are filled in.

## Not built

- The site's font, corners, and list, card and header styles. The model says when a draft changed them; the web's theme form and the agents' tools edit them.
- Adding a meaning, or changing what one says it is for.
- Colours written on a block. Clicking one says so, and opens the block.
- Colours written into a page that equal one of the theme's, and so don't follow it (`check_site` names them: `colour-fixed`).
