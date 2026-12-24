#if os(iOS)
import SwiftUI
import PhotosUI

/// Choosing photos and PDFs to send: what kind, then the system's picker or its camera, and what went wrong.
struct CmsFilePicking: ViewModifier {
    let title: String?
    @Binding var choosing: Bool
    @Binding var busy: Bool
    /// Given what was chosen, once it is copied to the phone. Says why, when some of it wasn't taken.
    let take: @MainActor ([CmsFormAttachment]) async -> String?
    @State private var files = false
    @State private var photos = false
    @State private var camera = false
    @State private var selected: [PhotosPickerItem] = []
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .ripulConfirmationDialog(title ?? "Add attachment", isPresented: $choosing, titleVisibility: .hidden) {
                if CmsCamera.isAvailable { Button("Take a photo") { camera = true } }
                Button("Upload a photo") { photos = true }
                Button("Upload PDF") { files = true }
                Button("Cancel", role: .cancel) {}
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
    }

    private func collect(_ read: @escaping () async throws -> [CmsFormAttachment]) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { problem = await take(try await read()) } catch { problem = error.localizedDescription }
        }
    }
}

/// `upload: { mutation, inputs?, title? }` on a card's button, tap or corner: photos and PDFs the person chooses, each
/// kept by the mutation as its `file`.
struct CmsFileUpload: Identifiable {
    let id = UUID()
    let mutation: String
    let params: [String: CmsJSON]
    let title: String?

    init(_ mutation: String, inputs: [String: CmsJSON], row: [String: CmsJSON]?, title: String?) {
        self.mutation = mutation
        self.title = title
        params = CmsCards.resolvedInputs(inputs, row: row) // plain: each file types them as it is sent
    }
}

/// Asks for the files of an upload and sends them, one after another.
struct CmsFileUploadPresenter: ViewModifier {
    let runtime: CmsRuntime
    @Binding var request: CmsFileUpload?
    /// The one being chosen for or sent: its question has gone by then.
    @State private var current: CmsFileUpload?
    @State private var choosing = false
    @State private var busy = false

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) { _, id in
                guard id != nil, !busy else { request = nil; return }
                current = request
                request = nil
                choosing = true
            }
            .modifier(CmsFilePicking(title: current?.title, choosing: $choosing, busy: $busy, take: send))
    }

    private func send(_ files: [CmsFormAttachment]) async -> String? {
        guard let upload = current, !files.isEmpty else { return nil }
        for (sent, file) in files.enumerated() {
            runtime.showNotice(files.count == 1 ? "Adding your file…" : "Adding \(sent + 1) of \(files.count)…")
            if let refusal = await runtime.attach(file, with: upload.mutation, params: upload.params) {
                return sent == 0 ? refusal : "\(sent) of \(files.count) were added. " + refusal
            }
        }
        runtime.showNotice(runtime.mutationDefs[upload.mutation]?.successMessage ?? (files.count == 1 ? "File added" : "\(files.count) files added"))
        return nil
    }
}

/// `open: { file: address, title }`: a photo or a PDF the site's backend keeps, in the phone's own viewer on the tab's
/// stack, with Share. `title` is its name with the extension, which says what it is.
enum CmsFilePage {
    @MainActor
    static func open(_ template: String, title: String?, row: [String: CmsJSON]?, query: String?, runtime: CmsRuntime) {
        let fill: (String) -> String = { text in
            row.flatMap { CmsListRowLayout.fill(text, row: $0) { CmsColumnPresentation(key: $0, json: [:]) } } ?? text
        }
        guard let url = CmsWebPage.address(fill(template)) else { return }
        let named = title.map(fill).flatMap { $0.isEmpty ? nil : $0 } ?? url.lastPathComponent
        // An address a backend signs lasts minutes, so one that no longer opens has the list read again.
        let refresh = { if let query { runtime.invalidate(query) } }
        if let push = runtime.pushFormPage,
           push(UUID(), { AnyView(CmsFilePageView(url: url, name: named, refresh: refresh).environmentObject(runtime)) }) { return }
        UIApplication.shared.open(url)
    }
}

private struct CmsFilePageView: View {
    let url: URL
    let name: String
    let refresh: () -> Void
    @EnvironmentObject private var runtime: CmsRuntime
    @State private var file: CmsFormAttachment?
    @State private var failed = false

    var body: some View {
        Group {
            if let file {
                CmsAttachmentPreview(item: file).ignoresSafeArea(edges: .bottom)
            } else if failed {
                VStack(spacing: 8) {
                    Text("This file couldn’t be opened").font(runtime.theme.words(.headline)).foregroundStyle(runtime.theme.textPrimary)
                    Text("Go back and open it again. If it still doesn’t open, check your connection.")
                        .font(runtime.theme.words(.subheadline)).foregroundStyle(runtime.theme.textSecondary).multilineTextAlignment(.center)
                }
                .padding(24)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(runtime.theme.color(role: .background))
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let file {
                ToolbarItem(placement: .topBarTrailing) { ShareLink(item: file.url) }
            }
        }
        .task {
            guard file == nil else { return }
            do { file = try await CmsFormAttachment.fetched(url, named: name) } catch { failed = true; refresh() }
        }
        .cmsInspectorID("Cms.filePage")
    }
}
#endif
