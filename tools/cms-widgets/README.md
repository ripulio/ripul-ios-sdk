# cms-widgets

Writes the Swift an app's widget extension needs for its site's Home Screen widgets and Control Center buttons.

A CMS site declares its widgets as data ([cmsWidgets.md](../../../chrome-extension/docs/architecture/cmsWidgets.md)), and the app shows a changed layout with no new build. But Apple reads **which widgets there are, and each one's name, kind, sizes and Edit settings**, from the app's build. This tool writes that part, so nobody keeps it in step by hand.

```bash
swift run --package-path ripul-ios-sdk/tools/cms-widgets cms-widgets <site key> --origin <the app's origin> \
  --app-group group.com.example --out MyWidgets/CmsSiteWidgets.swift
```

| Option | What it is |
|---|---|
| `<site>` | The site key the app loads the site with (and its `--origin`), or a file holding the site |
| `--out` | The Swift file, in the extension's target only. Commit it: a build needs no network. A site with a Control Center button gets a second file beside it, `CmsSiteControls.swift` (step 4) |
| `--app-group` | The App Group in both the app's and the extension's entitlements |
| `--app-group-key` | In its place, the extension's Info.plist key that holds the group, when it differs between builds |
| `--style Light` | The app's `UIUserInterfaceStyle`, when it has only one: a widget follows its app |
| `--check` | Write nothing. Exit 1 when the site's widgets need a new build |

Then, once per app:

1. In the extension's bundle, beside anything else it has:

   ```swift
   @main struct MyWidgets: WidgetBundle {
       var body: some Widget { CmsSiteWidgets().body }
   }
   ```

   The extension links the SDK's `RipulWidgets`. A picture a layout names (`asset`) goes in the extension's own asset catalogue.
2. In the app, on the view that shows the site: `CmsAppView(…).cmsWidgets(appGroup: "group.com.example")`.
3. At sign-out: `await CmsWidgets.signedOut(appGroup: "group.com.example", siteId: "cms_…")`.
4. For a site with a Control Center button, put `CmsSiteControls.swift` in **both** the app's target and the extension's. iOS opens the app for a press and runs the action there, and only when the app has it too.

**An app that replaces another** keeps the widgets people already have if the extension's bundle identifier and each widget's `kind` stay the same. A setting's `replaces` names the old app's intent and parameter, so a placed widget keeps its choice too.

Tests: `swift test --package-path ripul-ios-sdk/tools/cms-widgets`.
