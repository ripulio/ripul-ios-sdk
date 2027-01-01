import SwiftUI

@available(iOS 16.0, macOS 14.0, *)
struct ComposerContextButton: View {
    @ObservedObject var store: RipulComposerContextStore
    let session: String?
    let options: [RipulComposerContext]
    let size: CGFloat
    /// "identity" inside the two-row composer's one glass (`composerOneGlass`).
    var glassStyle = "clear"
    var iconColor: Color? = nil
    var fillColor: Color? = nil
    @State private var preview: ComposerContextAttachmentDraft?
    @State private var error: String?
    @State private var loading = false
    @State private var captureTask: Task<Void, Never>?

    var body: some View {
        RipulMenu { MenuIcons {
            Section("App context") {
                ForEach(options.filter { $0.kind != .instruction }) { option in
                    Button { capture(option) } label: { Label(option.title, systemImage: option.systemImage) }
                }
            }
            if options.contains(where: { $0.kind == .instruction }) {
                Section("Shortcuts") {
                    ForEach(options.filter { $0.kind == .instruction }) { option in
                        Button { capture(option) } label: { Label(option.title, systemImage: option.systemImage) }
                    }
                }
            }
        }} label: {
            Image(systemName: loading ? "hourglass" : "text.badge.plus")
                .font(.ripulIcon(size: 18, weight: .medium))
                .foregroundStyle(iconColor ?? Color.ripul(.text))
                .frame(width: size, height: size)
                .background {
                    if let fillColor {
                        Circle().fill(fillColor)
                    }
                }
                .contentShape(Circle())
                .modifier(GlassCircleModifier(glassStyle: glassStyle))
        }
        .tint(iconColor ?? Color.ripul(.text))
        .menuStyle(.borderlessButton)
        .disabled(loading || options.isEmpty || session == nil)
        .accessibilityLabel("Add context")
        .accessibilityIdentifier("NativeChatInput.context")
        .help("Choose context to attach to your message")
        .ripulSheet(item: $preview) { draft in
            ComposerContextPreview(item: draft.item) { draft.attach($0) }
        }
        .ripulAlert("Context unavailable", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .onChange(of: session) { _ in captureTask?.cancel(); loading = false; preview = nil; error = nil }
        .onDisappear { captureTask?.cancel() }
    }

    private func capture(_ option: RipulComposerContext) {
        loading = true
        captureTask = Task { @MainActor in
            do {
                let draft = try await store.prepareAttachment(option, for: session)
                guard !Task.isCancelled else { return }
                preview = draft
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct ComposerContextChips: View {
    @ObservedObject var store: RipulComposerContextStore
    let session: String?
    @State private var preview: RipulContextAttachment?
    var body: some View {
        let items = store.attachments(for: session)
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        HStack(spacing: 4) {
                            Button { preview = item } label: {
                                Label(item.title, systemImage: item.isInstruction ? "text.badge.checkmark" : "rectangle.inset.filled")
                                    .lineLimit(1)
                                if item.duration == .conversation { Image(systemName: "repeat").ripulEvenIcon() }
                            }
                            .accessibilityLabel("Preview \(item.title), \(item.duration.rawValue)")
                            Button { store.remove(item.id, from: session) } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.ripul(.textSecondary)).ripulEvenLoneIcon()
                            }
                            .accessibilityLabel("Remove \(item.title)")
                        }
                        .ripulEvenButtons()
                        .buttonStyle(.plain)
                        .font(.ripul(.caption))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(.ripul(.textQuaternary), in: Capsule())
                    }
                }.padding(.horizontal, 8).padding(.top, 6)
            }
            .ripulSheet(item: $preview) { item in ComposerContextPreview(item: item) { store.attach($0, to: session) } }
            .onChange(of: session) { _ in preview = nil }
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct ComposerContextPreview: View {
    @Environment(\.dismiss) private var dismiss
    @State var item: RipulContextAttachment
    @State private var fallbackError: String?
    let attach: (RipulContextAttachment) -> Void
    private func selection(_ component: RipulScreenContextComponent) -> Binding<Bool> {
        Binding(get: { item.screen?.selected.contains(component) ?? false }, set: { enabled in
            guard var screen = item.screen, screen.available.contains(component) else { return }
            if enabled { screen.selected.insert(component) } else { screen.selected.remove(component) }
            item.screen = screen
        })
    }
    private func screenshot(_ data: Data) -> Image {
        #if os(iOS)
        Image(uiImage: UIImage(data: data) ?? UIImage())
        #elseif os(macOS)
        Image(nsImage: NSImage(data: data) ?? NSImage())
        #endif
    }
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Review what will be attached. Nothing is sent until you send a message.")
                    .font(.ripul(.subheadline)).foregroundStyle(.ripul(.textSecondary))
                if item.isInstruction {
                    RipulPicker("Include with", selection: $item.duration) {
                        ForEach(RipulContextAttachment.Duration.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } else {
                    Label("Snapshot for the next message", systemImage: "clock")
                        .font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if let screen = item.screen {
                            Text(screen.appDescription).ripulText().font(.ripul(.subheadline))
                            ForEach(RipulScreenContextComponent.allCases.filter { screen.available.contains($0) }, id: \.self) { component in
                                Toggle(component == .instrumentedText && item.optionID == "ripul.selectedElement" ? "Element description" : component.title, isOn: selection(component))
                                    .accessibilityIdentifier("ComposerContext.\(component.rawValue)")
                            }
                            if screen.available.isEmpty {
                                Text("No screen content is available with this app's context settings.").foregroundStyle(.ripul(.textSecondary))
                            }
                            if screen.selected.contains(.instrumentedText), let text = screen.instrumentedText {
                                Text(text).ripulText().textSelection(.enabled)
                            }
                            if screen.selected.contains(.screenshot), let data = screen.screenshotJPEG {
                                screenshot(data).resizable().scaledToFit().frame(maxHeight: 420)
                                    .accessibilityLabel("Screenshot that will be attached")
                            }
                            if screen.selected.contains(.fallbackText) {
                                if let text = screen.fallbackText { Text(text).ripulText().textSelection(.enabled) }
                                else if let fallbackError { Text(fallbackError).foregroundStyle(.ripul(.textSecondary)) }
                                else { ProgressView("Reading screen text…") }
                            }
                        } else {
                            Text(item.content).ripulText().textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: item.screen?.selected.contains(.fallbackText) ?? false) {
                    guard let snapshot = item.screen, snapshot.selected.contains(.fallbackText), snapshot.fallbackText == nil else { return }
                    fallbackError = nil
                    do {
                        let text = try await snapshot.recognizeFallback()
                        guard !Task.isCancelled else { return }
                        item.screen?.fallbackText = text
                    } catch {
                        guard !Task.isCancelled else { return }
                        fallbackError = "Screen text could not be read. Turn this option off or toggle it to retry."
                    }
                }
            }
            .padding()
            .navigationTitle(item.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Attach") { attach(item); dismiss() }.fontWeight(.semibold)
                        .accessibilityIdentifier("ComposerContext.attach")
                        .disabled(item.screen.map { !$0.canAttach } ?? false)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 520, minHeight: 360, idealHeight: 500)
        #endif
    }
}
