import Foundation
import RipulCmsCore

#if os(iOS)

/// Builds `host:solutions_rows` for the `ripul-app` CMS `solutions` page.
package enum RipulSolutionsCmsHostDataBuilder {
    package struct Inputs: Equatable {
        package var showsTheme: Bool
        package var canManageSiteKeys: Bool
        package var showsBuilds: Bool
        package var showsSiteKeyAdmin: Bool
        package var canManageUsers: Bool
        package var canManageCms: Bool
        package var showsEndUserTesting: Bool
        package var isEndUserTestingEnabled: Bool

        package init(
            showsTheme: Bool,
            canManageSiteKeys: Bool,
            showsBuilds: Bool,
            showsSiteKeyAdmin: Bool,
            canManageUsers: Bool,
            canManageCms: Bool,
            showsEndUserTesting: Bool,
            isEndUserTestingEnabled: Bool
        ) {
            self.showsTheme = showsTheme
            self.canManageSiteKeys = canManageSiteKeys
            self.showsBuilds = showsBuilds
            self.showsSiteKeyAdmin = showsSiteKeyAdmin
            self.canManageUsers = canManageUsers
            self.canManageCms = canManageCms
            self.showsEndUserTesting = showsEndUserTesting
            self.isEndUserTestingEnabled = isEndUserTestingEnabled
        }
    }

    package static func build(_ inputs: Inputs) -> [String: [[String: CmsJSON]]] {
        var rows: [[String: CmsJSON]] = []

        func appendNav(
            id: String,
            title: String,
            subtitle: String,
            sfIcon: String,
            materialIcon: String,
            testId: String
        ) {
            rows.append([
                "id": .string(id),
                "rowKind": .string("nav"),
                "title": .string(title),
                "subtitle": .string(subtitle),
                "sfIcon": .string(sfIcon),
                "materialIcon": .string(materialIcon),
                "testId": .string(testId),
                "isOn": .string("false"),
                "nextChecked": .string("false"),
            ])
        }

        if inputs.showsTheme {
            appendNav(
                id: "theme",
                title: "Theme",
                subtitle: "Edit elements and text, then publish to the app",
                sfIcon: "paintpalette",
                materialIcon: "palette",
                testId: "SolutionManagement.theme"
            )
        }

        appendNav(
            id: "collections",
            title: "Tool Collections",
            subtitle: "Group tools; agents expand a group on demand",
            sfIcon: "folder.badge.gearshape",
            materialIcon: "folder_special",
            testId: "SolutionManagement.collections"
        )

        appendNav(
            id: "macros",
            title: "Macros",
            subtitle: "Recorded workflows; publish one to make it agent-callable",
            sfIcon: "record.circle",
            materialIcon: "radio_button_checked",
            testId: "SolutionManagement.macros"
        )

        appendNav(
            id: "viewExplorer",
            title: "Inspector",
            subtitle: "Inspect native and web elements; record macros",
            sfIcon: "viewfinder",
            materialIcon: "center_focus_strong",
            testId: "SolutionManagement.viewExplorer"
        )

        if inputs.canManageSiteKeys {
            appendNav(
                id: "contexts",
                title: "Solution Contexts",
                subtitle: "What a session can do — tools and prompt",
                sfIcon: "square.stack.3d.up",
                materialIcon: "layers",
                testId: "SolutionManagement.contexts"
            )

            appendNav(
                id: "viewContexts",
                title: "View Contexts",
                subtitle: "Tabs, chat features, and appearance",
                sfIcon: "rectangle.3.group",
                materialIcon: "view_quilt",
                testId: "SolutionManagement.viewContexts"
            )
        }

        if inputs.showsBuilds {
            appendNav(
                id: "builds",
                title: "Builds",
                subtitle: "Install a published build — history and release notes",
                sfIcon: "shippingbox",
                materialIcon: "inventory_2",
                testId: "SolutionManagement.builds"
            )
        }

        if inputs.showsSiteKeyAdmin && inputs.canManageSiteKeys {
            appendNav(
                id: "siteKeys",
                title: "Site Keys",
                subtitle: "Assign contexts to apps — allowed, default, surfaces",
                sfIcon: "key",
                materialIcon: "vpn_key",
                testId: "SolutionManagement.siteKeys"
            )

            appendNav(
                id: "models",
                title: "Models",
                subtitle: "The model catalog — pricing, tiers, defaults",
                sfIcon: "cube",
                materialIcon: "view_in_ar",
                testId: "SolutionManagement.models"
            )

            if inputs.canManageUsers {
                appendNav(
                    id: "users",
                    title: "Users",
                    subtitle: "Ripul accounts from Clerk — role, tier, usage",
                    sfIcon: "person.2",
                    materialIcon: "group",
                    testId: "SolutionManagement.users"
                )

                appendNav(
                    id: "messages",
                    title: "Messages",
                    subtitle: "Push a notification to people or teams",
                    sfIcon: "paperplane",
                    materialIcon: "send",
                    testId: "SolutionManagement.messages"
                )
            }

            appendNav(
                id: "voiceProfiles",
                title: "Voice Profiles",
                subtitle: "Speech config site keys bind to — voice, language, terms",
                sfIcon: "person.wave.2",
                materialIcon: "record_voice_over",
                testId: "SolutionManagement.voiceProfiles"
            )

            if inputs.canManageCms {
                appendNav(
                    id: "billing",
                    title: "Row Billing",
                    subtitle: "Bill CRM rows via Stripe — account, rules, prices",
                    sfIcon: "creditcard",
                    materialIcon: "credit_card",
                    testId: "SolutionManagement.billing"
                )
            }
        }

        if inputs.showsEndUserTesting {
            rows.append([
                "id": .string("endUserTesting"),
                "rowKind": .string("toggle"),
                "title": .string("Include end-user tools"),
                "subtitle": .string("Lend this dev agent the app's tools — this session only"),
                "sfIcon": .string("person.badge.key"),
                "materialIcon": .string("badge"),
                "testId": .string("SolutionManagement.endUserTesting"),
                "isOn": .string(inputs.isEndUserTestingEnabled ? "true" : "false"),
                "nextChecked": .string(inputs.isEndUserTestingEnabled ? "false" : "true"),
            ])
        }

        return ["host:solutions_rows": rows]
    }
}

#endif
