import SwiftUI

/// Ripul's own Liquid Glass, or, for measuring, an opaque fill of the same shape (15 November
/// 2026). On the 17 Pro Max a plain UIKit scroll view scrolled with no late frames, 8 offscreen
/// passes and 1 ms of GPU a frame; a Ripul room took 47 passes and 5 ms, its Settings list 29
/// and 3.3 ms, both with late frames. Claude, Codex and Antigravity agreed to measure the same
/// screens with the glass drawn opaque, the system tab bar left as it is.
/// `ripul://perf?opaqueGlass=on` (or `off`), from the next launch. Debug builds only: a store
/// build always draws the glass. `ripul://perf?opaqueGlassSites=top,composer` (or `default`)
/// draws only the named sites opaque, to find which glass costs a frame (20 November 2026: all
/// of it opaque took a Test iPhone 12's history scroll from 8.5 to 6.1 ms of GPU a frame). Sites:
/// top, composer, pill, lozenge, masthead, button, panel, toolstrip; and composerBacked, the
/// chat's ground under the composer's glass (it stays glass) so no message shows through.
public enum DebugGlass {
    static let defaultsKey = "ripul.debug.opaqueGlass"

    /// Whether this run draws Ripul's glass as opaque fills. Read once, at launch.
    public static let opaque: Bool = {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: defaultsKey)
        #else
        return false
        #endif
    }()

    static let sitesKey = "ripul.debug.opaqueGlassSites"

    /// The sites this run draws opaque while `opaque` is off. Read once, at launch.
    static let opaqueSites: Set<String> = {
        #if DEBUG
        let list = UserDefaults.standard.string(forKey: sitesKey) ?? ""
        return Set(list.split(separator: ",").map { String($0) })
        #else
        return []
        #endif
    }()

    package static func isOpaque(_ site: String) -> Bool { opaque || opaqueSites.contains(site) }

    /// The sites for the next launch; nil or empty draws them all as glass.
    public static func setOpaqueSites(_ list: String?) {
        if let list, !list.isEmpty { UserDefaults.standard.set(list, forKey: sitesKey) }
        else { UserDefaults.standard.removeObject(forKey: sitesKey) }
    }

    /// The setting for the next launch.
    public static func setOpaque(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: defaultsKey)
    }
}

@available(iOS 26.0, macOS 26.0, *)
extension View {
    /// `glassEffect(glass, in: shape)`, or an opaque fill of the shape while `DebugGlass.opaque`.
    @ViewBuilder
    package func ripulGlassEffect<S: Shape>(_ glass: Glass, in shape: S, site: String = "other") -> some View {
        if DebugGlass.isOpaque(site) {
            background(shape.fill(Color.ripul(.surface)))
        } else {
            glassEffect(glass, in: shape)
        }
    }
}
