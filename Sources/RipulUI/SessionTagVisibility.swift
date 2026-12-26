import Foundation

/// Old internal links stay hidden in tag pickers; existing metadata is preserved.
package enum SessionTagVisibility {
    package static func isInternal(_ tag: String) -> Bool { tag.hasPrefix("plan:") }
    package static func userTags(_ tags: [String]) -> [String] { tags.filter { !isInternal($0) } }
}
