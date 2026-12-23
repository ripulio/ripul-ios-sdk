# Sites: the CMS in the apps

A section of its own in Ripul on the Mac and the iPhone: every CMS site the account runs, and one of them open for work, its real iPhone screens side by side, to look at and change.

Peter, 22 December 2026: "A 'sites' section first class top level app section … a first class cms management site section with a great native ux … first class screen editing for native … change screen sizes, place screens side by side, think mdi for screens where we can work on multiple screens at once … go with your own choices for design etc, then we can iterate."

**Where:** Sites, in the sidebar, More and Home, after Artefacts. Admins only, as the CMS's admin routes are. Code: `Sources/RipulSites/`; the app's part is `ripul-native-app/iOS/SitesScreen.swift`.

## Using it

- **The list** has every site, the last changed first, each with its home page as it last looked on this device (`SitePictures`; a letter until it has been opened here). Opening one with drafts asks which to carry on with. A wrapper's pages belong to its base: it opens to look at, and says whose they are.
- **On a Mac** a site opens on a desk. Its pages and what is on the one in hand are on the left, the selected block's settings on the right, and the phones between. Each phone is running the site. Drag one by its title, size it by its corner, choose its model, turn it, make it dark. *On Every Size* puts one page on all six models.
- **On an iPhone** it is a phone at a time, or several smaller ones side by side, with the pages, the outline and the settings in sheets. The settings of what is picked come up over the page's foot, in a panel of the app's own, and a picked block slides clear of them.
- **Blocks** and **Use**: with Blocks in hand [a tap picks what is under it](#a-tap-gives-the-words-that-were-tapped) and a drag moves its block; in Use the phones work as the app does. The bars, tabs and scrolling work in both. Blocks is the first of the desk's [tools](#a-tool-of-your-own).

## What it changes, and when

Nothing reaches the live site until **Publish**. The first change makes a draft, which is a branch on the server ([versions and branches](../../chrome-extension/docs/architecture/cmsSiteSchema.md)), and every save goes to it by itself. Undo stays offered after publishing: it puts back the version kept just before.

**Publish says what changed in the site's own words** (`SiteReport`): each page by its title, and on it what was added, moved, hidden, deleted or changed, block by block. The server names pages by address and settings by path, so the app compares the draft with the version it was made from. Where someone published a change to the same thing meanwhile, both are shown and the person chooses for each; nothing is chosen for them, and Publish waits until every one is.

**A save never writes over someone else's.** An agent may be working on the same draft. Each save says which copy it was made from, and the server refuses one made from an older copy. The newer copy is then read and the changes not yet saved are made again on it. That is why `SiteEditor` keeps a change as what it does, not as the page it left. A change that no longer fits (its block was deleted) is dropped and said.

**What someone else changed is read when you come back** to the site: from another screen, from another app, or with Check for Changes (⌘R). Nothing asks in between.

**A save is a task of its own.** `URLSession` won't send a request from a cancelled task, so only the pause before a save is ever cancelled, never the save. The first build got this wrong and every automatic save failed as "can't be reached"; the tests' server now refuses a cancelled request too.

**A save keeps the order of the site's keys.** Swift's JSON objects have none, and a site's do: style rules apply in the order they are written. Each save says so (`unorderedKeys`) and the server puts every object back in the order it has (`packages/api/src/cmsDefinitions/keyOrder.ts`).

## A tap gives the words that were tapped

Tap any words on a page and those words come up, to type over. It is the same for every kind of block, on the iPhone, in Ripul's Mac app and in an app's [dev build](dev-and-prod-builds.md).

Peter, 23 December 2026, on WAC Next's Home: "when I select the home header for example, how would I change the text for that header?" It took seven levels of settings (Cards, Item 1, Card, Layout, Children, Item 2, Text), past one called Value that looks like the greeting and changes nothing. And: "don't do a point fix, what's the general fix". The fault was not the header's. A block's settings follow how the block is kept, and a person is thinking of what they see.

**So the words are read off the page and looked for among the settings** (`SiteSight`):

1. Every text on the page and where it is are read off what draws them (`SiteInk`). SwiftUI draws each text in a layer of its own, and a layer asked to draw itself into a PDF leaves its words there, to the letter. VoiceOver's own reading of a page is no use for this: iOS makes one only while VoiceOver or a test is running, so it works in every test and on nobody's phone.
2. Every text in the picked block's settings, at any depth (`SitePhrase`), is filled in as the page fills it: `Good {timeOfDay} {name}` with that card's own row, or with each row of the queries the block names.
3. Whichever says what was seen is the one, however it is set: in capitals, cut short, with a figure beside it, or a paragraph of a longer text. Words kept in several places are matched in the order they are seen.

Nothing in it names a kind of block, so a block made tomorrow needs nothing done.

**What comes up**
- **Words** first: what the picked thing says now, in the order it is read, the ones tapped marked. What the site fills in stays in braces, with what it says now under it. A tap on the same words again puts the keyboard in them.
- **Words not showing now**: an empty list's words, a question asked first, a card's other looks by name.
- Then its other settings, without those words, and without any that are not drawn (a card with a layout of its own draws neither its title nor its value).
- **Words that are not the site's**, a job's name or an amount, or something an app's own code writes, say so. There is no box for them.

**What is picked** is the innermost thing of a list that holds the words: a card, a tab, a tile, a form's field, a column. It has its own settings, and Move, Duplicate and Delete. The way back up is over its name: its section, its block, what holds that. Cards and link lists say where each of theirs is drawn (`CmsBlockItemPlaceModifier`), so they are picked by their empty parts and pictures too; anything else is picked by its words.

**A page's own title** is set on the page. It is picked and changed as if it were a block (`SiteDocument.header`), whether it stands on a masthead or in iOS's bar.

**Words kept twice are changed twice.** A card with a layout keeps its plain title and body for apps too old to draw the layout. While they say the same they are changed together.

**While something is typed** on an iPhone the settings are only a box or two over the keyboard, and the page moves so that what is being changed is in sight and is seen to change. Tap other words and the keyboard goes on to those. The settings are therefore a panel of our own (`SiteFootPanel`) and not one of iOS's sheets: behind a sheet the page goes grey and takes no taps as soon as the keyboard is up, whatever `presentationBackgroundInteraction` is asked for (tried five ways on iOS 26.4).

**Whose words they are.** The block under the finger is asked first. When it doesn't say them, the nearest block of the page that does is picked: some draw outside their own place, a heading under iOS's bar.

**How much of a site that covers.** `Tests/PhonePreview/run.sh words` goes down every page of a site, taps what is in sight and fails when words the page's own settings have lead nowhere. On the public playground's pages, on an iPhone 15 (23 December 2026): 1,450 words tapped, 1,119 led to their setting, 331 were its rows', its dates' and the app's own, and none of the site's was missed, across 18 kinds of block. A tap took 30 ms, 207 at the slowest, on a page of a thousand texts.

## How it is made

| Part | What it is |
|---|---|
| `Model/SiteDocument` | A site as raw JSON, and every change to one. The renderer's own types leave out what a phone has no use for, so editing those would delete it on the next save |
| `Model/SiteEditor` | The session: undo, the draft, saving, publishing |
| `Model/SiteReport` | What publishing would do, and what to choose between |
| `Model/SiteBlockCatalogue` | Every kind of block, its settings and defaults: `Resources/cms-block-catalogue.json`, written from the web designer's registry |
| `Model/SiteFieldShape` | An editor for a setting nobody wrote one for, from the JSON Schema its block gives or from the value it has |
| `Model/SitePhrase`, `SiteSight`, `SitePicking` | The text among a block's settings, which of it is what is seen, and what a tap picks |
| `Model/SiteItem` | One thing in a block: its words, its looks and its other settings |
| `Model/SiteOutline`, `SiteDropSpots`, `SiteDeskLayout` | What sits in what, where a drag lands, how phones stand. Values only |
| `SiteWorkspace`, `SitePhone`, `SiteSnapshots` | One draft on many phones. Each change is decoded page by page, off the main thread, and given to every phone at once |
| `SiteDesk` | The Mac's canvas. Each phone is a `RipulPhoneWindow` ([the phone preview](cms-phone-preview.md)) kept over its place, cut to the part the canvas shows. Being a window, it is in front of everything in the app's own: notices have a row of their own above the desk, and while something opens over it (`RipulPhoneCover`) each phone's window goes and leaves its picture |
| `SitePhoneFrame` | The iPhone's phone: a view, scaled. Pop-ups there use the real screen |
| `SitePhoneMarks` | Selecting and dragging on a phone |
| `SiteTool` | A way of working on a site. `SiteBlocksTool` is the first |

In the renderer: `CmsSiteFeed` hands `CmsAppView` a site instead of letting it read one, `CmsBlockPlaces` knows where each block is, and `\.ripulPhone` says which phone a view is on. All three are nothing at all outside Sites.

**Where a block is** comes from an invisible UIKit view behind each one, asked at the moment it matters. SwiftUI's own geometry is no use here: a page scrolls by moving its layer (`CmsSectionContentViewportView`), and SwiftUI goes on saying where the block was before.

## A tool of your own

The desk is for more than blocks. A tool says what stands on the left (`list`), what stands on the right (`panel`), and what a tap or a hover on a phone means. Write a `SiteTool` and add it to `SiteWorkspace.tools`: the switch offers it on the Mac and the iPhone.

| To | Use |
|---|---|
| Change the site | `workspace.editor`. The draft, undo, saving and Publish come with it, shared with every other tool |
| See the live site beside the draft | `editor.live()` |
| Say what the draft changes | `editor.beforeDraft()`, the site it was made from. The live one may have moved on since |
| Try a theme on one phone, leaving the site alone | `SitePhone.theme` |
| Know what is under a tap, or where a block is | `SitePhone.block(at:)`, `item(at:)`, `frame(of:)` |
| Read what is written on the page | `SitePhone.words()` |
| Draw over a phone | `SitePhone.overlay`: a view that takes no touches, in the phone's own points |
| Take a phone's picture, without what was drawn over it | `SitePhone.picture()` |

## The two designers share one list

The web's designer declares each block's settings once (`propertySchema`). `chrome-extension/src/cms/schema/nativeBlockCatalogue.ts` writes them out for the apps. After changing a block there:

```bash
cd chrome-extension
UPDATE_NATIVE_BLOCK_CATALOGUE=1 npx vitest run src/cms/schema/nativeBlockCatalogue.test.ts
```

The same test, without the variable, fails when the file is behind. Help that spells out an object's JSON is cut to the words that lead to it (`plainHelp`): the apps ask for each part by name. A new block also wants a symbol and a shelf in `SiteBlockLooks`, which `SiteOutlineTests` checks. One without either still works.

## Tests

- `Tests/RipulSitesTests`: every change, undo, saving beside someone else, publishing, what Publish says, the outline and its drags, dropping on a phone, settings from shapes, the desk.
- `Tests/PhonePreview/run.sh site -mode sites -cms <id> -key <publishable key> -origin <its origin>`: the whole section on a public site, saving to memory only. `-cover 10` opens a page over the desk after ten seconds: the phones must go behind it and come back. The same app runs on a simulator, where `-mode app -page <slug>` shows the site as a whole app, to hold the preview against.
- **Against the server's own code**, with no real site near it. `chrome-extension/packages/api/src/cmsDefinitions/__tests__/sitesServer.test.ts` serves the worker's CMS routes on this Mac, from a database made by the migrations, with one site in it (its top says how to start it). `PhonePreview -mode sitesflow` then takes that site through its whole life through `SitesClient`, with no hands: who may, saving, an agent on the same draft, publishing, going back, both sides changing the same thing, every kind of block, throwing a draft away. `-mode sites -server <address>` opens the section on it. Run it after changing `SitesClient`, `SiteEditor`'s saving or the CMS's draft routes: a server in memory forgives what the real one doesn't.
- `chrome-extension/packages/api/src/cmsDefinitions/__tests__/siteSummaries.test.ts`, `keyOrder.test.ts`: the light site list, and keys kept in order.

## Open

- **On Peter's iPhone Duo, taps on the page after the first do nothing** (B168, parked by Peter on 23 December 2026). The first picks a card; later ones don't pick its title or put the cursor in its box. It has never been seen in a simulator, and tapping while editing has not been tried on another real phone. B167, a touch shortcut that kept some touches from everything over the page, was found on the way and repaired: it was not the cause, or not all of it. B168 says where to start.

## Not built

- Making, copying or deleting a site; its queries, tables, members and domains. The web and the agents' tools do those.
- The theme editor. It is being made as a tool of its own.
- Typing on the page itself: the words are typed in the settings, and the page follows. Peter doesn't want it (23 December 2026): the settings reach every property.
- A picture, a colour or a size by a tap on it. They are under the words of the thing they belong to.
- Pages for designers who aren't admins (`designRoles`), which the web has.
- Sample rows for a site whose rows come from an app's own code, as WAC Next's do: those pages are empty here.
