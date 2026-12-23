# The CMS phone preview, in the Mac app

A site's native iPhone screens inside Ripul's Mac app, on a phone whose model and size change at a click or a drag. No simulator, and no web view: it is `CmsAppView`, the view a site's own iPhone app is built on.

Peter, 22 December 2026: "be able to preview those native screens and not web screens … I need a rapid way to change the profile of the device without using simulators … render faithfully the iOS screens and then change their dimensions and see the impact".

**Where:** CMS Test Bed in the Mac app (admins). Choose a site or a page on the left and it opens in the phone on the right. Above the phone: the models, the size, Turn, light or dark, and Reload. The handle at the phone's bottom corner makes it any size.

Code: `Sources/RipulSites/PhonePreview/`, and `Sources/RipulAgent/PhonePreview/` for what the renderer itself asks: which phone it is being drawn on.

| File | What it is |
|---|---|
| `RipulPhone.swift` | The models (`RipulPhone.all`) and the phone being shown (`RipulPhoneSetup`: turned, dragged, size classes, scale to fit). On every platform, so it is tested on the Mac |
| `RipulPhoneWindow.swift` | The phone: a `UIWindow` of its own |
| `RipulPhoneCover.swift` | Hides the phone while something opens over it inside the app's own window, which it stands in front of |
| `RipulPhoneSystemParts.swift` | The private switches that make iOS draw its own pop-ups and tab bar in it (the wheels' one is `CmsMacWheels.swift`, with the renderer: a form in the app itself needs it too) |
| `RipulPhoneEnvironment.swift` | Which phone a view is on: a trait, and `ripulPhone` and `isInRipulPhonePreview` in SwiftUI. Whatever reads the device's size (`cmsViewportWidth`, the grid, the menus) reads the phone's |
| `RipulPhoneStage.swift` | Any SwiftUI content on a phone: places the window over its slot in the app, scales it to fit, and carries the resize handle |
| `CmsPhonePreview.swift`, `CmsPreviewTarget.swift` | The preview of a site, with its bar |

## Why the phone is a window

Popovers, sheets and the tab bar measure the window they are in, not the view that opened them. In a frame inside Ripul's window they get the Mac window's answers. So the phone is a window the phone's size, in the same scene, over the slot the stage keeps for it. It says its own `safeAreaInsets`, and its traits say compact width. Drawn smaller, it is scaled as a whole: everything in it still measures the phone's real points.

Its place on screen is given to it by the stage's layout. Nothing polls.

## iOS's own parts

A Mac Catalyst app is given the Mac's version of some things. iOS's code for each is still in UIKit, behind a question UIKit asks itself. `RipulPhoneSystemParts` answers it for a view in a phone, and leaves every other answer alone:

| Part | What a Mac app gets | The question |
|---|---|---|
| Popover | A Mac popover, outside the phone | `+[UIPopoverPresentationController _platformHostManagerForController:]` |
| Sheet, full-screen page | A Mac window | `-[UIPresentationController _canPresentInSeparateScene]` |
| Tab bar | A menu in the window's title bar | `-[UITabBarController _updateVisualStyleForTraitCollection:]` |
| Wheels | The app stops | `+[UIPickerView _setAllowsUnsupportedMacIdiomBehavior:]`, for the whole app |

Three more things follow from those:

- **Switches, buttons and pickers** are iOS's because the window's `userInterfaceIdiom` is `.pad`. (`.phone` overflows the stack in a SwiftUI form on macOS 26.6.) A site that forces light or dark overrides its children's traits with the Mac's idiom in them, which UIKit refuses with an exception, so the idiom is taken out of an override made inside a phone.
- **Popover margins** are set to a phone's 10 points a side; a Mac leaves 19.
- **The tab bar** sits 13 points higher than an iPhone's, because a Mac window's safe area is not a home indicator. Its layer is moved down by the difference (`RipulPhoneWindow.seat`). The room a page keeps clear at its foot is still those 13 points more than an iPhone's.

These are private methods, so the file is inside `#if DEBUG || RIPUL_DEVELOPER_BUILD`, as the Mac app's build is ([app-store-private-apis.md](../../ripul-native-app/docs/app-store-private-apis.md)). Each is looked up first. On a macOS without one, that part is the Mac's again, and the preview says which.

## Is it right?

`Tests/PhonePreview/run.sh` opens one button's popover from 35 places in four sizes, in the preview, and compares each with where an iPhone 17 (iOS 26.4) put it. On 22 December 2026, macOS 26.6: 140 of 140 the same to the point, arrow side included. The one left to the system's choice, a sheet, sits 10 points lower than on the phone. The tab bar was read off each model's own simulator: on the SE and the 17 it is in the same place to the point.

Run it after an update to macOS or Xcode. A part UIKit renamed also shows in the preview's bar.

## Adding a model

1. Borrow a simulator of it, and run `Tests/PhonePreview/run.sh model <udid>`. It prints the size, safe area, corner and tab bar, upright and turned.
2. Add it to `RipulPhone.all`, and to `RipulPhoneTests`.

The Duo is not there: closed, its tab bar is a strip down the side, which this macOS's UIKit does not have.

## What it does not do

- **Rows that come from an app's own code.** A site's page shows what its queries return. WAC Next's rows are handed to it by the app, so its pages are empty here.
- **Blocks only on another branch.** It draws with the renderer Ripul was built with.
- **Menus** are the Mac's. The phone's own open only for a real touch.
- **An iPhone's or iOS's own differences**: a photo of the font at another scale, ProMotion, a notch in the way of a video. It is iOS's code on a Mac's version of it.
