#if os(iOS)
import SwiftUI
import UIKit

/// An input's name over a control that has no place of its own for it.
struct CmsAnswerLabel: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef

    var body: some View {
        Text(input.displayLabel)
            .font(theme.lettered(.formLabel, theme.words(.caption, weight: .semibold)))
            .foregroundStyle(theme.formLabel(theme.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }
}

/// Reads a file in one of the site's file stores (an input's `store`), as the person signed in.
typealias CmsReadsStoredFile = @Sendable (_ store: String, _ fileId: String) async -> Data?

private struct CmsReadsStoredFileKey: EnvironmentKey { static let defaultValue: CmsReadsStoredFile? = nil }

extension EnvironmentValues {
    var cmsReadsStoredFile: CmsReadsStoredFile? {
        get { self[CmsReadsStoredFileKey.self] }
        set { self[CmsReadsStoredFileKey.self] = newValue }
    }
}

/// An answer as a form shows it: read, and its picture made small, off the main thread.
struct CmsShownFile: Equatable {
    let name: String
    let detail: String
    let isPicture: Bool
    let picture: UIImage?

    static func read(_ answer: CmsJSON, points: CGFloat, scale: CGFloat, stored: CmsReadsStoredFile?) async -> CmsShownFile {
        guard let file = CmsFileAnswer(answer) else { return .init(name: "Attachment", detail: "", isPicture: false, picture: nil) }
        var data = file.data
        if data == nil, file.isPicture, let kept = CmsPictureAddress.stored(CmsPictureAddress.address(answer)) { data = await stored?(kept.store, kept.fileId) }
        if data == nil, file.isPicture, let url = file.url.flatMap(URL.init(string:)) { data = try? await URLSession.shared.data(from: url).0 }
        var picture: UIImage?
        let size: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: points * scale]
        if let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
           let small = CGImageSourceCreateThumbnailAtIndex(source, 0, size as CFDictionary) { picture = UIImage(cgImage: small) }
        return .init(name: file.name, detail: file.size > 0 ? CmsFileAnswer.words(forSize: file.size) : "", isPicture: file.isPicture, picture: picture)
    }
}

extension View {
    /// Keeps `shown` as what `answer` holds.
    func cmsShownFile(_ answer: CmsJSON?, points: CGFloat, shown: Binding<CmsShownFile?>) -> some View {
        modifier(CmsShowsFile(answer: answer, points: points, shown: shown))
    }
}

private struct CmsShowsFile: ViewModifier {
    let answer: CmsJSON?
    let points: CGFloat
    @Binding var shown: CmsShownFile?
    @Environment(\.displayScale) private var scale
    @Environment(\.cmsReadsStoredFile) private var stored

    func body(content: Content) -> some View {
        content.task(id: answer) {
            guard let answer else { shown = nil; return }
            let points = points, scale = scale, stored = stored
            let read = await Task.detached(priority: .userInitiated) { await CmsShownFile.read(answer, points: points, scale: scale, stored: stored) }.value
            if !Task.isCancelled { shown = read }
        }
    }
}

/// A form's file, photo or signature.
struct CmsFileAnswerField: View {
    let runtime: CmsRuntime
    let input: CmsActionInputDef
    @Binding var answer: CmsJSON?
    private var theme: CmsPortalTheme { runtime.theme }

    var body: some View {
        let client = runtime.client, cmsId = runtime.cmsId
        field.environment(\.cmsReadsStoredFile) { store, id in try? await client.storedFile(cmsId: cmsId, store: store, fileId: id) }
    }

    @ViewBuilder private var field: some View {
        if input.type == "image", input.look == "signature" {
            CmsSignatureField(theme: theme, input: input, answer: $answer)
        } else {
            CmsFileField(theme: theme, input: input, answer: $answer)
        }
    }
}

/// `type: "image"` and `type: "file"`: a button to take, choose or find one, and what was chosen, to replace or take away.
private struct CmsFileField: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    /// The answer as it is saved; nil for none.
    @Binding var answer: CmsJSON?
    @State private var shown: CmsShownFile?
    @State private var choosing = false
    @State private var busy = false
    @Environment(\.isEnabled) private var isEnabled

    private var isImage: Bool { input.type == "image" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CmsAnswerLabel(theme: theme, input: input)
            if answer != nil, !busy { chosen } else { empty }
        }
        .buttonStyle(.borderless)
        .cmsShownFile(answer, points: 64, shown: $shown)
        .modifier(CmsFilePicking(title: input.displayLabel, kinds: CmsFileAnswer.kinds(accept: input.accept, picture: isImage),
                                 forAnswer: true, capture: input.capture, choosing: $choosing, busy: $busy, take: take))
    }

    private var empty: some View {
        Button { choosing = true } label: {
            HStack(spacing: 10) {
                if busy { ProgressView() }
                else { Image(systemName: isImage ? "camera" : "paperclip").font(.body.weight(.medium)) }
                Text(busy ? "Getting it ready…" : !isEnabled ? "None added" : input.placeholder ?? (isImage ? "Add a photo" : "Add a file"))
                    .font(theme.words(.callout, weight: .medium))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isEnabled ? theme.primary : theme.textSecondary)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .disabled(busy)
        .accessibilityLabel("Add " + input.displayLabel)
        .cmsInspectorID("Cms.fileAnswer.add")
    }

    private var chosen: some View {
        HStack(spacing: 10) {
            Group {
                if let picture = shown?.picture { Image(uiImage: picture).resizable().scaledToFill() }
                else if shown == nil { ProgressView() }
                else { Image(systemName: shown?.isPicture == true ? "photo" : "doc.text").font(.title3).foregroundStyle(theme.primary) }
            }
            .frame(width: 56, height: 56)
            .background(theme.surfaceMuted)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) // scroll-ok: one small picture
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(shown?.name ?? " ").font(theme.words(.subheadline, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    .lineLimit(2).truncationMode(.middle)
                if let detail = shown?.detail, !detail.isEmpty {
                    Text(detail).font(theme.lettered(.formHint, theme.words(.footnote))).monospacedDigit().foregroundStyle(theme.formHint(theme.textSecondary))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(input.displayLabel + ", " + (shown?.name ?? "") + ", " + (shown?.detail ?? ""))
            Spacer(minLength: 0)
            if isEnabled {
                RipulMenu {
                    Button("Replace", systemImage: "arrow.triangle.2.circlepath") { choosing = true }
                    Button("Remove", systemImage: "trash", role: .destructive) { answer = nil }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(theme.primary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Change " + input.displayLabel)
                .cmsInspectorID("Cms.fileAnswer.change")
            }
        }
        .padding(8)
        .background(theme.surfaceMuted.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .cmsInspectorID("Cms.fileAnswer.chosen")
    }

    private func take(_ files: [CmsFormAttachment]) async -> String? {
        guard let file = files.first else { return nil }
        let input = input, isImage = isImage
        do {
            answer = .string(try await Task.detached(priority: .userInitiated) {
                try await CmsFileAnswer.chosen(file.url, name: file.name, type: file.type, asPicture: isImage, input: input).saved
            }.value)
            return nil
        } catch { return error.localizedDescription }
    }
}
#endif
