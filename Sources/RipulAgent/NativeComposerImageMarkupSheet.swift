import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Pure helpers for marking up a pending composer image attachment and
/// replacing it in place without mutating draft text or attachment order.
@available(iOS 16.0, macOS 14.0, *)
enum NativeComposerImageMarkup {
    /// Decode the attachment's full-resolution base64 payload when available,
    /// falling back to its already-decoded thumbnail image.
    static func fullResolutionImage(for attachment: NativeImageAttachment) -> NativeChatImagePreloader.PlatformImage {
        if let raw = Data(base64Encoded: attachment.data, options: .ignoreUnknownCharacters),
           let decoded = NativeChatImagePreloader.PlatformImage(data: raw) {
            return decoded
        }
        return attachment.thumbnail
    }

    /// Flatten `elements` onto `attachment` and encode a replacement attachment
    /// with a fresh id (so draft persistence and thumbnail caches refresh)
    /// while preserving any original filename. Returns `nil` when `elements` is
    /// empty so cancelling or saving with no strokes skips lossy re-encoding.
    static func renderedAttachment(
        for attachment: NativeImageAttachment,
        elements: [NativeChatMarkupElement]
    ) -> NativeImageAttachment? {
        guard attachment.isImage, !elements.isEmpty else { return nil }
        let base = fullResolutionImage(for: attachment)
        let rendered = NativeChatImageToolsEngine.renderMarkedUpImage(base: base, elements: elements) ?? base
        return PhotoAttachmentHelper.makeAttachment(from: rendered, name: attachment.name)
    }

    /// Replace the attachment matching `targetId` at its exact index. Leaves
    /// the array untouched if the attachment was already removed or sent.
    static func replacing(
        id targetId: String,
        in attachments: [NativeImageAttachment],
        with replacement: NativeImageAttachment
    ) -> [NativeImageAttachment] {
        guard let index = attachments.firstIndex(where: { $0.id == targetId }) else {
            return attachments
        }
        var updated = attachments
        updated[index] = replacement
        return updated
    }
}

/// Modal markup sheet opened directly when tapping a pending image thumbnail in
/// the chat composer. Shares the 3-zone Liquid Glass markup editor used for
/// chat-stream images, replacing the pending attachment in place on Save.
@available(iOS 16.0, macOS 14.0, *)
struct NativeComposerImageMarkupSheet: View {
    let attachment: NativeImageAttachment
    let onSave: (NativeImageAttachment) -> Void
    let onCancel: () -> Void

    @State private var baseImage: NativeChatImagePreloader.PlatformImage
    @State private var markupElements: [NativeChatMarkupElement] = []
    @State private var isExporting = false

    init(
        attachment: NativeImageAttachment,
        onSave: @escaping (NativeImageAttachment) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.attachment = attachment
        self.onSave = onSave
        self.onCancel = onCancel
        _baseImage = State(initialValue: NativeComposerImageMarkup.fullResolutionImage(for: attachment))
    }

    private func commitSave() {
        guard !isExporting else { return }
        guard !markupElements.isEmpty else {
            onCancel()
            return
        }
        isExporting = true
        let replacement = NativeComposerImageMarkup.renderedAttachment(
            for: attachment,
            elements: markupElements
        )
        isExporting = false
        if let replacement {
            onSave(replacement)
        } else {
            onCancel()
        }
    }

    var body: some View {
        NavigationStack {
            NativeChatImageMarkupView(
                image: baseImage,
                elements: $markupElements
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.ripul(system: .secondarySystemBackground))
            .navigationTitle("")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("NativeChatInput.markup.cancel")
                }
                #elseif os(macOS)
                ToolbarItemGroup(placement: .navigation) {
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("NativeChatInput.markup.cancel")
                }
                #endif

                ToolbarItem(placement: .principal) {
                    RipulGlassCluster(spacing: 8) {
                        RipulGlassCircleButton(
                            systemImage: "arrow.uturn.backward",
                            label: "Undo annotation",
                            size: .compact
                        ) {
                            if !markupElements.isEmpty { _ = markupElements.removeLast() }
                        }
                        .keyboardShortcut("z", modifiers: .command)
                        .disabled(markupElements.isEmpty)
                        .accessibilityIdentifier("NativeChatInput.markup.undo")

                        RipulGlassCircleButton(
                            systemImage: "trash",
                            label: "Clear annotations",
                            size: .compact,
                            destructive: true
                        ) {
                            markupElements.removeAll()
                        }
                        .disabled(markupElements.isEmpty)
                        .accessibilityIdentifier("NativeChatInput.markup.clear")
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    RipulGlassCommitButton("Save", systemImage: "checkmark") {
                        commitSave()
                    }
                    .disabled(isExporting)
                    .accessibilityIdentifier("NativeChatInput.markup.save")
                }
            }
        }
        #if os(iOS)
        .interactiveDismissDisabled(true)
        #elseif os(macOS)
        .frame(minWidth: 680, minHeight: 540)
        #endif
    }
}
