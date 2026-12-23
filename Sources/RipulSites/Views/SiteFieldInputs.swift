#if os(iOS)
import SwiftUI
import RipulAgent

/// A box to type in, the same on both platforms: the Mac's own rounded field is too tall for a side panel.
private struct SiteInputBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.ripul(SiteText.label))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.ripul(system: .tertiarySystemFill), in: .rect(cornerRadius: 7))
    }
}

struct SiteTextField: View {
    var placeholder: String?
    @Binding var text: String
    var isMultiline = false
    var isCode = false
    /// As it was when it came up. A box that turned into the other kind as its words grew would lose the keyboard.
    @State private var isTall: Bool?
    @FocusState private var isTyping: Bool

    var body: some View {
        Group {
            if isTall ?? isMultiline {
                TextField(placeholder ?? "", text: $text, axis: .vertical).lineLimit(2...10)
            } else {
                TextField(placeholder ?? "", text: $text)
            }
        }
        .onAppear { isTall = isMultiline }
        .monospaced(isCode)
        .autocorrectionDisabled(isCode)
        .textInputAutocapitalization(isCode ? .never : .sentences)
        .focused($isTyping)
        .modifier(SiteInputBox())
        // The words are a thin line in it, and a finger lands anywhere on it.
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
    }
}

/// One of several names, in a box that opens a menu. The system's own pop-up button is as wide as its
/// longest choice, which in a side panel pushes the setting's name out and runs off the edge.
struct SitePopUp: View {
    let options: [(value: String, label: String)]
    let current: String
    /// What choosing nothing is called, where that is a choice.
    let none: String?
    let pick: (String) -> Void

    private var choices: [(value: String, label: String)] {
        var out = none.map { [("", $0)] } ?? []
        // One that is no longer there is shown, not silently dropped.
        if !current.isEmpty, !options.contains(where: { $0.value == current }) { out.append((current, "\(current) (missing)")) }
        return out + options
    }

    var body: some View {
        RipulMenu {
            RipulMenuPicker(selection: Binding(get: { current }, set: pick)) {
                ForEach(choices, id: \.value) { Text(verbatim: $0.label).tag($0.value) }
            } label: { EmptyView() }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: choices.first { $0.value == current }?.label ?? "Choose").foregroundStyle(.ripul(.text)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary))
            }
            .modifier(SiteInputBox())
            .contentShape(Rectangle())
        }
        .modifier(SitePlainMenu())
    }
}

/// A number that can be typed, stepped, or left to its default.
struct SiteNumberField: View {
    let value: CmsJSON?
    let range: ClosedRange<Double>
    let step: Double
    let set: (CmsJSON?) -> Void
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    private var number: Double? { value?.doubleValue ?? value?.stringValue.flatMap(Double.init) }

    var body: some View {
        HStack(spacing: 6) {
            TextField("Auto", text: $typed)
                .multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation)
                .focused($isTyping)
                .frame(width: 56)
                .modifier(SiteInputBox())
                .onSubmit(use)
                .onChange(of: isTyping) { _, typing in if !typing { use() } }
            Stepper("", value: Binding(get: { number ?? 0 }, set: { set(.number(min(max($0, range.lowerBound), range.upperBound))) }), in: range, step: step)
                .labelsHidden()
        }
        .onAppear(perform: show)
        .onChange(of: value) { if !isTyping { show() } }
    }

    private func show() { typed = value?.displayString ?? "" }

    private func use() {
        let words = typed.trimmingCharacters(in: .whitespaces)
        if words.isEmpty { set(nil) }
        else if words.hasPrefix("@") { set(.string(words)) }  // read from the site's data
        else if let number = Double(words.replacingOccurrences(of: ",", with: ".")) { set(.number(min(max(number, range.lowerBound), range.upperBound))) }
        show()
    }
}

/// A size as CSS writes it, with the everyday ones a tap away.
struct SiteSizeField: View {
    @Binding var text: String
    var placeholder: String?

    private static let everyday = ["auto", "100%", "50%", "4px", "8px", "12px", "16px", "24px", "32px", "48px", "200px", "320px"]

    var body: some View {
        HStack(spacing: 6) {
            SiteTextField(placeholder: placeholder ?? "auto", text: $text, isCode: true)
            RipulMenu {
                ForEach(Self.everyday, id: \.self) { size in Button(size) { text = size } }
            } label: {
                Image(systemName: "chevron.up.chevron.down").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).frame(width: 24, height: 28).contentShape(Rectangle())
            }
        }
    }
}

/// The theme's colours first, by name, so a page follows the theme; any other colour after.
struct SiteColourField: View {
    let value: String?
    let workspace: SiteWorkspace
    let set: (String?) -> Void

    var body: some View {
        let colours = workspace.colours
        HStack(spacing: 8) {
            RipulMenu {
                Button("Default", systemImage: value == nil ? "checkmark" : "circle.slash") { set(nil) }
                ForEach(colours, id: \.name) { colour in
                    Button { set(colour.name) } label: {
                        Label {
                            Text(verbatim: colour.label)
                        } icon: {
                            Image(uiImage: Self.dot(colour.colour, isChosen: value == colour.name))
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(shown(colours) ?? .clear)
                        .overlay { Circle().strokeBorder(Color.ripul(.separator)) }
                        .frame(width: 18, height: 18)
                    Text(verbatim: colours.first { $0.name == value }?.label ?? value ?? "Default")
                        .font(.ripul(SiteText.label))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            ColorPicker("", selection: Binding(get: { shown(colours) ?? .white }, set: { set(Self.hex($0)) }), supportsOpacity: true) // theme-exempt: a colour of the site's own
                .labelsHidden()
        }
    }

    private func shown(_ colours: [SiteWorkspace.Colour]) -> Color? {
        guard let value else { return nil }
        return colours.first { $0.name == value }?.colour ?? CmsCss.color(value)
    }

    private static func dot(_ colour: Color, isChosen: Bool) -> UIImage {
        let size = CGSize(width: 18, height: 18)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(colour).setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)).fill()
            if isChosen { UIImage(systemName: "checkmark")?.withTintColor(.white).draw(in: CGRect(x: 4, y: 5, width: 10, height: 8)) } // theme-exempt: a tick on the site's own colour
        }
        .withRenderingMode(.alwaysOriginal)
    }

    static func hex(_ colour: Color) -> String {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(colour).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let parts = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        let hex = String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
        return alpha > 0.995 ? hex : hex + String(format: "%02X", Int((alpha * 255).rounded()))
    }
}

/// A list of items, each with settings of its own: opened one at a time, moved, copied and removed.
struct SiteItemList: View {
    let field: SiteBlockCatalogue.Field
    /// The settings one of them has.
    let fields: (CmsJSON) -> [SiteBlockCatalogue.Field]
    let new: [String: CmsJSON]
    let path: [SiteKey]
    let items: [CmsJSON]
    let context: SiteFieldContext
    @State private var open: Int?

    private var name: String { field.itemName ?? "Item" }

    private func use(_ next: [CmsJSON], _ what: String) { context.set(path, to: .array(next), name: "\(what) \(name)") }

    /// A tap on the page picks one of these, and so does one here.
    private var arePicked: Bool { path == ["props", "items"] && CmsBlockPlaces.itemised.contains(context.site.block(context.ref)?.string("type") ?? "") }

    var body: some View {
        let arePicked = arePicked
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if arePicked {
                    line(index, item, picked: SiteItem(SitePart(path: path + [.index(index)]), in: context.site.block(context.ref)))
                } else {
                    DisclosureGroup(isExpanded: Binding(get: { open == index }, set: { open = $0 ? index : nil })) {
                        if open == index {
                            // The item's own keys too, so one the others don't have is not hidden.
                            SiteFieldGroup(fields: fields(item), path: path + [.index(index)], context: context).padding(.leading, 8).padding(.top, 6)
                        }
                    } label: { line(index, item, picked: nil) }
                        .tint(.ripul(.textTertiary))
                }
            }
            if items.count < field.maxItems ?? .max {
                Button("Add \(name)", systemImage: "plus") {
                    use(items + [SiteDocument.newItem(new)], "Add")
                    if arePicked { context.workspace.editor.selectedPart = SitePart(path: path + [.index(items.count)]) } else { open = items.count }
                }
                .font(.ripul(SiteText.label))
            }
        }
    }

    private func line(_ index: Int, _ item: CmsJSON, picked: SiteItem?) -> some View {
        HStack(spacing: 6) {
            let title = Text(verbatim: picked.map { context.workspace.title(of: $0, in: context.ref) } ?? SiteBlockCatalogue.Field.itemTitle(item, at: index, name: field.itemName))
                .font(.ripul(SiteText.label))
                .foregroundStyle(.ripul(.text))
                .lineLimit(1)
            if let picked {
                Button { context.workspace.editor.selectedPart = picked.part } label: {
                    HStack(spacing: 6) {
                        title
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary))
                    }
                    .frame(minHeight: SiteRow.arrow)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                title
                Spacer(minLength: 0)
            }
            RipulMenu { menu(index) } label: {
                Image(systemName: "ellipsis").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textTertiary)).frame(width: 26, height: 22).contentShape(Rectangle())
            }
        }
    }

    @ViewBuilder
    private func menu(_ index: Int) -> some View {
        if index > 0 { Button("Move Up", systemImage: "arrow.up") { move(index, to: index - 1) } }
        if index < items.count - 1 { Button("Move Down", systemImage: "arrow.down") { move(index, to: index + 1) } }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            var next = items
            next.insert(SiteDocument.freshItem(items[index]), at: index + 1)
            use(next, "Duplicate")
        }
        if items.count > field.minItems ?? 0 {
            Button("Delete", systemImage: "trash", role: .destructive) {
                var next = items
                next.remove(at: index)
                open = nil
                use(next, "Delete")
            }
        }
    }

    private func move(_ index: Int, to place: Int) {
        var next = items
        next.swapAt(index, place)
        if open == index { open = place }
        use(next, "Move")
    }
}

/// A list of plain words.
struct SiteWordList: View {
    let words: [String]
    let set: ([String]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                HStack(spacing: 6) {
                    SiteTextField(text: Binding(get: { word }, set: { var next = words; next[index] = $0; set(next) }))
                    remove { var next = words; next.remove(at: index); set(next) }
                }
            }
            Button("Add", systemImage: "plus") { set(words + [""]) }.font(.ripul(SiteText.label))
        }
    }

    private func remove(_ action: @escaping () -> Void) -> some View { SiteRemoveButton(action: action) }
}

/// Names and values, both the person's own.
struct SitePairList: View {
    let pairs: [String: CmsJSON]
    let set: ([String: CmsJSON]) -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(pairs.keys.sorted(), id: \.self) { key in
                HStack(spacing: 6) {
                    Text(verbatim: key).font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary)).lineLimit(1).frame(width: 86, alignment: .leading)
                    SiteTextField(text: Binding(get: { pairs[key]?.displayString ?? "" }, set: { var next = pairs; next[key] = .string($0); set(next) }))
                    SiteRemoveButton { var next = pairs; next.removeValue(forKey: key); set(next) }
                }
            }
            HStack(spacing: 6) {
                SiteTextField(placeholder: "New name", text: $name, isCode: true)
                Button("Add") {
                    var next = pairs
                    next[name] = .string("")
                    set(next)
                    name = ""
                }
                .font(.ripul(SiteText.label))
                .disabled(name.isEmpty || pairs[name] != nil)
            }
        }
    }
}

private struct SiteRemoveButton: View {
    let action: () -> Void

    var body: some View {
        Button("Remove", systemImage: "minus.circle", action: action)
            .labelStyle(.iconOnly)
            .font(.ripul(SiteText.label))
            .foregroundStyle(.ripul(.textTertiary))
            .buttonStyle(.plain)
    }
}
#endif
