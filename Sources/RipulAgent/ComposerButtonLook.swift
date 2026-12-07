import Foundation
import Observation
import SwiftUI

/// How the two-row composer's buttons and @ pills draw their shape when they are not glass
/// (`NativeChatPerformance.composerFilledButtons`, the "filled" style of `GlassCircleModifier`
/// and `GlassPillModifier`). Every look is a plain fill or a hairline: no glass, shadow, blur or
/// mask, so none gives the render server a backdrop to capture as messages move under it.
/// Peter asked for more definition than the 10% fill gave (17 November 2026), was shown the
/// looks side by side in dark and light (each drew the same 61 offscreen passes a frame), and
/// chose `fillRing`, the default. `ripul://perf?composerButtonLook=<look>` sets it, live.
public enum ComposerButtonLook: String, CaseIterable, Sendable {
    /// The text colour at 10%: the look before 17 November 2026.
    case faint
    /// The system's tertiary fill, which holds its contrast in light and dark.
    case fill
    /// No fill, a 1 pt hairline in the separator colour.
    case ring
    /// The fill and the hairline together: Peter's choice, the default.
    case fillRing
    /// `fillRing` for every button, and the main action (the microphone, send when it shows)
    /// filled with the accent, its glyph white.
    case accent

    /// A new key with the default, so a look stored from a perf link while the looks were
    /// compared (`ripul.composerButtonLook`) does not outlast Peter's choice.
    public static let storageKey = "ripul.composerButtonLook.chosen"
    public static let defaultLook: ComposerButtonLook = .fillRing

    /// Stores a look by name; an unknown name goes back to the default.
    @MainActor
    public static func set(_ name: String) {
        let look = ComposerButtonLook(rawValue: name) ?? defaultLook
        UserDefaults.standard.set(look.rawValue, forKey: storageKey)
        ComposerButtonLookStore.shared.look = look
    }

    static var stored: ComposerButtonLook {
        UserDefaults.standard.string(forKey: storageKey).flatMap(ComposerButtonLook.init(rawValue:)) ?? defaultLook
    }

    /// The switches measured before the filled buttons were chosen. Stored on a phone, each
    /// took the buttons' shapes away entirely: Peter's Duo showed no circles and no @ capsule
    /// on 17 November 2026 while the 15 showed them. The filled look now wins over them in the
    /// composer, and they are cleared once. `composerOneGlass` was cleared too on 17 November
    /// 2026, which took Peter's one-glass frosting away and brought his scroll hitches back; it
    /// is now on by default under a new key, and only reported here.
    static let oldSwitches: [NativeChatPerformance.Option] = [.composerPlain, .composerPlainButtons]
    static let oldSwitchesClearedKey = "ripul.composerButtonLook.oldSwitchesCleared"

    /// Clears the old switches once, and writes the composer's state to the perf journal as
    /// `[COMPOSER]` at each launch, so a phone's look can be read back without touching it.
    public static func clearOldSwitchesOnce() {
        let defaults = UserDefaults.standard
        let found = oldSwitches.compactMap { option in
            defaults.object(forKey: option.key).map { "\(option.rawValue)=\($0)" }
        }
        let clearing = !defaults.bool(forKey: oldSwitchesClearedKey)
        if clearing {
            for option in oldSwitches { defaults.removeObject(forKey: option.key) }
            defaults.set(true, forKey: oldSwitchesClearedKey)
        }
        let all = defaults.object(forKey: NativeChatPerformance.allKey).map { "\($0)" } ?? "default"
        PerfJournal.append("[COMPOSER] look=\(stored.rawValue) filled=\(NativeChatPerformance.isEnabled(.composerFilledButtons)) all=\(all) oneGlass=\(NativeChatPerformance.isEnabled(.composerOneGlass)) old=[\(found.joined(separator: ","))]\(clearing && !found.isEmpty ? " cleared" : "")")
    }
}

/// The look as views read it, so a change redraws the composer at once.
@MainActor
@Observable
public final class ComposerButtonLookStore {
    public static let shared = ComposerButtonLookStore()
    public var look: ComposerButtonLook = ComposerButtonLook.stored

    private init() {}
}

/// The backing a non-glass composer button or pill draws for the current look.
struct ComposerButtonBacking<S: InsettableShape>: View {
    let shape: S
    /// The microphone or send button: filled with the accent in the `accent` look.
    var main = false

    var body: some View {
        switch ComposerButtonLookStore.shared.look {
        case .faint:
            shape.fill(.ripul(.text).opacity(0.1))
        case .fill:
            shape.fill(Color.ripul(system: .tertiarySystemFill))
        case .ring:
            shape.strokeBorder(Color.ripul(system: .separator), lineWidth: 1)
        case .fillRing:
            ring
        case .accent:
            if main {
                shape.fill(Color.accentColor)
            } else {
                ring
            }
        }
    }

    private var ring: some View {
        shape.fill(Color.ripul(system: .tertiarySystemFill))
            .overlay(shape.strokeBorder(Color.ripul(system: .separator), lineWidth: 1))
    }
}

extension ComposerButtonLook {
    /// The glyph colour of the composer's main action: white on the accent fill, else `normal`.
    @MainActor
    static func mainGlyph(_ normal: Color, style: String?) -> Color {
        style == "filledMain" && ComposerButtonLookStore.shared.look == .accent ? Color.ripul(system: .white) : normal
    }
}
