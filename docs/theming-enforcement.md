# Theming enforcement: what token checks miss, and the build rule that blocks it

Every font and colour literal in Ripul's iOS/Catalyst app and SDK is checked by
`ripul-native-app/scripts/check_theme_tokens.py`. That check reached zero across
all ten migration streams in October 2026 — yet new screens built in late
October and November still shipped with the system's black-and-grey grouped list
surfaces instead of the paper-and-navy theme.

This page records the 23 November 2026 post-mortem, the codebase-wide audit of
theme gaps invisible to a call-site token check, why `RipulThemeRedirect` did
not cover first-party code, and the new build rule (`check_theme_surfaces.py`)
that blocks regressions going forward.

---

## 1. Post-mortem: `QuestionListView` and `QuestionsScreen` (23 November 2026)

### What happened

On 23 November 2026 an agent built:

- `QuestionListView` in `ripul-ios-sdk/Sources/RipulAgent/Sessions/QuestionList.swift` (commit `57e35af824` and follow-ups), the list view inside Waiting on You; and
- `QuestionsScreen` in `ripul-native-app/iOS/QuestionsScreen.swift` (commit `c84cdbfd90`), which hosts `QuestionListView` from More and the sidebar.

`QuestionListView` used a SwiftUI `List` with `.listStyle(.insetGrouped)`. On
Peter's phone it painted the system's grouped-list colours (near-black ground,
dark-grey row cards, system separators) instead of `ripul-theme.json`'s navy
ground (`#1b1d2e`) and cards (`#262940`). Every other list and the Waiting on
You cards beside it followed the theme. Peter noticed immediately: *"its
colours are different, is it following the theme."*

### What fixed it

Commit `851eec76d1` added `.ripulThemedList()` on the `List` and
`.ripulThemedListRows()` on each of its three `Section`s (both defined in
`ripul-ios-sdk/Sources/RipulThemeKit/RipulThemeLists.swift`), then verified the
navy surfaces on the Test iPhone 12 with `xcrun devicectl device capture screenshot`.

### How the theme system let it through

1. **A grouped `List` / `Form` paints opaque system surfaces that no root or container background reaches.**
   As `RipulThemeLists.swift` notes: *"A grouped list draws its own ground, its rows' cards and its separators in the system's colours, and no root reaches them."* Putting `.background(.ripul(.surfaceSunken))` outside the list (which `WaitingOnYou.swift` and `QuestionsScreen.swift` both did) is painted over by the list's own scroll background.
2. **The build only checked call-site tokens (`check_theme_tokens.py`), not container surfaces or system-styled controls.**
   `QuestionList.swift` wrote every font and colour of its own through `.font(.ripul(...))`, `.foregroundStyle(.ripul(...))`, and `Color.ripul(...)`, so `check_theme_tokens.py` passed with zero warnings and zero errors.
3. **The 11 October paper-and-navy migration patched existing files once, without adding a build guard.**
   Commits `711c04d3d`–`b46e2ea32` added `.ripulThemedList()` and `.ripulThemedListRows()` to 137 existing files, and `CLAUDE.md`'s native theming rule still only mentioned font/colour accessors and `check_theme_tokens.py`. It never mentioned `.ripulThemedList()`, `.ripulThemedListRows()`, `.ripulProminentButtonStyle()`, `Section(themed:)`, or `ContentUnavailableView(themed:)`.
4. **This was systemic, not an isolated slip.**
   Git history shows that **every single new file with a `List` or `Form` created after the 11 October migration** (12 new files between 21 October and 20 November, plus `NativeChatPerformanceSettings` added to `SettingsScreen.swift` on 27 October, plus `QuestionList.swift` on 23 November) omitted `.ripulThemedList()` and `.ripulThemedListRows()`.

### Why the agent missed it

1. Every explicit font and colour in `QuestionList.swift` used `.ripul(...)` accessors, and `check_theme_tokens.py` passed.
2. The agent did not know `.ripulThemedList()` / `.ripulThemedListRows()` existed and did not inspect neighbouring lists in `Sessions/` (such as `ChatPermissionsScreen.swift`, which uses both).
3. It placed `.background(.ripul(.surfaceSunken))` on the enclosing container in `WaitingOnYou.swift` and `QuestionsScreen.swift`, assuming the `List` would let it show through.
4. Its phone verification checked behaviour (rows, filters, chips) rather than comparing surface colours against the Waiting on You cards or the theme document, even though the black-and-grey grouped list was plainly visible in its own screenshots.

### Why `RipulThemeRedirect` did not cover it — and whether it should have

`RipulThemeRedirect` (`ripul-ios-sdk/tools/redirect/RipulThemeRedirect.swift.txt`,
plugin `RipulThemeRedirect` in `ripul-ios-sdk/Plugins/RipulThemeRedirect/`) wraps
SwiftUI's `List`, `Form`, `Section`, `Text`, `Font`, `Color`, and prominent
button styles by shadowing those declarations inside a host target's own module.

- **Why it did not run:** Neither `RipulApp` (`ripul-native-app/project.yml`)
  nor `RipulAgent` (`ripul-ios-sdk/Package.swift`) enables the `RipulThemeRedirect`
  build-tool plugin. The plugin was built specifically for **third-party host
  apps** that want theming with zero source edits (`theming-for-hosts.md`, "With
  no change to your source"). First-party Ripul code took the explicit-accessor
  migration path instead.
- **Should it have covered first-party code? No.**
  1. Running `theme_redirect.uncovered()` against `RipulAgent` immediately
     disqualifies `Section` (because `NativeMarkdownReport.swift:126` matches
     `UNCOVERED["Section"]` via `Table(`), causing the plugin to silently drop
     its `Section` wrapper for the entire SDK target.
  2. Ten first-party `List`s are intentionally transparent plain lists
     (`.listStyle(.plain).scrollContentBackground(.hidden)`) inside glass panels
     (`GlassRichList`, `GlassSwipeList`, `GlassComponents`, etc.). Shadowing
     `SwiftUI.List` to unconditionally apply `.ripulThemedList()` would paint an
     opaque `surfaceSunken` ground over those panels unless every one switched
     to `SwiftUI.List`.
  3. First-party code is already explicitly migrated (0 token violations across
     849 files). A fast, deterministic build-time lint check beside
     `check_theme_tokens.py` catches missing modifiers directly in source without
     implicit compiler-shadowing surprises or cross-module leaks.

---

## 2. Audit: what a call-site token check cannot see (23 November 2026)

Scope: the exact first-party scope of `check_theme_tokens.py` — **849 Swift
files** across `ripul-native-app/iOS/` (excluding `CarPlay/`),
`ripul-native-app/Shared/`, `ripul-native-app/Browser/`, and
`ripul-ios-sdk/Sources/RipulAgent/` (excluding `CmsRender/`, `ThemeCore/`,
theme editor screens, View Explorer overlays, and `#if os(macOS)` branches).

On 23 November 2026 `check_theme_tokens.py` reports **0** direct fonts or
colours across all 10 finished streams (`F`, `S1`–`S5`, `A1`–`A4`), with **269**
`.ripul(system: ...)` escape hatches and **125** `// theme-exempt:` lines.

### A. Surfaces and controls now tracked by `check_theme_surfaces.py` (157 sites in 52 files)

| Category | Total in scope | Themed / handled | Missing (grandfathered) | Files |
|---|---:|---:|---:|---:|
| **`List` without `.ripulThemedList()`** | 111 | 91 themed + 10 `.scrollContentBackground(.hidden)` | **10** | 9 |
| **`Form` without `.ripulThemedList()`** | 61 | 53 themed | **8** | 8 |
| **`Section` without `.ripulThemedListRows()`** | 613 *(+5 in menus/stacks)* | 564 themed + 3 `.listRowBackground` + 1 empty `Section {}` | **45** *(39 real list/form, 3 menu helpers, 2 plain-list clear rows, 1 grid wrapper)* | 17 |
| **Direct rows outside `Section` (`direct_rows`)** | — | — | **19** *(8 `List(data)`, 9 direct `ForEach`, 2 panel helpers)* | 16 |
| **Untinted prominent buttons (`prominent_button`)** | 35 | 2 explicitly `.tint(...)`-ed | **33** | 19 |
| **Unthemed `Section` headers/footers (`section_chrome`)** | — | — | **38** | 21 |
| **Unthemed `ContentUnavailableView` (`empty_state`)** | — | — | **4** | 2 |
| **Total in `theme-surfaces-baseline.json`** | | | **157** | **52** |

#### Unthemed `List` (10) and `Form` (8) — all 13 files added after 11 October 2026

| File | Unthemed `List` | Unthemed `Form` | Unthemed `Section` | Added |
|---|---:|---:|---:|---|
| `ripul-ios-sdk/Sources/RipulAgent/Domains/DomainZonesView.swift` | 2 (L8, L59) | 1 (L26) | 6 | 30 Oct 2026 |
| `ripul-ios-sdk/Sources/RipulAgent/Domains/SiteDomainsScreen.swift` | 1 (L20) | 1 (L120) | 9 | 30 Oct 2026 |
| `ripul-ios-sdk/Sources/RipulAgent/NativeChatFileReferences.swift` | 1 (L169) | 0 | 0 *(direct rows)* | 27 Oct 2026 |
| `ripul-ios-sdk/Sources/RipulAgent/NativeMarkdownReportView.swift` | 1 (L115) | 0 | 4 | 27 Oct 2026 |
| `ripul-ios-sdk/Sources/RipulAgent/SendLaterSheet.swift` | 0 | 1 (L56) | 3 | 22 Oct 2026 |
| `ripul-ios-sdk/Sources/RipulAgent/SiteSwitch/RipulSiteSwitchScreen.swift` | 1 (L36) | 0 | 4 | 21 Oct 2026 |
| `ripul-native-app/iOS/HomeScreen.swift` | 1 (L1831) | 1 (L1931) | 4 | 2 Nov 2026 |
| `ripul-native-app/iOS/RepoObservationsView.swift` | 1 (L104, `.plain`) | 0 | 0 | 21 Oct 2026 |
| `ripul-native-app/iOS/SimulatorAutoFillSheet.swift` | 0 | 1 (L28) | 2 | 27 Oct 2026 |
| `ripul-native-app/iOS/SimulatorCredentialSheet.swift` | 0 | 1 (L57) | 2 | 27 Oct 2026 |
| `ripul-native-app/iOS/TestIdentitiesScreen.swift` | 1 (L115) | 1 (L219) | 0 | 3 Nov 2026 |
| `ripul-native-app/iOS/TrainyardUnlock.swift` | 1 (L239) | 0 | 0 | 20 Nov 2026 |
| `ripul-native-app/Shared/SettingsScreen.swift` | 0 | 1 (L2856) | 3 (L2832, L2857, L2871) | 27 Oct 2026 |

Additional files with unthemed `Section`s only (6 files, 8 sites):

- `ripul-native-app/iOS/ChatOwnLayer.swift:2050` (1 — `ChatOwnLayerSettingsSection`, embedded in `NativeChatPerformanceSettings`)
- `ripul-native-app/iOS/MacSetupOverSSH.swift:507` (1 — sibling sections in the same `Form` already have `.ripulThemedListRows()`)
- `ripul-native-app/iOS/ArtefactsScreen.swift:244` (1 — grid wrapper section)
- `ripul-native-app/iOS/DockScreen.swift:320, 338` (2 — plain list with `.scrollContentBackground(.hidden)` where individual rows set `.listRowBackground(Color.clear)`)
- `ripul-ios-sdk/Sources/RipulAgent/Sessions/RipulAgentScreen.swift:1650, 1700` (2 — menu-builder helper `agentMenuContent`, not a list)
- `ripul-native-app/iOS/SimulatorsScreen.swift:1776` (1 — menu-builder helper, not a list)

#### Sectionless `List` / `Form` with direct rows (`direct_rows`, 19 sites in 16 files)

- Data-driven `List(data) { ... }` without `.ripulThemedListRows()` / `.listRowBackground` (8):
  `RipulMessagesScreen.swift:431`, `NativeChatFileReferences.swift:169`,
  `QuickCommandsSheet.swift` (SDK L282, app L34 & L86),
  `RemoteMachinesScreen.swift:116`, `ChatStatusBar.swift:130`,
  `NativeTabScrollLab.swift:204`.
- Direct `ForEach` inside a `List` / `Form` outside any `Section` (11):
  `ArtefactChatPicker.swift:50`, `MacroLibraryScreen.swift:48`,
  `HostSettingsSheet.swift:224`, `RipulViewContextsScreen.swift:29, 107, 304`,
  `ArtefactsScreen.swift:91`, `RepoChatsView.swift:262`, `WorkspaceBar.swift:164`,
  plus `TrainyardFixture.swift:126` and `TrainyardScreen.swift:199` (which render
  `TrainyardMacPanel`).

#### Untinted prominent buttons (`prominent_button`, 33 sites in 19 files)

Under `ripul-theme.json`, dark mode's `ripul.accent` is light teal `#62b9b4` and
`ripul.onAccent` is dark ink `#23253a`. A bare `.buttonStyle(.borderedProminent)`
or `.buttonStyle(.glassProminent)` draws **white** text on light teal (2.30:1
contrast, failing WCAG). Notable files: `NativeChatView.swift` (7),
`WaitingOnYou.swift` (4), `HomeScreen.swift` (3), `MacAddCard.swift` (2),
`MacDialogPanel.swift` (2), `MacSetupOverSSH.swift` (2), `MacTailscaleCard.swift`
(2), `SimulatorsScreen.swift` (2), plus 9 files with 1 each (`NativeSecureConnectionToolView`,
`FleetAsk`, `MacPermissionCard`, `MacSettings`, `MacSetupGuides`, `MacUnlock`,
`MacWindowCard`, `MachineLandingScreen`, `TrainyardReadiness`).

#### Unthemed `Section` headers/footers (38 in 21 files) and `ContentUnavailableView` (4 in 2 files)

- `section_chrome` (38): `RepoBuildsView.swift` (6), `SiteDomainsScreen.swift` (5),
  `DomainZonesView.swift` (4), `SettingsScreen.swift` (3), `DockScreen.swift` (2),
  `HomeScreen.swift` (2), `NativeMarkdownReportView.swift` (2),
  `NativeTabScrollLab.swift` (2), `PairingGuide.swift` (2),
  `RipulSiteSwitchScreen.swift` (2), plus 8 files with 1 each.
- `empty_state` (4): `MachineMetricHistorySheet.swift` (3: L56, L61, L117),
  `MachineLandingScreen.swift` (1: L61).

---

### B. Other theme gaps invisible to `check_theme_tokens.py` (audited, not in the build rule)

| Gap | Count | Status & why not a build-phase error |
|---|---:|---|
| **Bare `Text(...)` without `.ripulText()`** | ~324 in 91 files | A `Text` inside a helper view coloured by its caller cannot be told apart without whole-program type/caller analysis (which is slow and produces false positives on subviews; see `theming-for-hosts.md`). |
| **`.ripul(system: ...)` escape hatches** | 269 in 106 files | Explicitly counted apart by `check_theme_tokens.py` and never themed. Top uses: `.black` (78), `.white` (71), `.secondarySystemBackground` (30), `.systemOrange` (11), `.systemPurple` (10), `.systemYellow` (9), `.tertiarySystemFill` (8), `.secondarySystemFill` (8), `.systemBlue` (8), `.separator` (4), `.systemBackground` (4), `.secondaryLabel` (4). Some of the 30 `.secondarySystemBackground` and 4 `.systemBackground` / `.separator` sites could move to semantic roles. |
| **System materials & `UIBlurEffect`** | 66 in 39 files + 1 `UIBlurEffect` | `.ultraThinMaterial`–`.barMaterial` and `GlassTopBar.swift:937` are intentionally exempt for liquid glass / vibrancy. |
| **System shape styles (`.background`, `.fill.*`)** | 6 in 5 files | `.fill.secondary`/`.fill.tertiary` (3 sites) are intentional translucent fills; `.background` (3 sites: `CodingAccountsSettingsList.swift:286`, `GlassComponents.swift:806`, `RipulBrandedLoadingView.swift:49`) paints system white/black rather than `canvas`/`surface`. |
| **`Divider()`** | 138 in 47 files | Paints system grey hairline rather than `ripul.separator`. |
| **Raw UIKit `UIColor.system*` / `UIFont.systemFont`** | **0** | Already blocked by `check_theme_tokens.py` (all 10 streams finished). |
| **UIKit views reading `UIColor.ripul` / `UIFont.ripul` once** | 13 files without `.ripulThemeDidChange` / `updateUIView` | Follow the theme at launch, but will not live-repaint on an in-app theme switch (`theming.md`, "Live repaint"). |
| **`UIHostingController` and `.popover` without `.ripulThemeRoot()`** | 17 of 27 hosting controllers; 5 popovers | On iPhone the window's tint still reaches them; on **Mac Catalyst**, tint and default font do not cross a presentation boundary (`theming.md`, "Measured again, with Mac Catalyst"). |
| **Segmented controls (`.pickerStyle(.segmented)`)** | 26 sites *(+4 UIKit inspection refs)* | Label font is themed via `UISegmentedControl.appearance()` (`RipulThemeSystemText.swift`); track/segment surfaces and ink stay system-drawn. |
| **Toolbar & tab bar backgrounds** | 4 `TabView`s, 1 `.toolbarBackground(.hidden)` (`ContentView.swift:2865`), 1 `UITabBarAppearance` (`BrowserWorkspaceBar.swift:332`, transparent over glass) | Navigation title font + ink and tab bar item font are set by `RipulThemeSystemText.swift`. Bar surfaces stay system liquid glass, and Catalyst navigation titles stay system-drawn. |
| **Implicit / unlabelled bare colour names** | Uncountable without type-checking | Passing `.red` to an unlabelled parameter or assigning `.secondaryLabel` to a property not ending in `Color` is invisible to regex-based scanning (`theming.md`). |

---

## 3. The build rule: `check_theme_surfaces.py`

Script: `ripul-native-app/scripts/check_theme_surfaces.py`
Baseline: `ripul-native-app/scripts/theme-surfaces-baseline.json`
Tests: `ripul-native-app/scripts/test_check_theme_surfaces.py`
Xcode build phase: **Refuse new unthemed lists, forms, sections and controls** in
`ripul-native-app/project.yml` (`RipulApp` target, running right after
`check_theme_tokens.py`, ~1.3 s across all 849 Swift files).

### What it refuses

Every new occurrence (beyond a file's per-category baseline; 0 for new files)
fails the build with an `error:` line in Xcode:

| Category | What triggers it | What to write instead |
|---|---|---|
| `list` | `List` or `Form` without `.ripulThemedList()` and without `.scrollContentBackground(.hidden)` | `.ripulThemedList()` (or `.scrollContentBackground(.hidden)` on intentionally transparent plain glass lists) |
| `section` | `Section` (outside `Menu`/`RipulMenu`/`Picker`/`ToolbarItem`/`LazyVStack`/`LazyVGrid`/`Table` and non-empty) without `.ripulThemedListRows()` or `.listRowBackground(...)` | `.ripulThemedListRows()` |
| `direct_rows` | Data-driven `List(items) { ... }`, or a `ForEach` directly in a `List`/`Form` outside any `Section` (and not calling a `*Section(...)` helper), without `.ripulThemedListRows()` or `.listRowBackground(...)` | `.ripulThemedListRows()` on the `ForEach` or row view |
| `prominent_button` | Untinted `.buttonStyle(.borderedProminent)` or `.buttonStyle(.glassProminent)` | `.ripulProminentButtonStyle()` or `.ripulGlassProminentButtonStyle()` |
| `section_chrome` | `Section("Title")` or `header:` / `footer:` without `Section(themed:)`, `RipulSectionHeader`, or `RipulSectionFooter` | `Section(themed: "Title")`, `RipulSectionHeader { ... }`, `RipulSectionFooter { ... }` |
| `empty_state` | `ContentUnavailableView(...)` (excluding `.search`) without `themed:` or `RipulEmptyStateLabel` | `ContentUnavailableView(themed: ...)` or `RipulEmptyStateLabel` |

### Commands

```bash
# Before pushing — check the files you touched:
python3 ripul-native-app/scripts/check_theme_surfaces.py --paths <file or directory>...

# Full check (what Xcode runs):
python3 ripul-native-app/scripts/check_theme_surfaces.py

# Summary report by category and top files:
python3 ripul-native-app/scripts/check_theme_surfaces.py --report

# After fixing grandfathered sites — ratchet the baseline down (never raises counts):
python3 ripul-native-app/scripts/check_theme_surfaces.py --update-baseline

# Run the unit tests:
python3 -m unittest ripul-native-app/scripts/test_check_theme_surfaces.py -v
```

### How to opt out

Where a list, section, or control genuinely needs the system look (for example,
a `Section` inside a menu-builder helper function, or an intentionally
unthemed debug fixture), add `// theme-exempt: <reason>` with a non-empty reason:

- on the same line as the construct (`Section("Details") { ... } // theme-exempt: menu section`),
- as a standalone comment on the line immediately above it, or
- on the construct's closing line / modifier chain (`}.listStyle(.plain) // theme-exempt: ...`).

A whole file may opt out with `// theme-exempt-file: <reason>` in its first 30 lines.
A blank reason (`// theme-exempt:`) is refused.

---

## 4. Follow-ups (existing screens not restyled here)

1. **Restyle the 13 post-October screens with unthemed `List` / `Form` / `Section`**
   (`DomainZonesView`, `SiteDomainsScreen`, `NativeChatFileReferences`,
   `NativeMarkdownReportView`, `SendLaterSheet`, `RipulSiteSwitchScreen`,
   `HomeScreen` L1831/L1931, `RepoObservationsView`, `SimulatorAutoFillSheet`,
   `SimulatorCredentialSheet`, `TestIdentitiesScreen`, `TrainyardUnlock`,
   `SettingsScreen` `NativeChatPerformanceSettings` + `ChatOwnLayerSettingsSection`,
   plus `MacSetupOverSSH.swift:507`), then run `--update-baseline`.
2. **Replace the 33 untinted `.buttonStyle(.borderedProminent)` / `.glassProminent` sites**
   (especially `WaitingOnYou.swift` ×4, `NativeChatView.swift` ×7, `HomeScreen.swift` ×3)
   with `.ripulProminentButtonStyle()` / `.ripulGlassProminentButtonStyle()` to fix
   dark-mode contrast on the teal accent.
3. **Add `.ripulThemedListRows()` to the 17 genuine sectionless direct-row lists**
   (e.g., `ArtefactChatPicker`, `MacroLibraryScreen`, `RipulMessagesScreen`,
   `QuickCommandsSheet`, `HostSettingsSheet`, `RemoteMachinesScreen`, `RepoChatsView`).
4. **Wrap the 38 unthemed `Section` headers/footers and 4 `ContentUnavailableView` sites**
   (`MachineMetricHistorySheet`, `MachineLandingScreen`) in `Section(themed:)`,
   `RipulSectionHeader`, `RipulSectionFooter`, and `ContentUnavailableView(themed:)`.
5. **Audit the 3 `.background` shape-style sites** (`CodingAccountsSettingsList`,
   `GlassComponents`, `RipulBrandedLoadingView`) and the Catalyst presentation roots
   (17 `UIHostingController` + 5 `.popover` sites without `.ripulThemeRoot()`).
