# The SDK's modules

Until 26 December 2026 the chat, the CMS renderer, the live view and the shared controls were one module,
`RipulAgent`, of 847 files, and almost any edit in it compiled it, Sites and Ripul's whole app again. They are
separate modules now, so that a change compiles only what is built on what changed.

| Module (folder under `Sources`) | What is in it | Built on |
|---|---|---|
| `RipulUI` | Controls and helpers every part draws with: sheets, menus, alerts, glass, lists, the phone a preview is drawn on, performance probes | `RipulThemeKit`, `RipulCmsCore` |
| `RipulLiveStream` | The live view's wire, connections and video | `RipulCmsCore` |
| `RipulAgentCore` (`RipulAgent`) | The chat, its sessions, the bridge to the web app, Ripul's own screens | `RipulUI`, `RipulLiveStream` |
| `RipulRepoNavigator`, `RipulBuilds` | Repositories and files; an app's builds | `RipulAgentCore` |
| `RipulCmsUI` | The CMS renderer: a site's pages, blocks and forms | `RipulUI`, `RipulCmsCore`, `RipulCmsEngine` |
| `RipulCmsScreens` | Joins the chat and the renderer: the chat's CMS blocks, a site's agent in a page | `RipulAgentCore`, `RipulCmsUI` |
| `RipulSites`, `RipulDevTools` | The site builder; the developer tools | both sides |
| `RipulAgent` (`RipulAgentUmbrella`) | Nothing of its own: hands on all of the above but Sites and the developer tools | |

**An app outside this repository writes `import RipulAgent`** and has all of it, as before. Its tests reach
internals with `@testable import` of the module that has them (`RipulCmsUI`, `RipulAgentCore`…).

**Ripul's own app and the SDK never import `RipulAgent`.** They import the parts.

## Rules

`ripul-native-app/scripts/check_sdk_modules.py` holds the app and the SDK to these, in every build of the app.

1. **The chat and the renderer know nothing of each other.** Neither imports the other. What one shows of the other
   comes through a hook (below).
2. **The app never imports `RipulCmsUI`, `RipulCmsScreens` or `RipulSites`.** It links them. One import in one file is
   enough to have every change in the renderer compile the whole app again.
3. **Only a foundation is handed on** with `@_exported import`: the theme, the shared controls, the CMS's values.
4. **What one module of the SDK needs of another is `package`.** `public` is for apps. A function in a
   `public extension` is public already: writing `package` there takes it away from every app.
5. **A new module goes in `ripul-native-app/scripts/gate_paths.py`**, or no check looks in it. A check that names a
   folder which isn't there fails.

## Showing a CMS page from the chat or the app

Use `RipulCmsPage` (`Sources/RipulAgent/CmsPages/RipulCmsPage.swift`): a page of the `ripul-app` site, in the app's
theme, with the screen's own data. It takes what `CmsPageView` takes. `RipulCmsShell` is the app's tabs and
`RipulSitesPage` the Sites section, in the same way.

## Hooks

A module above fills in a `RipulHook`, and one beneath reads it. Each module that fills any has a *part*: an
Objective-C class whose name is in `RipulParts` (`RipulCmsUIPart`, `RipulCmsScreensPart`, `RipulBuildsPart`,
`RipulSitesPart`). The first hook read looks for the parts the app is built with and has each fill its own, so
there is nothing for an app to start or forget.

- `fillHooks()` only fills. Reading a hook in it would wait for itself.
- A hook with nothing in it is nil: an app built without that part. Draw something sensible.
- `RipulCmsHooks` and `RipulSitesHooks` are what the chat side reads, `CmsHostHooks` what the renderer reads, and
  `RipulUIHooks` what the shared controls read.

## What a change compiles

Measured with Xcode 27.1, file by file as our builds are, optimised or not:

- **Inside a function:** that file.
- **A new member of a type:** that file and the ones that use the type.
- **Anything new at the top level of a file,** a private helper included: every file of every module that loads the
  changed one, whichever of its files has the import.
- **The same in a file that has an `extension View`,** a private one included: the rest of its own module too. So put
  an extension of `View` in a small file of its own, and nothing else in that file.
- `internal`, `package`, `public`, `ENABLE_TESTABILITY` and `internal import` make no difference to any of this.

### Before and after the split

The same edits in Ripul's iPhone app, in one checkout on one Mac, optimised as a phone's build is (26 December 2026).
Files compiled, and how many of those were the app's own 421:

| Edit | Before | After |
|---|---|---|
| CMS: a private helper | 524 (app 421) | 123 (app 0) |
| CMS: a function on `View` | 1,363 (app 421) | 359 (app 0) |
| Sites: a private helper | 437 (app 416) | 23 (app 0) |
| Chat: a private helper | 583 (app 421) | 636 (app 420) |
| **A shared control: a private helper** | 575 (app 421) | **1,346** (app 407) |

- **A change at the top level of a `RipulUI` file costs more than it did**, since everything is built on it. 7% of the
  month's commits touched one, against 33% that touched only the CMS or Sites. Put something new there in a file of its
  own only when two modules need it; otherwise it belongs in the module that uses it.
- A chat change still compiles the whole app, which is built on the chat. Splitting the app is another piece of work.
- Times follow the files, and the Mac: the first edit took 2 min 44 s before, and 1:13, 2:05 and 2:25 after, the last
  on a busy Mac.
- To measure again: keep every build on one Mac (`RIPUL_BUILD_PLACE=never`). Trainyard otherwise sends some to another
  Mac with a build folder of its own, and the counts mean nothing.
