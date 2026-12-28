import Foundation
#if os(iOS)
import PencilKit
import SwiftUI
#endif

/// A signature's picture (`type: "image", look: "signature"`): the web's `cmsSignature.ts`, held to `cmsSignature.cases.json`.
enum CmsSignature {
    /// White round the ink, in points, and the most pixels across.
    private static let margin: CGFloat = 12, widest: CGFloat = 1200, sharpest: CGFloat = 3

    struct Picture: Equatable { var part: CGRect; var pixels: CGSize; var scale: CGFloat }

    /// The part of the pad to keep, cut to the ink, and the size in pixels it is drawn at. Nil when nothing was drawn.
    static func picture(ink: CGRect) -> Picture? {
        guard !ink.isNull, !ink.isInfinite, ink.width + ink.height > 0 else { return nil }
        let part = ink.insetBy(dx: -margin, dy: -margin), scale = min(sharpest, widest / part.width)
        return Picture(part: part, pixels: CGSize(width: (part.width * scale).rounded(), height: max(1, (part.height * scale).rounded())), scale: scale)
    }

    /// More than a tap on the pad.
    static func isSigned(_ ink: CGRect) -> Bool { !ink.isNull && ink.width + ink.height > 24 }

    #if os(iOS)
    /// Dark ink on white, in light and dark alike: the picture is a document's, not the page's.
    static let ink = UIColor(red: 0x16 / 255, green: 0x20 / 255, blue: 0x2E / 255, alpha: 1) // theme-exempt: the ink of a kept picture, the same in every theme
    static let paper = UIColor.white // theme-exempt: the paper of a kept picture, the same in every theme

    /// What is saved, drawn off the main thread.
    static func answer(_ drawing: PKDrawing) async -> CmsFileAnswer? {
        guard isSigned(drawing.bounds), let cut = picture(ink: drawing.bounds) else { return nil }
        // PencilKit turns dark ink light in dark mode.
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { ink = drawing.image(from: cut.part, scale: cut.scale) }
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        let png = UIGraphicsImageRenderer(size: cut.pixels, format: format).pngData { page in
            paper.setFill()
            page.fill(CGRect(origin: .zero, size: cut.pixels))
            ink.draw(in: CGRect(origin: .zero, size: cut.pixels))
        }
        return CmsFileAnswer(name: "Signature.png", mimeType: "image/png", size: png.count, dataUrl: "data:image/png;base64," + png.base64EncodedString())
    }
    #endif
}

#if os(iOS)
/// The line to sign on, which opens a sheet to sign in.
struct CmsSignatureField: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    /// The answer as it is saved; nil for none.
    @Binding var answer: CmsJSON?
    @State private var signing = false
    @State private var shown: CmsShownFile?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                CmsAnswerLabel(theme: theme, input: input)
                Spacer(minLength: 8)
                if answer != nil, isEnabled {
                    Button { answer = nil } label: {
                        Text("Clear").font(theme.words(.footnote, weight: .semibold)).foregroundStyle(theme.primary)
                            .frame(minWidth: 44, minHeight: 32, alignment: .trailing).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Clear " + input.displayLabel)
                    .cmsInspectorID("Cms.signature.clear")
                }
            }
            .frame(minHeight: 32)
            Button { signing = true } label: { card }
                .accessibilityLabel(input.displayLabel)
                .accessibilityValue(answer == nil ? "Not signed" : "Signed")
                .accessibilityHint(answer == nil ? "Opens a space to sign in" : "Opens a space to sign again")
                .cmsInspectorID("Cms.signature.open")
        }
        .buttonStyle(.borderless)
        .cmsShownFile(answer, points: 320, shown: $shown)
        .cmsSheet(isPresented: $signing, size: .form) {
            CmsSignatureSheet(theme: theme, title: input.displayLabel) { answer = .string($0) }
        }
    }

    private var card: some View {
        ZStack {
            if answer == nil {
                CmsSignLine().padding(.bottom, 22)
                Label(isEnabled ? input.placeholder ?? "Tap to sign" : "Not signed", systemImage: "signature")
                    .labelStyle(.titleAndIcon)
                    .font(theme.words(.subheadline, weight: .semibold))
                    .lineLimit(2).minimumScaleFactor(0.6)
                    .foregroundStyle(Color(uiColor: CmsSignature.ink).opacity(isEnabled ? 0.72 : 0.45))
                    .padding(.horizontal, 16).padding(.bottom, 34).padding(.top, 8)
            } else if let picture = shown?.picture {
                Image(uiImage: picture).resizable().scaledToFit().padding(.horizontal, 16).padding(.vertical, 12)
            } else if shown == nil {
                ProgressView()
            } else {
                Image(systemName: "signature").font(.title2).foregroundStyle(Color(uiColor: CmsSignature.ink))
            }
        }
        .environment(\.colorScheme, .light)
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .background(Color(uiColor: CmsSignature.paper), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.divider))
        .contentShape(Rectangle())
    }
}

/// The line, with its cross.
private struct CmsSignLine: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium)) // theme-exempt: a mark on the paper, not text
            Rectangle().frame(height: 1)
        }
        .foregroundStyle(Color(uiColor: CmsSignature.ink).opacity(0.4))
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

private struct CmsSignatureSheet: View {
    let theme: CmsPortalTheme
    let title: String
    /// Given the answer as it is saved.
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var drawing = PKDrawing()
    /// Counts up to wipe the pad.
    @State private var wiped = 0
    @State private var saving = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    CmsSignLine().padding(.bottom, 44)
                    if drawing.strokes.isEmpty {
                        Text("Sign with a finger or a pencil").font(theme.words(.subheadline))
                            .foregroundStyle(Color(uiColor: CmsSignature.ink).opacity(0.6))
                            .multilineTextAlignment(.center).padding(24)
                            .accessibilityHidden(true)
                    }
                    CmsSigningPad(drawing: $drawing, wiped: wiped, label: "Space to sign: " + title)
                }
                .background(Color(uiColor: CmsSignature.paper), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.divider))
                Button { wiped += 1 } label: {
                    Text("Clear").font(theme.words(.body)).frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .disabled(drawing.strokes.isEmpty || saving)
                .cmsInspectorID("Cms.signature.sheet.clear")
            }
            .padding(.horizontal, 16).padding(.top, 8)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.cmsInspectorID("Cms.signature.sheet.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Done", action: save).disabled(!CmsSignature.isSigned(drawing.bounds)).cmsInspectorID("Cms.signature.sheet.done")
                    }
                }
            }
        }
        .tint(theme.primary)
        .cmsSheetHeights([.height(400)])
        // A stroke downwards is part of a name, not a way out.
        .cmsInteractiveDismissDisabled()
    }

    private func save() {
        saving = true
        let drawing = drawing
        Task { @MainActor in
            defer { saving = false }
            guard let text = await Task.detached(priority: .userInitiated, operation: { await CmsSignature.answer(drawing)?.saved }).value else { return }
            done(text)
            dismiss()
        }
    }
}

private struct CmsSigningPad: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let wiped: Int
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let pad = PKCanvasView()
        pad.drawingPolicy = .anyInput
        pad.tool = PKInkingTool(.pen, color: CmsSignature.ink, width: 4)
        pad.overrideUserInterfaceStyle = .light
        (pad.backgroundColor, pad.isOpaque) = (.clear, false)
        (pad.isScrollEnabled, pad.bounces) = (false, false)
        (pad.minimumZoomScale, pad.maximumZoomScale) = (1, 1)
        pad.delegate = context.coordinator
        pad.isAccessibilityElement = true
        // VoiceOver hands the finger straight to the pad.
        pad.accessibilityTraits = .allowsDirectInteraction
        pad.accessibilityLabel = label
        pad.accessibilityIdentifier = "Cms.signature.sheet.pad"
        return pad
    }

    func updateUIView(_ pad: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.wiped != wiped else { return }
        context.coordinator.wiped = wiped
        pad.drawing = PKDrawing()
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: CmsSigningPad
        var wiped: Int
        init(_ parent: CmsSigningPad) { (self.parent, wiped) = (parent, parent.wiped) }
        func canvasViewDrawingDidChange(_ pad: PKCanvasView) {
            let now = pad.drawing
            // Wiping the pad comes back here while the sheet is being drawn.
            DispatchQueue.main.async { self.parent.drawing = now }
        }
    }
}
#endif
