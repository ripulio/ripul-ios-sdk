import Foundation
import SwiftUI

/// Pure mutation, allowlist, colour-hex, and preset helpers shared by the
/// native WYSIWYG View Context editor and unit tests.
enum RipulViewContextFeaturesMutator {
    static let allBubbleActionIDs: [String] = [
        "copy", "reply", "readAloud", "time", "quote", "pin", "fork", "add", "rawPanel"
    ]

    static let allPlusMenuItemIDs: [String] = NativeChatInputConfig.allPlusMenuItemIDs

    // MARK: - Bubble Actions

    static func isBubbleActionEnabled(_ id: String, in features: [String: Any]) -> Bool {
        NativeAllowlist.parse(features["bubbleActions"]).allows(id)
    }

    static func setBubbleAction(_ id: String, enabled: Bool, in features: inout [String: Any]) {
        var current = resolvedSet(from: features["bubbleActions"], allIDs: allBubbleActionIDs)
        if enabled {
            if !current.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) {
                current.append(id)
            }
        } else {
            current.removeAll { $0.caseInsensitiveCompare(id) == .orderedSame }
        }
        if current.isEmpty {
            features["bubbleActions"] = false
        } else if Set(current.map { $0.lowercased() }) == Set(allBubbleActionIDs.map { $0.lowercased() }) {
            features["bubbleActions"] = true
        } else {
            features["bubbleActions"] = current
        }
    }

    // MARK: - Composer "+" Menu Items

    static func isPlusMenuItemEnabled(_ id: String, in features: [String: Any]) -> Bool {
        NativeChatInputConfig.fromViewContextFeatures(features).allowsPlusItem(id)
    }

    static func setPlusMenuItem(_ id: String, enabled: Bool, in features: inout [String: Any]) {
        var current = resolvedSet(from: features["plusMenuItems"], allIDs: allPlusMenuItemIDs)
        let lower = id.lowercased()

        // Honour existing imageAttachments=false / chatInputShowQuickCommands=false
        // when transitioning from an implicit "all" list to an explicit allowlist.
        if features["plusMenuItems"] == nil || (features["plusMenuItems"] as? Bool) == true {
            if (features["imageAttachments"] as? Bool) == false {
                current.removeAll { $0.caseInsensitiveCompare("camera") == .orderedSame || $0.caseInsensitiveCompare("photos") == .orderedSame }
            }
            if (features["chatInputShowQuickCommands"] as? Bool) == false {
                current.removeAll { $0.caseInsensitiveCompare("quickCommands") == .orderedSame }
            }
        }

        if enabled {
            if !current.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) {
                current.append(id)
            }
            if lower == "camera" || lower == "photos" {
                features["imageAttachments"] = true
            } else if lower == "quickcommands" {
                features["chatInputShowQuickCommands"] = true
            }
        } else {
            current.removeAll { $0.caseInsensitiveCompare(id) == .orderedSame }
            if lower == "quickcommands" {
                features["chatInputShowQuickCommands"] = false
            }
            let hasImageItem = current.contains {
                $0.caseInsensitiveCompare("camera") == .orderedSame || $0.caseInsensitiveCompare("photos") == .orderedSame
            }
            if !hasImageItem, (lower == "camera" || lower == "photos") {
                features["imageAttachments"] = false
            }
        }

        if current.isEmpty {
            features["plusMenuItems"] = false
        } else if Set(current.map { $0.lowercased() }) == Set(allPlusMenuItemIDs.map { $0.lowercased() }) {
            features["plusMenuItems"] = true
        } else {
            features["plusMenuItems"] = current
        }
    }

    // MARK: - Presets

    /// Configures a clean end-user embedded experience: hides tools/thinking,
    /// keeps only Copy on bubbles, trims developer-only composer buttons
    /// (Context picker, Note, History, Artefact/Send Later/Quick Commands).
    static func applyCleanEndUserPreset(to features: inout [String: Any]) {
        features["hideToolCalls"] = true
        features["toolCallExpandable"] = false
        features["showThinkingPanels"] = false
        features["bubbleActions"] = ["copy"]
        features["userMessageNavigation"] = false
        features["respondentLabelMode"] = "custom"
        if (features["respondentLabelText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            features["respondentLabelText"] = "Assistant"
        }
        features["hideContextPickerButton"] = true
        features["hideNoteButton"] = true
        features["hidePromptHistoryButton"] = true
        features["hideAddButton"] = false
        features["hideMicButton"] = false
        features["imageAttachments"] = true
        features["chatInputShowQuickCommands"] = false
        features["plusMenuItems"] = ["camera", "photos", "newChat"]
        features["conversationModes"] = false
        features["chatInputLayout"] = "twoRow"
    }

    /// Restores full developer capabilities across stream and composer.
    static func applyDeveloperPreset(to features: inout [String: Any]) {
        features["hideToolCalls"] = false
        features["toolCallExpandable"] = true
        features["toolCallSummaryMode"] = "list"
        features["toolCallSummaryLayout"] = "chips"
        features["showThinkingPanels"] = true
        features["bubbleActions"] = true
        features["userMessageNavigation"] = true
        features["respondentLabelMode"] = "model"
        features["hideAddButton"] = false
        features["hidePromptHistoryButton"] = false
        features["hideContextPickerButton"] = false
        features["hideMicButton"] = false
        features["hideNoteButton"] = false
        features["hideSendButton"] = false
        features["imageAttachments"] = true
        features["chatInputShowQuickCommands"] = true
        features["plusMenuItems"] = true
        features["conversationModes"] = true
    }

    /// Clears colour and border-radius overrides back to host/system defaults.
    static func clearVisualOverrides(in features: inout [String: Any]) {
        let visualKeys = [
            "chatWindowBackgroundColor", "chatAreaBackgroundColor",
            "panelBackgroundColor", "userMessageBackgroundColor",
            "chatInputBackgroundColor", "chatInputBorderColor",
            "chatButtonColor", "chatButtonBackgroundColor",
            "chatBorderRadius",
            "welcomeBackgroundColor", "welcomeTextColor", "welcomePromptBackgroundColor",
            "mastheadBackgroundColor", "mastheadTextColor",
            "respondentLabelColor",
        ]
        for key in visualKeys {
            features.removeValue(forKey: key)
        }
    }

    // MARK: - CSS Hex Formatting

    static func cssHexString(red: Double, green: Double, blue: Double, alpha: Double = 1.0) -> String {
        let r = Int(round(min(max(red, 0), 1) * 255))
        let g = Int(round(min(max(green, 0), 1) * 255))
        let b = Int(round(min(max(blue, 0), 1) * 255))
        let a = Int(round(min(max(alpha, 0), 1) * 255))
        if a < 255 {
            return String(format: "#%02x%02x%02x%02x", r, g, b, a)
        }
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    // MARK: - Private

    private static func resolvedSet(from raw: Any?, allIDs: [String]) -> [String] {
        switch NativeAllowlist.parse(raw) {
        case .all:
            return allIDs
        case .none:
            return []
        case .only(let list):
            return list
        }
    }
}
