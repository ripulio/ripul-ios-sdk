# Sites: the CMS in the apps

A section of its own in Ripul on the Mac and the iPhone: every CMS site the account runs, and one of them open for work, its real iPhone screens side by side, to look at and change.

Peter, 22 December 2026: "A 'sites' section first class top level app section … a first class cms management site section with a great native ux … first class screen editing for native … change screen sizes, place screens side by side, think mdi for screens where we can work on multiple screens at once … go with your own choices for design etc, then we can iterate."

**Where:** Sites, in the sidebar, More and Home, after Artefacts. Admins only, as the CMS's admin routes are. Code: `Sources/RipulSites/`; the app's part is `ripul-native-app/iOS/SitesScreen.swift`.

## Using it

- **The list** has every site, the last changed first, each with its home page as it last looked on this device (`SitePictures`; a letter until it has been opened here). A Mac asks which of a site's drafts to carry on with; [an iPhone](#a-sites-page-on-an-iphone) opens it as it was left. A wrapper's pages belong to its base: it opens to look at, and says whose they are.
- **What only serves a site is on its card, and not beside it** (`SiteShelf`; Peter, 23 December 2026, with six WAC Next sites in the list and no way to tell which to open). A website that shows its pages goes with it, and so does the site its server calls on (`operationLibrary`), unless two call on it: the server's light list says which (`partOf`, `siteSummaries.ts`). A long press opens a part. Searching finds each by itself.
- **Three views of it**, by the button the app's other lists have (`RipulCollectionLayoutMenu`, in the bar; `sites.layout` on the device): rows, small pictures, large ones. A site is drawn as itself in each, and its picture is read no larger than it is drawn.
- **[Folders](#folders)** come first, then the sites that are in none.
- **Put Away** on a long press keeps a site and takes it out of the way, for everybody and on every device (`putAway` on the site). They are in a folder of that name at the list's end, there while anything is in it (`SiteShelf.awayFolder`). Nothing changes for whoever uses a site.
- **A long press on a site's card** (a right click on a Mac) renames or deletes it (`SiteRemoval`; Peter, 23 December 2026: the list was full of old versions). A rename changes the name and nothing else, whoever saved last. Delete always asks. A site that a site key opens says at which addresses, and goes only when its name is typed; so does one whose keys couldn't be read. One whose pages another site shows can't go: the server refuses it too (409). Its drafts go with it. Its versions and its picture files stay on the server, with nothing here to bring them back by.
- **On a Mac** a site opens on a desk. Its pages and what is on the one in hand are on the left, the selected block's settings on the right, and the phones between. Each phone is running the site. Drag one by its title, size it by its corner, choose its model, turn it, or choose Light, Dark or Same as This Mac: it starts as the site does ([cmsColorMode.md](../../chrome-extension/docs/architecture/cmsColorMode.md#in-sites)). *On Every Size* puts one page on all six models.
- **On an iPhone** a site has [a page of its own](#a-sites-page-on-an-iphone): a phone at a time, or several smaller ones side by side, with the pages, the outline and the settings in sheets. The settings of what is picked come up over the page's foot, in a panel of the app's own, and a picked block slides clear of them.
- **Blocks** and **Use**: with Blocks in hand [a tap picks what is under it](#a-tap-gives-the-words-that-were-tapped) and a drag moves its block; in Use the phones work as the app does. The bars, tabs and scrolling work in both. Blocks is the first of the desk's [tools](#a-tool-of-your-own).

**Theme**, beside Blocks on the switch, changes the site's colours: click anything on a phone to see what colours it. It has [its own page](sites-theme.md).

## What it is drawn with

Peter, 25 December 2026: "let's get what we have built moved to first class cms, using custom blocks only when they are needed." So Sites' own screens are pages of Ripul's own CMS site (`ripul-app`), as Ripul's others are, and are changed there with the CMS's own tools:

| Page | What it is |
|---|---|
| `sites` | The list, or one folder of it: the steps back up, the search, and the sites and folders in each of the three views |
| `site_pages` | An open site's pages |
| `site_versions` | Its drafts, and the versions of the live site |
| `site_publish` | What publishing does, and what to choose between |
| `site_add_block` | The kinds of block, by what they are for |
| `site_settings_head`, `site_settings` | The settings of what is picked: its name and what it is in, which stay while the rest scrolls; then what can be done with it, its words, and everything else in groups |
| `site_outline` | What is on a page, inside what |
| `site_list_head` | Over each list beside a Mac's desk, and there while it scrolls: what it lists, a button to add one, a box to find one in (`.siteList(_:adding:finding:)`). An iPhone's list is in a sheet, whose bar has them |
| `site_open` | An open site on an iPhone: its phones, the buttons over each of them and their menus, and the strip at the foot |
| `site_open_mac` | The same on a Mac: the bar with all there is to do, over the desk |
| `site_notices` | What is said over an open site until it is put away |
| `site_app_bar` | The bar over an app whose site is edited in it |
| `site_theme…` | The theme's list, what is picked in it, and its two sheets ([sites-theme.md](sites-theme.md#the-panel)) |

- **The app gives a page its rows and does what its buttons ask** (`SitesPage`). `SitesListRows` works the list's out, and is where to look for what `{letter}` or `{places}` is; the others' are worked out in the view that shows them. A question that iOS asks well (a name, whether to delete) is iOS's, and no page.
- **Changing one:** make a branch of the site, change the page, `check_site`, merge. Then `ripul-native-app/scripts/refresh-ripul-app-snapshot.sh` writes the copy Ripul's apps start with, and `python3 ripul-ios-sdk/tools/sites-pages.py` the one in this package, for somebody else's app with the editor in it, which has no key to Ripul's site. A page may use only what the apps already out draw: ship the renderer first.
- **A setting is a row, and the page has a drawing for each `kind` of row** (`toggle`, `choice`, `number`, `colour`, `day`, `phrase`, `item`, `adds`…). `SiteSettingsRows` makes the rows from the block's settings as the web's designer describes them, so a new block needs nothing here, and each row says what its control does (`SiteSettingRow.act`). A new way to set something is a drawing on the page and a `kind` in `SiteSettingsRows.setting`.
- **A box somebody is typing in must stay the same box.** What comes and goes with the first letter (a menu, another line) takes the keyboard with it. So a row that is typed in has its menu from the start (`hasUsual`), a box is short or long as it was when it came up (`SiteSettingsMemory.long`), and a line's key names what is picked, so that nothing typed for one block is taken for another's.
- **An open site's page has one block of its own**, for the phones are live: `sites.phones` on an iPhone (`SitePhoneDesk`), `sites.desk` on a Mac. It fills the page, and what stands under it is a foot, clear of the screen's own.
- **What stands over each phone is the page's too**, though the app says where. The page writes it as a layout in the block's `params` (`head`), and the app draws it over each phone with that phone's row (`CmsSlotPart`). A block of the app's own can be given its parts this way wherever only some of it needs code.
- **What the pages are given and what their buttons do** is in `SiteOpenRows`. A press the page adds is a `host` action and a case of `act`; a line of a menu is a row, so what is in a menu can depend on who is signed in or what is in hand.
- **What is still drawn by hand** is what a page can't do: the phones and what is done on them, a colour being mixed, and pictures of the phones. The bar over the list and over an open site is the app's own, as it is over every page of Ripul's. The sign-in on a phone's own screen stays as it is (Peter, 25 December 2026).

## Folders

Peter, 24 December 2026: "We need arbitrary folders for sites and an ability to drag and drop sites into folders etc."

- **New Folder** is beside the view button at the top, and in a folder's own ⋯. A folder holds sites and other folders, up to twelve deep. Its tile shows the first four sites in it.
- **It has a page of its own.** On an iPhone it slides in over the list as a site does (`SitesFolderPage`), under the same bar, and goes back by the bar's button or a swipe from the left edge. On a Mac it takes the list's place. Over what is in it is the way back up, a step for each folder.
- **Dragging** (hold a tile and move): onto a folder, onto a step of the way back, onto Put Away. A folder is dragged as a site is. Held over a folder for a moment, what is dragged opens it, and can be let go of anywhere on its page. Dropped on another site beside it, the two go in a new folder. What a drop does is one function, `SiteShelf.landing(of:on:)`, which also says what is outlined under the finger. A site that was put away comes back out where it is dropped.
- **Without dragging**: Move to Folder, in the menu of whatever is held down, lists every folder by its whole name.
- **Deleting a folder deletes nothing in it.** What was in it moves to where the folder was. One with something in it is asked about first.
- What only serves a site goes where that site goes, unless somebody put it in a folder of its own. The search is of everything, folders too, and says which folder each thing is in.

**They are kept on the server, beside the sites and not in them** (`cms_site_folders`, `cms_site_places`; `cmsDefinitions/siteFolders.ts`, `/admin/cms-definitions/folders`), and are everybody's who manages the sites. In a site's definition, putting one in a folder would make it look just changed, make every draft of it look behind the live site, and write a megabyte. The light list carries them (`folders`, and each site's `folderId`). Two people can move two folders into each other at the same moment; the app then shows both at the top (`SiteShelf.above`). The web designer's own list doesn't show folders.

**The app shows a change at once** and then the server's own list (`SitesModel.change`). A list read before a change had reached the server is not shown over it.

## A site's page on an iPhone

Peter, 23 December 2026, of the cover that came up over everything: "make the selection of a site a first class page navigation, not a pop over; make sure the title bar of that page follows the same title bar conventions elsewhere; make the button for picking a page and a device decent size normal glass buttons that are easy to tap."

- **It slides in over the list** (`SitesPages`, on the shared `SlidePanelOverlay`), as a repo's page and a file's do, with the app's tabs still under it. Back is the bar's button or a swipe from the left edge. The page comes at once, and the site on it once it has been read, or why it couldn't be, with Try Again. The swipe is the chat's (`swipesFromStrip`), since the open iPhone Duo recognises no screen-edge pan. While a site is open the app leaves it the left edge (`SitesScreen`, `RemoteEdgeClaim`), which otherwise opens the sidebar or goes back to Home.
- **The bar is the app's own** (`SitesBar`, one `GlassTopBar` for the list and the page). The site's name is in the middle, over which version this is: **Live**, or the draft's name, or Saving… while it is. **A tap on it goes to the other versions.** Publish is beside ⋯ while there is something to publish: its arrow on a phone, the word where there is room (an open Duo). Everything else is in ⋯.
- **Nothing is asked on the way in.** A site opens as it was last left on this phone, live or on a draft (`ripul.sites.draft.<site>`), and live when that draft has gone.
- **Its phones are those it was left with** (`SitePhoneRow`; Peter, 24 December 2026: "the sites should remember the phones"): which iPhones, turned or a size of their own, light or dark, the page each was on, side by side or one at a time, and on a Mac where each stood on the desk. They are kept on the device (`ripul.sites.phones.<site>`) as the site is left, put out of sight or changed for another version. A page the site no longer has is its home page.
- **Two glass buttons over each phone** (`head` in `site_open`), 44 points high: the page it is on, and which iPhone it is. Side by side the iPhone goes by its number ("17"), and a long page name is cut short before that is.
- **Under the phones is a strip of the app's glass** (`site_open_strip`), with nothing in it folded into a menu (Peter, the same evening: "look like real buttons … we fold some things into menus when we have space to show them"). Play, Blocks and Theme are one switch. It is one row drawn six ways (`fits` with `steps`), and each part says which of them it is in. As much of the strip is by name as fits: all of it on an open Duo, with Redo and Pages; on an ordinary iPhone the way of working in hand has its name and the rest their symbols. Pages are then under the page's own button, All Pages… and New Page… at its end. A new tool needs a `symbol`.
- **Side by side are the phones somebody put there** (Peter, the same evening: "we should be able to add and remove phones and pick what we want to check together", of a menu that put one page on all six). The last place in the row is empty: **Add Phone** asks which iPhone, and it comes up on the page in hand. An ✕ on a phone's corner takes it away. Two fit the screen, all drawn to one scale, so an SE is as small beside a Pro Max as it is in life.
- **A phone can have the whole screen** (Peter: "can we also add a maximise when in single screen mode"): the button beside its model's. It grows to the size it is in life, or as near as the screen allows; the bar, the strip and the app's own tabs step aside (`fillsScreen`), and it is used or edited there as anywhere. One round button brings it all back (`SiteShrinker`), and is dragged out of the way of what is under it. The left edge is then the app's on the phone.
- **A phone can float over the whole app** (`SitePhoneFloat`; Peter, 24 December 2026: "float a phone in picture-in-picture so it can stay above everything, so we can move around Ripul chats"): the button beside Fill, or the phone's menu side by side. It is the simulator's floating panel (`RipulFloatingPanel`, `FloatingPanelCollapse`) with the phone itself in it, live and used as on its desk, not a picture of it. Its bar moves it, closes it, puts it down to a round button and takes you back to Sites; its menu has the pages and the models. **The phone has one screen, and it is handed over** (`SitePhoneFrame.screen(of:in:)`): from the desk to the window and back, the app on it stays where it was. SwiftUI makes a hosted screen again from the start, all its state gone, when the SwiftUI around it is another's, and it hears of that through the traits that come down to it; so every phone is given the traits of one view that stays put (`SitePhoneGround`), whatever it stands in. It stays up with its site closed, and the same site opened again is the same work (`SitesModel.workspace(for:draft:)`), or two of it would save over each other. While it is up, **what others change on the site is seen within a few seconds** (`SiteEditor.follow`), so an agent can be asked for a change in the chat under it: nothing tells an app that, so the site's last change is asked for every four seconds (`/presence`, one date), and the site only when that is new. The app puts it over its window with `.ripulFloatingSitePhone(allowed:open:)`; without that nobody is offered it. On a Mac each phone is a window already, and stays on its desk.
- **What a site opens over everything stays on its phone** (`RipulPhoneLayer`; Peter, 25 December 2026, of a round button's menu that came up larger than the phone it was on: "the solution needs to be elegant, and not risk breaking the app at run time"). iOS knows of no phone in a view. It opens a menu's cover, a count down, a picture looked at large and a form over the whole of the real screen, at full size. So each phone here has a layer over its app (`CmsBlockPlaces.layer`, `CmsRuntime.phoneLayer`), and the renderer asks for it **as it opens something**. An app of somebody's own has none, and its views are built as they would be if there were no such thing: nothing is put around them.
  - **The menu, the count down and the picture** are drawn on the layer. Nothing of iOS's is opened, so each of several phones has its own, and what is around them can be used meanwhile.
  - **A form is iOS's sheet for real** (`cmsSheet`, which every sheet in the renderer opens with), since it is closed by iOS and changes while it is open. Behind what opens it, on a phone here alone, is what opens a clear cover in its place (`RipulPhoneSheetOpener`) and lays the form out in it over the phone, at its scale and cut to its corners (`RipulPhoneSheetStage`). It is pulled down by its head, unless it says it may not be. A page that a form opens over the whole screen (`cmsCover`: a long list to choose from, the review step) has all of the phone the same way. While one is open the rest of Ripul waits, as with any form.
  - **Where each stands is iOS's own rule** (`RipulPhoneStand`), measured on an iPhone 16 with iOS 27.0 and a closed Duo with iOS 27.1, and held to those figures by `RipulPhoneStandTests`. A full sheet comes up to the clock, its corners 38, the page dimmed by a fifth. **One that isn't all the way up floats 8 off the edges on glass**, laid out as wide as the screen and drawn a little smaller; half is 0.56 of the room between the clock and the home bar. A phone with a strip at its side keeps every sheet 8 off its edges. A phone on its side gives a sheet the whole screen. There is a grip only on one that can stand at two heights. SwiftUI doesn't say how tall a sheet asked to be: it is read from how the height describes itself.
  - **What opens over a form** goes on a layer of the form's own (`RipulPhoneLayer.over`), and a form from a form over that.
  - A view finds its place on its phone, and not in the window, by `RipulPhoneGlass`.
  - **An alert, a question with several answers and a pop-over** stand on the same stage (`RipulPhoneStance`), and are drawn to iOS's own measures, taken on an iPhone 16 with iOS 27.0:
    - *An alert* (`ripulAlert`): 320 wide, corners of 34, in the middle of what the clock, the home bar and a keyboard leave. Its title is 17 semibold and to the left; by itself it is regular and in the middle. Buttons are 48 tall, two side by side where both fit and else one under another, the way out first of two and last of more. iOS adds OK where there is no button, and Cancel where something would be lost and there is no way out.
    - *A question with several answers* (`ripulConfirmationDialog`) is a bubble 240 wide beside what asked it, and **shows no Cancel**: a tap beside it is that. Where what asked it is the whole page, it is in the middle of the page, with no arrow.
    - *A pop-over* (`cmsPopover`, `cmsAnchoredPopover`): its arrow, 13 tall, has its point at the edge of what opened it. Over that by itself, else under it, else at its side where an arrow would come out of the bubble's corner; with too little room, the roomier side, cut down to it. A date's calendar with no room over or under its field is a sheet as tall as it is, as `CmsPopoverAnchor` has it on a device.
    - A phone here says who draws its alerts by the switch the monitor's pointer already had (`ripulPointerMenuPresenter`, `RipulPointerMenuPresenter.phone`), so nothing was added to an alert anywhere else.
  - **Still iOS's own, on the real screen:** its menus, its compact date and time pickers, and what is the device's and not the site's (the camera, the photos, sharing, Safari). The width of a form on a wide phone is a guess.
  - **Nothing new goes over the real screen unnoticed.** The app's build refuses one of iOS's sheets, full-screen pages, pop-overs or alerts in the renderer that neither asks for the phone nor says why the real screen is right (`check_sheet_sizing.py`; `// real-screen-ok: <why>` on the line above).
- **Side by side they can be driven together** (`SitePhoneSync`, Together in the strip; Peter, the same day: "if I drive the first phone, it would be good if I can sync them all together"). Whichever is touched leads. The others follow what was meant, not where the finger was, since a button stands somewhere else on each size: the tab and pages (`CmsAppPlace`), what is chosen (`CmsChoices`: rows, dates, filters, views, folds), how far down the page is (the block at the top on the one that leads is at the top on all, and at its end each is at its own), how far along each carousel is, what is typed, and any other tap, made on the same thing there (`ScreenTwin`, by what it says it is to VoiceOver). **Only the leader changes anything.** They are all the same person, and three phones saving a shift would save three: a follower's change waits for the answer the leader's got (`CmsRuntime.mutationExecutor`). A menu opens on each, and goes on all once the leader's has. What iOS opens for real (a form, a question, a pop-over) opens on the leader alone; a follower's is closed before it is seen and its app is told so (`PresentingGate`). With a tool in hand a tap picks a block on the one phone, and pages and scrolling still go together.
- **Nothing is built or laid out while the row of phones is moving** (`SitePhoneWorkspace.build`; Peter, the same day: "horizontal scrolling of the phone list, it's a bit janky"). Each phone is a whole app. They were made as they came into sight, and every one was laid out again each time another came to the middle. Now they are made one after another when there is a moment for it, the one the row has come to is taken in hand once it is still, and a phone told what it is already showing does nothing (`Controller.show`).
- **A touch on a site is found as in an app of its own.** Ripul's own pages are handed theirs without SwiftUI being asked what is there (`EnvironmentValues.touchShortcut`, which only Ripul's app turns on, since asking is slow with all of Ripul under it). Nearly everything here lies over a page, so Sites turns it off, and so does each phone, floating or on its desk.
- **The page is no taller than it is let be** (`minHeight: 0` on the desk). The phones are made to fit it, and a horizontal `ScrollView` is as tall as what is in it: without that each stretched the other, for ever once a phone filled the screen.

**On a folded iPhone Duo the phone inside has no tab bar along its foot.** iOS stands the tabs along the side of whatever is on that screen, and stops an app that says otherwise for a part of it (`systemTraitsAffectingVerticalBarEdge` can be read and not set). An app can only refuse the side bar for all of itself (`preferredVerticalBarBehavior`).

A Mac keeps its own bar and its desk.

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

**How the settings look** (Peter, 23 December 2026: "a bit anaemic", B169). They look as iOS's own grouped list does, on an iPhone and in the Mac app alike, and every setting is a line of it:

- **What can be changed stands in a box, and nothing else does** (Peter, 28 December 2026: "I look at it and can't tell what is editable either"). Until then a text setting had no edge at all and its "Not set" was a grey that everybody reads as switched off, so the places to type looked like the only ones that couldn't be used. In the box is what is set, and at its end the mark that says how: ⌃⌄ picks from a list, › opens more, nothing means type. A tick box and iOS's switch are boxes already. What is only said (a note, what words read as) has none. Every box beside a name is as wide as the others, so their edges make a line. An edge is `mutedText` at 0.7, which is 3:1 or more on a card in the light and the dark.
- **A box says what is set, and not that something is** (`SiteFieldSummary`): a tap "Opens Job settings", a swipe is "Archive", a card is shown "Always".
- **What isn't used waits under Add**, a press away (`SiteAsked.sorted`), and what was added can be removed. This is for values described by their shape: opening a card's Tap listed fifteen settings, one of them set. Words that were asked for stay in the box they came up in until something else is picked: with their first letter they are words like the rest, and in that list the box would be another one, without the keyboard.
- **A card that every row is drawn with is called "Card design"**, and says that every item uses it and which one is being looked at. WAC Next's job cards went by their swipe, "Archive".
- **"Not set" is there to be read; an example is fainter** ("employees-v2"), or it would be taken for what is set.
- **The name of what is picked stays at the top** (`site_settings_head`), with what kind of thing it is and a link up to what holds it. Under it, what can be done with it is a row of labelled tiles.
- **A setting's name is on the left and its box on the right**: the whole line opens a menu, a number has its box and stepper, a colour its name with iOS's own picker in the same box, an alignment its pictures, a weight its name. Only words, and text too long for the line, take the width under their name. A long name takes the lines it needs.
- **A setting that holds others opens in place**, on lines further in (`SiteLines.addInside`), and is then their heading and no box: an empty one looked like somewhere to type. A list's items are dragged into order, or moved, copied and deleted from their own menu (`SiteItemRows`). A group with one list in it shows the list.
- **What is set here reads strong; what stands by itself is grey**, and a long press puts a setting back.
- **In the dark they take the lighter of iOS's two sets of colours** (`SiteShade`), as its sheets do: they lie over a page that may be as black.
- **Every line is one row with a name of its own, worked out before the page sees it** (`SiteLines`, `SiteSettingsRows`). A list that couldn't tell a row from the one before it took it out and put it back, and the box in it lost the keyboard it had just been given (B171).
- **They start at their top for whatever is picked next**, and the words that were tapped are brought into sight no further than it takes (`ScrollToRowRequest.isBroughtIntoSight`). Their lists are drawn as a page that scrolls itself draws them (`cmsListsAreHeldByHost`). In SwiftUI's lazy stacks, one inside another, the panel stood half way down after a second pick, and a quick swipe sent it round for ever.
- **A tap on the page leaves the keyboard up** (`keyboardStaysOnTapAway`): the next words tapped are the next to be typed over.
- **Beside the page they are told how much of them the keyboard covers** (`SiteOverKeyboard`), and the box being typed in is brought up over it. Nothing else moves: asked how tall they would be in what the keyboard leaves, they answer just that.

Every tool's panel stands in the same place and takes its measures from the same few names (`SiteText`, `SitePanelRoom`, `SiteRow`, `SiteShade`). [The theme's](sites-theme.md) does.

`Tests/CmsAppViewHarness/PanelPictures.swift` photographs all of it on a simulator, and `Tests/PhonePreview/run.sh panel` in the Mac app.

**How much of a site that covers.** `Tests/PhonePreview/run.sh words` goes down every page of a site, taps what is in sight and fails when words the page's own settings have lead nowhere. On the public playground's pages, on an iPhone 15 (23 December 2026): 1,450 words tapped, 1,119 led to their setting, 331 were its rows', its dates' and the app's own, and none of the site's was missed, across 18 kinds of block. A tap took 30 ms, 207 at the slowest, on a page of a thousand texts.

## Looking at a site as one of its people

A site whose people have accounts on a system of its own shows empty pages to anyone else. So until somebody is in, **the phone itself opens on a sign-in screen** (`SitePhoneSignIn`), as the app does: the site's name on its colour, and a button for the website where its people sign in. In, they land in the running app, and every phone shows that person's own rows. *Just edit the pages* goes past it, and so does taking up a tool; it asks again when the app is to be used. Signing out is in the ⋯ menu.

It is Ripul's own screen, and plain. An app's real sign-in is code of the app and no page of its site, so there is nothing to draw it from. Until the evening of 23 December 2026 the way in was a button on the bar around the phone, among the editor's tools, and the app only said that it couldn't load (Peter: "why is it extrinsic to it, outside the screen in some other place?"). Peter chose this screen over making the sign-in a page of the site, which would take a change in WAC's own app.

- **Where.** A website is offered when its site key says how its people sign in (`portalAuthOpaque.signIn`): the site's own, or that of a site that shows its pages. WAC Next's app has no key of the kind, and the website that shows its pages does (`SiteDoor`).
- **How.** Whatever the key's form asks for is asked for here, step by step: a number and then its code, or a question to answer (`CmsAccountSignIn`, the twin of the web's `siteBackendSignIn.ts`, and `SiteSignInSheet`). Google and Apple sign in to one website and nowhere else, so for those **the site's own page opens in the system's sign-in sheet** and sends the finished session back. It opens with this device's own browser, so whoever that is signed in to Google as is a tap away; **Sign In in Private…**, in the ⋯ menu, opens it with nobody known, and leaves nothing of whoever signs in, for looking at the site as somebody else. WAC Next's website is one: Google first, then a mobile number and its code. Ripul's server makes the calls to the customer's and keeps its credential ([how](../../chrome-extension/docs/architecture/cmsSiteBackendSignIn.md)). This device holds a session token, in its Keychain.
- **What changes.** The phones start again with the website's site id and that session (`SiteShowing`), so its queries, views and changes run on the server as that person. The pages are still the draft's. Only this device's phones change: nobody else sees who is signed in.
- **It is the real thing.** The bar says that somebody is signed in for as long as they are (⋯ says where), and the sign-in says beforehand that what is pressed really happens. Nothing says so again over the phone: a notice that did was in the way (Peter, 24 December 2026: "let's get rid of this message, it serves no purpose"). A customer's server may allow one sign-in to an account at a time; then this one ends the one on their phone, and theirs ends this one, which Sites notices when it next comes into view.
- **What is left behind: nothing of theirs.** A change is made at once or refused, never kept to be sent later (`CmsClientConfig.keepsNothing`), and there is no Live Activity, no trail and no agent's chat, which signs in as the app does. The session is kept for the Ripul account that made it and forgotten when that one signs out of Ripul; the customer's own server is then not told, and Ripul's drops it when it runs out.
- **Not there yet.** A form that opens a record through the site's own edit sessions (`recordEditSessions`), which only WAC Next's own app opens on an iPhone.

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
| `SitePhoneFrame` | The iPhone's phone: a view, scaled. What a site opens over everything is drawn on it (`RipulPhoneLayer`); iOS's own menus still use the real screen |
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

**A value with a shape of its own** (a card, what a button does) has no fields written for it: its settings are made from its JSON Schema. `forPeople` (`schema/jsonSchema.ts`) says there what each is called, what stands while it isn't set, which names it is picked from, and which can't be together, and `x-ripul-form` puts them in order under headings. Without those a person gets the keys, by name. A card's are in `CardsBlock.tsx`; do the same for the next one that reads badly.

The same test, without the variable, fails when the file is behind. Help that spells out an object's JSON is cut to the words that lead to it (`plainHelp`): the apps ask for each part by name. A new block also wants a symbol and a shelf in `SiteBlockLooks`, which `SiteOutlineTests` checks. One without either still works.

## Tests

- `Tests/CmsAppViewHarness` (`SitesUITests`): signing in at a pretend website, a wrong code, using the app as that person, and out again; a site renamed and deleted from the list. `CmsAccountSignInTests` holds each of the server's answers.
- `Tests/RipulSitesTests`: every change, undo, saving beside someone else, publishing, what Publish says, the outline and its drags, dropping on a phone, settings from shapes, the desk.
- **The settings, looked at**: `Tests/PhonePreview/run.sh panel -site jobs -look ripul-theme -taps KFC -kinds text,kpiStrip` taps words on a made-up site and photographs what comes up, light and dark, with no site key (`JobsSite.swift`). `-opens swipe,swipe/trailing` has those open, and `phone-panel <udid>` does the same on a simulator. `check_site` doesn't read a list's rows: give each kind of row to `lintSite` as a `layout` of its own, with a mistake planted to see it caught.
- `Tests/PhonePreview/run.sh site -mode sites -cms <id> -key <publishable key> -origin <its origin>`: the whole section on a public site, saving to memory only. `-cover 10` opens a page over the desk after ten seconds: the phones must go behind it and come back. The same app runs on a simulator, where `-mode app -page <slug>` shows the site as a whole app, to hold the preview against.
- **Against the server's own code**, with no real site near it. `chrome-extension/packages/api/src/cmsDefinitions/__tests__/sitesServer.test.ts` serves the worker's CMS routes on this Mac, from a database made by the migrations, with one site in it (its top says how to start it). `PhonePreview -mode sitesflow` then takes that site through its whole life through `SitesClient`, with no hands: who may, saving, an agent on the same draft, publishing, going back, both sides changing the same thing, every kind of block, throwing a draft away. `-mode sites -server <address>` opens the section on it. Run it after changing `SitesClient`, `SiteEditor`'s saving or the CMS's draft routes: a server in memory forgives what the real one doesn't.
- `chrome-extension/packages/api/src/cmsDefinitions/__tests__/siteSummaries.test.ts`, `keyOrder.test.ts`: the light site list, and keys kept in order.
- **The Mac's list**: `Tests/PhonePreview/run.sh list` pictures it on made-up sites, in each view and in a folder, light and dark (`ListCheck.swift`).
- **Folders and dragging** are used with a finger in `SitesUITests` (`testSitesAreDraggedIntoFolders`, `testFoldersArePutInOrder`, `testTheListIsShownThreeWays`, `testASiteHasItsPhonesTheNextTime`). What a drop does, and where everything is, are `SiteShelfTests`; the server's half is `siteFolders.test.ts`, on the tables the migrations make.

## Open

- **On Peter's iPhone Duo, taps on the page after the first do nothing** (B168, parked by Peter on 23 December 2026). The first picks a card; later ones don't pick its title or put the cursor in its box. It has never been seen in a simulator, and tapping while editing has not been tried on another real phone. B167, a touch shortcut that kept some touches from everything over the page, was found on the way and repaired: it was not the cause, or not all of it. B168 says where to start.

## Not built

- Making or copying a site; its queries, tables, members and domains. The web and the agents' tools do those.
- Typing on the page itself: the words are typed in the settings, and the page follows. Peter doesn't want it (23 December 2026): the settings reach every property.
- A picture, a colour or a size by a tap on it. They are under the words of the thing they belong to.
- Pages for designers who aren't admins (`designRoles`), which the web has.
- Sample rows for a site whose rows come from an app's own code, as WAC Next's do: those pages are empty here.
