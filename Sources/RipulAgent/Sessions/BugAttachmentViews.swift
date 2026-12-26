#if os(iOS)
import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Streams a picked video from `PhotosPicker` into a temporary file URL so large recordings never buffer in memory.
struct BugPickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory // main-thread-ok: Transferable imports on background queue
                .appendingPathComponent("bug-video-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest) // main-thread-ok: Transferable imports on background queue
            return Self(url: dest)
        }
    }
}

/// Locally staged image or video awaiting upload to a bug or comment.
package struct BugStagedAttachment: Identifiable, Sendable {
    package let id = UUID().uuidString
    let kind: String // "image" | "video"
    let mediaType: String
    let filename: String
    let data: Data?
    let fileURL: URL?
    let thumbnail: UIImage?
    let size: Int
    let width: Int?
    let height: Int?
    let durationMs: Int?

    var isVideo: Bool { kind == "video" }

    var durationLabel: String? {
        guard let durationMs, durationMs > 0 else { return nil }
        let total = Int((Double(durationMs) / 1000.0).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    package func cleanupTempFile() {
        guard let fileURL else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }
}

/// Loads `PhotosPickerItem`s and `.fileImporter` URLs into normalized `BugStagedAttachment` values off the main thread.
package enum BugMediaPickerLoader {
    static let maxImageBytes = 10 * 1024 * 1024
    static let maxVideoBytes = 64 * 1024 * 1024

    package static func load(photos: [PhotosPickerItem]) async -> (items: [BugStagedAttachment], errors: [String]) {
        var loaded: [BugStagedAttachment] = []
        var errors: [String] = []
        for (idx, item) in photos.enumerated() {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                do {
                    if let movie = try await item.loadTransferable(type: BugPickedMovie.self) {
                        switch await stageVideo(at: movie.url, preferredName: "video_\(idx + 1).\(movie.url.pathExtension.isEmpty ? "mov" : movie.url.pathExtension)") {
                        case .success(let staged): loaded.append(staged)
                        case .failure(let err):
                            let removeURL = movie.url
                            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: removeURL) }
                            errors.append(err.message)
                        }
                    }
                } catch {
                    errors.append("Could not load selected video.")
                }
            } else {
                do {
                    if let rawData = try await item.loadTransferable(type: Data.self),
                       let staged = await stageImage(data: rawData, filename: "evidence_\(idx + 1).jpg") {
                        loaded.append(staged)
                    } else {
                        errors.append("Could not read selected image.")
                    }
                } catch {
                    errors.append("Could not load selected image.")
                }
            }
        }
        return (loaded, errors)
    }

    package static func load(fileURLs: [URL]) async -> (items: [BugStagedAttachment], errors: [String]) {
        var loaded: [BugStagedAttachment] = []
        var errors: [String] = []
        for url in fileURLs {
            let ext = url.pathExtension.lowercased()
            let utType = UTType(filenameExtension: ext)
            if utType?.conforms(to: .movie) == true || ["mp4", "mov", "m4v", "webm"].contains(ext) {
                let copyExt = ext.isEmpty ? "mov" : ext
                let copyResult: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("bug-file-\(UUID().uuidString).\(copyExt)")
                    do {
                        try FileManager.default.copyItem(at: url, to: tempURL)
                        return .success(tempURL)
                    } catch {
                        return .failure(error)
                    }
                }.value
                switch copyResult {
                case .success(let tempURL):
                    switch await stageVideo(at: tempURL, preferredName: url.lastPathComponent) {
                    case .success(let staged): loaded.append(staged)
                    case .failure(let err):
                        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: tempURL) }
                        errors.append(err.message)
                    }
                case .failure:
                    errors.append("Could not read \(url.lastPathComponent).")
                }
            } else {
                let data: Data? = await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }.value
                if let data, let staged = await stageImage(data: data, filename: url.lastPathComponent) {
                    loaded.append(staged)
                } else {
                    errors.append(data == nil ? "Could not read \(url.lastPathComponent)." : "\(url.lastPathComponent) is not a supported image.")
                }
            }
        }
        return (loaded, errors)
    }

    package static func upload(_ items: [BugStagedAttachment], to bugId: String, commentId: String? = nil,
                       progress: ((Int, Int) -> Void)? = nil) async -> (uploaded: [BugAttachment], failedMessage: String?) {
        var uploaded: [BugAttachment] = []
        for (index, item) in items.enumerated() {
            progress?(index + 1, items.count)
            let result: Result<BugAttachment, ProjectRequestError>
            if let fileURL = item.fileURL {
                result = await PendingQuestionStore.shared.uploadBugAttachmentFile(
                    bugId: bugId, fileURL: fileURL, mediaType: item.mediaType, filename: item.filename,
                    size: item.size, commentId: commentId, width: item.width, height: item.height, durationMs: item.durationMs
                )
                item.cleanupTempFile()
            } else if let data = item.data {
                result = await PendingQuestionStore.shared.uploadBugAttachment(
                    bugId: bugId, data: data, mediaType: item.mediaType, filename: item.filename,
                    commentId: commentId, width: item.width, height: item.height, durationMs: item.durationMs
                )
            } else {
                continue
            }
            switch result {
            case .success(let att): uploaded.append(att)
            case .failure(let err): return (uploaded, err.message)
            }
        }
        return (uploaded, nil)
    }

    private static func stageImage(data: Data, filename: String) async -> BugStagedAttachment? {
        await Task.detached(priority: .userInitiated) {
            guard let uiImage = UIImage(data: data) else { return nil }
            let resized = PhotoAttachmentHelper.downsamplePublic(uiImage)
            guard let jpeg = resized.jpegData(compressionQuality: 0.8), jpeg.count <= maxImageBytes else { return nil }
            let cleanName = (filename as NSString).deletingPathExtension + ".jpg"
            let w = Int((resized.size.width * resized.scale).rounded())
            let h = Int((resized.size.height * resized.scale).rounded())
            return BugStagedAttachment(
                kind: "image", mediaType: "image/jpeg", filename: cleanName,
                data: jpeg, fileURL: nil, thumbnail: resized, size: jpeg.count,
                width: w > 0 ? w : nil, height: h > 0 ? h : nil, durationMs: nil
            )
        }.value
    }

    private static func stageVideo(at url: URL, preferredName: String) async -> Result<BugStagedAttachment, ProjectRequestError> {
        let size: Int = await Task.detached(priority: .userInitiated) {
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        }.value
        guard size > 0 else { return .failure(ProjectRequestError(message: "\(preferredName) is empty.")) }
        guard size <= maxVideoBytes else {
            return .failure(ProjectRequestError(message: "\(preferredName) exceeds the 64 MB video limit."))
        }
        let ext = url.pathExtension.lowercased()
        let mediaType: String = switch ext {
        case "mp4", "m4v": "video/mp4"
        case "webm": "video/webm"
        default: "video/quicktime"
        }
        let asset = AVURLAsset(url: url)
        let durationSeconds = (try? await asset.load(.duration).seconds) ?? 0
        let durationMs = durationSeconds.isFinite && durationSeconds > 0 ? Int((durationSeconds * 1000).rounded()) : nil

        var width: Int?
        var height: Int?
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) {
            let transformed = natural.applying(transform)
            let w = Int(abs(transformed.width).rounded())
            let h = Int(abs(transformed.height).rounded())
            if w > 0 && h > 0 { width = w; height = h }
        }

        let thumb: UIImage? = await Task.detached(priority: .utility) {
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 320, height: 320)
            if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
                return UIImage(cgImage: cg)
            }
            return nil
        }.value

        return .success(BugStagedAttachment(
            kind: "video", mediaType: mediaType, filename: preferredName,
            data: nil, fileURL: url, thumbnail: thumb, size: size,
            width: width, height: height, durationMs: durationMs
        ))
    }
}

/// Horizontal thumbnail strip for uploaded bug or comment attachments.
@available(iOS 26.0, *)
struct BugAttachmentStrip: View {
    let attachments: [BugAttachment]
    var tileSize: CGFloat = 84
    let onOpen: (BugAttachment) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { att in
                    Button { onOpen(att) } label: {
                        tile(att)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(att.kind) \(att.filename)")
                    .uiKitIdentifier("BugAttachment.tile")
                }
            }
        }
    }

    private func tile(_ att: BugAttachment) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if att.isVideo {
                Color.black // theme-exempt: video letterbox
                Image(systemName: "play.circle.fill")
                    .font(.ripulIcon(size: 30))
                    .foregroundStyle(.white) // theme-exempt: video controls
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let duration = att.durationLabel {
                    Text(duration)
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(.white) // theme-exempt: video controls
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.65), in: Capsule()) // theme-exempt: video controls
                        .padding(4)
                }
            } else {
                AsyncImage(url: URL(string: att.url)) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        Image(systemName: "photo")
                            .font(.ripulIcon(.title3))
                            .foregroundStyle(.ripul(.textTertiary))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.ripul(.surfaceSunken))
                    default:
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.ripul(.surfaceSunken))
                    }
                }
            }
        }
        .frame(width: tileSize, height: tileSize)
        // scroll-ok: attachment thumbnail
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.ripul(.text).opacity(0.1), lineWidth: 1)
        }
    }
}

/// Horizontal thumbnail strip for locally staged attachments before upload.
@available(iOS 26.0, *)
package struct BugStagedStrip: View {
    package let items: [BugStagedAttachment]
    let onRemove: (String) -> Void

    package var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    ZStack(alignment: .topTrailing) {
                        ZStack(alignment: .bottomTrailing) {
                            if let thumb = item.thumbnail {
                                Image(uiImage: thumb)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Color.ripul(.surfaceSunken)
                            }
                            if item.isVideo {
                                Image(systemName: "play.circle.fill")
                                    .font(.ripulIcon(size: 24))
                                    .foregroundStyle(.white) // theme-exempt: video controls
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                if let duration = item.durationLabel {
                                    Text(duration)
                                        .font(.ripul(.caption2, weight: .semibold))
                                        .foregroundStyle(.white) // theme-exempt: video controls
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.black.opacity(0.65), in: Capsule()) // theme-exempt: video controls
                                        .padding(4)
                                }
                            }
                        }
                        .frame(width: 72, height: 72)
                        // scroll-ok: staged attachment thumbnail
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.ripul(.text).opacity(0.1), lineWidth: 1)
                        }

                        Button { onRemove(item.id) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.ripulIcon(.subheadline))
                                .foregroundStyle(.white, Color.black.opacity(0.75)) // theme-exempt: media remove badge
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                        .accessibilityLabel("Remove \(item.filename)")
                    }
                    .padding(.top, 4)
                    .padding(.trailing, 4)
                }
            }
        }
    }

    package init(items: [BugStagedAttachment], onRemove: @escaping (String) -> Void) {
        self.items = items
        self.onRemove = onRemove
    }
}

@MainActor
private final class BugVideoPlayerHolder: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var failed = false
    private var status: NSKeyValueObservation?

    func load(_ urlString: String) {
        guard player == nil else { player?.play(); return }
        guard let url = URL(string: urlString) else { failed = true; return }
        let item = AVPlayerItem(url: url)
        status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let didFail = item.status == .failed
            Task { @MainActor [weak self] in
                if didFail, self?.player?.currentItem === item { self?.failed = true }
            }
        }
        let next = AVPlayer(playerItem: item)
        player = next
        next.play()
    }

    func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        status = nil
    }
}

/// Full-screen viewer for an image or video bug attachment, with share & delete actions.
@available(iOS 26.0, *)
struct BugAttachmentViewerSheet: View {
    let attachment: BugAttachment
    let onDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var video = BugVideoPlayerHolder()
    @State private var confirmingDelete = false
    @State private var deleting = false
    @State private var deleteError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if attachment.isVideo {
                        ZStack {
                            Color.black // theme-exempt: video letterbox
                            if video.failed {
                                Text("Video could not be played.")
                                    .font(.ripul(.subheadline))
                                    .foregroundStyle(.white) // theme-exempt: video letterbox
                            } else if let player = video.player {
                                VideoPlayer(player: player)
                            } else {
                                ProgressView().tint(.white) // theme-exempt: video controls
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 360)
                        // scroll-ok: single video player frame
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onAppear { video.load(attachment.url) }
                        .onDisappear { video.stop() }
                    } else {
                        AsyncImage(url: URL(string: attachment.url)) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity)
                            case .failure:
                                Label("Image could not be loaded.", systemImage: "exclamationmark.triangle")
                                    .font(.ripul(.subheadline))
                                    .foregroundStyle(.ripul(.warning))
                                    .frame(maxWidth: .infinity, minHeight: 220)
                            default:
                                ProgressView().frame(maxWidth: .infinity, minHeight: 220)
                            }
                        }
                        // scroll-ok: single lightbox image frame
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(attachment.filename)
                            .font(.ripul(.headline))
                            .foregroundStyle(.ripul(.text))
                        if let caption = attachment.caption, !caption.isEmpty {
                            Text(caption)
                                .font(.ripul(.body))
                                .foregroundStyle(.ripul(.text))
                        }
                        Text("Uploaded by \(attachment.uploadedByName) · \(attachment.sizeLabel)" + (attachment.durationLabel.map { " · \($0)" } ?? ""))
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                        if let deleteError {
                            Text(deleteError)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.danger))
                        }
                    }
                }
                .padding(16)
            }
            .scrollEdgeEffectHidden(true, for: .all)
            .background(.ripul(.surfaceSunken))
            .navigationTitle(attachment.isVideo ? "Video Evidence" : "Image Evidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if let url = URL(string: attachment.url) {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
                if attachment.canDelete == true {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .disabled(deleting)
                        .accessibilityLabel("Delete Attachment")
                    }
                }
            }
            .alert("Delete Attachment?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive) { Task { await performDelete() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently removes \(attachment.filename).")
            }
        }
    }

    private func performDelete() async {
        deleting = true
        deleteError = nil
        let res = await PendingQuestionStore.shared.deleteBugAttachment(bugId: attachment.bugId, attachmentId: attachment.id)
        deleting = false
        switch res {
        case .success:
            onDeleted()
            dismiss()
        case .failure(let err):
            deleteError = err.message
        }
    }
}
#endif
