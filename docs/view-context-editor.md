# Native view context editor

On iPhone, open **Solution management > View Contexts**. This SDK screen follows the solution-context management flow: a searchable native list, a live WYSIWYG editor sheet, and the existing Clerk-authenticated `/api/admin/view-contexts` CRUD API.

The editor opens on a three-mode studio (`Chat` | `Welcome` | `All Settings`):
- **Chat / Welcome WYSIWYG canvas:** renders the live masthead, welcome screen, sample user & assistant bubbles, thinking panel, tool lozenges, bubble action pills (`Copy`, `Reply`, `Speak`, `Time`, `↑/↓`), and composer (`+` menu items, History, Context picker, Mic, Agent/Group switcher, Private Note, Send) driven directly from `ViewContext.features`. In Design mode, hidden elements stay softly ghosted so they can be tapped back on; toggle the Preview (eye) button to inspect the final end-user layout without edit guides.
- **Presets:** the toolbar wand menu offers one-tap *Clean End-User*, *Full Developer*, and *Reset Colours & Radius* actions for non-system contexts.
- **All Settings:** exposes identity, tab IDs, default tab, all `ViewContextFeatures` groups with native `ColorPicker` swatches and allowlist toggle switches, custom web chat action buttons, and delete.

Feature controls preserve the difference between an absent setting (Default), an explicit `false`, and an explicit allowlist or button list. The client retains the complete feature dictionary when editing so settings added by other clients survive. Keep `RipulViewContextField.all` aligned with `chrome-extension/src/config/interfaces.ts` when introducing new feature controls.

Validation covers context identifiers, required names and tabs, default-tab membership, non-negative finite numeric values, and unique action IDs with required labels and event names. Save errors keep the form open, and closing a changed form requires discarding its changes explicitly.

Validation: `swift test --filter "NativeChatPresentationTests|ViewContextsClientTests"` verifies feature preservation, presentation/composer parsing, allowlist mutations, presets, and tool-strip summary modes. The iOS-only SwiftUI editor must also be compiled for iOS (`xcodebuild build -scheme RipulAgent -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES` and/or `RipulApp`).
