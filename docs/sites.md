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
| `site_outline` | What is on a page, or on the form that is open over it, inside what |
| `site_list_head` | Over each list beside a Mac's desk, and there while it scrolls: what it lists, a button to add one, a box to find one in (`.siteList(_:adding:finding:)`). An iPhone's list is in a sheet, whose bar has them |
| `site_open` | An open site on an iPhone: its phones, the buttons over each of them and their menus, and the strip at the foot |
| `site_open_mac` | The same on a Mac: the bar with all there is to do, over the desk |
| `site_notices` | What is said over an open site until it is put away |
| `site_app_bar` | The bar over an app whose site is edited in it |
| `site_questions`, `site_ask`, `site_found`, `site_compare_alike` | *Compare*: the questions there are, one being made from a piece of a page, what one found by how it looks, and those of one look or one name |
| `site_theme…` | The theme's list, what is picked in it, and its two sheets ([sites-theme.md](sites-theme.md#the-panel)) |

- **The app gives a page its rows and does what its buttons ask** (`SitesPage`). `SitesListRows` works the list's out, and is where to look for what `{letter}` or `{places}` is; the others' are worked out in the view that shows them. A question that iOS asks well (a name, whether to delete) is iOS's, and no page.
- **Changing one:** make a branch of the site, change the page, `check_site`, merge. Then `ripul-native-app/scripts/refresh-ripul-app-snapshot.sh` writes the copy Ripul's apps start with, and `python3 ripul-ios-sdk/tools/sites-pages.py` the one in this package, for somebody else's app with the editor in it, which has no key to Ripul's site. A page may use only what the apps already out draw: ship the renderer first.
- **A setting is a row, and the page has a drawing for each `kind` of row** (`toggle`, `choice`, `number`, `colour`, `day`, `phrase`, `value`, `way`, `item`, `adds`…). `SiteSettingsRows` makes the rows from the block's settings as the web's designer describes them, so a new block needs nothing here, and each row says what its control does (`SiteSettingRow.act`). A new way to set something is a drawing on the page and a `kind` in `SiteSettingsRows.setting`.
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
- **What a change reaches**, when it is more than the one thing that was tapped ([below](#a-design-and-its-cards)).
- **Words**: what the picked thing says, the ones tapped marked. Of a card, all it can say in the order it is put together, whichever card was tapped; of anything else, what it says now in the order it is read. What the site fills in is a tag among them ([below](#values-in-a-text)), with what it all says now under it. A tap on the same words again puts the keyboard in them.
- **Words not showing now**, of a block: an empty list's words, a question asked first.
- Then its other settings, under [the same few headings](#the-same-headings-for-everything) for whatever is picked, without those words, and without any that are not drawn (a card with a layout of its own draws neither its title nor its value). **What is set is listed, and what it can't do without; the rest waits under Add.** What only whoever builds the site wants is under **Advanced**, shut.
- **Words that are not the site's**, a job's name or an amount, or something an app's own code writes, say so. There is no box for them.

### The same headings for everything

Peter, 28 December 2026, of the settings of a block of cards: "Do you think it's making sense, how would you improve it". The web's designer groups each block's settings its own way: 122 headings over 117 blocks (Data, Data Binding, Behaviour, Behavior, Options, Style, Item style…), so a person learnt the panel again for each. Now every panel answers the same questions, in this order (`SiteHeading`):

| Heading | What is under it |
|---|---|
| **What it says** | Its words |
| **What's in it** | Its cards, tabs, steps, links |
| **Where it comes from** | The list or the row that fills it in |
| **What it does** | A tap, a swipe, its buttons |
| **How it looks** | Its design, its style, its size and spacing |
| **When it shows** | Its condition, its days, which devices, and whether it is hidden |

- **The first two are open.** The others are shut, and say what is in them in a word or two: "What it does · Opens Change a role +2", "When it shows · Always" (`SiteSettingsRows.summary`).
- **What can be added is inside the heading it belongs to**, and not in a list of its own at the foot.
- **A heading that names something of the block's own is kept**: Payment, What is on a day, Map. Where a setting goes is worked out from what the web says of it, its kind and the words of its name, so a block made tomorrow needs nothing done; `SiteHeadingTests` goes over all of them. Where that gets it wrong, the setting says so itself: `heading: 'when'`. **A new name can move a setting.** `HEADINGS_OUT=<file> swift test --filter SiteHeadingTests` writes down where each one goes, and `HEADINGS_FROM=<another catalogue>` does it for the one before, to compare.

### What is on the page now

The same block listed five cards beside a phone that showed three, one of them called "Each of job hub roles", and nothing said why.

- **A list of cards goes by what is on the phone.** The one that draws the roles reads "Accountant, Bar manager", and under it "2 cards, one for each in “job hub roles”". A card that isn't showing is grey, with why: "Not showing: only when “Salary” is yes". The heading says how many there are now.
- **That is settled by the block's own code** (`CmsCardsNow`, through `CmsCards.places`): conditions, days, a card somebody closed, an empty list, only the first of several. It doesn't go by what is drawn, which leaves out what is further down a long page.
- **A card that isn't there is, while it is changed.** Pick it in the list and it comes up in its own place on the phone, in a dashed outline that says so, and goes when something else is picked (`CmsBlockPlaces.hold`). So does a design that no row has now, drawn with the first row's details, a look the card doesn't have on, and a whole block that is hidden or whose condition doesn't hold, with whatever it stands in. The panel says why it isn't there: "It’s hidden", "It shows only on computers", "“Closed for now”, which it’s in, isn’t there". Nobody can change what they can't see. Only the editor holds anything, so nobody else ever meets one.

### The outline

Peter, 30 December 2026, of WAC Next's Profile, a page of a dozen cards whose outline had three lines: "this is the outline I get for this page, this seems wrong". It listed blocks and never looked in one.

**Whatever a tap on the page picks has a line** (`SiteDocument.outline`): the page's header, where it shows one; each block; the things a block is made of, which are its `items` (cards, tabs, figures, links); and, under a form that is one of the blocks, its sections and boxes. What has no line of its own, such as a button on a card or a column of a table, is marked by the line of what it is in (`[SiteOutlineRow].line(of:_:)`).

- **Each goes by the name its block's settings have for it** (`SiteWorkspace.outlined`): a list by the cards it draws, a card with nothing on it but buttons by what those say. Those that aren't on the page now are grey. Several that are, and say the same, are numbered.
- A tap picks a line's thing as one on the page does, and what is picked is lit, opened out if it was folded away. On an iPhone the outline is put away then, whatever was picked before.
- **Where the settings stand beside the page and never go, it is their panel's other side** (`siteTurnsOver`: an open Duo, a large iPhone on its side, an iPad). A button by the … turns the panel over, in one place on both sides, and picking a line turns it back (Peter, 30 December 2026: "plucking an item from the tree selects it and toggle back"). So do a tap on the page and the bar's own Outline. With nothing picked it is there by itself, and what is folded away in it stays so (`SiteWorkspace.showsOutline`, `folded`). With Theme in hand the site's fonts and colours are the other side in the same way ([sites-theme.md](sites-theme.md#the-panel)).
- **What a line can be dropped among is what it is one of** (`SiteOutlineDrop`): cards among the cards of their block, a form's parts on that form, blocks among blocks. A block let go of over another's cards lands after that one, and over the page's header first.
- It is made again when the page has settled, for the names of cards whose rows have just come (`SiteWorkspace.pageDidChange`).

`-mode pages -outline 1` (`Tests/PhonePreview`) writes down the outline of every page of a site kept in a file, taps every word that is in sight there, and says what was picked that has no line. On WAC Next's 59 pages, nothing.

### Asking about everything on a site

Peter, 31 December 2026: "find me all text input boxes, and I want to be able to check that they're all styled the same … outside of the constructs of the site, so I don't have to drill into every page". Text boxes were an example ("why are we over indexing in text boxes ?"), and a sheet that knew text boxes and buttons was no better: "It’s not sounding very extensible". So **there are no kinds**. *Compare*, in the open site's menu, has questions (`SiteQuestion`), and each says what has to be the same and what the things are put in groups by:

```json
{"name": "Headings", "same": {"is": ["text"], "pressed": ["no"], "size": ["17"]}, "compare": ["ink", "weight"]}
```

- **Two come with Ripul**, buttons and text boxes, in `Resources/site-questions.json`. Another is a few lines there, and nothing in the code.
- **A person makes theirs from any piece of a page**: it is tapped, **Find All Like This** is first in its menu, and each thing that is so of it is set to *Same*, *Compare* or *Ignore*. One that is saved is kept on the device, and can be asked of any site.
- **What can be asked by is a fact** (`SiteFact`). Every setting a piece has is one, by the name the editor has for it, so a setting that is added to the catalogue is there at once (`set.color`). What it is, whether it can be pressed and what it says are worked out from how it is written (`SitePieces`). How it looks is read off a drawing (`SiteFace`, `SiteBoxLook`).
- **Every piece of every page is listed** without drawing any (`SitePieces.all`), and a question draws only the ones it may mean. How large, how heavy and what colour words are the theme says beforehand. One that has been drawn isn't drawn again for another question (`SiteCompareFinder`).

What is found is shown the commonest look first, the odd ones out by themselves with what each is like, and the names that look different from place to place. A tap on one goes to it on its page or form, on a card that nobody has now too.

- **What a thing looks like is read off a drawing of it**, and not off its settings. A site never says "text box": counted by its settings WAC Next had 245, 165 or 282 of them; drawn, 121 on 54 forms. It makes a button in six ways, and two made differently may look the same.
- **It is drawn out of sight** (`SiteSketch`), by the app's own views (`CmsSpecimens`) in a view behind everything in the app's window. The runtime it is drawn on has no rows and no sign-in, and its connection refuses everything, so a hundred pages and forms ask no server for anything.
- **A piece is drawn on its own card, on what is under it there, with nothing else** (`SitePieceReader`). Nothing in it waits, and a value that a row would fill in is what it is called. The same piece written several times on a page is one, and knows where the others are (`twins`).
- **A form is drawn whole** for its text boxes (`SiteBoxReader`). `SiteForm.whole` puts all its steps on one page, opens what is folded and drops what waits for an answer. What has no place on a form that has a layout is left out: the page gives it as it opens, as a rule the record's own number.
- **A piece says where it is** by a mark that only a drawing of this kind has (`CmsPieceMark`, `CmsPrimitive.mark`). Everywhere else it costs nothing.
- **How one is measured** is `SiteGround.button`: what is under it, or the line round it, how far that goes, and its corner, held to each that iOS would draw. A shadow is no part of it. Two that are a hair apart are the same (`SiteFace.settled`), and a corner goes by the number the site has for it.
- **How heavy iOS's own font is** stands only in its name on a drawing (`SiteInk.weight`).
- *Not in it:* what iOS draws itself (its bars, menus, swipes and alerts), what a block draws for itself (a calendar, a map, a page's title), and of a form all but its buttons and text boxes. **To have more**, mark it where it is drawn. **To ask by something new** about how things look, measure it in `SiteGround` and say it in `SiteFace.facts`.

`site_compare` gives an agent the same from the Ripul app (`RipulSiteCompareTool`, `SiteCompareAnswer`), with any question it likes (`same`, `compare`). On a Mac with the code, `Tests/PhonePreview/run.sh compare <buttons|boxes|a question in a file> <site> [out]` does it for a site kept in a file.

### A design and its cards

Peter, 28 December 2026, of two roles on WAC Next's Job settings, one with overtime rules and one without: "these are repeating data bound cards representing roles, why can I edit the instance of a specific card, a specific role?" He couldn't: they were one design. But the one card he tapped was outlined, its name was in the boxes, the other's badge wasn't listed at all, and Delete would have taken every role off the page. On all of WAC Next 1,593 texts were listed, 728 of them as "Text 1" and "Text 2", 547 pieces were there only sometimes and none of them said so.

- **The panel says how many cards a design is for**, in its heading too, which stays while the rest scrolls. On the page all of them are outlined, and one stands for the rest: **Example** turns to the next (`CmsBlockPlaces.turn`).
- **The same texts are listed whichever card is tapped.** One that isn't on the example says so ("Not on Bar manager").
- **A text says when it is there**, beside its name: "Badge, when it has rules". That is its own piece's condition and that of everything it stands in (`SitePhrase.rules`).
- **A list with a design for each kind of row** (`cardsBy`) has a menu of them, with how many cards each has now. So has a card with other looks (`variants`), with when it looks like that.
- **Designs that look just alike are changed together** (`SiteItem.alike`), unless that is switched off. WAC Next has the same card three times over, for a job with one role, with several, and one its employer runs: a word changed on one was right for some people and old for others. Only how they look goes together. What a tap or a swipe does is each one's own.
- **What moves, copies or deletes a list is with the list**, under *The whole list*, and never on one card of it.

### When something is shown

A piece of a card, a card, one of its looks and a whole block may each be there only when something is so, kept in a dozen forms (`{ column, equals }`, `{ rows, empty }`, `{ querySlug, column, truthy }`…). **They are all read, said and asked for alike** (`SiteCondition`, `SiteConditionRows`): *Shown* is Always or Only when…, then what decides, then what that has to be. `has_rules` is said as people say it, "it has rules". One nobody has changed stays as it was written, to the letter. *No* is written as false, nought or nothing, since a row that isn't the usual one often just leaves that out. What a few boxes can't ask (two tests at once) says so and is left alone; a formula has a box.

A setting is known for a condition by the shape its block gives it, so a new block's needs nothing here.

### A form

Peter, 29 December 2026, with WAC Next's *Change a job* open over Job settings: "When I enter this screen I cannot tap on the form to bring up a property inspector. How come?" And then: "I think we need a component tree view for a form that lets us navigate the screen by hierarchy".

**A form is on no page.** A site keeps it with what it saves (`mutations[].action`): its boxes in `inputs`, each with what it is sent as, and how they are laid out in `form`. It opens over whichever page asks for it. WAC Next has 108 with something to fill in, and 16 of those open from more than one page. The panel and the tap knew blocks on pages, and nothing else.

- **It is looked at and changed as if it were a block** (`SiteForm`, `SiteBlockRef(form:over:)`) of the type `form`, whose settings are the layout's with `inputs` beside them. What was already there for a block then works on a form: the words that were tapped, the headings, values in a text, undo, the draft, Publish. A word it shows that nobody wrote ("Save", "Continue", a choice's saved value) is there to be tapped and typed over, and isn't written down until it is another.
- **A tap picks the box it is in.** Each box, section, step, sum and link says where it is drawn while the site is edited (`CmsFormMark`, `CmsFormPartPlace`), and with a form up only what is on the form is there to be tapped. The title in iOS's bar is the whole form's.
- **What a box is saved as isn't there to be changed.** Its name, its type, where its choices come from and what each choice is saved as decide whether the form saves, and nothing on the page would show that it no longer does. The panel says what it is saved as and leaves it. Choices have their words and their order, and none are added or thrown away.
- **"This form opens from “Records” too. What you change here changes there."** is over the settings of any form that opens from another page (`SiteDocument.pages(opening:)`).
- **When a box shows is asked in the words of the form** (`SiteAnswer`): Only when… Payday… is one of these, and then the choices to tick. A box that isn't on the form now is grey in the outline, with why, and comes up on the phone while it is changed.
- **The plain names are in `nativeForms.ts`**, by the sort of box each setting is for: a tick box is asked nothing about hints. The compiler asks for a line there for every key a form or a box can have, `null` for what is nobody's to change here.

**While a form is up over the page the outline is the form's**: the form, its steps, its sections, their boxes, and the sums and links among those (`SiteForm.parts`). One that is a block of the page has them [there](#the-outline).

- A tap picks one, and the phone goes to it: on to another step, a folded section opened, further down (`CmsRecordFormSheet.reveal`). What is tapped on the phone is lit in the outline.
- A plain card with one box on it is that box, or every form of WAC's would be a list of nameless sections. The card is one of the places the panel says the box is in, for a heading to be put over it, and has a line of its own once it has one.
- Boxes are dragged, or moved a place at a time with Move Up and Move Down: into another section, beside another, or between two cards, where they have one of their own (`SiteForm.moving`). A plain card with nothing left on it goes. The tests take every part of three forms to every place there is, and count what is on them afterwards.

**On an iPhone a form that is a sheet becomes a page while it is changed.** iOS brings a sheet up over the whole of the screen, the editor's tools with it. With a tool in hand every form is a page (`CmsBlockPlaces.formsArePages`), and one that is open as a sheet turns into one with what was typed in it. On a phone in Sites, where the strip can't be reached, **Change This Form** stands in its place. A Mac's phone is a window, and there a sheet is changed as it is.

`run.sh forms <site> <rows>` (`Tests/PhonePreview`) opens every form of a site kept in a file, picks each part of it and taps each name that is in sight. On WAC Next's 108 (29 December 2026): 630 parts, 591 outlined; the rest weren't on their form at the time, for what was answered. 207 names were in sight, and each brought up its own box, or the title or the sum that says the same word.

### What a design is made of

- **Pieces** lists what is in a card's or a layout block's design, each by what it says or shows and further in when it stands in another (`SitePiece`). It took five levels of Children, Item 2 and Kind.
- **A text goes by how it looks**: Heading, Text, Small text, Badge. It used to go by the name whoever made the layout had given the piece ("Plain", "Conditions"), which nobody could see or change, and half of them had none.
- **Its look is under its words**, a press on the sliders beside its name: its size, weight, colour, when it is shown, what else there is under Add, and Left, Right, Copy and Delete.
- **The plain names are the web's to give**, for each kind of node and every key it has (`nativePieces.ts`; its test fails for a key with no name).

### Values in a text

Peter, 28 December 2026, of a card whose Body said `{role_label}`: "do you think we could do a better job of building template values than we do today?" So **a value is chosen by what it says, and nobody types its name**.

- **A value is a tag among the words**, by a plain name: `{role_label} · {pay|£#,##0.00}` is Role · Pay (`SiteValue.label`). A tag is one character: it is stepped over, taken out and copied whole. The box is the app's own, `settings.words` on the page (`SiteWordsBox`).
- **Insert lists what there is**, under the text and with the text in sight: the list's values, each with what it says for the card that was tapped, and what is always there (today's date, the time of day). ‹ KFC › turns to the next card. Ids, colours and pictures are folded away, and a long list has a box to find one in.
- **A tap on a tag says how it is written**, by examples of that value: £1,103.20, £1,103 or 1,103.2 (`SiteValue.ways`). A sum goes in as money and a day as people write it, in the way the site writes them elsewhere if it does (`SiteValueStyle`). Then what goes with it when there is nothing to show, how each card reads, and taking it out.
- **One its list hasn't got is marked**, with a line under the text, before anybody publishes a line that shows nothing. Nothing is said until the list is there to look in.
- **What is saved is the text it always was**, to the letter (`SiteTemplate`), so older apps and the website need nothing. One typed out in braces, or pasted, turns into a tag.
- **Which texts take them is said where the setting is declared**: `values: 'all'` in `forPeople`, `takesValues: 'all'` on a block's own field. `plain` is for a setting that fills in a list's own values only, as they come (a section's heading, a strip's figures). Mark one only where the website and the apps both fill it in: an Insert that puts braces on a page is worse than none. A layout's text always takes them.
- **What fills a text in** is worked out in one place (`SiteTextSource`, `SiteFilling`): the list its card is drawn from, or one a layout goes through. Each card on the page says which row it was drawn from (`CmsBlockPlaces.drawn`).

**What is picked** is the innermost thing of a list that holds the words: a card, a tab, a tile, a form's field, a column. It has its own settings, and Move, Duplicate and Delete, behind the ••• beside its name. The way back up is over its name: its section, its block, what holds that. Cards and link lists say where each of theirs is drawn (`CmsBlockItemPlaceModifier`), so they are picked by their empty parts and pictures too; anything else is picked by its words.

**A page's own title** is set on the page. It is picked and changed as if it were a block (`SiteDocument.header`), whether it stands on a masthead or in iOS's bar.

**A title may come from a list, and is a text like any other.** Peter, 28 December 2026, in a job on WAC Next: "the page header text 'Tesco' when we entered a job is data bound, why does the property inspector say 'job settings'". Eleven of WAC Next's sixty pages are like that. The panel had the typed title in the box, as if it were on the phone. It then had a menu of the list's values, and he asked: "shouldn't that field be templates instead of single value? At present if I wanted to have 'Tesco - accountant' as the hub title, I could not".

- *What it says* has **Title** with the value as a tag, *Insert* beside it, and "Shows “Tesco” here" under it: words and as many values as are wanted, as in a card. So has the line under it, and so have the parts beside and under the title.
- What is typed is **Stand-in title**, with the words that are on the page at other times: "Shows only until “job hub roles” has one". Changing it doesn't rename the page.
- *Where it comes from* has the list. Taken away, the header is what is typed.
- **How it is kept.** `SiteHeader` shows a header so and keeps it as sites do: `masthead.record` has the list, the text (`titleTemplate: "{hub_title} – {name}"`) and its first value by itself (`titleColumn: "hub_title"`). Apps from before the text read only that one value, and say "Tesco". The typed `title` beside it stays as it was: an app shows it, braces and all, while its list is on its way. One value by itself is kept without the text, so a header nobody changed is the same to the letter.
- What a row has a header say is one rule on the web, the iPhone and Android (`mastheadSays`, `CmsMasthead.says`), held together by `cmsMasthead.cases.json`.

**What people read takes words with values among them.** A setting that names one column is only for what an app works with: an id, a day, a colour. One that people read has words beside it: `labelTemplate: "{company} – {role}"` beside `labelColumn: "company"`. The template wins, and the column is kept as its first value for apps from before. Rich lists, pickers, menus, record cards, the record navigator, field grids and the calendar have them; what still names one column is in [the notes](../../.ripul/memories/feedback_words_take_templates.md).

- **In a block's settings:** `...rowTextSchema('label', 'Each says')` in a `valueSchema`, or a `column-ref` with `takesValues: 'all'` and `labelTemplate: rowTemplateField('Each says')` beside it in a `propertySchema`.
- **In a block:** `rowWords(settings, 'label')` gives one string, the column's name or `=` and the template, to hand on wherever the column's name went, and `sayRow(row, words)` says it (`settings.words("label")` and `CmsRowWords.says` in Swift, the same in Kotlin). `cmsRowWords.cases.json` holds the three together.
- **In the panel** the two are one text (`SiteRowText`), filled in from the list its setting names (`x-ripul-ref`'s `queryProp`; `titleQuery>column` is the rows inside a value; '' is a list that only something else knows).

**A text may take only what its block gives it.** `takesValues: { count: ['How many', 3] }` says what a person calls each value and what one is like. The box has them as tags, offers those and no others, and reads "Such as “3 shifts”".

**A text of a design that looks different for some rows is one line.** WAC Next's list of shifts has a row in four looks, and its panel had "Entry title" eight times. Texts that say the same and are never there together are changed together, and so is how they look (`SitePhrase.joined`). One and the copy just made of it are two.

**What a form or a page is given** is listed by the names its form has for each, with the row's values as tags (`SitePairList`), and what the form asks for and isn't given waits under Add.

**A line round a block stops where the next one covers it.** A header runs on under the first card, and its outline went through the card's words.

**Words kept twice are changed twice.** A card with a layout keeps its plain title and body for apps too old to draw the layout. While they say the same they are changed together.

**While something is typed** on an iPhone the settings are only a box or two over the keyboard, and the page moves so that what is being changed is in sight and is seen to change. Tap other words and the keyboard goes on to those. The settings are therefore a panel of our own (`SiteFootPanel`) and not one of iOS's sheets: behind a sheet the page goes grey and takes no taps as soon as the keyboard is up, whatever `presentationBackgroundInteraction` is asked for (tried five ways on iOS 26.4).

**Whose words they are.** The block under the finger is asked first. When it doesn't say them, the nearest block of the page that does is picked: some draw outside their own place, a heading under iOS's bar.

**How the settings look** (Peter, 23 December 2026: "a bit anaemic", B169). They look as iOS's own grouped list does, on an iPhone and in the Mac app alike, and every setting is a line of it:

- **What can be changed stands in a box, and nothing else does** (Peter, 28 December 2026: "I look at it and can't tell what is editable either"). Until then a text setting had no edge at all and its "Not set" was a grey that everybody reads as switched off, so the places to type looked like the only ones that couldn't be used. In the box is what is set, and at its end the mark that says how: ⌃⌄ picks from a list, › opens more, nothing means type. A tick box and iOS's switch are boxes already. What is only said (a note, what words read as) has none. Every box beside a name is as wide as the others, so their edges make a line. An edge is `mutedText` at 0.7, which is 3:1 or more on a card in the light and the dark.
- **A box says what is set, and not that something is** (`SiteFieldSummary`): a tap "Opens Job settings", a swipe is "Archive", a card is shown "Always".
- **What isn't used waits under Add**, a press away (`SiteAsked.sorted`), and what was added can be removed. Opening a card's Tap listed fifteen settings, one of them set, and a block listed all it could ever take: eighteen boxes for *Custom job photo*, three with something in them. A block lists what is set, what a new one starts with and what it is drawn from (`Field.isUsual`). Words that were asked for stay in the box they came up in until something else is picked: with their first letter they are words like the rest, and in that list the box would be another one, without the keyboard.
- **A card that every row is drawn with is called "Card design"** ([above](#a-design-and-its-cards)). WAC Next's job cards went by their swipe, "Archive".
- **"Not set" is there to be read; an example is fainter** ("employees-v2"), or it would be taken for what is set.
- **The name of what is picked stays at the top** (`site_settings_head`), with what kind of thing it is and a link up to what holds it. Beside it is one button, •••, for all that can be done with it. Five labelled tiles stood over every panel's words until 28 December 2026, for what is done now and then.
- **A line keeps two settings apart, and nothing that has a box of its own** (`joins`): a list's cards, a text, what can be added.
- **A setting's name is on the left and its box on the right**: the whole line opens a menu, a number has its box and stepper, a colour its name with iOS's own picker in the same box, an alignment its pictures, a weight its name. Only words, and text too long for the line, take the width under their name. A long name takes the lines it needs.
- **A setting that holds others opens in place**, on lines further in (`SiteLines.addInside`), and is then their heading and no box: an empty one looked like somewhere to type. A list's items are dragged into order, or moved, copied and deleted from their own menu (`SiteItemRows`). A group with one list in it shows the list.
- **A colour that follows the theme says so, and can't leave it by accident** (Peter, 30 December 2026: "This is dangerous as it allows decoupling from the theme without realising it"). Until then a picker stood beside every colour's name, and a colour picked in it took the name's place without a word. Now one that follows the theme has the tag of *Show names* and its name, with no picker (`SiteColourRows`, kind `themeColour`). Its menu changes the name everywhere, which opens the theme editor on it, uses another name, or fixes a colour just there. A fixed one says *No longer follows the theme*, has the picker, and a button back to the name it had: as it was left here, or as the site had it when the draft was made (`SiteWorkspace.former`). Publish says it too (`SiteThemeCut`). Colours people choose among, a job's, are words of the site's and keep their picker.
- **So do its size and weight**, where the name says them (`SiteLetteringRows`). They have the same tag and the same name, with what it gives beside it (*Row title*, 17), and a menu to change them for every text of that name, to take another name (which gives all three, and says what it gives), or to give this one its own: `"lettering": "own"`, and today's size and weight written on it, so nothing moves. Then the size says *no longer follow the theme*, with the way back. A text given a colour that says nothing of size keeps the look it had.
- **A text goes by the theme's name for it** ("Job name", not "Heading"), and its size is a number. "Heading · 17" read as a name of the theme's, which has a colour called Heading. A text whose look is the theme's altogether, on a card with no layout or in a page's header, says which look that is, under its box (`SiteFieldContext.themed`).
- **What is set here reads strong; what stands by itself is grey**, and a long press puts a setting back.
- **In the dark they take the lighter of iOS's two sets of colours** (`SiteShade`), as its sheets do: they lie over a page that may be as black.
- **Every line is one row with a name of its own, worked out before the page sees it** (`SiteLines`, `SiteSettingsRows`). A list that couldn't tell a row from the one before it took it out and put it back, and the box in it lost the keyboard it had just been given (B171).
- **They start at their top for whatever is picked next** (`ScrollToRowRequest.isFromTop`), and the words that were tapped are brought into sight no further than it takes (`isBroughtIntoSight`). Their lists are drawn as a page that scrolls itself draws them (`cmsListsAreHeldByHost`). In SwiftUI's lazy stacks, one inside another, the panel stood half way down after a second pick, and a quick swipe sent it round for ever.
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
| `Model/SiteTemplate`, `SiteValue`, `SiteFilling` | A text with values among its words, what each value is and how it can be written, and what fills it in now |
| `Model/SiteItem` | One thing in a block: its words, its looks, which of a list's designs it is, and its other settings |
| `Model/SiteCondition`, `SitePiece` | When something is shown, and what a design is made of, in plain words |
| `Model/SiteHeading` | The six headings, and which one each setting of a block comes under |
| `Model/SiteForm`, `SiteAnswer`, `SiteFormParts` | A form as if it were a block, what is on it inside what, moving that about, and when a box shows |
| `SiteOnPage` | Which of a block's cards a person sees now, what they are called there, and why the others aren't |
| `Views/SiteScopeRows`, `SiteConditionRows`, `SitePieceRows` | The panel's lines for each of those |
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

**A value with a shape of its own** (a card, what a button does) has no fields written for it: its settings are made from its JSON Schema. `forPeople` (`schema/jsonSchema.ts`) says there what each is called, what stands while it isn't set, which names it is picked from, and which can't be together, and `x-ripul-form` puts them in order under headings. Without those a person gets the keys, by name. A card's are in `CardsBlock.tsx`. For any other block, `packages/shared-types/src/cmsSettingsSchema.ts` has the pieces: `settingsSchema('Heading', { … })` keeps the order it is written in, and `listSchema`, `choiceSchema`, `rowColumnSchema`, `rowTextSchema`, `nameSchema`, `colourSchema`, `picturesSchema`, `openSchema` each come with what the panel needs to know. A row's form, a button's action and menu, a list row and a style rule are described once, for every block that has one.

**What a name says goes without saying.** A setting called `…Column` is a value of its block's list, one called `…Color` or `…Background` is a colour, and one called `…Slug`, `query` or `run` names a part of the site: each gets its menu with nothing said (`SiteFieldShape`). A list of things that nobody described is read from the ones there are.

**A setting that is only for whoever builds the site** (a name for tests, a query to fall back on) says so: `advanced: true` on a block's own field, or in `forPeople`. The apps keep it under Advanced. **Each kind of node in a layout** has its names in `nativePieces.ts`: `main` is asked for from the start, `with` goes with another, and `quiet` isn't listed even when it is set.

The same test, without the variable, fails when the file is behind. **`helperText` is for people and `description` for agents**, who read the help where there is no description: before making help shorter, keep the whole of it as `description` (`helperText: ''` says nothing to a person). Help that spells out an object's JSON is cut to the words that lead to it (`plainHelp`): the apps ask for each part by name. A new block also wants a symbol and a shelf in `SiteBlockLooks`, which `SiteOutlineTests` checks. One without either still works.

## Tests

- `Tests/CmsAppViewHarness` (`SitesUITests`): signing in at a pretend website, a wrong code, using the app as that person, and out again; a site renamed and deleted from the list. `CmsAccountSignInTests` holds each of the server's answers.
- `Tests/RipulSitesTests`: every change, undo, saving beside someone else, publishing, what Publish says, the outline and its drags, dropping on a phone, settings from shapes, the desk.
- **The settings, looked at**: `Tests/PhonePreview/run.sh panel -site jobs -look ripul-theme -taps KFC -kinds text,kpiStrip` taps words on a made-up site and photographs what comes up, light and dark, with no site key (`JobsSite.swift`). `-page job -kinds job_hub_cards -item 1` picks one of a block's cards by its place, seen or not (`2:archived` a design, `0::done` a look). `-ripul.sites.closedGroups "h.looks|h.when"` turns those headings over, for that run only. `-opens swipe,swipe/trailing` has those open, `-in Body -says "«role_label» · «pay»" -choose 1` puts that in a text and opens its second value (`-choose list` for what can be put in), and `phone-panel <udid>` does the same on a simulator. `check_site` doesn't read a list's rows: give each kind of row to `lintSite` as a `layout` of its own, with a mistake planted to see it caught.
- **The settings, used**: `Tests/PhonePreview/run.sh box` types in a text with values, and `run.sh design` changes a design that two cards share, then a card and a look that aren't on the page, and holds the panel, the site and the page to what they should be after each step.
- **The settings of a whole site, read**: `Tests/PhonePreview/run.sh audit <site.json> <rows.json> <folder>` picks everything there is on every page of a site kept in a file and writes down what the panel says of it, in half a minute for WAC Next's 606 things. Count what reads badly before changing the panel, and again after. It says how long a panel takes to work out, first and for each letter typed after that (about 2 ms), and `-loops 40` does only that, over and over, to look into with `sample`. A customer's site stays on this Mac, and out of the repository.
- **The settings as the phone turns light and dark**: `Tests/PhonePreview/run.sh flip <udid>` opens a header's settings, turns the phone, and holds the picture to one that was started in that look, pixel for pixel. It found what a list hosts still light on a dark phone (`cmsInheriting`, 29 December 2026), which neither the Mac nor a fresh start shows.
- **Typing in a text with values**: `Tests/PhonePreview/run.sh box` types in the real box as a keyboard does, on the same made-up site, and after each step holds the site, the box and the caret to what they should be (`BoxCheck.swift`). `DevToolsUITests.testAValueIsChosenAndNotTypedOut` does it on an iPhone, by touch.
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
