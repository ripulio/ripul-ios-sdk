// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "RipulAgent",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // The whole SDK for an app of its own: one import, `RipulAgent`, with the chat, the CMS
        // renderer and the theme. It holds no code: it hands on the modules below
        // (docs/modules.md). Ripul's own app never links it, and imports the parts instead, so
        // that a change to one part compiles only what is built on that part.
        .library(name: "RipulAgent", targets: ["RipulAgent"]),
        // The parts, for Ripul's own app.
        .library(name: "RipulAgentCore", targets: ["RipulAgentCore"]),
        .library(name: "RipulCmsCore", targets: ["RipulCmsCore"]),
        .library(name: "RipulLiveStream", targets: ["RipulLiveStream"]),
        .library(name: "RipulUI", targets: ["RipulUI"]),
        .library(name: "RipulRepoNavigator", targets: ["RipulRepoNavigator"]),
        .library(name: "RipulBuilds", targets: ["RipulBuilds"]),
        .library(name: "RipulCmsUI", targets: ["RipulCmsUI"]),
        .library(name: "RipulCmsScreens", targets: ["RipulCmsScreens"]),
        // The site builder (Ripul's Sites section): a CMS site opened on real iPhone screens and
        // changed there. Ripul's own app links it. Another app links it only in the builds its
        // developers use, through RipulDevTools: docs/dev-and-prod-builds.md.
        .library(name: "RipulSites", targets: ["RipulSites"]),
        // The tools an app's developers open from a card in its Settings. A dev build links this;
        // the build people get does not, so none of it is in there to find.
        .library(name: "RipulDevTools", targets: ["RipulDevTools"]),
        // Command maps: sentence → an app's own actions, via the on-device
        // model and rules. Deliberately dependency-free and separate from
        // RipulAgent, so an app can adopt it without the agent stack — and so
        // nothing Ripul-specific can leak in.
        .library(name: "RipulCommands", targets: ["RipulCommands"]),
        // The theme layer alone: the roles, the accessors, the root, the document loader
        // and where the redirect plug-in's generated file lands. No dependencies, and one
        // resource (its privacy manifest), so a host can theme its shipping app without
        // the agent stack.
        // `RipulAgent` re-exports it: a host that links the whole SDK writes nothing new.
        .library(name: "RipulThemeKit", targets: ["RipulThemeKit"]),
        // A CMS site's running record as a Live Activity: the attributes and the
        // ready-made widget a host's widget extension lists. No dependencies, so an
        // extension links this alone. `RipulAgent` starts, updates and ends it.
        .library(name: "RipulLiveActivity", targets: ["RipulLiveActivity"]),
        // A CMS site's Home Screen widgets: the widget type a host's widget extension lists,
        // and its drawing (docs/plans/cms-ios-widgets.md). `RipulAgent` keeps their data.
        .library(name: "RipulWidgets", targets: ["RipulWidgets"]),
        // Apple's App Store, for a CMS site that sells its subscriptions: `CmsClientConfig.selling`.
        // Its own product, so an app that sells nothing links no StoreKit.
        .library(name: "RipulSubscriptions", targets: ["RipulSubscriptions"]),
        // Apple's calendar, for a CMS site with a form that picks events from it: `CmsClientConfig.calendar`.
        // Its own product, so an app that reads no calendar links no EventKit and has nothing to explain.
        .library(name: "RipulCalendar", targets: ["RipulCalendar"]),
        // The theme for a host that changes none of its source: a build-tool plug-in a
        // host switches on for its app target. Opt-in; a host that does not is untouched.
        .plugin(name: "RipulThemeRedirect", targets: ["RipulThemeRedirect"]),
    ],
    dependencies: [
        // See docs/native-chat-markdown.md and ARCHITECTURE.md in ripulio/swift-markdown-ui.
        .package(url: "https://github.com/ripulio/swift-markdown-ui.git", from: "2.6.1"),
        // Share MarkdownUI's parser when locating display-only context mentions.
        .package(url: "https://github.com/swiftlang/swift-cmark", from: "0.4.0"),
        .package(url: "https://github.com/mgriebling/SwiftMath.git", exact: "1.7.3"),
        .package(url: "https://github.com/2389-research/MermaidKit.git", exact: "2.9.0"),
        // 0.2.0 added the frame limit the voice orb needs (VoiceModeOverlay.swift).
        .package(url: "https://github.com/ripulio/thinking-orbs-swift.git", from: "0.2.0"),
        .package(url: "https://github.com/appstefan/HighlightSwift.git", from: "1.1.0"),
    ],
    targets: [
        .target(
            name: "CmsQuickJS",
            exclude: ["VERSION"],
            resources: [.copy("LICENSE")],
            publicHeadersPath: "include",
            cSettings: [
                .define("CONFIG_VERSION", to: "\"2025-09-13\""),
                .define("_GNU_SOURCE", to: "1"),
            ]
        ),
        // The umbrella: re-exports only (Sources/RipulAgentUmbrella).
        .target(
            name: "RipulAgent",
            dependencies: [
                "RipulAgentCore", "RipulBuilds", "RipulCmsCore", "RipulCmsEngine", "RipulCmsScreens", "RipulCmsUI",
                "RipulLiveStream", "RipulRepoNavigator", "RipulThemeKit", "RipulUI",
            ],
            path: "Sources/RipulAgentUmbrella"
        ),
        // Controls and helpers every part draws with. Nothing of the chat or the CMS.
        .target(
            name: "RipulUI",
            dependencies: [
                "RipulCmsCore",
                "RipulThemeKit",
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            ]
        ),
        // The live view's wire, connections and video. Foundation and Apple's frameworks only:
        // the device runner compiles six of these files as source, so they use `public`, never
        // `package`, and import nothing of ours. (The relay takes Ripul's address from RipulCmsCore.)
        .target(name: "RipulLiveStream", dependencies: ["RipulCmsCore"]),
        // The chat, its sessions and the bridge to the web app. Knows no CMS renderer:
        // what it shows of one comes through RipulCmsHooks (CmsPages/RipulCmsPage.swift).
        .target(
            name: "RipulAgentCore",
            dependencies: [
                "RipulCmsCore",
                "RipulLiveStream",
                "RipulThemeKit",
                "RipulUI",
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
                .product(name: "SwiftMath", package: "SwiftMath"),
                .product(name: "MermaidRender", package: "MermaidKit"),
                .product(name: "MermaidLayout", package: "MermaidKit"),
                .product(name: "ThinkingOrbs", package: "thinking-orbs-swift"),
                .product(name: "HighlightSwift", package: "HighlightSwift"),
            ],
            path: "Sources/RipulAgent",
            resources: [
                .process("Resources/providers.json"),
                .copy("Resources/SwiftMath-LICENSE.txt"),
                .copy("Resources/MermaidKit-LICENSE.txt"),
                .copy("Resources/swift-cmark-LICENSE.txt"),
                .copy("Resources/HighlightSwift-LICENSE.txt"),
                .copy("Resources/NetworkImage-LICENSE.txt"),
                .copy("Resources/swift-markdown-ui-LICENSE.txt"),
                .copy("Resources/thinking-orbs-swift-LICENSE.txt"),
                .copy("Resources/CmsQuickJS-LICENSE.txt"),
                .process("Resources/InspectorEngine.js"),
                .process("Resources/RipulBranding.xcassets"),
                // Why it uses what Apple asks the reason for: an app's upload is refused without one.
                .copy("PrivacyInfo.xcprivacy"),
            ]
        ),
        .target(name: "RipulRepoNavigator", dependencies: ["RipulAgentCore"]),
        .target(name: "RipulBuilds", dependencies: ["RipulAgentCore"]),
        // A CMS site's pages, blocks and forms. Knows nothing of the chat: what it needs of one
        // comes through CmsHostHooks.
        .target(
            name: "RipulCmsUI",
            dependencies: [
                "RipulCmsCore", "RipulCmsEngine", "RipulLiveActivity", "RipulThemeKit", "RipulUI",
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
            ]
        ),
        // Joins the chat and the renderer, the one part that knows both, and holds the chat's CMS
        // blocks. An app links it and imports it nowhere, so it does not compile again for a change
        // in the renderer: RipulParts finds it as the app runs.
        .target(name: "RipulCmsScreens", dependencies: ["RipulAgentCore", "RipulBuilds", "RipulCmsCore", "RipulCmsUI"]),
        .target(
            name: "RipulSites",
            dependencies: ["RipulAgentCore", "RipulCmsCore", "RipulCmsScreens", "RipulCmsUI", "RipulThemeKit"],
            resources: [.process("Resources/cms-block-catalogue.json"), .process("Resources/sites-pages.json"), .process("Resources/site-questions.json")]
        ),
        .target(name: "RipulDevTools", dependencies: ["RipulAgentCore", "RipulCmsScreens", "RipulCmsUI", "RipulCmsCore", "RipulSites", "RipulThemeKit"]),
        .testTarget(name: "RipulSitesTests", dependencies: ["RipulAgentCore", "RipulCmsUI", "RipulCmsCore", "RipulSites", "RipulDevTools"]),
        .target(name: "RipulTestSupport", path: "Tests/Support"),
        .testTarget(
            name: "RipulAgentTests",
            dependencies: ["RipulAgent", "RipulWidgets", "RipulTestSupport"]
        ),
        // A CMS site's values, expressions, formats and layout nodes: Foundation only.
        .target(name: "RipulCmsCore"),
        // What reads a site's backend from the phone by its operations library: the same in the
        // app and in a widget extension, so it links nothing of the app.
        .target(name: "RipulCmsEngine", dependencies: ["CmsQuickJS", "RipulCmsCore"]),
        .target(name: "RipulWidgets", dependencies: ["RipulCmsCore", "RipulCmsEngine"], resources: [.copy("PrivacyInfo.xcprivacy")]),
        .target(name: "RipulSubscriptions", dependencies: ["RipulCmsCore"]),
        .target(name: "RipulCalendar", dependencies: ["RipulCmsCore"]),
        .target(name: "RipulCommands"),
        .target(name: "RipulLiveActivity"),
        .target(
            name: "RipulThemeKit",
            // The theme keeps the person's choice of theme in UserDefaults, and says so.
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "RipulThemeKitTests",
            dependencies: ["RipulThemeKit", "RipulTestSupport"]
        ),
        .plugin(name: "RipulThemeRedirect", capability: .buildTool()),
        .testTarget(
            name: "RipulCommandsTests",
            dependencies: ["RipulCommands"]
        ),
    ]
)
