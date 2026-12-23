# Dev and prod builds of a site's app

An app built on the SDK has two builds. The **dev build** has the developer tools: a card in the app's Settings opens them, and the first of them edits the site in the app that is running it. The **prod build** is what people get, and none of the tools are in it: not switched off, not there.

Peter, 23 December 2026: "We need the concept of a dev and runtime build (prod). Where the dev tools would be launched from a card in settings, but be absent from the prod build." It is the other half of "make the site editor part of the SDK so it can be integrated inside the third party app": Ripul's own [Sites](sites.md) edits a site on stand-in phones, and this edits it in the real app, with that app's sign-in, rows and native parts.

## The parts

| Part of the SDK | What it is | Who links it |
|---|---|---|
| `RipulAgent` | The renderer, `CmsAppView`, the agent | every app, both builds |
| `RipulSites` | The site builder, the phone preview and the list of blocks | Ripul's own app, where Sites is a feature; a customer's dev build, through the next |
| `RipulDevTools` | The Settings card, what it opens, the Ripul sign-in | a customer's dev build only |

They are parts and not a switch because a switch leaves the code and its names in the app. Swift Package products can't be linked in one configuration and not another, so the two builds are two **targets**.

## Setting an app up

1. **Two app targets**, the same but for two things. The plain name is the prod one, so a build nobody thought about has no tools. WAC Next's are `WACNext` and `WACNextDev` (one template for both in its `project.yml`).
2. **The dev target alone** links the `RipulDevTools` product and sets a flag, `DEV_TOOLS`.
3. **One line**, around the app's `CmsAppView`:
   ```swift
   #if DEV_TOOLS
   import RipulDevTools
   #endif

   CmsAppView(cmsId: siteID, clientConfig: config, visitorSiteKey: key)
       #if DEV_TOOLS
       .ripulDeveloperTools(cmsId: siteID)
       #endif
   ```
   Use the flag, not `#if canImport(RipulDevTools)`: a part another target built into the same folder can be imported whether it is linked or not.
4. **The check**, as the prod target's last build phase, so that a build with the tools in it fails wherever it is made:
   ```bash
   /usr/bin/python3 "$SRCROOT/…/ripul-ios-sdk/tools/check_prod_build.py" "$TARGET_BUILD_DIR/$WRAPPER_NAME"
   ```
   It takes an `.app` or an `.ipa` and looks in every program inside for the two parts' names, which Swift keeps in a stripped build too, and for the builder's list of blocks.

Give the two targets different product names. With one name, a prod build made in a folder a dev build has used can pick up what the other left there.

## The card

It goes at the foot of the site's page called `settings` (`settingsPage:` names another), in the look of that page's own cards. It is added as the app draws the page and is never saved to the site, so the same site serves both builds. While the site is being edited the card is away: the page is drawn as people will have it.

## The tools

- **Edit this app.** The sheet goes, and a bar stands over the app. [A tap brings up the words that were tapped](sites.md#a-tap-gives-the-words-that-were-tapped), with the settings of the thing they are in; a held finger moves its block. The app's tab bar and back button go on working. **Use the app** (the play button) puts the editor's hands in its pockets and everything works as it does for people; Edit takes it up again. Outline, Add, Undo, and under the dots Redo, Pages, New Page, Versions. The bar moves to the top with a flick, when it covers what is wanted.
- **Its colours.** Theme, in the bar's menu (•••): a tap says what colours a thing, and changes that alone or the colour everywhere ([the theme editor](sites-theme.md)). Edit takes up whichever of the two was in hand.
- **Carry on with a draft** someone, or this app, left.
- **Which build this is**, and its site.

Changes are saved as a draft by themselves, the same draft Sites has. **Publish** says what will change and puts it live, with an undo. Stopping with unpublished changes says they are kept, and the app goes back to the live site.

The first time, it asks for a Ripul sign-in: an account that may edit the site. It is not the app's sign-in and knows nothing of it. Ripul's own page takes it, in a web store of its own, and hands the tools a token when they ask.

## How it works

- `CmsSiteOverlay` (`RipulAgent`, `package` access) is the renderer's one opening: a function from the site the server gave to the site to draw. `CmsPageLoader` passes every copy of the site through it, and draws again when it changes, each page where it is. Nil in every app without the tools.
- `SiteAppEditing` (`RipulSites`) makes the draft that function's answer, so a new copy of the live site takes nothing from under somebody editing. Its `SiteWorkspace` is Sites' own, with the app as its one phone; `SitePhoneMarks` draws the outlines over the app's root and reads the taps; `SiteAppBar` is the bar, in a window (`SiteAppWindow`) that takes touches only where the bar and its sheets are.
- What was just published stands in for the app's older copy until the app has fetched the next (`DevTools.showCard(over:)`).
- The Home Screen widgets stay the live site's while a draft is on screen.

## What a prod build still has

`RipulAgent` itself holds older tools that an app turns on in code: the on-page designer behind `showsDeveloperTools`, the View Explorer, the console logs, the agent's chat. A prod build that doesn't turn them on shows none of them, but their code is in it, as it always was. Taking them out is a job of its own.

## Limits

- On Peter's iPhone Duo, taps on the page after the first do nothing yet (B168, `sites.md`).
- iPhone and iPad. On Mac Catalyst `ripulDeveloperTools` does nothing; use Sites in Ripul's Mac app.
- The app must open its site by a site key (`visitorSiteKey`).
- One site: the one named in `cmsId`. Pages an app takes from another (WAC Next's pay and rule editors) are shown and not edited.
- A block the site defines once and uses in several places is picked as a whole.
- Signing out of the app ends the editing. The draft is kept.

## Tests

- `CmsSiteOverlayTests`: a draft standing in for the live site through refreshes, and the live site coming back.
- `DevToolsCardTests`: where the card goes, in whose look, and that nothing else changes.
- `Tests/CmsAppViewHarness` (`DevToolsUITests`, on a borrowed simulator): the card, the sign-in, a block changed in the running app, a page with a pinned header, the app used in between, published and undoable, a draft left and carried on, and an app without the tools. Run it on an open iPhone Duo too, where a block's settings stand beside the page. It saves to memory and signs in to a page of its own: `ONLY=DevToolsUITests PLAYGROUND_SITE_KEY=… bash run.sh <udid>`.
- A built app: `python3 tools/check_prod_build.py <app>` on both builds. The dev one must be refused.

**In WAC Next itself** (23 December 2026, iPhone 13 mini simulator, made-up shifts, Peter's own Ripul sign-in): the card on Settings, the sign-in kept through an update of the app, a label changed on Settings and saved as a draft on Ripul's server, the one change listed under Publish, the draft discarded, and the live site the same to the byte. Blocks picked on Home and Records. The prod build for iPhone: none of the tools in it.
