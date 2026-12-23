#if os(iOS)
import SwiftUI
import RipulAgent

/// A small box to type in, at the end of a line.
private struct SiteInputBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.ripul(SiteText.setting))
            #if targetEnvironment(macCatalyst)
            .padding(.horizontal, 6).frame(minHeight: 24)
            #else
            .padding(.horizontal, 10).frame(minHeight: 34)
            #endif
            .background(Color.ripul(system: .tertiarySystemFill), in: .rect(cornerRadius: 8, style: .continuous))
    }
}

/// Words to type, as they are: what they stand on is their line's.
struct SiteTextField: View {
    var placeholder: String?
    @Binding var text: String
    var isMultiline = false
    var isCode = false
    /// What isn't prose need not look like code.
    var isMonospaced: Bool?
    /// As it was when it came up. A box that turned into the other kind as its words grew would lose the keyboard.
    @State private var isTall: Bool?
    @FocusState private var isTyping: Bool

    var body: some View {
        Group {
            if isTall ?? isMultiline {
                TextField(placeholder ?? "", text: $text, axis: .vertical).lineLimit(1...10)
            } else {
                TextField(placeholder ?? "", text: $text)
            }
        }
        .onAppear { isTall = isMultiline }
        .textFieldStyle(.plain)
        .font(.ripul(SiteText.setting))
        .foregroundStyle(.ripul(.text))
        .monospaced(isMonospaced ?? isCode)
        .autocorrectionDisabled(isCode)
        .textInputAutocapitalization(isCode ? .never : .sentences)
        .focused($isTyping)
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
    }
}

/// One of several names. The whole line opens the menu, and the system's own is not used: it is as wide as
/// its longest choice, which in a panel this narrow pushes the setting's name out.
struct SitePopUp: View {
    let title: String
    let options: [(value: String, label: String)]
    let current: String
    /// What choosing nothing is called, where that is a choice.
    let none: String?
    /// It was chosen here, and isn't what stands by itself.
    let isSet: Bool
    let pick: (String) -> Void

    private var choices: [(value: String, label: String)] {
        var out = none.map { [("", $0)] } ?? []
        // One that is no longer there is shown, not silently dropped.
        if !current.isEmpty, !options.contains(where: { $0.value == current }) { out.append((current, "\(current) (missing)")) }
        return out + options
    }

    var body: some View {
        let now = choices.first { $0.value == current }?.label ?? "Choose"
        RipulMenu {
            RipulMenuPicker(selection: Binding(get: { current }, set: pick)) {
                ForEach(choices, id: \.value) { Text(verbatim: $0.label).tag($0.value) }
            } label: { EmptyView() }
        } label: {
            HStack(spacing: 6) {
                SiteSettingName(title)
                Spacer(minLength: 12)
                Text(verbatim: now).font(.ripul(SiteText.setting)).foregroundStyle(isSet ? .ripul(.text) : .ripul(.textSecondary)).lineLimit(1)
                SitePopUpArrows()
            }
            .contentShape(Rectangle())
        }
        .modifier(SitePlainMenu())
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: now))
    }
}

/// Says that more can be chosen from.
private struct SitePopUpArrows: View {
    var body: some View {
        Image(systemName: "chevron.up.chevron.down").font(.ripul(SiteText.small, weight: .medium)).imageScale(.small).foregroundStyle(.ripul(.textSecondary)).accessibilityHidden(true)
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
        HStack(spacing: 8) {
            TextField("Auto", text: $typed)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .keyboardType(.numbersAndPunctuation)
                .focused($isTyping)
                .frame(width: 46)
                .modifier(SiteInputBox())
                .contentShape(Rectangle())
                .onTapGesture { isTyping = true }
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
        // Left as it was found: what stands by itself isn't written down as if it had been chosen.
        guard typed != value?.displayString ?? "" else { return }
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
    /// It is the size of a gap, a corner or a line, and not of a thing.
    var isSpace = false

    private var everyday: [String] { isSpace ? ["0", "2px", "4px", "8px", "12px", "16px", "20px", "24px", "32px"] : ["auto", "100%", "50%", "44px", "120px", "200px", "320px", "480px"] }

    var body: some View {
        HStack(spacing: 6) {
            SiteTextField(placeholder: placeholder ?? "Auto", text: $text, isCode: true, isMonospaced: false).frame(minWidth: 40, maxWidth: 130).fixedSize(horizontal: true, vertical: false)
            RipulMenu {
                ForEach(everyday, id: \.self) { size in Button(size) { text = size } }
            } label: { SitePopUpArrows().frame(width: 22, height: 30).contentShape(Rectangle()) }
                .modifier(SitePlainMenu())
                .accessibilityLabel("Everyday sizes")
        }
        .modifier(SiteInputBox())
    }
}

/// The theme's colours first, by name, so a page follows the theme; any other colour after.
struct SiteColourField: View {
    let title: String
    let value: String?
    let isSet: Bool
    let workspace: SiteWorkspace
    let set: (String?) -> Void

    var body: some View {
        let colours = workspace.colours, now = shown(colours)
        HStack(spacing: 12) {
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
                HStack(spacing: 8) {
                    SiteSettingName(title)
                    Spacer(minLength: 12)
                    Text(verbatim: colours.first { $0.name == value }?.label ?? value ?? "Default")
                        .font(.ripul(SiteText.setting)).foregroundStyle(isSet ? .ripul(.text) : .ripul(.textSecondary)).lineLimit(1)
                    swatch(now)
                }
                .contentShape(Rectangle())
            }
            .modifier(SitePlainMenu())
            ColorPicker("Another colour", selection: Binding(get: { now ?? .white }, set: { set(Self.hex($0)) }), supportsOpacity: true) // theme-exempt: a colour of the site's own
                .labelsHidden()
        }
    }

    private func swatch(_ colour: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return shape.fill(colour ?? .clear)
            .overlay { shape.strokeBorder(colour == nil ? Color.ripul(.textTertiary) : Color.ripul(.separator), style: StrokeStyle(lineWidth: 1, dash: colour == nil ? [3, 3] : [])) }
            .frame(width: SiteRow.height * 0.64, height: SiteRow.height * 0.64)
    }

    private func shown(_ colours: [SiteWorkspace.Colour]) -> Color? {
        guard let value else { return nil }
        return colours.first { $0.name == value }?.colour ?? CmsCss.color(value)
    }

    private static func dot(_ colour: Color, isChosen: Bool) -> UIImage {
        let size = CGSize(width: 22, height: 22)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let dot = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
            UIColor(colour).setFill()
            dot.fill()
            // One as pale as the menu has an edge.
            UIColor.ripul(.separator).setStroke()
            dot.stroke()
            if isChosen { UIImage(systemName: "checkmark")?.withTintColor(.white).draw(in: CGRect(x: 5, y: 6, width: 12, height: 10)) } // theme-exempt: a tick on the site's own colour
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
#endif
