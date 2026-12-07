#if os(iOS)
import UIKit
import SwiftUI

// MARK: - Generic style-kind editor (a framework artefact for ANY style kind)
//
// One pushed editor screen per named style, generated entirely from the kind's registered
// knob schema (`RipulStyleKind.knobs`) and slots (`RipulStyleKind.slots`): a live example
// on top (the host's preview closure, re-rendered on every edit via
// `RipulThemeEngine.mergedStyle` / `mergedResolved`), a scrolling knob list below
// (Inherit/Set semantics — the style stays sparse). Field capsules, disclosure panels, and
// every FUTURE style kind get this screen from one init — there is no per-kind UI.
//
// The view is dumb chrome: it owns the working knob dict and reports every change through
// `onChange`. The HOST owns persistence (map the dict to its theme value, apply — including
// copy-on-write for built-in styles) and the preview component.
//
// `RipulStyleKnobRows` is the row rendering on its own — stateless, schema-driven — so a
// host can embed the SAME Inherit/Set rows inline (e.g. per-element override sections in
// its theme hub) without reimplementing the idiom.

// MARK: - Knob + slot rows (the reusable row set)

/// Schema-driven style rows for use inside a `Form`/`Section`: one row per slot (a style
/// picker over the slot kind's library) then one per knob (Inherit/Set semantics — the
/// dict stays sparse). Stateless: the parent owns the dict and receives every change.
@available(iOS 16.0, *)
@MainActor
public struct RipulStyleKnobRows: View {
    let knobs: [RipulStyleKnob]
    let slots: [RipulStyleSlot]
    let working: [String: RipulKnob]
    /// What each knob resolves to for this element RIGHT NOW. Where `working` has no entry,
    /// this is by definition the INHERITED value — so a row can show what it is inheriting
    /// instead of the word "Inherit" and nothing else. Pass the engine's resolved style for
    /// the element; empty falls back to each knob's schema constant, as before.
    let inherited: [String: RipulKnob]
    let onChange: ([String: RipulKnob]) -> Void

    public init(knobs: [RipulStyleKnob], slots: [RipulStyleSlot] = [],
                working: [String: RipulKnob],
                inherited: [String: RipulKnob] = [:],
                onChange: @escaping ([String: RipulKnob]) -> Void) {
        self.knobs = knobs
        self.slots = slots
        self.working = working
        self.inherited = inherited
        self.onChange = onChange
    }

    /// The value a row should DISPLAY and seed from when the knob is unset: what the element
    /// actually inherits, else the knob's schema constant.
    private func inheritedString(_ knob: RipulStyleKnob, _ fallback: String) -> String {
        inherited[knob.key]?.string ?? fallback
    }
    private func inheritedNumber(_ knob: RipulStyleKnob, _ fallback: Double) -> Double {
        inherited[knob.key]?.number ?? fallback
    }

    public var body: some View {
        ForEach(slots) { slot in slotRow(slot) }
        ForEach(knobs) { knob in row(knob) }
    }

    // MARK: slot rows (composite parts — a pointer into another kind's style library)

    /// One slot = one picker over the target kind's style library. "Inherit" leaves the
    /// pointer unset (the element cascade or the slot's registered default decides). The
    /// choice lands in the dict as a string knob keyed by the slot's name — the document's
    /// slot-reference shape.
    private func slotRow(_ slot: RipulStyleSlot) -> some View {
        RipulPicker(slot.label, selection: Binding<String?>(
            get: { working[slot.name]?.string },
            set: { set(slot.name, $0.map { .string($0) }) })) {
            Text("Inherit").tag(String?.none)
            ForEach(RipulThemeEngine.allStyleNames(kind: slot.kind), id: \.self) { name in
                Text(name).tag(String?.some(name))
            }
        }
    }

    // MARK: knob rows (Inherit/Set semantics — sparse by construction)

    @ViewBuilder private func row(_ knob: RipulStyleKnob) -> some View {
        switch knob.kind {
        case .number(let range, let fallback, let format):
            numberRow(knob, range: range, fallback: fallback, format: format)
        case .options(let options):
            RipulPicker(knob.label, selection: Binding<String?>(
                get: { working[knob.key]?.string },
                set: { set(knob.key, $0.map { .string($0) }) })) {
                Text("Inherit").tag(String?.none)
                ForEach(options, id: \.raw) { option in
                    Text(option.label).tag(String?.some(option.raw))
                }
            }
        case .bool:
            RipulPicker(knob.label, selection: Binding<Bool?>(
                get: { working[knob.key]?.bool },
                set: { set(knob.key, $0.map { .bool($0) }) })) {
                Text("Inherit").tag(Bool?.none)
                Text("On").tag(Bool?.some(true))
                Text("Off").tag(Bool?.some(false))
            }
        case .color(let fallback):
            colorRow(knob, fallback: fallback)
        case .text(let fallback, let multiline):
            textRow(knob, fallback: fallback, multiline: multiline)
        }
    }

    /// A free-text knob: the toggle flips Inherit (unset) ↔ Set, and the field edits the
    /// pinned string. Unset shows the inherited text greyed, so the row always reflects
    /// what the element actually renders.
    @ViewBuilder private func textRow(_ knob: RipulStyleKnob, fallback: String,
                                      multiline: Bool) -> some View {
        let isSet = working[knob.key] != nil
        let inheritedText = inheritedString(knob, fallback)
        let binding = Binding(
            get: { working[knob.key]?.string ?? inheritedText },
            set: { set(knob.key, .string($0)) })
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(knob.label)
                Spacer()
                if !isSet { Text("Inherit").font(.caption2).foregroundColor(.secondary) }
                Toggle("", isOn: Binding(
                    get: { isSet },
                    set: { on in set(knob.key, on ? .string(inheritedText) : nil) }))
                    .labelsHidden()
            }
            if isSet {
                if multiline {
                    TextEditor(text: binding)
                        .frame(minHeight: 72)
                        .font(.callout)
                } else {
                    TextField(knob.label, text: binding)
                        .textFieldStyle(.roundedBorder)
                }
            } else if !inheritedText.isEmpty {
                Text(inheritedText)
                    .font(.callout).foregroundColor(.secondary)
                    .lineLimit(multiline ? 4 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A colour knob: the toggle flips Inherit (unset) ↔ Set, and the picker edits the
    /// pinned `#RRGGBB`. Shows the INHERITED colour while unset, so the swatch always
    /// reflects what the element actually renders.
    private func colorRow(_ knob: RipulStyleKnob, fallback: String) -> some View {
        let current = working[knob.key]?.string ?? inheritedString(knob, fallback)
        return HStack {
            ColorPicker(selection: Binding(
                get: { SwiftUI.Color(UIColor(ripulHexString: current) ?? .magenta) },
                set: { set(knob.key, .string(UIColor($0).ripulHexString)) }),
                supportsOpacity: false) {
                HStack {
                    Text(knob.label)
                    if working[knob.key] == nil {
                        Text("Inherit").font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
            Toggle("", isOn: Binding(
                get: { working[knob.key] != nil },
                set: { on in set(knob.key, on ? .string(current) : nil) }))
                .labelsHidden()
        }
    }

    private func numberRow(_ knob: RipulStyleKnob, range: ClosedRange<Double>,
                           fallback: Double, format: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(knob.label)
                Spacer()
                if let value = working[knob.key]?.number {
                    Text(String(format: format, value))
                        .foregroundColor(.secondary).monospacedDigit()
                } else {
                    // Show what it inherits, not just that it inherits.
                    Text("Inherit · " + String(format: format, inheritedNumber(knob, fallback)))
                        .foregroundColor(.secondary).monospacedDigit()
                }
                Toggle("", isOn: Binding(
                    get: { working[knob.key] != nil },
                    set: { on in set(knob.key, on ? .number(inheritedNumber(knob, fallback)) : nil) }))
                    .labelsHidden()
            }
            if let value = working[knob.key]?.number {
                Slider(value: Binding(
                    get: { value },
                    set: { set(knob.key, .number($0)) }), in: range)
            }
        }
    }

    private func set(_ key: String, _ value: RipulKnob?) {
        var next = working
        next[key] = value
        onChange(next)
    }
}

// MARK: - The pushed named-style editor

@available(iOS 16.0, *)
@MainActor
public struct RipulStyleKindEditorView<Preview: View, Footer: View>: View {
    let title: String
    let knobs: [RipulStyleKnob]
    /// The kind's slots (composite kinds). Each renders as a style picker in a "Parts"
    /// section — Inherit, or a named style of the slot's kind — stored in the working dict
    /// as a string knob keyed by the slot's name (the document's slot-reference shape).
    let slots: [RipulStyleSlot]
    let onChange: ([String: RipulKnob]) -> Void
    let preview: ([String: RipulKnob]) -> Preview
    let footerSections: () -> Footer
    /// The component's author-declared namespace (from its scope's `path`), shown as a
    /// breadcrumb above the preview — where in the app this component logically lives.
    let namespace: [String]
    @State private var working: [String: RipulKnob]

    /// - title: nav title — typically the style name (or "Floating · built-in").
    /// - knobs: the kind's knob schema (from registration).
    /// - slots: the kind's slots (from registration); default none.
    /// - initial: the style's CURRENT sparse knobs (user style, or the built-in's for CoW).
    /// - onChange: called with the full working dict after every edit.
    /// - preview: host's live example — receives the working dict (merge over the default
    ///   tier with `RipulThemeEngine.mergedStyle` — or `mergedResolved` for composites —
    ///   inside the closure). PINNED: always on screen while the knobs scroll beneath it.
    /// - namespace: the previewed element's scope path — shown as a breadcrumb.
    /// - footerSections: optional host actions (Reset to built-in / Delete style).
    public init(title: String, knobs: [RipulStyleKnob], slots: [RipulStyleSlot] = [],
                initial: [String: RipulKnob],
                onChange: @escaping ([String: RipulKnob]) -> Void,
                @ViewBuilder preview: @escaping ([String: RipulKnob]) -> Preview,
                namespace: [String] = [],
                @ViewBuilder footerSections: @escaping () -> Footer = { EmptyView() }) {
        self.title = title
        self.knobs = knobs
        self.slots = slots
        self.onChange = onChange
        self.preview = preview
        self.namespace = namespace
        self.footerSections = footerSections
        _working = State(initialValue: initial)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // PINNED preview header — the example stays on screen while the knobs scroll.
            // fixedSize(vertical:) pins it to the content's IDEAL height: previewed
            // components (the DisclosurePanel especially) often carry maxHeight: .infinity
            // for their in-app layout context, which would otherwise balloon the header to
            // half the screen. The header hugs the component; the Form gets the rest.
            VStack(alignment: .leading, spacing: 6) {
                if !namespace.isEmpty {
                    Text(namespace.joined(separator: " › "))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
                preview(working)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(.bar)
            Divider()
            // Scrolling rows beneath — the shared row set, split so composite parts lead.
            Form {
                if !slots.isEmpty {
                    Section(themed: "Parts") {
                        RipulStyleKnobRows(knobs: [], slots: slots, working: working,
                                           onChange: apply)
                    }
                }
                Section {
                    RipulStyleKnobRows(knobs: knobs, working: working, onChange: apply)
                } footer: { RipulSectionFooter {
                    Text("Every knob starts on Inherit — set only what this style changes.")
                } }
                footerSections()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func apply(_ next: [String: RipulKnob]) {
        working = next
        onChange(next)
    }
}

// MARK: - Registry-driven convenience

@available(iOS 16.0, *)
extension RipulStyleKindEditorView where Preview == AnyView {
    /// The editor for a named style of `kind`, previewed from the REGISTRY — no per-call
    /// preview closure. The live example re-renders on every edit by merging the working
    /// knobs over the kind's default tier (`RipulStylePreviews.view(kind:element:working:)`),
    /// and the breadcrumb comes from the previewed scope's registered path.
    ///
    /// This is the form a generic hub uses: everything it needs is registration data.
    public init(kind: RipulStyleKind, styleName: String, initial: [String: RipulKnob],
                title: String? = nil,
                onChange: @escaping ([String: RipulKnob]) -> Void,
                @ViewBuilder footerSections: @escaping () -> Footer = { EmptyView() }) {
        let element = kind.previewElement ?? ""
        let namespace = kind.scopes.first { $0.id == element }?.path ?? kind.path
        self.init(title: title ?? styleName,
                  knobs: kind.knobs, slots: kind.slots, initial: initial,
                  onChange: onChange,
                  preview: { working in
                      RipulStylePreviews.view(kind: kind.name, element: element, working: working)
                          ?? AnyView(EmptyView())
                  },
                  namespace: namespace,
                  footerSections: footerSections)
    }
}
#endif
