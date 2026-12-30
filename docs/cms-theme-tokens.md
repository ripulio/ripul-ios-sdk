# A site's own colours on iPhone

A CMS site writes each colour once and links everything else to it by name:
primitives, meanings and parts. The shape, the rules, the checks and how to move
a site onto it are in
[cmsThemeTokens.md](../../chrome-extension/docs/architecture/cmsThemeTokens.md).
This is what the iPhone does with it.

```
color.recordPending  →  warning  →  orange  →  #E67B19
```

## Where it is

| File | What |
|---|---|
| `RipulCmsCore/CmsThemeTokens.swift` | The links and the way through them (`meaning`, `follow`, `part`), a colour's name read (`CmsColourName`), the parts (`CmsThemePart`). Foundation only, so widgets have it too. |
| `RipulCmsCore/CmsPaletteRole.swift` | What a style, a layout node or an action names as a colour. |
| `CmsRender/CmsPortalTheme.swift` | The theme as drawn: the palette with its links followed, `ownRGBA` (the site's meanings), `partRGBA` (the parts it sets), `resolve` and `lookup`. |
| `CmsRender/CmsThemeParts.swift` | The parts where they are drawn: the tab bar's tint, a form's fields and buttons. |

`CmsPaletteRole` was an enum of the 13 roles. It is now a name: `.primary` and
the rest are as they were, `allCases` is still the 13, and
`CmsPaletteRole(rawValue: "color.recordPending")` is a colour too. So everything
that took a role (list, card and masthead styles, swipe actions, the feature
button, a menu's fills, layout nodes, a calendar's surface) takes a site's own
colour with no code of its own. A `switch` over it needs a `default`.

## Reading a colour

- `theme.resolve(_:)`: a page's colour setting, as before. A name the site
  doesn't have draws in the muted text colour, as on the web.
- `theme.lookup(_:)`: the same, but nil for a name it doesn't have. Use it where
  something else should be tried next: a chart's series and a rich list's row
  values take `recordPending` with or without `color.` before it, and a plain
  word like `orange` has to reach the next reading rather than turn grey.
- `theme.color(role:)`: what a style names.
- `theme.part(_:)`: nil unless the site gives that part a colour. The caller's own
  colour is the fallback, so a site that sets no parts looks as it did.

A list, card or masthead style that names a colour the site doesn't have keeps
the built-in one: those settings are dropped as the theme is decoded
(`withoutUnknownColours`).

**In an app's own colours** (`CmsThemeSource.host`, the CMS inside Ripul), a
meaning that goes through one of the 13 follows the app's: `recordPending` →
`warning` is the app's warning. One that links straight to a primitive stays the
site's.

## The parts

`tabBar.selected` tints the bar alone. The bar takes its tint from the `TabView`
and so would every page inside it, so the pages are given the site's primary
back (`CmsTabPageTint`).

`form.selected` tints a form's fields, not its toolbar: Save and Cancel have
parts of their own, and keep the site's primary without them.

## Lettering

A site's font is `typography.fontFamily`. Words a block draws take it from the
theme, never from SwiftUI's own styles:

- `theme.font(.footnote, weight:)` is a system text style in the site's font.
- `theme.words(.footnote, weight:)` is the same where the words were in the
  app's lettering (`.ripul(…)`): a site that names no font keeps that.
- `theme.font(exactly:weight:)` is for a size that already follows the person's
  text size.
- `.cmsSiteLettering(theme)` is for words that name no font: a toggle's label, a
  text field, a system row. Put it on a grouped form's rows, not on the form, or
  the system's headings grow to the size of the rows.

Ask for a weight with the font. `.fontWeight(.semibold)` on its own is lost on a
family like Avenir Next, where each weight is a face of its own.

An icon stays in the system font. So do a calendar marker's "+3", whose size is
worked out from the system font's width, and the words iOS draws itself (the tab
bar, a page's buttons at the top, menus and alerts).

## Widgets

The extension has neither the theme nor the network's site, only the look the
app leaves it. That look holds the 13 and the site's own by name
(`color.recordWorked`), in light and dark. A `.soft` or `.contrast` is worked out
in the extension.

The Live Activity takes the primary as a colour, so its link is followed first.

## Older apps

The app says `theme.tokens@1` in `X-Ripul-Cms-Capabilities`
(`CmsBlockRegistry.capabilities`). Any app that doesn't is sent the site with its
colours written out, so a site can move to its own colours without waiting for
everybody's app.

## Tests

`CmsThemeTokensTests` holds all of this to what the web gives, from
`cmsThemeTokens.cases.json`: names, links in light and dark, washes and inks,
parts, gradients, and styles and layout nodes that name a colour.

## Limits

- Colours only. Sizes, corners and shadows are still written in each style.
- The site's font reaches the calendar and its report, forms, lists, grids shown
  as a list, cards, totals, section headings, the elapsed timer, reports and the
  location trail. Other blocks, such as the rota builder, guest bookings, the
  file library and comments, still draw some words in the system font.
- `form.value` reaches typed text, chosen values shown in a row and date tiles.
  A menu picker's value is the system's to colour, and follows `form.selected`.
- `form.label`, `form.hint`, `form.smallPrint`, `form.line` and `form.error` each
  leave a form exactly as it was until the theme names them. A field's own
  `labelColor` stands over `form.label`. A plain system row (`Picker`, `Toggle`
  and `DatePicker` with a title) keeps the system's colour for its name.
- An action button's `color` takes one of the site's own names. An app from before
  29 December 2026 draws such a button in the main colour.
