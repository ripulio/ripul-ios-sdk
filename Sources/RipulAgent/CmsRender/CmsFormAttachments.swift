#if os(iOS)
import SwiftUI
import PhotosUI
import QuickLook
import ImageIO
import UniformTypeIdentifiers

/// A copy, on the phone, of a file a person chose or opened. It goes when nothing holds it any more. No bytes, file
/// names or paths of it go into a form's draft, its presets or a mutation's params.
public final class CmsFormAttachment: Identifiable, Hashable, Transferable, Sendable {
    public let id: UUID
    public let name: String
    public let url: URL
    public static let maximumBytes = 20 * 1024 * 1024
    public static func == (lhs: CmsFormAttachment, rhs: CmsFormAttachment) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    private enum Problem: LocalizedError {
        case invalid, tooLarge
        var errorDescription: String? {
            switch self {
            case .invalid: return "Choose a readable photo or file."
            case .tooLarge: return "Your attachment is too large. The maximum file size is 20 MB."
            }
        }
    }

    /// Call off the main thread while the security-scoped URL is accessible.
    public init(copying file: URL, named given: String? = nil) throws {
        guard file.isFileURL else { throw Problem.invalid }
        // Picker URLs can cache an earlier size. Read the current attributes on
        // every import, then check the number of bytes we actually received.
        let manager = FileManager.default
        let info = try manager.attributesOfItem(atPath: file.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let size = (info[.size] as? NSNumber)?.intValue, size > 0 else {
            throw Problem.invalid
        }
        guard size <= Self.maximumBytes else { throw Problem.tooLarge }
        let key = UUID()
        let target = manager.temporaryDirectory.appendingPathComponent("cms-note-" + key.uuidString)
            .appendingPathExtension(given.map { ($0 as NSString).pathExtension } ?? file.pathExtension)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: Self.maximumBytes + 1), !bytes.isEmpty else { throw Problem.invalid }
        guard bytes.count <= Self.maximumBytes else { throw Problem.tooLarge }
        guard bytes.count == size else { throw Problem.invalid }
        try bytes.write(to: target, options: [.atomic, .completeFileProtection]) // main-thread-ok: see above, called off the main thread
        id = key
        url = target
        name = given ?? file.lastPathComponent
    }

    deinit {
        let file = url
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: file) }
    }

    private convenience init(_ data: Data, named name: String) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .completeFileProtection)
        defer { try? FileManager.default.removeItem(at: file) } // main-thread-ok: only async imports, off the main actor, make one
        try self.init(copying: file, named: name)
    }

    /// One a person chose to send.
    private convenience init(chosen file: URL) throws {
        guard let picture = CmsUploads.picture(file) else { try self.init(copying: file); return }
        try self.init(picture, named: file.deletingPathExtension().lastPathComponent + ".jpeg")
    }

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { try CmsFormAttachment(chosen: $0.file) }
    }

    fileprivate static func pickedFiles(_ urls: [URL]) async throws -> [CmsFormAttachment] {
        try urls.map { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try CmsFormAttachment(chosen: url)
        }
    }

    /// What the service is told it is.
    var type: String { UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream" }

    /// A photo just taken.
    fileprivate static func taken(_ image: UIImage) async throws -> CmsFormAttachment {
        guard let data = image.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileReadCorruptFile) }
        return try CmsFormAttachment(data, named: "Photo.jpeg")
    }

    /// A kept file, brought back to look at.
    fileprivate static func fetched(_ address: URL, named name: String) async throws -> CmsFormAttachment {
        let (file, response) = try await URLSession.shared.download(from: address)
        defer { try? FileManager.default.removeItem(at: file) } // main-thread-ok: an async download, off the main actor
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try CmsFormAttachment(copying: file, named: name)
    }

    fileprivate func thumbnail() async -> UIImage? {
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 144]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Files chosen on a form whose record isn't saved yet.
struct CmsWaitingFiles {
    let mutation: String
    let spec: CmsInputAttachments
    let files: [CmsFormAttachment]
    let values: [String: CmsJSON]
}

extension CmsRuntime {
    /// Keeps a file with a saved record. Nil once it is there, else why it isn't.
    func attach(_ file: CmsFormAttachment, _ spec: CmsInputAttachments, params: [String: CmsJSON]) async -> String? {
        guard let fields = mutationDefs[spec.add]?.action?.inputs else { return "Files can't be attached here." }
        let name = CmsUploads.keep(.init(url: file.url, name: file.name, type: file.type))
        defer { CmsUploads.forget(name) }
        let sent = CmsActionForm.typedParams(fields, values: params.merging(["file": .string(name)]) { $1 })
        switch await runMutationResult(spec.add, params: sent) {
        case .success: return nil
        case .failure(let refusal): return refusal.message
        }
    }

    /// The record is saved: its files follow, one after another.
    func send(_ waiting: CmsWaitingFiles, savedAs result: CmsJSON?) async {
        let record = waiting.values.merging(result?.objectValue ?? [:]) { $1 }
        var left = waiting.files.count
        if case .ready(let params) = CmsFormSteps.optionsParams(waiting.spec.params, values: record) {
            for file in waiting.files where await attach(file, waiting.spec, params: params) == nil { left -= 1 }
        }
        if left > 0 { showWarning("Saved, but \(left == 1 ? "a file" : "\(left) files") couldn't be attached. Open it again to try once more.") }
    }
}

struct CmsAttachmentField<Editor: View>: View {
    let spec: CmsInputAttachments
    @ObservedObject var runtime: CmsRuntime
    /// The saved record's own parameters; nil until it is saved.
    let params: [String: CmsJSON]?
    @Binding var waiting: [CmsFormAttachment]
    @Binding var preview: CmsFormAttachment?
    @ViewBuilder var editor: () -> Editor
    @State private var choosing = false
    @State private var files = false
    @State private var photos = false
    @State private var camera = false
    @State private var selected: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var opening: String?
    @State private var removing: Item?
    @State private var problem: String?

    /// One in the row of tiles: kept with the record, or waiting on the phone for it.
    private struct Item: Identifiable {
        let id, name: String
        var url, thumb: URL?
        var file: CmsFormAttachment?
    }

    private var items: [Item] {
        var kept = [Item]()
        if let params, case .ok(let result) = runtime.optionList(spec.querySlug, params: params) {
            kept = result.rows.compactMap { row in
                guard let id = row["id"].map({ CmsCards.text($0) }), !id.isEmpty else { return nil }
                return Item(id: id, name: row.string("name") ?? "Attachment", url: Self.address(row.string("url")), thumb: Self.address(row.string("thumb")))
            }
        }
        return kept + waiting.map { Item(id: $0.id.uuidString, name: $0.name, file: $0) }
    }

    private static func address(_ text: String?) -> URL? {
        text.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    var body: some View {
        let theme = runtime.theme, items = items
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                editor().frame(maxWidth: .infinity)
                Button { choosing = true } label: {
                    Group {
                        if busy { ProgressView() }
                        else { Image(systemName: "paperclip").font(.title3).foregroundStyle(theme.accent) }
                    }
                    .frame(width: 44, height: 46)
                    .background(theme.paper, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.divider))
                }
                .disabled(busy)
                .accessibilityLabel(spec.title ?? "Add attachment")
                .cmsInspectorID("Cms.attachments.add")
                .ripulConfirmationDialog(spec.title ?? "Add attachment", isPresented: $choosing, titleVisibility: .hidden) {
                    if CmsCamera.isAvailable { Button("Take a photo") { camera = true } }
                    Button("Upload a photo") { photos = true }
                    Button("Upload PDF") { files = true }
                    Button("Cancel", role: .cancel) {}
                }
            }
            if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items) { item in
                            CmsAttachmentTile(name: item.name, thumb: item.thumb, file: item.file, theme: theme, opening: opening == item.id,
                                              open: { open(item) }, remove: { if spec.removeMessage == nil { remove(item) } else { removing = item } })
                        }
                    }
                    .padding(.top, 8).padding(.trailing, 8).padding(.bottom, 2)
                }
                .disabled(busy)
            }
        }
        .buttonStyle(.plain)
        .task(id: params.map { CmsRuntime.optionListKey(spec.querySlug, params: $0) }) {
            // Its addresses last minutes, so an entry opened again asks again.
            if let params { runtime.ensureOptionList(spec.querySlug, params: params, reload: true) }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): collect { try await CmsFormAttachment.pickedFiles(urls) }
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .photosPicker(isPresented: $photos, selection: $selected, matching: .images)
        .onChange(of: selected) { _, picked in
            guard !picked.isEmpty else { return }
            selected = []
            collect {
                var photos: [CmsFormAttachment] = []
                for item in picked {
                    guard let file = try await item.loadTransferable(type: CmsFormAttachment.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    photos.append(file)
                }
                return photos
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CmsCamera { image in
                camera = false
                if let image { collect { [try await CmsFormAttachment.taken(image)] } }
            }
            .ignoresSafeArea()
        }
        .ripulAlert("Attachments", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .ripulAlert(spec.removeMessage ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { if let item = removing { remove(item) } }
        }
    }

    private func collect(_ read: @escaping () async throws -> [CmsFormAttachment]) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let batch = try await read()
                guard let params else { waiting += batch; return }
                for file in batch {
                    if let refusal = await runtime.attach(file, spec, params: params) { problem = refusal; break }
                }
                runtime.ensureOptionList(spec.querySlug, params: params, reload: true)
            } catch { problem = error.localizedDescription }
        }
    }

    private func remove(_ item: Item) {
        if item.file != nil { waiting.removeAll { $0.id.uuidString == item.id }; return }
        guard !busy, let params, let fields = runtime.mutationDefs[spec.remove]?.action?.inputs else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            let sent = CmsActionForm.typedParams(fields, values: params.merging(["file_id": .string(item.id)]) { $1 })
            if case .failure(let refusal) = await runtime.runMutationResult(spec.remove, params: sent) { problem = refusal.message }
            runtime.ensureOptionList(spec.querySlug, params: params, reload: true)
        }
    }

    private func open(_ item: Item) {
        if let file = item.file { preview = file; return }
        guard opening == nil, let url = item.url else { return }
        opening = item.id
        Task { @MainActor in
            defer { opening = nil }
            do { preview = try await CmsFormAttachment.fetched(url, named: item.name) }
            catch { problem = "This attachment couldn't be opened. Check your connection and try again." }
        }
    }
}

/// The system's camera, offered only where there is one and the app says what it is for.
private struct CmsCamera: UIViewControllerRepresentable {
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera) && Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    /// The photo, or nil when it was cancelled.
    let done: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

private struct CmsAttachmentTile: View {
    let name: String
    let thumb: URL?
    let file: CmsFormAttachment?
    let theme: CmsPortalTheme
    let opening: Bool
    let open: () -> Void
    let remove: () -> Void
    @State private var own: UIImage?

    var body: some View {
        Button(action: open) {
            Group {
                if opening { ProgressView() }
                else if let own { Image(uiImage: own).resizable().scaledToFill() }
                else if let thumb {
                    AsyncImage(url: thumb) { $0.resizable().scaledToFill() } placeholder: { ProgressView() }
                } else { Image(systemName: "doc.text").font(.title2).foregroundStyle(theme.accent) }
            }
            .frame(width: 52, height: 52)
            .background(theme.surfaceMuted)
            .clipShape(RoundedRectangle(cornerRadius: 8)) // scroll-ok: one small picture
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Open " + name)
        .cmsInspectorID("Cms.attachments.open")
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18)).foregroundStyle(theme.paper, theme.textSecondary) // theme-exempt: an SF Symbol's size, not text
                    .padding(2).background(theme.paper, in: Circle())
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .offset(x: 12, y: -12)
            .accessibilityLabel("Remove " + name)
            .cmsInspectorID("Cms.attachments.remove")
        }
        .task(id: file?.id) { own = await file?.thumbnail() }
    }
}

/// Hosted as a destination in the existing stack, so Back returns to the draft.
struct CmsAttachmentPreview: UIViewControllerRepresentable {
    let item: CmsFormAttachment
    func makeCoordinator() -> Coordinator { Coordinator(item) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource, QLPreviewItem {
        let item: CmsFormAttachment
        init(_ item: CmsFormAttachment) { self.item = item }
        var previewItemURL: URL? { item.url }
        var previewItemTitle: String? { item.name }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { self }
    }
}
#endif
