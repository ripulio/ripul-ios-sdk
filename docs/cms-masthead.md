# The site's masthead, and record forms as pages, on iPhone

This is the iPhone half of `docs/plans/cms-masthead-and-form-presentation.md`. The shapes, the rules and WAC's configuration are in `chrome-extension/docs/architecture/cmsMasthead.md`. The iPhone follows the same rules, held to `cmsMasthead.cases.json` by `CmsMastheadTests`.

| File | What it holds |
|---|---|
| `CmsMasthead.swift` | Styles (`CmsMasthead.style`), a page's masthead put first (`withMasthead`, `applied`), which way a form opens (`presentation`), and the viewer's choice in `UserDefaults` (`storageKey`, `ViewerChoice`) |
| `CmsMastheadBlock.swift` | The `masthead` block and its band (`CmsMastheadBand`), the `deviceSetting` block, and the public `CmsFormPresentationSetting` for a host app's own settings |
| `CmsRecordFormSheet.swift` | The form in `presentation: .page` (`CmsFormPageChrome`), and the presenter that sends every opener to a sheet or a pushed page (`CmsRecordFormPresenter`) |
| `CmsAppView.swift`, `CmsTabBar.swift` | Form routes (`CmsAppRoute.formID`) pushed on the selected tab's stack (`runtime.pushFormPage`, `closeFormPage`) |

## A page's masthead

- **How it's drawn:** `CmsPageBody` draws the page as `CmsMasthead.applied` makes it, with a `masthead` block first (bleed, pinned behind, overlapped) and the page's title hidden. The levers in `CmsLevers.swift` then run it under the status bar, keep it still and grow it under what cuts in (`overlapGrowsSurface` includes `masthead`).
- **The designer** edits the raw page JSON in `CmsDesignController`, so the band never reaches a save.
- **Buttons** are `ToolbarItemGroup(placement: .primaryAction)`: the system's own bar buttons, not drawn on the band.
- **The band** fills with a palette role or the theme's brand gradient (`runtime.theme.gradient`). Its title is `.system(size:weight:)` at the style's size, two lines at most, shrinking to fit.
- **One gradient with the block under it** (SDK 0.10.34): a header in the gradient, and a calendar right under it that bleeds and has `surface.gradient`, are one sweep from the top of the screen to the calendar's foot. `CmsPageBody.goesOn` names the block, and `CmsFixedPageBand` keeps the two heights (`CmsJoinedHeights`), which only the two fills observe: `CmsMastheadFill` draws the header's part and `CmsGradientGround` the rest. Once the page is scrolled the calendar's part goes up with it, so the two no longer meet exactly; at rest they do. A block that isn't shown, or has no gradient, never says how tall it is, and the header keeps its own.

### A header too tall to stay

A page's header stays where it is for as long as the page has 220 points under it (`CmsPinnedGeometry.canKeep(header:)`, from SDK 0.10.37). At the accessibility text sizes, where one row is as tall as three, it also has to take no more than 52% of the screen. One that can't stay **scrolls away with the page**, as an ordinary first block does, all but its row with Back. A page can ask for that whatever the room, with its masthead's `scroll: "away"` (from SDK 0.10.39).

- **Drawn twice** (`CmsFixedPageBand`, `CmsHeaderPart`): in the page, at its own place in the list, and fixed at the top, where only the row that stays and the fill behind it are drawn, cut off under that row (`CmsAboveLine`). At rest the two make the one picture. What the header holds can be pressed, a drag on it scrolls the page, and nothing is worked out per frame. The page's copy says how tall the header is, and one that has let go takes 12 points more than it needs to come back.
- **What stays** is the row of the app's own arrow, with the title and its button, or the system's bar where Back is the system's (always so at the accessibility sizes), on the header's own fill, so the clock stays readable.
- **VoiceOver** meets each thing once: the row on the fixed one, the rest on the page's.
- **A page-form and a host's screen** do the same (`CmsMastheadChrome`). Their header is behind the list and not in it, so it is moved by what the list says it has scrolled, which it says from iOS 18; on iOS 17 the list goes over it.
- **A header whose style is `over`** stays, and the page goes over it, but never over the app's own row of Back.

Until 0.10.37 the page went over a pushed page's tall header: headings ran across its words, and it took what was pressed there, so Back did nothing. The Money Manager in WAC Next, whose header holds a large ring, did that on an iPhone 13 mini at the usual text size (B202, 31 December 2026).

### A slim header for a page that is scrolled

A page's `scrolledMasthead` (from SDK 0.10.38; the setting is in `cmsMasthead.md`) is drawn by `CmsScrolledMasthead`, over the scroll view and not in it, so nothing of the page moves for it.

- **When it comes and goes** is `CmsPinnedGeometry.comesIn`: what follows a pinned first block starts at `CmsScrollTracker.coverTop`, which `CmsPinnedLayers` writes as it measures, and the header's own height is measured where it is drawn. Only its coming and going are state. The scroll itself is heard (`onReceive`) and never drawn from, so a scroll redraws nothing.
- **One that is in takes four points to go**, or a finger resting on the line would have it flicker.
- **Its words grow** with the phone's text size as far as `xxxLarge`, about as far as the system's own bars let theirs.
- **While it is away** it takes no press and VoiceOver passes it over.
- **The page is drawn by the ordinary scroll body**: one with a `scrolledMasthead` doesn't take the observed path (`CmsObservedVerticalPageBody`), which has no tracker.

## Title beside Back on iOS

Set `masthead.titlePlacement` on a page or `action.form.titlePlacement` on a form to `"navigationBar"` to place the title and subtitle alongside Back on a pushed screen. The band still supplies the colour and overlap. The system bar owns the buttons and the stack. A pushed form passes the placement to its steps and choice pages. Root pages, embedded pages and accessibility text sizes keep the full band. Sheets and forms with `masthead: false` retain their own controls.

The iOS sample preview also exercises three optional style properties. `barTitleLeading: true` puts the navigation title next to Back. `lightStatusBar: true` asks for light controls over a dark masthead, including the status bar ([before iOS 27 too](#a-light-status-bar-and-back-before-ios-27)). A full-bleed custom header uses the default masthead’s contrast. `navigationOverlap` lets a centred form total use up to 44 points between the navigation controls. Accessibility sizes keep a separate row. All three options default to off. The preview supplies these values through its local theme callback.

Check long titles, unsaved changes, the presentation menu and a scrolled return before enabling it on a site.

### A button of the page's own at the trailing edge

A page's `masthead.trailing` is a primitives node, such as a gear with a `tap`, filled from the masthead's `record`. It stands at the end of the title's row. Where the title is beside the system's Back, the system's bar lies over that row and takes every press on it, so there the node is an item of the bar (SDK 0.10.12). Before that a press did nothing, and it worked only for somebody who had chosen the app's own arrow, which hides the bar (found in WAC Next's payslip settings, 25 December 2026). One whose own `when` doesn't hold takes no place in either.

### Choosing a Back button on iPhone

An iOS host can supply its own arrow with `.cmsBackArrow(Image("BackArrow"))` on `CmsAppView`. The site says which one people get (from SDK 0.10.15):

```json
"theme": { "backButton": { "default": "arrow" } }
```

`native` (or nothing) is iOS's own. Without artwork from the host it is iOS's whatever the site says. `"viewerChoice": true` lets each person choose, starting from the site's; without it a choice they made before no longer counts. A site with no `backButton` leaves it to them, as before, and starts with iOS's.

To let people choose, put a `deviceSetting` block in Settings with `setting` set to `backButtonStyle`. Its optional `label`, `nativeLabel` and `arrowLabel` name the control and its two choices. The control appears only when the host supplies artwork.

**Where the app's own arrow stands.** With the title beside it, the system's bar is hidden and the row is the site's: the style's `padding` under the status bar, a row of 44, the `padding` again, then the cut-in. So on an iPhone 16 the title is at 100 points and the band ends at 170, as in WAC's own app. An iPhone Duo held open keeps a strip of 82 points clear for the camera and the clock in its corner, and iOS puts its own bar in that strip, beside them. So does this row, from SDK 0.10.28 (`CmsMastheadBand.ownRow`, `cmsTopChrome`): the header is 118 points there and was 199. `CmsAppView` reads the corner once for all its pages (`WindowTopChrome`, in `RipulUI`), and a long title stops short of the clock.

**The mark for no signal** stands at the end of that row from SDK 0.10.37 (`CmsOfflineStatusButton`: no signal, or changes still to be sent). The system's bar has it, and that bar is hidden behind the app's own arrow, so until then a site with its own arrow never showed it on the pages it opens.

**Close, on one of several to go through** (`review.queueColumn`, from SDK 0.10.31) stands at the other end of that row, a bare cross as far from the side as the arrow is, and the title starts at the style's `padding`: there is nothing to go back to. With the system's own Back, or at the accessibility text sizes, it is a button of the system's bar.

A tab's own page has no arrow, and its title has that row all the same, starting where the arrow would (from SDK 0.10.29). On an iPhone Duo held open that is beside the clock, where it had stood under the strip kept clear for it, 80 points lower than the pages opened from it.

The arrow's picture starts at the style's `padding`, with 14 points of its button before it, and the title 42 points on. A centred band with `contentTop` has its title there, counted from the top of the screen, and its subtitle straight under it: WAC's big-number headers (Holiday, Event) are 226 points tall on every phone.

A title with a line under it has the room a title by itself has. What the two need over a row of 44 is lent by the padding under them, down to 10 points (`CmsLendingRow`), so every page's header is as tall as the next, as WAC's are.

Each site stores its choice on this device separately from the form presentation preference. The choice applies to pushed pages, forms and nested choices. It leaves sheet dismissal and the confirmation for unsaved changes in place. Keep the visible arrow inside a 44-point touch target and centre the leading title and optional subtitle together against that row.

### A light status bar and Back, before iOS 27

SwiftUI lets a page choose its status bar's colour from iOS 27 (`toolbarColorScheme(.dark, for: .statusBar)`). Before that, what a page asks for is dropped wherever the bar has no background, which is every page with a band. On iOS 17 and 18 the arrow of Back is also bare and in the app's tint, so on a band of that colour it can't be seen (found in WAC Next on iOS 18.3, 24 December 2026).

- **The status bar** (`CmsMastheadClock.swift`, every iOS). UIKit asks its way down from the window's outermost controller, and SwiftUI's controllers answer with whichever one they made last, or from a bar that has no background here. So a page with a light band puts a small controller of its own on the page, and the outermost controller is made to ask for the one in front first (UIKit's public `childForStatusBarStyle`, on that one controller). It goes by the tab and the page that are chosen, since UIKit asks before they have changed places. A page without one, a plain tab and an opaque full-screen cover answer as before, and a site shown in part of a screen never answers for it. A cover that the page shows through (the + menu, a day's panel, the countdown) is asked in the page's place and has nothing to say, so on iOS 18 the clock turned black while it was open: `.cmsSeeThroughCover()` gives it a clear background and has the page below go on answering. As the page leaves the screen it has UIKit ask again: after signing out no page with a band comes in its place, and until 24 December 2026 the clock stayed white on a white page. iOS 27 lets a page say it to SwiftUI (`toolbarColorScheme(.dark, for: .statusBar)`), and pages said it so until 26 December 2026: a `preferredColorScheme` further out wins over it, and a page that slid in with a button of the bar's own, or changed once it was there, wasn't asked again, so WAC Next's clock was black on purple. An app's own screen that is dark at the top (a splash) takes `.cmsLightClock()`.
- **Back** (`CmsNavigationBack`, before iOS 26) is the same chevron in the band's text colour. It starts at the bar's margin, some 8 points further in than the system's: an item of the bar takes no touch outside itself, and drawn where the system's is, a tap on the arrow did nothing. The system's is hidden there, so `CmsBackSwipe` keeps the edge swipe, and what holding Back shows (the pages before) isn't there. Tinting the bar doesn't help: SwiftUI sets the tint again as the page appears.
- **The bar's own buttons** (`.cmsOnBand`, before iOS 26) take the band's text colour too.
- **A web page** (`CmsWebPageView`) takes the same two modifiers as a page. Until 24 December 2026 it took neither: Back was in the app's tint and the clock black on the band.

What was tried and doesn't work: a clear `toolbarBackground` made visible does turn everything light, and always brings a blur of its own.

## A record form as a page

`CmsRecordFormPresenter` sends every opener here: a row's `openRowForm`, a card's `open.form`, a calendar day's add, and an action button's own form, which now goes through the presenter as `CmsRecordFormRequest(mutationSlug:inputs:onSave:)`.

- **Where it goes:** when `CmsMasthead.presentation(of:runtime:)` is `.page` and `CmsAppView` can push, the form is pushed onto the selected tab's `NavigationStack` as a form route. A host tab's stack is the host's own, so there it opens as a sheet.
- **The masthead:**
  - The band is the form's style, drawn behind the form under the status and navigation bars (`CmsFormPageChrome`), with the form's title big and its `subtitle` under it.
  - The `Form`'s background is hidden and its top margin is set so the first section starts `overlap` up into the band. The bar's background is hidden.
  - Text that sits on the band takes the band's text colour: the first section's heading, and a step's title and question.
- **Back:**
  - With nothing changed it is the system's back button, and swiping back works.
  - With changes it is a Back button that asks "Discard your changes?", as a sheet can't be swiped away while it has changes.
  - Saving or deleting pops the form and its steps (`closeFormPage`).
  - On iOS, `form.dismissParentOnSave` can name a chooser page by slug. A successful save closes that page too when it immediately precedes the pushed form. Back, Discard, Delete and changing the presentation keep the chooser. A sheet ignores this setting. A form that reloads in place stays open.
  - A record form's iOS list choice can set `choicePresentation` to `fullScreen`. This uses the same options, search and create logic as a pushed list. Its title uses the input placeholder or label, with the current step title below it. The search field is visible immediately. Back leaves the choice untouched. Ordinary lists continue to push.
  - The iOS `cards` block accepts `dismissAfter` with the slug of a direct card mutation. Use this on a pushed detail page when an action such as archiving retires the current item. A successful match dismisses that presentation. A refusal or cancellation leaves the detail open.
- **Steps** are pushed on the same stack, each step presenting the next (`navigationDestination(isPresented:)`).
  - Only a step that exists builds the next one. The first build built destinations without end and crashed WAC Next.
  - On a page-form, a step's question is the band's title and its progress and title ("Step 2 of 3 · Dates") are the band's subtitle, so nothing straddles the band's edge.
  - The arrow of a later step takes that step off the form's own list (`CmsNavigationBack(back:)`), and never by `dismiss()`. On iOS 18.3 `dismiss()` from the third step on showed the step before for a moment and then pushed this one again (24 December 2026). The second step, a list choice's pages, ordinary pages and the edge swipe were right.
- **The runtime:** what a page-form pushes (the next step, a `list` choice's screen) is given the runtime as an environment object. A destination takes the tab stack's environment, not the form's, and a pushed room list crashed the Playground without it.
- **The quick flip** adds “Open as page” or “Open as sheet” to the toolbar when `viewerChoice` is on. It keeps the draft and remembers the choice. Use `formPresentation.quickFlip: false` to offer this preference only in Settings.

## A host app's own screen: `cmsSiteMasthead`

```swift
List { … }
    .cmsSiteMasthead("Account")      // style: nil = the site's defaultMasthead
    .cmsListStyle("wacHub")          // after it: the list style's page colour sits behind the band
```

- **What it draws:** the same band CMS pages show (`CmsMastheadChrome`, shared with page-forms), behind a `List` or `Form`.
  - The navigation bar is hidden, and the band runs under the status bar with its title below it.
  - The list's first section starts the style's `overlap` up into the band.
  - A strip of the band's fill covers the bars, so rows that scroll up go under the band's colour and never under the status bar uncovered.
- **The theme:** inside `CmsAppView`, host tabs get the site's theme (`cmsSiteTheme`). Elsewhere the built-in style draws in the system's colours. Give a screen outside one its theme with `.cmsSiteTheme(config)`: its header then also knows where the clock is, and on an open iPhone Duo stands beside it as the site's pages do.
- **`back:`** puts the app's own arrow (`cmsBackArrow`) in the band, beside the title where the style has it there (`barTitleLeading`) and over it at the largest text sizes, for a screen the system's bar doesn't lead back from: a step of signing in, say (from engine 0.10.45). **`page:`** is the colour round the cards of a screen that isn't a grouped list, such as a `ScrollView` of its own cards.
- **WAC Next's sign-in pages** use it.

## The band and the status bar (fixed 30 October 2026, after Peter's phone)

Peter, on WAC Next 202610301625: "The jobs mast head is not consistent and goes into the safe area and the account screen does not have a masthead."

- **The band takes the top bleed's inset** (`cmsBleed.underTop`), as a top-bleeding card does. Before, a page's band ignored it, and Jobs' title sat in the status bar.
- **Its text is the site's font** (`theme.font`), as cards use. A leading band has one title line. A centred band starts its text right under the bars, as WAC's record masthead does.
- **`pinKeep: 0` is kept on iPhone.** The decoder used to drop 0, so nothing ever cut what scrolls at the status bar. A page's masthead now carries `pinKeep: 0`, and WAC's Home header has it too.
- **One height on a `wac` band:** the status bar, then 24, one 32-point title line, 24, and the 24 cut-in, WAC's `SettingsMastheadView`. Jobs and Account measure the same: the title at about 107 points and the first card at about 155.
- **Screenshots** (iPhone 17 Pro Max, iOS 27, user 64) are in `docs/plans/cms-masthead-screens/`: `before-*` and `after-*` of the four tabs, a page-form, and scrolling.

## Over or under

`under` (on a masthead style, a page's masthead, a form's `mastheadScroll`, or `cmsSiteMasthead(scroll:cut:)`) cuts what scrolls at the cut-in line, as WAC's screens do. The rules and WAC's settings are in the web doc's "Over or under".
- **Pinned pages:** `frame.pinUnder` moves `CmsPinnedListClip`'s line to the cover line. `CmsBelowLine` keeps rounded top corners at the cards' inset.
- **Page-forms and host screens:** `CmsMastheadChrome` masks the list at the line in screen points (`safeTop + bandHeight - overlap`).
- **The line** (`CmsLappedList`) stays where it is for one card (`rounded`): the list scrolls beneath a fixed shape, with nothing worked out per frame. For a list of cards (`straight`) it comes down with the page to the band's own edge, over the first `overlap` points of a scroll, and then stays there too. What is pressed follows it, so a card hidden by the band can't be. wac's hub lists do the same since 30 November 2026: a sliver of whichever card was passing read as an empty one. Before iOS 18 the line stays at the cut-in.
- **`pinKeep` and `pinUnder`** both decode on the iPhone. `pinKeep: 0` is kept, and `pinUnder` takes `rounded` or `straight`.

## The viewer's switch

- **The `deviceSetting` block** is a menu `Picker` row, shown when the theme allows the choice.
- **`CmsFormPresentationSetting(cmsId:)`** is the same choice as one row for a host app's own settings screen. WAC Next's Account has it under "On this iPhone".
- **Where it's kept:** both write `UserDefaults` under the web's key, through `@AppStorage`.

## Tests and the check

- `swift test --filter CmsMastheadTests` runs the shared cases (styles, pages, presentation), checks that the page transform runs once and hides the title, and checks that a form's `presentation`, `masthead: false` and `subtitle` decode and encode.
- In WAC Next on an iOS 27.1 simulator (iPhone Duo), 30 October 2026: see the web doc's "Checked".
- In the Playground, on the same simulator:
  - The shop's Return a product slid in as a page under the gradient `metric` band.
  - Swiping back returned to the Forms page.
  - Expense claim opened as a sheet (the theme's default).
  - Book a stay opened as a page with "Which room?" in the band. The room list pushed, and Continue pushed "When are you staying?" (Step 2 of 3 · Dates).
  - Swiping back returned to step 1, and Back with changes asked before it discarded.

## Limits

- **The first card's position** counts a grouped list's own top margin as about 20 points.
- **Swiping back is off while a page-form has changes,** as a sheet's swipe is.
