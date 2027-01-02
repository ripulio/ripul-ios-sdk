# A record's form, on iPhone

## Date choices from the selected record

Put a date input in its own section in a `cards` form. Set `dateChoicesFrom` to the name of a record value containing the choices. Bind that object in the row form's `values`. Only declare the date and record keys in the action inputs to keep presentation data out of the submission.

The object provides `min` and `max` as inclusive ISO dates, an `options` array with a `date` and `label` per option and an `otherLabel` for the inline calendar. It can also supply a `message`, a shorter `summary` shown while the calendar is open and a `notice` below the choices. The calendar starts with the current selection or the first option. Invalid options and duplicate dates are skipped. Check the range and record again when saving.

Use `startEmpty: true` on a required date to wait for an explicit selection. A single-screen `cards` form with `presentation: "sheet"` and `stepButtonPlacement: "inline"` puts Cancel and Save below the fields. A form that only offers Save after changes keeps its toolbar so Cancel is always reachable.

For mixed lists and calendar details, `unavailableMessageColumn` on a row form can explain why a read-only row has no form. A nonempty message on a row excluded by `onlyWhen` shows a notice when tapped. Editable rows still open their own forms.

## Staged iOS step options

In a pushed form, `stepButtonPlacement: "inline"` puts each step's action after the fields. It scrolls with the content. Other forms keep their bottom action. An underlined number can put a short hint below its field using `detail`.

Set `advanceOnChoice: true` on a step with a single required string input and a fixed list of distinct choices to move forward when an option is tapped. This also works when reselecting the current choice after Back. A later step's `showWhen` can skip that step. Choosing a value never submits a mutation. A final step or a step with other inputs retains the explicit button.

On a step with a predecessor, `previousSummary` displays a template filled from the current draft. `previousLabel` names the button that returns to the preceding visible step without saving. It also enables the summary. Set `disableUntilValid` to keep a step's button disabled until that step's required values and validation rules pass. By default tapping the button flags outstanding issues beside the fields.

An underlined field can show a `prefix` and `suffix` around the editable value. They stay out of the saved value. Use `suggestionStyle` of `list` for rows below the field or `menu` for presets next to a free-text or numeric field. On raised cards, a field that ends its card has that list on a card of its own under it (SDK 0.10.51). `suggestionsTitle` labels the list or provides the VoiceOver label for the menu.

### Native list editors

For a list saved as a whole, set `listEditor` to a name registered on the host view with `.cmsListField`. The supplied SwiftUI view receives a binding to that input's array of CMS objects and the site theme. It can hold a separate draft in a sheet and update the binding on confirmation. The enclosing form owns submission, validation and discard. An unavailable editor leaves the array untouched. Lists with `removedItems` continue to use the built-in editor.

A site can hold its editors itself, in its functions (`cmsListEditors(siteID:)`, `CmsListEditorLibrary.swift`). A list of pay rules (a collection) and a list of extra amounts are two examples.

- **A collection's `summary`** may answer `readOnly`, `deleteTitle`, `deleteLabel` and `deleteMessage`. Its `state` action answers `{ notice, canAdd, canEdit, canDelete }` for the whole list. On a site that sells, it may answer `needs: { entitlement, source }` too, where it is the person's plan that stops them: Add stays, with the editor's own mark (`unavailable: { label, symbol, image }` in the index) in its corner, and it and the rows open the paywall. `notice` is then for an app before SDK 0.10.51, and for one with nothing to sell.
- **An item's own form** is laid out as any form is. Its feedback shows where `{ "message": true }` stands (or `"error"` and `"note"`, each in its place), else above Save. An answer of `{ "error": "" }` keeps Save off without a word.
- **An amounts list** can also:
  - take its currency sign from an input (`symbolFrom`);
  - draw the form's own lines among its items (`linesFrom`: inputs or computed values that hold `{ name, detail, amount, start? }`). Everything with a time comes first, in order of time, then the person's own items, then the other lines;
  - give an option a `detail`, shown under each of its items;
  - answer `detail` with `{ detail, accent }`, where `accent` is the end of the detail that a tap changes.
- **Reading computed values:** `reading` and `linesFrom` may name computed values. While a function works one out, the last settled answer stands.

Site functions have 50 ms of the thread's own processor time, 4 MiB, and no `Date` or `Intl`. A text over 2,730 characters that holds any character past U+00FF is refused, so a function writes such characters as `\uXXXX`.

## Record form model

The iPhone half of `docs/plans/cms-record-form.md` (Peter, 29 October 2026: "Can you now look at the add/edit shift flows and port them across to CMS? Again lean away from specific WAC components"). One form adds and edits a record. It is described once on the mutation (`action.form`) and opened the same way from a button, a list row or a card. WAC's shift editor (`WACAddNewRecordVC`) is one configuration of it.

The shapes and the expression language are the web's, settled in the plan ("Settled while building (web)"): `chrome-extension/packages/shared-types/src/cmsActions.ts` and `cmsFormExpr.ts`. The iPhone follows them to the same rules.

| File | What it holds |
|---|---|
| `CmsRecordForm.swift` | The engine. It holds the layout (`CmsFormDef`: title, sections, rows, a section's summary, `computed`) and the row form (`CmsRowFormSpec`: `mutationSlug`, `values`, `deleteMutationSlug`, `load`). It also holds the expression language (`CmsFormExpr`, `CmsFormScope`), formats and templates (`CmsFormText`), and the live values (`CmsFormValues`). For list inputs it has `listItems`, `listWire`, and a draft filled from a row (`CmsActionForm.draft(_:values:)`). |
| `CmsRecordFormSheet.swift` | The sheet. A system `Form` holds the sections, the rows of tiles, a list's items and the summary. Save sits in the bar and Delete at the foot. The file also has the list item editor, the duration field, the choice picker with pictures, and the presenter for a row's or card's form (`CmsRecordFormPresenter`). |
| `CmsFormSteps.swift` | Steps, `showWhen`, waiting and creatable choices: the shared rules, held to `cmsFormSteps.cases.json`. |
| `CmsActionInputs.swift` | The inputs gain these fields: `look`, `multiline`, `fields`, `addLabel`, `removedItems`, `unit`, `hidden`, `fromComputed`, `picker`, `showWhen`, `choiceStyle` and `searchable`, plus `optionsQuery.imageColumn` and `image`. The draft gains a `list` case (its items and the removed ones). |
| `CmsDatePicker.swift` | How a date picker opens (`CmsDatePickerStyle`), the floating picker's content, the row a `floating` or `inline` field shows, and the inline picker. The record form and the action input sheet both use them. |

## The form

- **Title:** a template over the inputs and computed values (`{worked|duration}` gives "8h").
- **Sections:**
  - `items` are input names and `{ row: [...] }`, with an optional `heading`.
  - `collapsible` sections start closed and open from their heading.
  - On a single page with `style: "singleCard"` and `stepButtonPlacement: "inline"`, `revertOnCancel: true` disables Save until the draft changes. Cancel appears beside Save and restores the last saved values in place. Back still follows the form’s discard settings.
  - `submitWhenChanged: "off"` (SDK 0.10.29) keeps Cancel and Save on a single-screen form there from the start, dimmed and off until something changes. `true` leaves them out until then.
  - A section's `summary: { lines, total }` holds label, detail and amount lines, then the total. A line with `input` can be tapped to edit that input in a small sheet.
  - On iOS, a summary input with `look: "amountPrompt"` opens a decimal alert. Its label, description, placeholder and optional currency sign (`prefix`, or `prefixFrom` from SDK 0.10.31) supply the prompt, and what follows the last such sign in the line's `detail` is in the accent: it is what a tap changes. Save writes a nonnegative amount with two fractional digits to the draft. Cancel preserves the previous value. When the input's `showWhen` condition fails, the summary stays readable without an edit action. A choice can use `optionsQuery.fills` to reset the amount on selection. Use a separate input for the original value when the receiving action needs to validate it.
  - Inputs no section names follow in a last section. Inputs that `values` bound but no section names (the key) are sent but never shown. Without a layout, only `id` is kept back.
- **Tiles in a row:**
  - A timestamp shows its time big over a short date, and a tap opens its picker (see below). An empty one reads "Add".
  - A list shows "Add break" (its `addLabel`) and how many items it has; its items are listed under the row.
  - Other inputs show their control under the label.
- **Controls:** native throughout: text fields, `multiline` text, toggles and date pickers.
  - **Choices from a query:** a menu, or a pushed list with a picture beside each choice (`optionsQuery.imageColumn` with an image chain).
  - **Durations** (`unit: 'seconds' | 'minutes'` on an integer): edited as hours and minutes and sent in that unit.
- **List inputs** (`type: 'list'`, with `fields`):
  - "Add …" opens a small sheet of the item's visible fields; a hidden field takes its `defaultValue` (a break's `break_type`).
  - An item reads as its visible fields joined with " · ": a duration as "30 min", a true truth as its label.
  - A tap edits an item and a swipe removes it. Items keep their own keys (`id`).
  - With `removedItems: { flag }`, a removed item that came with the record is sent as `{ id, <flag>: true }`.
  - The list is sent as its JSON text, as a json input is. Filled from a row, it accepts an array or JSON text holding one.
- **Saving:**
  - Save is enabled once the form is valid, and confirms first when the mutation has a confirm message.
  - Until then it is dimmed and can still be pressed (SDK 0.10.12): each field that keeps it off says so under it, the first comes into view, and VoiceOver says it. It used to be off without a word, and somebody who had missed one line of an address couldn't tell which. A step's Next has always said so, unless the step sets `disableUntilValid`.
  - **A save the server refuses** says why on the form, and the form goes there, since Save is in the bar and the words may be a screen away (0.10.21). In sight already, nothing moves. VoiceOver says it.
  - A menu for a field that has to be answered offers "Choose" only until it is.
  - After a save the form closes, the mutation's `invalidateQueries` refresh, and its `successMessage` shows as the runtime's notice at the page's foot (`CmsRuntime.showNotice`, drawn by `CmsNoticeView`).
  - `fromComputed` puts a computed value into its input at save.
- **A run's `warning`:** when an endpoint mutation's follow-up call fails (`endpoint.then`), the run still succeeds and its `warning` shows beside the success message, in the warning colour, for 6 seconds rather than 3. The form still closes and the invalidations still run. `CmsRuntime.runMutation` raises it, so action buttons and cards show it too.
- **While a row's record loads** (`load`), the title stays blank with the fields' placeholders, rather than reading the default times.
- **A summary line's detail is hidden** while any of its slots fills blank (before a job is chosen, "1 h ×" doesn't show), as on the web. The amount is blank then too.
- **Closing with changes** asks "Discard your changes?", with Discard and Keep editing; the sheet can't be swiped away while it has changes.
- **Delete** (with `deleteMutationSlug`) runs after that mutation's confirm message ("Delete this?" by default), with the same values (the row's key). `deleteLabel` ("Archive") names the row and the alert's button, as on the web; without it they read "Delete". The mutation's `cancelLabel` ("Keep it") is the other button.
- **A refusal the host words** (`CmsApiOperationRunner.Refusal`) shows in an alert with those words, and the draft stays as it was.

## Raised cards

`style: "cards"` with `sectionStyle: "raised"` gives each section a shadowed card, its heading above it in grey (`headingPlacement: "inside"` puts it on the card, as small and as grey: a short form's cards, each asking one thing), and Cancel beside Save under the last one. In a sheet the headings are semibold, the cards' inset is 16 rather than 20, and the title takes the site's typeface.

- **A heading on its card** (SDK 0.10.29): a section with a `description` has its heading and those words on the card, and so does the first section under a page's header, since that card cuts into the header and there is no page over it for words to be on. It is 17 semibold in `form.heading`, as on any other form's card. In a form whose first section has its heading there, the others have theirs on their cards too (SDK 0.10.34). With `headingPlacement: "inside"` they are all small, in `form.raised.heading` (SDK 0.10.52; they were in `form.heading` as well, which made a short form of four headings).
- **Evenly apart** (SDK 0.10.42): answers over a line are 80 points from line to line, typed, chosen, a day or a link drawn as a field. Ticks that follow each other, and the choices of one question (`choiceStyle: "inline"` with lettering of its own in `form.raised.choice`), are 32 apart.
- **A dropdown over a line** says its input's `description` under the line, a template over the form's values (SDK 0.10.42; it was not shown).
- **Buttons on the card** (SDK 0.10.42): `stepButtonPlacement: "inCard"` puts Cancel and Save on the last of the cards, with a link that closes an account under them, as on a form that is one card. It is for a form of one card: several cards have them underneath (`inline`), and so does the website. An app before 0.10.42 has Save in the bar.
- **Its own lettering** (SDK 0.10.29): a theme's `form.raised.heading`, `form.raised.label`, `form.raised.value`, `form.raised.choice` and `form.raised.line` stand before the same parts without `raised` here ([theme tokens](../../chrome-extension/docs/architecture/cmsThemeTokens.md#parts)). So a site can have a field's name in colour beside a capsule on its entry form, and small and dark over the answer on a card. Choices written out are a line's room apart with a ring of 20 where the site letters them (`form.raised.choice` or `form.choice`), and bold and a step apart where it doesn't.
- **Numbered** with `badgeStyle: "ring"` (SDK 0.10.40): each card with a heading has its number in a ring at its side, from `numberStart` on, and its heading on the card. The number stays once the card is filled in, and VoiceOver says "Done". The first field of a raised card that has its heading's own name says it once, with its "?" (`helpAction`) beside the heading.
- **A form in steps** (`steps`, SDK 0.10.29) can be such cards too: each step is a page of them, with its choices that go on by themselves (`advanceOnChoice`) and what the step before said (`previousSummary`) on cards of their own, headings on their cards, and its button under the last. Its names and answers are lettered as on any other form (`form.label`, `form.value`), and only the line is `form.raised.line`. Without `sectionStyle: "raised"` a form in steps is the system's grouped list, as before.
- **A day over a line** (`look: "underline"` on a `date`, SDK 0.10.29): its name over it and an arrow at its end, as the other answers there.
- **Ticks** (`look: "checkbox"`) are lettered as the card's other choices (`form.raised.choice`); words beside a switch are a line of the form's own.
- **A schedule on a page of its own** (`choicePage`) is a field over its line there, as the others are, with the arrow at its end. What it says is its `summaries` for the first answer, with the others in their slots. Where a slot names an answer that isn't asked for now, the last choice made says it ("The last day of the month"; SDK 0.10.40).
- **Sections:** `dividers: true` draws a line between rows. `{ "link": { icon, title, detail, open: { page, query, params } } }` is a row that closes the form, unsaved, and opens a page; `params` becomes the selected row of `query`. `open: { "form": { "mutationSlug": "invoice_create", "values": { "job_id": "{job_id}", "start_date": "{first_day}" } } }` opens another form (SDK 0.10.42; an older app leaves the row out): its `values` are templates over this form's values, computed ones among them, and one slot alone is the value itself, a day as a day. A page of a form comes up over this one, which is as it was on the way back; a sheet makes way for a page. The row is there once the form has its record, and only for an action that is enabled. `open: { "copy": "{id}", "message": "User ID copied" }` copies words of the form. `detail` is a template over the form's values, and `look` says how it is drawn: `field` as one of the form's own (the title its name, over `detail`), for what is changed elsewhere or only copied, and `destructive` as words in red in the middle, under the form's Cancel and Save where those are on the page (SDK 0.10.42). With `run` in place of `open` (SDK 0.10.7) it runs a saved action on the record, such as an invoice for the entry that is open: `{ "link": { "title": "Create invoice for this entry", "icon": "doc.text", "run": "invoice_create", "inputs": { "job_id": "{job_id}", "start_date": "{starts_at|yyyy-MM-dd}" }, "needs": { "entitlement": "reports_export" }, "when": { "input": "state", "in": ["worked"] } } }`. `inputs` are templates over the form's values. It works from what is saved, so the row is gone while something on the form is not. The form closes once the action has run, and the action's own `after` opens what it made. `needs` opens the paywall for somebody without it, and `when` works on a link to a page too. It has the look of "＋ Add". Older apps leave the row out, and the website has no link rows.
- **A summary line's `when`** (`{ input, in?, filled? }`, an input or a computed value) shows the line only while it holds. Older builds show every line.
- **`start: "<list input>"`** opens that list's Add with the form. Closing it without an item closes the form, and adding one saves.
- **`delete: { label, title, message, confirmLabel }`** words the delete button and its question, with the form's values in their slots.

Inputs gain these, which older builds ignore:

- **`toggle: { input, label }`** is a second mode for a number: a small button that flips a boolean input and clears what was typed, such as "£/hr" beside a multiplier.
- **`prefixFrom`** names the input or computed value that holds a number's prefix.
- **A conditional case's `placeholder`, `prefix` and `suffix`** change with its choices.
- **`look: "track"`** on a segmented choice is a white segment on a grey track. It isn't drawn while one choice is left. `look: "system"` is the system's segmented control, in the site's typeface.
- **`look: "stepper"`** on an integer changes it one at a time, between `validation` and `minFrom`/`maxFrom`, whichever is tighter. A blank takes the least once that is known.
- **`dayRange: { from, until, legend? }`** on `choiceStyle: "dayOfMonthGrid"` shows the dates from one input's day to another's in place of 1 to 31, shaded up to the one chosen. The last is the day they lead to and can't be chosen. Choices that aren't a day are full-width buttons under the grid. The dates are the web's, held to `cmsDateSets.cases.json` (`grid`).

A length list (`listEditor` of durations) can ask about an item that has a length and no times, with `question: { field, text, onLabel, offLabel, when, limit, limitMessage }`. It asks as the list closes, once for each new item, and keeps the answer on the item. A yes that takes the total past `limit` minutes becomes a no, and `limitMessage` says so. Lengths are kept to the second.

## One card, and the buttons in it

A form with `style: "singleCard"` is one white card on the page (31 December 2026, measured beside wac's own app).

- **With `sectionStyle: "panels"`** a section that folds is a panel inside the card, with its name on a chip over the panel's edge. The rows keep their places whatever is in them: a job with a role under its name takes that line from the room round the row (`capsuleRow`), so the times under it don't move. A sum's lines stand closer than fields do (`panelGap`), and one with nothing to show takes no room.
- **Without panels** each field stands with what belongs to it (its name, its small print, the line under it), 24 points from the next. Rows with their answers opposite (`look: "valueRow"`) are a list, and stay as close as a list's. A job's capsule has a line under it, and a total by itself (`summary` with no lines) is a big figure in the site's primary.
- **Save** is under the card, 16 points in from its edge, unless `stepButtonPlacement` is `inCard`. `pinned` keeps it at the foot of the page, as wide as the cards. Its size is the site's control style's (`save`), and its fill `form.save`, which may run from one colour to another.
- **The small tile** (`look: "compact"` on a time, `CmsTimeTileFace`): its name, the time, the day under that, all in the answer's colour, with the arrows in a lane at its end. On glass or a colour as the site's theme says (`form.dateTile.surface`, [control styles](../../chrome-extension/docs/architecture/cmsControlStyles.md)).
- **A number with a unit** on a line of its own (`look: "underline"`, `suffix`) reads as one: `8 h`, and `£15.00` with a prefix. Its `detail` stands over it, under its name.

## How a date picker opens

This is plan item 9 (Peter: "the style of how [the date] pops the picker should be configurable, where one choice supports the floating style in WAC").

- **Where it's set:** `picker: 'sheet' | 'floating' | 'inline'` on a date or timestamp input, with `form.picker` as the form's default. The input's own setting wins. Unset or unknown means `sheet`, as the web's `actionPickerFor` does.
- **`sheet`** is the behaviour before this change, and it stays the default. A tile opens a sheet with the graphical calendar and the time. A field row is the system's own compact `DatePicker`.
- **`floating`** is the system's popover, anchored to the tile's or row's own bounds: below it, or above when there's no room below, and never covering it (the system's glass on iOS 26).
  - **Why UIKit:** inside a sheet on iPhone, SwiftUI's `.popover` with `.presentationCompactAdaptation(.popover)` fell back to a side placement over the tile and the sheet's bar (seen in WAC Next on iOS 27). So iOS presents it through UIKit (`cmsAnchoredPopover`, `CmsPopoverAnchor`): a `UIPopoverPresentationController` whose source is the tile, with arrows only up or down, and an adaptive style of `.none`. The content is refreshed while it is open, so the tile and title follow the wheels. Tapping outside closes it and keeps what was picked, as the system does. macOS keeps SwiftUI's `.popover`.
  - A timestamp shows a "Date" row with a `.compact` date pill (which opens the system's calendar), then the time as `.wheel`, then Done.
  - A date shows the `.graphical` calendar, then Done.
  - **Done** is plain words in the theme's accent, centred under a hairline, as WAC's and the system's popovers have it.
  - The tile or row shows `chevron.up.chevron.down` beside the value.
- **`inline`**: a tap opens the `.graphical` picker in place, with the time under it for a timestamp, and tapping again closes it. A tile's picker opens straight under its row, above a list's items. The open value is tinted.
- **Where it applies:** wherever an action input is edited. That's the record form's tiles and rows, a row's or card's form, and an action button's input sheet (`CmsActionInputSheet`, which reads only the input's own `picker`, since it has no form). In the input sheet, an optional date keeps its toggle; the row shows once it is on. A field's `after` still bounds the picker there.
- **`after`:** a floating or inline picker for an input that must come after another (`end` after `start`) offers nothing earlier than it, as on the web. Moving the start still moves the end with it, as Apple's Calendar does. `"carry": "needed"` in `after` (from SDK 0.10.15) leaves the end where it is, as in a time sheet, unless the start goes to another day or on past the end: then the length stays. It is worked out from where both stood as the picker opened, so the hours a wheel passes on its way change nothing (`CmsCarriedMoments`). An end that wasn't after its start is left to be put right.
- **Where iPhone differs from the web, on purpose:** on a tile, the web opens `inline` as floating, since a row of tiles has no room under one tile; a Form row has room, so the iPhone opens it under the row. The web's time columns step by 5 minutes; the iPhone's are the system's wheels, by the minute.
- **Limit:** the SDK's screen inspector can't see inside a popover (as with a full-screen cover), so a test presses Done by its position.

## Steps, conditions and choices

This is the iPhone half of `docs/plans/cms-add-job.md` (Peter, 30 October 2026: "components need to be generic and reusable and get to the WAC look and feel via design levers over config"). The rules are the web's (`packages/shared-types/src/cmsFormSteps.ts`, `cmsActions.ts`), ported to `CmsFormSteps.swift` and held to the same cases table (`cmsFormSteps.cases.json`, `CmsFormStepsTests`). The `body` cases are the worker's and aren't ported.

- **`form.steps`:** each step is a screen pushed in the record-form sheet's own navigation stack, so the system's back button and swipe go back, keeping what was entered.
  - **What closes the form is read apart from it** (`CmsDismissal`). SwiftUI draws whoever reads `dismiss` again as anything is pushed over it. Before iOS 26 a view that does, and opens the next page itself (`navigationDestination`), then goes round for good: until engine 0.10.4 a form with steps stopped answering at its first Next on iOS 18.3. `cmsDismisses(_:)` keeps the action for `dismiss()`; never put `@Environment(\.dismiss)` on a view or modifier that has a `navigationDestination`.
  - A step shows its progress, its `title` as the progress line, its `question` big and its `description`, then its sections.
  - **`form.progress`:** `bar` (the default) is a `ProgressView`; `count` reads "Step 2 of 4"; `none` shows nothing.
  - **The button** sits at the foot. It reads the step's `nextLabel` ("Continue"), and on the last step `form.submitLabel` ("Save"), which runs the mutation.
  - **Next** checks only that step's inputs, by the shared rules. What's wanting says why beside it ("Job name is required.") until it's put right.
  - **Which steps show,** and which inputs each asks, come from `CmsFormSteps.visible`. A step whose `showWhen` fails is skipped, and inputs no step names join the last step shown. Cancel sits on the first step only; Delete, for a row form, sits there too.
  - **Without steps,** the form is unchanged.
- **`showWhen` on an input:** `{ input, in?, filled? }`. An input that isn't shown isn't drawn, isn't required and isn't sent (`CmsActionForm.validate` leaves it out). The chain follows `CmsFormSteps.hidden`. Comparison is as text: a number listed in `in` is its text, and a toggle is "true" or "false".
- **`choiceStyle`:**
  - **`menu`:** the system's pop-up menu. It's the default without pictures.
  - **`list`:** a pushed list of the system's rows with a checkmark. It's the default with pictures, a search field or an add row; a `menu` that is searchable or creatable is drawn as a list.
    - An optional input's list begins with its empty choice once something is chosen, so it can be taken back.
    - The screen (`CmsChoiceListScreen`) holds no closure. With one, its value looked new each time the form was drawn, and on iOS 18.3 that drew the form again: the app stopped at the tap (25 December 2026, `ChoiceChecks`).
  - **`inline`:** the system's inline picker, rows in place with a checkmark. An optional input's first row is its empty choice: its `optionsQuery.emptyChoice` with the filled line, else "None". This lets a choice be taken back, as the web's inline list does (`CmsActionForm.emptyChoice`, held to the `emptyChoice` cases).
- **`searchable: true`:** the list gets the system's search field (`.searchable`), matching labels and descriptions.
- **Descriptions** show under a choice's label: static `options.choices[].description`, or `optionsQuery.descriptionColumn`.
- **`optionsQuery.params`:** templates over the form's values. The list runs its query with them (its own run, not the page's shared one). Until each has a value it reads "Choose <label> first". Changing an input a list's params name clears that list's choice, and anything that depends on it in turn.
- **`optionsQuery.create`:**
  - In a pushed list, a searched text that matches no choice shows a row labelled `create.label` (`Add "<text>"`).
  - Tapping it runs `create.mutationSlug` with the list's params and the text as `create.input`. Then it reads the run's `result` at `valuePath` (and `labelPath`), chooses that, refreshes the options and closes the list.
  - A failure shows its message and keeps the list open.
  - On a `dropdown`, `create.ask` ("Add a school") is a row at the menu's foot instead. It asks for the name in an alert with that title; a refusal brings the alert back with the reason and what was typed. A dropdown that can grow and has no `ask` is drawn as a list, as in an app older than 0.10.9.
  - `CmsClient.runSavedMutationResult` now hands back the run's `result`, through `CmsRuntime.runMutationResult`.
- **`image` on a text input:** `{ chain, shape }`, the chain choice pictures use, read from a row of `{ value: <typed text>, <input name>: <typed text> }`. A picture shows beside the field about half a second after typing stops, through the site's image sources. Nothing shows when none matches.
- **Sidebar parts with `form`:** a choice list's `rowAction`, an `addRow`, a section's `headerAction` or a calendar's header button can carry `form`, the row form shape `openRowForm` uses. A tap opens that record form, filled from the choice's row (`values`, `load`, `deleteMutationSlug` as usual). An add row or a header button has no row, so its form opens empty.

- **Checked on a simulator** (iPhone 17 Pro, iOS 26.4, 30 October 2026). This was `CmsAppView` against a local stand-in carrying an add-job form shaped like wac-app's planned one: four steps, a searchable creatable industry, job titles on `params: { industry_id }`, an inline job type, frequencies with descriptions, payday fields on `showWhen`, the rate, and a Jobs choice list whose row action has `form` (`edit_job`). In light and dark:
  - **Step 1:** it read "Step 1 of 3" with the bar, "Job details" and the question. Job title read "Choose Industry first". Continue with nothing filled flagged all four fields ("Job name is required." and so on).
  - **The typed picture:** typing "KFC" showed its logo beside the field.
  - **Creating choices:** searching Industry for "boat repair" offered `Add "boat repair"`. Tapping it sent `create_industry { name }`, chose "Boat Repair" from the result's `labelPath` and closed the list. Job title then opened, and "Deckhand" offered `Use "Deckhand" as a new title`, which sent `create_job_title { industry_id: 602, name }`.
  - **Steps 2 and 3:** step 2 was pushed with the system's back button, the frequencies with their descriptions. Choosing Weekly made it "Step 3 of 4", whose payday step showed only the weekday. Next refused it blank.
  - **The last step:** step 4's button read "Add job". It sent name, industry, title, job type, frequency 4, `weekday` Friday and `hourly_pay` 11.5, and left out `pay_date` and `day_of_month`. "Job added" showed, and KFC joined the list.
  - **The row action and add row:** Costa's pencil (`rowAction.form`) opened `edit_job` filled from its row with Delete, and saving sent `id` 9. The add row opened the steps form.
- **Limits:**
  - An `inline` choice shows its label as the picker's first row, as the system's inline picker does. Under a section heading that already asks the question, `look: "plain"` leaves it out (VoiceOver still reads it).
  - The `menu` style's items can't be reached by the SDK's screen inspector; tests tap them by position.

## A dropdown with pictures

`choiceStyle: "dropdown"`, or the theme's `inputs.choiceStyle`: `CmsDropdownChoice` in `CmsRecordFormSheet.swift`. It is used in a record form and in the plain input sheet (`CmsActionInputSheet`, for a mutation with no `form`, such as WAC in).

- **The trigger:** a regular Liquid Glass capsule (`CmsGlassCapsule`; the thin material before iOS 26) inside the form's own card, as WAC's sits in its card. It shows the chosen option's picture (a 34-point tile), label and subtitle, with the system's up-and-down chevron.
- **The list is the system's own `Menu`.** On iOS 26 it is Liquid Glass and morphs out of the trigger.
  - Each option is a `Toggle`, so the chosen one has the system's tick.
  - The toggle's label is a `Text` for the title, a second `Text` for the subtitle (`descriptionColumn`) and the picture's `Image`.
  - A `Picker` was tried first. Its rows dropped the second line, and so did a `Label` whose title held two texts.
- **Pictures:**
  - A menu can't load images while it's open. So every option's picture is resolved through the page's image cache (`CmsMarkerImageCache`, the chain the calendar markers and list rows use) when the options arrive.
  - Each is drawn into a rounded tile on white, `alwaysOriginal` so the menu keeps its colours: what WAC's `JobMenuFactory.avatarImage` does.
  - An option with no picture, or one that fails, is drawn as the same tile with its initials on its palette colour (`initialsTile`), so the rows line up. The rule is the web's, held to the `choiceTile` cases.
- **Why not a custom popover like WAC's `GlassMorphMenu`?** The system menu already does what WAC's did with the native menu: glass, the morph, the picture, the subtitle and the tick. A custom one would only add control of the direction, which is WAC's reason in commit `6441c0b7e`. Native-first wins.
- **The app draws the list itself where the system's menu can't** (`usesGroupedPopover`): the choices are in groups, each has a figure at its end (`trailingColumn`), or the list may open by itself (`autoOpen`), which the system's opens for a touch alone. From iOS 26 one with pictures is the app's too, so that the same jobs look the same wherever one is chosen: the system's menu is in its own typeface.
  - **From iOS 26 it is one sheet of glass over the field** (`CmsChoiceSheet`, 1 January 2027), as the system's own menus are and as wac's job list is: it grows out of the field, covers it, and goes back into it, with the page a little dimmed. Its leading edge and its middle are the field's, moved by as much as keeps it 8 points inside the clock, the home indicator and the sides (`CmsChoiceSheetPlace`). It is as tall as its rows, and scrolls where they don't fit. It is as wide as its field, or up to 400 where a choice has a group or a figure.
  - A figure stands on the line that says what it is a figure of: a role's pay beside the role.
  - It is drawn in a clear full-screen cover, which comes and goes without the system's slide. On a phone in Sites it is drawn on that phone.
  - **Before iOS 26, and in a Mac's window,** the same rows are in a pop-over under the field.

## A setting among the fields, and what a form starts with (SDK 0.10.47)

- **`{ "setting": { … } }`** (`CmsFormDef.Item.setting`) draws `CmsDeviceSettingBlockView` in the section, its `itemId` filled from the form. `cmsSettingOnForm` in the environment tells `cmsSettingCard` that the card, and the room inside it, are the form's.
- **The choice a form opens by itself (`autoOpen`) isn't an edit.** `choiceBinding` sets it as a default (`setDefault`), in the draft and the baseline alike, while nothing else has been changed: the first time from nothing (`startedWith`), and again if it is chosen anew. So Back with only the job chosen asks nothing, as in wac's own app. Once something else is entered, changing it counts like anything else.
- **`image.fit: "contain"`** on a choice's pictures: `CmsDropdownChoice.tile(_:whole:)` draws the whole picture at 20/26 of its tile.

## A layout among the fields

`{ layout: <node> }` in a section's `items` (`CmsFormDef.Item.layout`, 1 January 2027) is drawn by `CmsPrimitiveTree` from `CmsFormValues.row`: each input and computed value by its name, and after a point the columns of what is chosen in one, its `label` among them. It takes no touches. One whose own `when` doesn't hold is no entry at all (`CmsPrimitiveTree.hasSomething`), so a card with nothing else on it isn't drawn. The rules and an example are in [cmsRecordForm.md](../../chrome-extension/docs/architecture/cmsRecordForm.md#a-layout-among-the-fields).

## Icon and colour grids

`choiceStyle: "iconGrid"` and `"colorGrid"` (the web's names) show every choice at once, eight to a line: an icon grid each option's `icon`, a colour grid its `color` as a swatch. The chosen one has the accent. On raised cards:

- **`labelColor`** gives an input's label a palette role in place of plain ink.
- **`tile: { icon, color }`** on a text input draws a tile beside it from what two other choices hold now, so a name shows with the icon and colour picked for it.

## Copies of a form, kept by name

`form.presets` lets a person keep what is on a form and start the next one from it (`CmsFormPresets.swift`, and on Android `CmsFormPresets.kt`, held to the same cases). The site supplies all of it: one query, and one mutation with a form of its own.

A list of hours has the same picker without its day, beside "Add another", or beside the heading where the hours are all of a numbered card (SDK 0.10.29) (`timeRanges.saved`, `CmsTimeRanges.row(from:)` and `adding(_:to:)`): a copy fills the last row while it is empty, else adds one. A `timestamp` with `timeOnly` shows and asks for its time alone, everywhere a date can be picked (`CmsTimeOnly.swift`).

**A list of hours saved a day at a time** (`timeRanges.batch`, `CmsRangeBatch`) says what became of each. One that got no answer is looked for on the next tap (`reconcile`), never sent again on that tap. If it isn't there, the form says "1 wasn’t saved. Save again to add it." (SDK 0.10.6; before, it said the service had declined it).

**A review of one record** (`review` with no `queueColumn`) may have `load`, so it opens on the server's own copy of the record (SDK 0.10.6).

**A review whose records are only read** (`review.editable: false`, from SDK 0.10.47): nothing on the form can be changed, as with `readOnly.open`, and Save is its yes: it is there from the start, whatever `submitWhenChanged` says, and saves the record as it came. The other action is asked about and run as in any review.

**A form whose record comes from the site's library** (`source`, an edit session) says its mutation's `successMessage` once it is saved, as any other form does (SDK 0.10.31), and it can be one of a queue's: each record is read as it comes up (`review.queueColumn` with `variants`).

**The app shows what a block on one of its pages opens** (from SDK 0.10.31): a form in a sheet, and a review. A block low on a page is unloaded once it is out of sight, and as the keyboard comes up over a form, the page under it is that much shorter, so a sheet of the block's own closed as somebody began to type. Something opened from inside a sheet, a cover or a pop-over still shows its own: the app can't while one is up (`cmsOverPage`, set by `cmsSheet`, `cmsCover` and `cmsPopover`).

**A form's questions are asked at its root** (`activeAlert`), one alert for all of them. An alert takes the nearest tint where it is attached, and inside the form that is the fields' own (`cmsFormFields`, `form.selected`): a question attached beside its button has answers in that colour.

| Key | What it is |
|---|---|
| `querySlug`, `params` | The copies: `id`, `name`, `icon`, `color`, and a column for each input a copy fills in, named and shaped as that input's. `params` are templates over the form, as a choice list's. |
| `beside`, `label` | The input the picker stands beside, and its words until one is picked. Without `beside` a form only keeps copies. |
| `description` | The line under each name, a template over the row. |
| `day`, `dayLabel` | The time a copy puts on the chosen day, at its own hour. Every other time, those inside lists too, keeps its distance from it, so a copy is as long as it was on the night the clocks change. |
| `fills` | The inputs a copy fills in. One it says nothing of is emptied. A choice is made as a person would make it, only while it is still on offer, and stays as it is when the copy names none. |
| `privateFills` | Those of them the host gives itself, through its `readPrivate`, so they are in no column. |
| `save` | `{ mutationSlug, label, icon, showWhen }`: the row that keeps a copy. It opens that mutation's own form over this one, given the values it has inputs for. `showWhen` can read a computed value. |

A picked copy is the form's until one of the values it gave changes. While it is, the row that keeps a copy is away. A page that finishes a record (a review) offers no copies. A copy that doesn't fit the form any more says so and fills nothing in.

**Tick boxes that end such a form stand with that row** (SDK 0.10.51): on a form of panels (`sectionStyle: "panels"`) with `save`, a last section with no heading and nothing but `look: "checkbox"` inputs is drawn under the form's line, above "keep a copy", small and in the accent colour as it is. Each is about the whole form, such as "Auto-approve this shift". Anything else in that section, or a heading, and it stays where it is (`CmsFormDef.endingBoxes`).

## A free time, and paying before it is saved

From SDK 0.10.21. Both are the site's configuration, and the server keeps the rules: `chrome-extension/docs/architecture/cmsTimes.md` and `cmsPayments.md`.

- **`choiceStyle: "times"`** on a choice fed by a query of free times (`CmsTimesChoice.swift`): a week of days, and under it the day's times by morning, afternoon and evening. The rules are `CmsTimes.swift`, held to `cmsTimesChoice.cases.json` with the website's.
  - It opens on the first day with anything free, and asks for a fortnight at a time. What is free is asked for again each time the form opens, and after a save the server refused.
  - A time somebody else took, while the form was open or since it was left to finish later, is taken back with "That time has gone. Choose another.", and the form goes to it. The record's own stays.
  - At the largest text the seven days are swiped through and the times stand two to a line. VoiceOver reads a day in full and a time with whose it is.
- **`action.payment`** (`CmsPayments.swift`): the button says "Continue to payment" where the form gives it no words. The server answers the run with what is due, and `CmsPaymentStep`, on `CmsAppView`, puts it in front of whatever asked: a form's own sheet, an alert just closing, a card. **Pay** opens Stripe's page in Safari inside the app, with Apple Pay; the page closes by itself once the money is in, and the action goes on as after any save.
  - No card details pass through the app, and it links nothing of Stripe's.
  - Closing it before paying charges nothing, saves nothing and leaves the form as it was.
  - A site that takes no real payments has "Pretend to pay £12.50" in its place.
  - On a phone in Sites it opens on that phone. A host that draws a page without `CmsAppView` has nowhere to show it, and the server says the app has to be updated.
- **Checks**: `CmsTimesTests`, and `VisitChecks` in `Tests/CmsAppViewHarness` (`ONLY="VisitChecks"`), a made-up museum that books and pays with no server.

## Photos and files

`attachments` on a compact, multiline text input puts a paperclip beside it and the record's files under it (`CmsFormAttachments.swift`): `{ querySlug, params, add, remove, title, removeMessage }`. On a `file` or `image` input (SDK 0.10.50) the files are the field instead: a tile for each and a plus after them, under its label. Nothing is sent for the input itself. Where a param is filled only by what the save answers (`{ "kept": "{ok}" }`), they wait on the form and go up once it is saved, and leaving with one waiting asks first.

- **The query** gives `id`, `name` with its extension, the `url` a file opens from and a small `thumb`. An address may be a signed one that lasts minutes: the form asks for the list as it opens and, from 0.10.7, again when a file's address has run out as it is tapped. One with `fixed: true` is the record's own (a map the service drew of it): it opens like the others and can't be removed. Engines before 0.10.1 offer to remove it.
- **`add`** is sent `params` and `file`; **`remove`** is sent `params` and `file_id`. They can be one mutation.
  Every param is sent, one that is only there to be waited for among them, so both have to take each of them: an operation that lists its inputs refuses one it doesn't know.
- **`file` is a name, not the file.** Declare it `private` in the operation and put it in the body with `localFields`: no function sees it. The host's transport calls `CmsUploads.form(body)`, which gives a form with the file in it, or nil for any other body.
- **A record that isn't saved yet** can't fill in `params`, so its files wait on the phone. They follow once it is saved, named by what saving answered. If one fails, a note says so and the record stays saved.
- **The camera** is offered where there is one and the app has an `NSCameraUsageDescription`. A picture goes as its pixels alone, as a JPEG of at most 4096 points a side: nothing of where or when it was taken goes with it. The most a file can be is 20 MB.
- **The website** has them too, from 31 December 2026 (`AttachmentsField.tsx`, `waitingFiles.ts`), with the same rules and words, and with any look. A file may be 10 MB there. A picture opens over the form, and anything else in the browser.
- **Android** has them too, from 30 December 2026 (`CmsAttachmentField.kt`, `CmsUploads.kt`), with the same rules and words. Its transport calls `CmsUploads.requestBody(body)`. A file opens in whichever app on the phone shows its kind.

## A photo, a file or a signature as an answer

`type: "image"` and `type: "file"`, and `look: "signature"` on an image (28 December 2026; the web's words are in `chrome-extension/docs/architecture/cmsRecordForm.md`, "A photo, a file, a signature, a scan"). These are answers of their own, saved in a column, where `attachments` above keeps files beside a record.

- **The value** is the website's, as text: `{ "name", "mimeType", "size", "dataUrl" }`. `CmsFileAnswer.swift` reads one back, says which files are refused and what a picture is sent as, held to the web's `cmsFileAnswer.cases.json`.
- **The draft holds that text whole** (`Draft.preserved`), a megabyte for a photo. It is made and read off the main thread, and nothing between passes through it: `validateValues` hands it on, and what the form shows of it (a name, a size, a small picture) is read in a task (`CmsShownFile`). Keep it so: trimming or measuring it as a form is drawn shows in every key typed.
- **A photo or a file** (`CmsFileField.swift`): a button that asks for the camera, the library or Files, and what was chosen with Replace and Remove. `capture` goes straight to the camera, `user` to the one in front; where there is none, it asks. The camera is offered only where there is one and the app has an `NSCameraUsageDescription`. `accept` decides what Files shows and is checked again after.
- **A picture is its pixels alone.** It is drawn again, at most `maxDimension` across (1600), so nothing of where or when it was taken goes with it. A small PNG stays a PNG; a GIF and an SVG go as they are.
- **A signature** (`CmsSignature.swift`): a line to sign on, and a sheet with PencilKit, Clear, Cancel and Done. Dark ink on white in light and dark alike, cut to the ink, 1200 pixels across at most (`cmsSignature.cases.json`). The sheet can't be pulled down: a stroke downwards is part of a name. VoiceOver hands the finger straight to the pad.
- **Kept in a file store** (`store`): nothing for the app to do. It sends the file as always and the server keeps it, so an app built before `store` works too. What comes back says which file it is; `CmsPictureAddress` (`RipulCmsCore`) makes that `cms-file://<store>/<file>`, and `CmsMarkerImageCache` reads it as the person signed in, wherever a picture is drawn: a layout's `image`, a card, a list row, a record, a grid's image, an image chain. A photo with its bytes in the row is drawn there too, taken out of its text without reading the whole of it as JSON, and decoded off the main thread when it is 64 KB or more.
- **In a row** of a form these keep their own face, not a tile's. An item of a list input can have them too.
- **An app built before this** says the input needs a newer app and keeps what the record had. `check_site` can't know the apps in use, so don't make one `required` until the site's own app has it.
- **To look at them:** `ONLY="FormChecks" bash Tests/CmsAppViewHarness/run.sh <udid>` draws a made-up site with no sign-in (`Forms.json`). A simulator has no camera; its library has photos.

## A scan, a rating and a place

28 December 2026; the words are the web's (`cmsRecordForm.md`, the same section).

- **A scan** (`CmsScan.swift`, `CmsCodeScanner.swift`): `scan` on a text or one choice puts a button beside it. Apple's own scanner reads the code (`DataScannerViewController`, or the camera's reader on an iPad too old for it), or a photo of one does (Vision). In the Mac app only the photo does: Apple's scanner isn't there, and doesn't compile for it. Every Vision reader is tried, newest first: only the first runs in a simulator, which has no camera to scan with, so a photo of a code is how to try it there. On a choice the code picks the row, and one no row holds says so. `cmsScan.cases.json`.
- **A rating** (`CmsRatingField.swift`): stars, hearts or numbers. VoiceOver reads it as one adjustable control. `cmsRating.cases.json`.
- **A place** (`CmsPlaceField.swift`): the system's own suggestions as an address is typed, "Use where I am" where the app has an `NSLocationWhenInUseUsageDescription`, and a distance round it with `showRadius`. `cmsPlaceAnswer.cases.json`.

## Computed values

`form.computed: { name: expression }`. They're worked out from the inputs, from a chosen option's row (`job_id.rate`) and from each other in any order (a loop is blank). The grammar is the web's:

- **Basics:** numbers, names, `+ - * /` (and `× ÷ −`), and parentheses.
- **`minutes(a, b)`:** between two moments, rounded to the minute.
- **`sum(list.field)`:** a field totalled over a list's items.
- **`sum(list, expr)`:** the expression worked out per item and totalled. Inside it a name is the item's field first, then the form's names, so unpaid break time is `sum(breaks, total_break_time * (1 - is_paid_break))`.
- **Others:** `count(list)`, `round(x[, digits])`, `min`, `max`, and `coalesce(a, b, …)`, which gives the first argument that isn't blank.
- **Blanks:** a blank operand or a division by zero makes the result blank. `true` and `false` count as 1 and 0.
- **Slots and formats:** `{name}` and `{name|format}`. The format is a column format (`0.00`, `"£"0.00`) or `duration` (minutes as "8h", "7h 30m", "0m"). An unformatted number shows at most 2 decimal places.
- **`uuid()` and `timezone()`:** a new random id and the viewer's IANA zone, both text, for `fromComputed`.
- **Text and conditions** (for WAC's leave entries, `docs/plans/cms-sick-holiday.md`): text in quotes (`'unpaid'`), comparisons `== != < <= > >=` (1 or 0; numbers as numbers, else as text; a blank side equals only a blank) and `if(c, a, b)`. A value is a `CmsFormValue`: a number, text or blank. `fromComputed` sends a text value as text: `if(count(paid_days) == 0, 'unpaid', payment_type)`. Held equal to the web's by `cmsFormExpr.cases.json` (`CmsSickHolidayPiecesTests`).

## A time of day

`type: "time"` (`HH:mm`) is the `.time` control: its draft is a moment on today's date, sent as `HH:mm` in the viewer's zone. A tile shows the time big; `floating` opens the system's time wheels alone in the popover, `inline` the wheels under the row, `sheet` the system's compact picker. `after` between two times orders them by minutes since midnight, and moving the start moves the end with it, as for timestamps. `minutes(a, b)` reads the two moments.

## A set of days

`type: "dates"` with `range: { from, to }` (two date inputs), `defaultSelection` (`all` or `none`) and `itemField`:

- **Drawn as** the system's `MultiDatePicker`, bounded to the range's days, with "2 of 3" beside the label. With no `range` it's unbounded (any day), with "3 days" beside the label. A new range makes a new picker (`.id` from the range), since the picker keeps the binding and bounds it was made with. Until both ends are set it reads "Choose the dates first." Off iOS (the macOS build of the SDK) it's a toggle per day.
- **Changing an end of the range** starts the set again: all the new range's days, or none.
- **The draft** holds the days joined with commas. The form sends plain days (`yyyy-MM-dd`); the worker turns each into `{ <itemField>: day }` when it fills an endpoint body. Filled from a row, a set reads days, timestamps or records holding the day at `itemField` (Rails' `track_hour_paid_days`).
- **`count(paid_days)`** counts the days, and `showWhen: { filled: true }` holds while one is chosen.
- **Rules:** `CmsDateSets.swift`, the web's `cmsDateSets.ts`, held equal by `cmsDateSets.cases.json`.

## Opening it

- **An action button** whose mutation has a `form` always opens it, empty apart from defaults. The inputs the button supplies are left out. A floating button's menu `primary` (WAC's "Add an entry") does the same.
- **A grid's rows:** `openRowForm: { mutationSlug, values: { input: '{column}' }, deleteMutationSlug?, load? }` makes a tap on a row of the phone list open the form filled from that row. A template that is one slot keeps the column's own value (a list's array, a number).
- **A row form by the row:** `openRowForm.variants: [{ when: { column, equals | in | empty }, mutationSlug, values, load?, deleteMutationSlug?, deleteLabel? }]`. The first whose `when` holds for the tapped row opens instead of the default (`CmsRowFormSpec.form(for:)`, applied when `CmsRecordFormRequest` is made). WAC's Records list opens a holiday's or a sick day's own form.
- **A card:** `open: { form: { … } }`, the same spec, filled from the card's row.
- **`load: { querySlug, params }`:** opening runs that query for the row (its params filled from the row) and fills the form from its first row. That's for an endpoint read of one record whose nested items aren't in the list. While it loads, the row's values show as placeholders. A failure says so and offers Try again.

## Finishing it later

`form.finishLater` (`true`, or `{ days }`) lets somebody leave a form and carry on another time. What it means, what is never kept and the server's side are the website's too: [cmsKeptForms.md](../../chrome-extension/docs/architecture/cmsKeptForms.md). On iPhone:

- **As they type** the values are kept on the phone 0.3 s after the last change, and as the app goes to the background (`CmsKeptFormHold`). Each form is a file of its own in Application Support, under a folder for that site and person (`CmsKeptFormStore`): protected while the phone is locked, left out of backups, read and written off the main thread.
- **Leaving** a form with something new on it asks "Finish it later?": Finish later, Discard, or carry on. Finish later also sends it to the server for somebody signed in. A visitor's stays on the phone.
- **Opening it again** brings it back, with a line saying when it was started and Start again. A newer copy from another device takes its place. If something has been typed here since, the line offers it instead (Use that one).
- **It ends** as it is saved, discarded, started again, deleted with its record, or after its days.
- **The list** is the query `host:kept_forms`; a card opens one with `open: { form: { mutationSlug, kept: "{key}" } }`. The list isn't redrawn while a form is open over it, as redrawing the page would close the form.
- **Rules:** `CmsKeptForms.swift`, the web's `cmsKeptForms.ts`, held equal by `cmsKeptForms.cases.json` (`CmsKeptFormsTests`). An app that can do it says `form.finishLater@1`; an older one shows the form as it always did.
- **Looking at it:** `ONLY=KeptFormChecks LOOK=dark bash Tests/CmsAppViewHarness/run.sh <udid> <folder>` draws a made-up site with no sign-in, one of its forms started "elsewhere".

## Tests and the check

- **Tests:** `CmsRecordFormTests` covers:
  - decoding (`form.computed`, a section's summary, `collapsible` starting closed, pictures on `optionsQuery`, list fields);
  - the expression language (precedence, blanks, `coalesce`, truths, `sum(list, expr)`, `count`, `round`, `min`/`max`, `minutes`);
  - formats and templates, and the live values (a chosen option's column, a computed value from another);
  - a list item's text;
  - a draft filled from a row (a list from JSON text, items keeping their `id`, a zoneless timestamp);
  - what is sent (a removed item as `{ id, _destroy: true }`, the list as JSON text), and the row form spec;
  - the date picker's style: the input's own, then the form's, then a sheet, with an unknown value counting as unset. It is kept when stored.

  ```bash
  swift test --filter CmsRecordFormTests
  ```
- **Simulator** (iPhone 17 Pro, iOS 26.4): `CmsAppView` against the local stand-in, on a page with "Add an entry" and a list of shifts. The `add_shift`, `edit_shift` and `delete_shift` mutations carry WAC's form:
  - Job;
  - a row of start | breaks | end tiles;
  - breaks with a length in seconds, paid, and a hidden `break_type`;
  - notes;
  - Earnings: base pay = worked × `coalesce(hourly_pay, job_id.rate)`, extra cash, total.

  Driven with the SDK's simulator tools, in light and dark:
  - **Empty from the button:** the title showed "1h". Choosing Corner Shop and adding a 30-minute unpaid break showed "30m" and base pay 30m × 11.00 = 5.50.
  - **Saved:** it sent ISO times, `job_id`, and the breaks as JSON with `break_type: quick_break` and `total_break_time` 1800.
  - **A row filled in:** Corner Shop's row opened the form filled: "8h", 09:00 and 17:30, its break read from JSON text, the notes, 8h × 11.00 = 88.00, and Delete. Removing the break showed "8h 30m" and 93.50.
  - **Closing:** Cancel asked "Discard your changes?".
  - **Saving the edit:** it sent `id` 42 and the removed break as `{ "_destroy": true, "id": 5 }`. "Entry saved" showed at the page's foot.
  - **Delete on Costa's row:** it asked "Delete this entry?" (that mutation's own message) and sent `id` 43.
  - **How a date picker opens** (29 October 2026): `add_shift`'s form had `picker: 'floating'`, `edit_shift`'s had `inline`, and a "Log a day" button's plain input sheet had a floating date and an inline timestamp.
    - The add form's tiles showed the chevrons. The start tile's popover held the Date pill, the wheels and Done, in light and dark. After the UIKit change, the start's and the end's cards each opened below their tile, with all three tiles still showing. Turning the wheel moved the end tile live, Done and a tap outside each closed it, and it opened again afterwards. In the input sheet, Day's card opened below its row. Turning the hour wheel moved the start from 12:00 to 14:00, and the end followed to 15:00.
    - Corner Shop's row opened with no chevrons. Its end tile opened the calendar and the time under the tiles, tinted 17:30, and a second tap closed it.
    - In the input sheet, Day's popover was anchored under its row with the graphical calendar. Picking the 31st and saving sent `day` 2026-10-31 and `until` as a timestamp.
  - **A run's warning:** with the stand-in's `add_shift` answering a `warning`, "Entry added" showed with "Step 1 (PUT …) wasn't saved: …" beside it in orange. Before a job was chosen, Base pay showed no detail.

## Limits

- **Endpoint follow-ups:** a follow-up call after an endpoint mutation (`endpoint.then`, in the plan) is the server's, not the form's.
- **The duration field** steps minutes by 5.
