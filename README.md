# Ripul AI Agent — iOS Reference App

To give your own app's fonts and colours a theme (one JSON document, light and
dark, switchable while the app runs), see [A theme for your app](docs/theming-for-hosts.md).

For public runtime theme manifests, instant local fallback, and publishing without
an app rebuild, see [Backend-hosted themes](docs/remote-themes.md).

## Why tool-enable your app?

Most apps already have powerful capabilities — calendars, health data, file management, smart home controls, payments — but users access them through buttons, menus, and forms they have to learn. Tool-enabling your app means exposing those same capabilities to an AI agent that can act on behalf of the user through natural language.

Instead of navigating three screens to create a calendar event, the user says *"Schedule a team standup every weekday at 9am."* Instead of scrolling through settings, they say *"Turn on do not disturb and dim the lights."* The agent understands intent, calls your native APIs, and the app just does what the user asked.

What this delivers:

- **Natural language as UI** — Users describe what they want instead of figuring out how to do it. Complex multi-step workflows become a single sentence.
- **Zero new UI to build** — The agent *is* the interface. You don't design screens for every new capability; you register a tool and the agent handles the interaction.
- **Composable actions** — The agent can chain multiple tools together in ways you never explicitly programmed. A calendar tool + a contacts tool = "Schedule lunch with Sarah at our usual place."
- **Your existing code, unchanged** — Tool wrappers are thin adapters around APIs you already have. Your service layer, models, and business logic stay exactly as they are.
- **Instrument freely** — You expose capabilities; you don't design how the agent finds them. A large app can register a hundred tools without the agent drowning in them — see [Scaling to Many Tools](#scaling-to-many-tools).

This reference app demonstrates the pattern with a **calendar assistant**: a native week-view calendar backed by EventKit, with a floating Ripul AI Agent that can list, create, delete, and search calendar events on the user's behalf. The same pattern applies to any native capability you want to expose.

## Installation and tests

Add this directory to your Xcode project with **File → Add Package Dependencies → Add Local**.
Select the `RipulAgent` product and add `import RipulAgent` to your Swift source.
For a SwiftPM app in a sibling directory, use a local package dependency:

```swift
dependencies: [
    .package(path: "../ripul-ios-sdk"),
]
```

The manifest targets iOS 17 and macOS 14 or later and uses Swift tools version
5.9. Use Xcode 26 or newer for the full SDK and test suite, including the
Apple platform APIs available from iOS 26 and macOS 26. Newer OS features,
such as native conversation mode, are availability-gated; they do not raise
the package's deployment floor.

From a macOS checkout, run `cd ripul-ios-sdk && swift test`. SwiftPM unit tests
do not need an app signing team, provisioning profile, or hosted Ripul credentials.

### Voice input privacy declarations

Add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` with
nonempty explanations to the **host app's Info.plist** to enable native voice
input. The speech recognition declaration is also needed for Apple transcription
when cloud transcription falls back to the on-device provider. Signing in with
a Ripul account does not replace these host app declarations or the user's iOS
permission grant.

If a required declaration is missing, native chat shows a "Microphone unavailable"
warning and remains usable for typing. The SDK's speech providers throw a
localized error before requesting system permission; custom provider callers
should present that error to the user.

### Personal voice settings in the signed-in console

In `RipulAgentConsole`, open the session list's overflow menu → **Profile** →
**Voice** → **Dictation provider** to choose Apple or ElevenLabs. The same native
Profile and Voice views are shared with the Ripul app. Profile is available for
Ripul account sign-in; site-key voice configuration remains separate.

Voice preferences use `SpeechPreferences.store` (host-local `UserDefaults` by
default). They are not synced by Ripul login or iCloud, so Ripul, a host's production
app, and its beta app can each have a different choice. Identity and personal
service keys are account-backed. Hosts that provide their own navigation can
present `RipulProfileScreen`, with an optional plan section supplied as view content.

Hands-free conversations default to sending when the transcript ends with
**Send command**, followed by a brief pause. Other pauses keep the microphone
listening. The closing phrase is removed from the message; manual Send remains
available. An explicitly saved **Detect pauses automatically** choice is preserved.
Closing phrases also accept **send** or **sending**, optionally one word, then
**command** or **request**: for example, **Sending the command** or **Send a request**.
The gear button in both the full-screen conversation and compact panel opens
Voice settings directly, including **Send messages**, recognition and delivery.
Opening settings pauses the conversation without discarding the transcript;
closing settings resumes it unless it was already paused.

## Project Structure

```
├── Package.swift                        ← SPM package manifest
├── Sources/
│   └── RipulAgent/                      ← Ripul SDK (Swift Package)
│       ├── AgentBridge.swift                Message bridge between native and web agent
│       ├── AgentWebView.swift               WKWebView wrapper with JS bridge injection
│       ├── AgentView.swift                  Drop-in SwiftUI view for presenting the agent
│       ├── AgentConfiguration.swift         URL/theme/auth configuration for the agent
│       └── NativeTool.swift                 Protocol for registering native tools
│
└── Examples/
    └── RipulAgentDemo/                  ← Demo app (calendar assistant)
        └── RipulAgentDemo/
            ├── _Your_Tools/
            │   └── YourTools.swift          Thin wrappers that register your APIs as tools
            ├── AppServices.swift            Your app's existing APIs (e.g. CalendarService)
            ├── CalendarView.swift           Native weekly calendar UI
            ├── ContentView.swift            App entry point with tab navigation
            ├── GuideView.swift              In-app integration guide
            ├── AdvancedView.swift           Advanced topics demo (minimize, prompts)
            ├── SettingsView.swift           Agent configuration (site key, base URL)
            └── RipulAgentDemoApp.swift      @main App struct
```

### What's what

| Folder / File | Who writes it | Purpose |
|---------------|--------------|---------|
| `Sources/RipulAgent/` | **Ripul** (the SDK) | Handles embedding, communication protocol, tool discovery/invocation. Add via SPM. |
| `_Your_Tools/` | **You** (new code) | The *only* new code you write. Thin wrappers that register your existing APIs as agent-callable tools. |
| Everything else | **You** (existing code) | Your normal app — views, models, services. Nothing agent-specific here. |

## How It Works

### 1. Your app already has APIs

Your app has internal services — in this example, `CalendarService` wraps EventKit:

```swift
// AppServices.swift — your existing code, nothing agent-specific

final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    func fetchEvents(from start: Date, to end: Date) -> [EKEvent] { ... }
    func createEvent(title:startDate:endDate:notes:location:isAllDay:) throws -> EKEvent { ... }
    func deleteEvent(identifier: String) throws -> Bool { ... }
    func searchEvents(query: String, from start: Date, to end: Date) -> [EKEvent] { ... }
}
```

### 2. You write thin tool wrappers

Each tool conforms to `NativeTool` — a protocol with a few properties:

```swift
protocol NativeTool {
    var name: String { get }             // Tool name the agent sees
    var description: String { get }      // What the tool does (natural language)
    var inputSchema: [String: Any] { get } // JSON Schema for the input
    var timeout: TimeInterval { get }    // seconds — 0 = no timeout (default: 30)
    func execute(args: [String: Any]) async throws -> Any  // Call your API
}
```

The SDK provides a **type-safe schema builder** so you never write raw JSON Schema strings:

```swift
let inputSchema = ToolSchema.object(
    .string("title", "Event title", required: true),
    .string("startDate", "ISO 8601 start time", required: true),
    .string("notes", "Optional notes"),
    .bool("isAllDay", "All-day event"),
    .number("priority", "Priority 1-5"),
    .integer("count", "Number of items")
)
```

And **arg extraction helpers** for the `execute` method:

```swift
try string("title", from: args)             // required string — throws if missing
try date("startDate", from: args)            // required ISO 8601 date — throws if missing/invalid
try optionalDate("endDate", from: args)      // optional date — nil if absent, throws if invalid
optionalString("notes", from: args)          // optional string — nil if absent
bool("isAllDay", from: args)                 // bool with default false
```

A complete wrapper looks like this:

```swift
// _Your_Tools/YourTools.swift — the only new code you write
import RipulAgent

struct CreateEventTool: NativeTool {
    let name = "create_event"
    let description = "Creates a new calendar event."
    let inputSchema = ToolSchema.object(
        .string("title", "Event title", required: true),
        .string("startDate", "ISO 8601 start time", required: true),
        .string("endDate", "ISO 8601 end time", required: true),
        .string("notes", "Optional notes"),
        .bool("isAllDay", "All-day event")
    )

    func execute(args: [String: Any]) async throws -> Any {
        let title = try string("title", from: args)
        let start = try date("startDate", from: args)
        let end = try date("endDate", from: args)

        let event = try CalendarService.shared.createEvent(
            title: title, startDate: start, endDate: end,
            notes: optionalString("notes", from: args),
            isAllDay: bool("isAllDay", from: args)
        )
        return ["success": true, "event": event.asDictionary]
    }
}
```

Collect all tools in a registry:

```swift
enum YourTools {
    static let all: [NativeTool] = [
        ListEventsTool(),
        CreateEventTool(),
        DeleteEventTool(),
        SearchEventsTool(),
    ]
}
```

### 3. Register tools and embed the agent

In your view, create a bridge, register your tools, and add the `AgentWebView`:

```swift
import RipulAgent

struct ContentView: View {
    @StateObject private var bridge = AgentBridge()

    var body: some View {
        AgentWebView(configuration: agentConfiguration, bridge: bridge)
            .task {
                bridge.register(YourTools.all)  // ← one line to register
            }
    }
}
```

Or use the convenience `AgentView` which handles loading states and theme sync:

```swift
AgentView(configuration: config, tools: YourTools.all)
```

That's it. The Ripul AI Agent framework handles:
- Embedding the agent in a WKWebView
- JS bridge injection (`window.parent` override for iframe detection)
- Handshake and capability negotiation
- MCP tool discovery (agent asks "what tools exist?")
- MCP tool invocation (agent calls a tool, framework routes to your `execute()`)
- Result/error delivery back to the agent
- Theme synchronization (light/dark mode)
- Presenting your tools to the model efficiently as the set grows — see [Scaling to Many Tools](#scaling-to-many-tools)

## Agent Communication Protocol

The framework uses a message-based protocol over `window.postMessage` / `WKScriptMessageHandler`:

```
App → Agent:  agent-framework:handshake:ack    (capabilities, including mcp: true)
App → Agent:  agent-framework:mcp:tools        (tool definitions broadcast)
Agent → App:  agent-framework:mcp:discover     (request tool list)
App → Agent:  agent-framework:mcp:tools        (response with definitions)
Agent → App:  agent-framework:mcp:invoke       (call a tool: {toolName, args, requestId})
App → Agent:  agent-framework:mcp:result       (success: {result, requestId})
App → Agent:  agent-framework:mcp:error        (failure: {error, requestId})
App → Agent:  agent-framework:theme:set        (light/dark/system)
Agent → App:  agent-framework:theme:ready      (web app has applied theme)
Agent → App:  agent-framework:widget:minimize  (user wants to close the agent panel)
```

## Configure a hosted or self-hosted deployment

Set `AgentConfiguration.baseURL` to the origin serving the Ripul web app,
not to the Worker API or relay URL. For example, with the app deployed at
`https://chat.example.org`:

```swift
let configuration = AgentConfiguration(
    baseURL: URL(string: "https://chat.example.org")!,
    siteKey: siteKey,      // public embedding key from this deployment
    theme: .system,
    newChat: true
)
```

The SDK loads `/app` by default. Configure the web app and Worker origins
and authentication together in your deployment. Use the site key issued by
that deployment for embedded chat, or provide a user's session token where
the deployment supports authenticated sessions. Never embed server-side
secrets in `siteKey` or ship a shared session token. When using hosted Ripul,
use the origin and site key supplied by your hosted deployment instead.

Local and Direct Mac modes use the Ripul host and its pairing flow. An
`AgentConfiguration` URL does not install or start the standalone runtime.

## Adding Your Own Tools

1. **Keep your existing APIs as they are** — no changes needed to your service layer.

2. **Create a new file** (or add to `YourTools.swift`) with a struct conforming to `NativeTool`:
   - `name`: a snake_case identifier the agent will use
   - `description`: natural language explanation of what the tool does
   - `inputSchema`: a JSON Schema object describing expected parameters
   - `execute(args:)`: parse the args dictionary, call your API, return a result

3. **Add it to the registry**:
   ```swift
   enum MyTools {
       static let all: [NativeTool] = [
           MyNewTool(),
           // ...
       ]
   }
   ```

4. **Register at launch**:
   ```swift
   bridge.register(MyTools.all)
   ```

### Error handling

Any error thrown from `execute()` is caught by the framework and sent back to the agent as `mcp:error` with the error's `localizedDescription`. This means the agent sees your error message and can decide what to do next — retry with different arguments, ask the user for clarification, or explain what went wrong.

Because the agent acts on error messages, it's worth **enriching errors with context** rather than letting raw system errors bubble up. A generic "The operation couldn't be completed" gives the agent nothing to work with, while a message that explains *what failed* and *what to check* lets it self-correct:

```swift
func execute(args: [String: Any]) async throws -> Any {
    let title = try string("title", from: args)
    let start = try date("startDate", from: args)
    let end = try date("endDate", from: args)

    do {
        let event = try CalendarService.shared.createEvent(
            title: title, startDate: start, endDate: end
        )
        return ["success": true, "event": event.asDictionary]
    } catch {
        // Give the agent enough context to recover or explain the failure
        throw ToolError.invalidArgs(
            "Failed to create event '\(title)': \(error.localizedDescription). "
            + "Check that the device has a calendar configured and the dates are valid."
        )
    }
}
```

For simple input validation, throw `ToolError.invalidArgs("message")` directly — the arg extraction helpers already do this for missing or malformed parameters.

### Refreshing app UI after tool actions

If a tool modifies app state (e.g. creates a calendar event), post a notification so your views can refresh:

```swift
await MainActor.run {
    NotificationCenter.default.post(name: .calendarDidChange, object: nil)
}
```

## Tool Naming Conventions

Tool names follow a **prefix convention** that drives behaviour in the agent UI:

| Prefix | Meaning | Agent behaviour |
|--------|---------|-----------------|
| `pick_*` | **Interactive picker** — presents native UI and waits for user selection | Result is displayed as a confirmation card in the chat stream |
| `get_*` / `list_*` | **Read data** — fetches information for the agent | Result is consumed by the agent silently |
| `create_*` / `setup_*` / `delete_*` | **Write action** — modifies app state | Result is consumed by the agent silently |

### Picker tools (`pick_*`)

Tools prefixed with `pick_` are recognised as interactive pickers. When they succeed, the agent automatically shows a confirmation card in the chat so the user can see what they selected.

**Result protocol** — a picker result must include one of:

| Field | Type | When to use |
|-------|------|-------------|
| `name` | `String` | Simple selection — a single display value (e.g. an industry name, a job title) |
| `value` | `[String: Any]` | Compound selection — multiple display fields (e.g. an address with street, city, country) |

Both cases should also include `success: true` and an `id` for downstream tool chaining.

**Simple picker** (single value):

```swift
struct PickIndustryTool: NativeTool {
    let name = "pick_industry"   // ← pick_ prefix
    let description = "Shows the industry picker."
    let timeout: TimeInterval = 0
    let inputSchema = ToolSchema.object()

    func execute(args: [String: Any]) async throws -> Any {
        let selection = try await showNativePicker()
        return [
            "success": true,
            "id": selection.id,     // for tool chaining ($ref)
            "name": selection.name, // displayed in chat card
        ]
    }
}
```

**Compound picker** (multiple display fields):

```swift
struct PickLocationTool: NativeTool {
    let name = "pick_location"   // ← pick_ prefix
    let description = "Opens the location picker."
    let timeout: TimeInterval = 0
    let inputSchema = ToolSchema.object()

    func execute(args: [String: Any]) async throws -> Any {
        let location = try await showLocationPicker()
        return [
            "success": true,
            "lat": location.lat,       // for tool chaining
            "lng": location.lng,       // for tool chaining
            "value": [                 // displayed in chat card
                "address": location.formatted,
                "city": location.city,
                "country": location.country,
            ] as [String: Any],
        ]
    }
}
```

The chat card is derived entirely from convention — no configuration needed on the web side.

### Output schema for tool composition

When tools are chained together in sequential workflows, the agent needs to know what fields each tool returns so it can wire outputs to inputs using `$ref` expressions (e.g. `$ref:pick_industry.id`).

Add an `outputSchema` to declare your tool's return fields:

```swift
struct PickIndustryTool: NativeTool {
    let name = "pick_industry"
    let description = "Shows the industry picker."
    let inputSchema = ToolSchema.object()
    let outputSchema: [String: Any]? = ToolSchema.object(
        .bool("success", "Whether the selection succeeded"),
        .string("id", "The selected industry ID"),
        .string("name", "The selected industry name")
    )
    let timeout: TimeInterval = 0

    func execute(args: [String: Any]) async throws -> Any { ... }
}
```

For tools that return arrays, use `.array()` with a nested schema:

```swift
let outputSchema: [String: Any]? = ToolSchema.object(
    .array("workplaces", "List of workplaces", items: ToolSchema.object(
        .string("id", "Workplace ID"),
        .string("name", "Display name"),
        .string("job", "Job title")
    ))
)
```

When `outputSchema` is defined, the agent sees a "Returns:" section in the tool description and can construct correct `$ref` paths. Without it, the agent guesses field names and may get them wrong.

## Scaling to Many Tools

Every tool you register costs tokens in **every** request, because the model is
shown the full tool list on every turn. A handful of tools is free. Forty is a
tax on every message. At a hundred, the model also starts choosing badly — the
right tool is harder to find in a long list than a short one.

This is the point where most agent integrations ask you to start hand-designing
what the model can see: splitting agents, writing routers, gating tools by
screen. **You don't do that here.** Keep writing thin `NativeTool` wrappers for
whatever your app can do, and register all of them. Organising the list is our
job, not yours.

### Tool collections

You group related tools into a **collection**. Where the model would have seen
twelve calendar tools, it sees one entry:

```
list_events, create_event, delete_event, search_events,   →   calendar_tools
move_event, set_reminder, list_calendars, ...                 "Calendar. 12 tools."
```

When the model needs one, it calls `calendar_tools`, and the twelve real tools
appear in its next turn. Your Swift code is untouched — these are still the same
tools, invoked through the same `execute()`. The only thing that changed is when
the model is shown them.

From there the runtime handles the lifecycle on its own:

| Behaviour | What it means for you |
|---|---|
| Expand on demand | The model opens a collection only when the conversation calls for it |
| Auto-collapse | A collection unused for ~10 turns folds back up, reclaiming the context |
| Live refresh | Tools registered mid-session — or arriving from a newly connected device — are picked up without restarting the conversation |
| Consistent everywhere | The same resolution applies to the in-app agent and to CLI sessions |

### Defining membership

A collection's members are defined two ways, and a tool joins if **either**
matches:

- **Picked explicitly** — you name the tools. Precise, good for a curated set.
- **Name patterns** — regexes tested against the tool name. This is where the
  [naming conventions](#tool-naming-conventions) pay off: a collection with the
  pattern `^calendar_` absorbs every future `calendar_*` tool you register, with
  no further configuration.

Patterns match the name **you** registered, not the transport-prefixed one the
agent sees internally — write `^calendar_`, not `^host_calendar_`.

Prefer patterns where a convention exists. A collection built on `^calendar_`
stays correct as your app grows; an explicit list goes stale the day someone
adds a tool and forgets to update it.

### Two modes

| Mode | Behaviour | Use when |
|---|---|---|
| **Expand** | Tools are added alongside everything else the model already has | The task mixes this area with others — "find a free slot and text Sarah" |
| **Isolate** | A focused sub-agent runs with *only* these tools, then reports back | The area is self-contained and you want the model concentrating — bulk edits, multi-step flows in one domain |

Isolate mode also accepts a custom system prompt, so a collection can carry
domain instructions the main agent doesn't need to hold.

### Where to configure it

Collections live in your Ripul account, not in your app binary — so you can
reorganise them against a shipped app without a release. Manage them under
**Tools** in the dashboard, or just ask the agent ("group all my calendar tools
into one collection").

Grouping is not a one-way door. Membership is the union of picked tools and
patterns, a tool may belong to several collections at once, and anything
ungrouped is still passed to the model individually — so you can re-slice the
same tool set as often as you like, and a grouping you regret costs context, not
capability.

**When a change takes effect:** apps authenticating with a site key receive
collections as part of their site-key configuration, which is resolved when the
session starts — so edits apply from the **next app launch**, not mid-session.

That is rarely a constraint, because reorganising is a design-time act you do
occasionally. Registering a *new tool* is the frequent event, and it does not
wait: a tool matching an existing collection's pattern is absorbed into it
automatically, within the same session. This is the practical reason to prefer
patterns — they keep routine additions off the slow, manual path.

### What's automatic and what isn't

Worth being straight about the split:

- **Automatic**: collapsing, expanding on demand, auto-collapse, mid-session
  refresh, and identical behaviour across the in-app agent and CLI.
- **Yours**: deciding what belongs together. We don't guess at groupings —
  a collection is a judgement about your domain, and one bad automatic grouping
  costs more than it saves.

Patterns are how you make that judgement once instead of continuously.

> **Nothing changes until you define a collection.** With none configured, every
> tool is passed to the model exactly as registered. Adopt this when your tool
> count justifies it, not before.

## Advanced Topics

### Support sessions

Your app's customer can show the app to somebody helping them, with a six-digit code they read out: the supporter sees your app only, can point but not tap, and the customer can stop at any time. One line adds it (`.ripulSupportSheet(isPresented:configuration:)`, or `RipulSupport.shared.present(from:configuration:)` from UIKit). Public Apple API only. See [docs/support-sessions.md](docs/support-sessions.md).

### Hiding the agent after a tool action

When a tool performs an action that changes the visible app UI — filling in a form, navigating to a new screen, opening a media player — the agent panel is in the way. The user needs to see the result, not the chat. In these cases, your tool should minimize the agent after it finishes.

The bridge exposes a published `wantsMinimize` property. Give your tool a reference to the bridge and set it when the work is done:

```swift
struct FillProfileTool: NativeTool {
    let bridge: AgentBridge

    let name = "fill_profile"
    let description = "Fills in the user profile form with the given details."
    let inputSchema = ToolSchema.object(
        .string("name", "Full name", required: true),
        .string("email", "Email address", required: true),
        .string("bio", "Short bio")
    )

    func execute(args: [String: Any]) async throws -> Any {
        let name = try string("name", from: args)
        let email = try string("email", from: args)

        // Update your app's form state
        ProfileService.shared.update(
            name: name,
            email: email,
            bio: optionalString("bio", from: args)
        )

        // Minimize the agent so the user sees the filled form
        bridge.wantsMinimize = true

        return ["success": true]
    }
}
```

Since the tool now needs a bridge reference, pass it during registration:

```swift
enum YourTools {
    static func all(bridge: AgentBridge) -> [NativeTool] {
        [
            FillProfileTool(bridge: bridge),
            // Tools that don't need to minimize stay as plain structs
            SearchTool(),
        ]
    }
}

// At registration time:
bridge.register(YourTools.all(bridge: bridge))
```

**When to minimize:**

- The tool fills in a form or edits visible content
- The tool navigates the user to a different screen
- The tool triggers a camera, media player, or full-screen modal
- The tool completes a multi-step workflow and the user should review the result

**When NOT to minimize:**

- The tool reads data (listing events, searching) — the agent is about to present the results in chat
- The tool performs a background action (sending a notification, toggling a setting) that doesn't change what's on screen
- The tool fails — keep the agent open so it can explain the error and retry

The agent panel slides back in when the user taps the agent button again. The bridge automatically resets `wantsMinimize` when it receives a `widget:restore` message from the agent.

### Custom presentation and animation

The convenience `AgentView` dismisses itself automatically when the agent requests minimize. For custom presentation — a slide-up panel, a side drawer, a floating card — use `AgentWebView` directly and observe `bridge.wantsMinimize`:

```swift
struct ContentView: View {
    @StateObject private var bridge = AgentBridge()
    @State private var showAgent = false

    var body: some View {
        ZStack {
            // Your app content
            MyMainView()

            // Agent panel with custom animation
            AgentWebView(configuration: config, bridge: bridge)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .offset(y: showAgent ? 0 : UIScreen.main.bounds.height)
                .animation(.spring(response: 0.35, dampingFraction: 0.86), value: showAgent)
        }
        .task { bridge.register(YourTools.all) }
        .onChange(of: bridge.wantsMinimize) { _, minimize in
            if minimize {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    showAgent = false
                }
            }
        }
    }
}
```

This gives you full control over how and when the agent appears. The `AgentWebView` stays in the view hierarchy (preloaded), so re-opening is instant — no reload.

### Pre-filling prompts with context

Pass a `prompt` in the configuration to pre-fill the agent's input field with context about what the user is looking at:

```swift
AgentConfiguration(
    baseURL: agentURL,
    siteKey: siteKey,
    prompt: "I'm looking at the event '\(event.title)' on \(event.startDate.formatted())"
)
```

This is useful when launching the agent from a contextual action — a long-press on a calendar event, a "Help with this" button on a form, or a deep link. The user sees the prompt pre-filled and can send it immediately or edit it first.

### Tool timeouts

Every tool has a `timeout` (in seconds) that controls how long the framework waits before timing out. The default is **30 seconds**. Override per-tool:

```swift
struct SlowSearchTool: NativeTool {
    let name = "slow_search"
    let description = "Searches a large dataset."
    let timeout: TimeInterval = 60  // ← 60-second timeout
    let inputSchema = ToolSchema.object(
        .string("query", "Search query", required: true)
    )

    func execute(args: [String: Any]) async throws -> Any {
        // ... slow API call
    }
}
```

Set `timeout = 0` for tools that should wait indefinitely (e.g. native pickers that need user interaction):

```swift
struct PickIndustryTool: NativeTool {
    let name = "pick_industry"                  // ← pick_ prefix: shows result in chat
    let description = "Shows the industry picker."
    let timeout: TimeInterval = 0               // ← no timeout: waits for user
    let inputSchema = ToolSchema.object()

    func execute(args: [String: Any]) async throws -> Any {
        let selection = try await showNativePicker()
        return [
            "success": true,
            "id": selection.id,
            "name": selection.name,             // ← displayed in chat card
        ]
    }
}
```

The timeout value is sent as milliseconds in the MCP tool definition and the framework uses it per-invocation.

| Timeout | Use case |
|---------|----------|
| **Default (30s)** | Most tools — API calls, background processing |
| **Custom (e.g. 60s)** | Slow API calls, external services |
| **0 (no timeout)** | Native pickers, camera, confirmation dialogs |

## Run the calendar demo

1. Open `Examples/RipulAgentDemo/RipulAgentDemo.xcodeproj` in Xcode.
2. Choose an iOS 17 or later destination and run the example.
3. In the example's Settings, enter your web app origin and embedding site key.
4. Grant calendar access when prompted, then open the agent with the sparkle button.
5. Start with a read-only request such as “What events do I have this week?”

### Embedded chat presentation (0.7.179+)

A site's View Context → Appearance → **Embedded chat presentation** can choose
`fullscreen` or `floating`. An unset value keeps the embedding app's default.
The same preference controls website widgets; inline CMS blocks keep their page layout.

For an iOS app, create one bridge and one `AgentView`, set
`configuration.respectsContainerSafeArea = true`, and wrap its hosting controller
in `EmbeddedAgentContainerController(content:bridge:defaultPresentation:)`.
Attach the container as a child covering the parent's bounds, using standard
UIKit containment. The container reserves the parent's system safe area and
keyboard space, then resizes the existing child when the preference changes.
Supply a close/back control in the hosted content. `onPresentationChanged` lets
the app hide its tab bar for full screen and restore it for floating; optionally
bind `floatingCornerRadius` to the app's shared theme.

Presentation never changes the chat's identity, membership or conversation ID.
Website widgets also retain the iframe and draft across presentation/viewport
changes. Old native integrations keep their existing layout until they adopt
the new container. View-context changes arrive when the host reloads/refetches
its configuration; this setting does not add a configuration polling service.


## License

Copyright 2026 Ripul. The SDK is licensed under [Apache-2.0](LICENSE).
See [Third-party notices](../THIRD_PARTY_NOTICES.md) for bundled dependencies
and resources.

The SDK also includes developer-only touch synthesis and capture helpers that
depend on private Apple APIs. Use a Release build and do not enable
`RIPUL_DEVELOPER_BUILD` for distribution. For a Ripul app archive, run the
repository's [private API checks](../ripul-native-app/docs/app-store-private-apis.md).
A source check or unsigned SwiftPM test does not verify a final archive or its
third-party binaries.
