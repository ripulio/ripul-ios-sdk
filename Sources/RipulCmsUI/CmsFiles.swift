#if os(iOS)
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Choosing photos and PDFs to send: what kind, then the system's picker or its camera, and what went wrong. Given kinds
/// of its own, one file of those, straight from the system's picker. Pictures alone can come from the camera and Photos too, one at a time.
struct CmsFilePicking: ViewModifier {
    let title: String?
    var kinds: [UTType] = []
    /// One file for a form's own answer: brought as it is, since the form makes of it what it sends.
    var forAnswer = false
    /// Straight to the camera, where there is one: `user` for the one in front, `environment` for the one on the back.
    var capture: String?
    @Binding var choosing: Bool
    @Binding var busy: Bool
    /// What a problem is headed with: the page's own words when it has them.
    private var titled: String? { kinds.isEmpty ? nil : title }
    private var pictures: Bool { !kinds.isEmpty && kinds.allSatisfy { $0.conforms(to: .image) } }
    private var takesPictures: Bool { pictures || (forAnswer && kinds.contains { $0.conforms(to: .image) || $0 == .item }) }
    private var asks: Bool { kinds.isEmpty || takesPictures }
    private var shoots: Bool { takesPictures && capture != nil && CmsCamera.isAvailable }
    /// Given what was chosen, once it is copied to the phone. Says why, when some of it wasn't taken.
    let take: @MainActor ([CmsFormAttachment]) async -> String?
    @State private var files = false
    @State private var photos = false
    @State private var camera = false
    @State private var selected: [PhotosPickerItem] = []
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .ripulConfirmationDialog(title ?? "Add attachment", isPresented: Binding(get: { choosing && asks && !shoots }, set: { choosing = $0 }),
                                     titleVisibility: title == nil ? .hidden : .visible) {
                if CmsCamera.isAvailable { Button("Take a photo") { camera = true } }
                Button(forAnswer ? "Choose a photo" : "Upload a photo") { photos = true }
                Button(pictures || forAnswer ? "Choose a file" : "Upload PDF") { files = true }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: choosing) { _, now in
                guard now else { return }
                if shoots { (choosing, camera) = (false, true) } else if !asks { (choosing, files) = (false, true) }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: kinds.isEmpty ? [.pdf, .image] : kinds, allowsMultipleSelection: kinds.isEmpty) { result in
                switch result {
                case .success(let urls): collect { try await CmsFormAttachment.pickedFiles(urls, untouched: forAnswer) }
                case .failure(let error): problem = error.localizedDescription
                }
            }
            .photosPicker(isPresented: $photos, selection: $selected, maxSelectionCount: pictures || forAnswer ? 1 : nil, matching: .images)
            .onChange(of: selected) { _, picked in
                guard !picked.isEmpty else { return }
                selected = []
                collect {
                    var photos: [CmsFormAttachment] = []
                    for item in picked {
                        let file = forAnswer ? try await item.loadTransferable(type: CmsUntouchedPhoto.self)?.file
                            : try await item.loadTransferable(type: CmsFormAttachment.self)
                        guard let file else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        photos.append(file)
                    }
                    return photos
                }
            }
            // real-screen-ok: the camera is the device's
            .fullScreenCover(isPresented: $camera) {
                CmsCamera(front: capture == "user") { image in
                    camera = false
                    if let image { collect { [try await CmsFormAttachment.taken(image)] } }
                }
                .ignoresSafeArea()
            }
            .ripulAlert(titled ?? "Attachments", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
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

/// An `upload` on a card's button, tap or corner: the files the person chooses, each kept by the mutation as its `file`.
package struct CmsFileUpload: Identifiable {
    package let id = UUID()
    let spec: CmsCardUpload
    let row: [String: CmsJSON]
    let params: [String: CmsJSON]

    init(_ spec: CmsCardUpload, row: [String: CmsJSON]?) {
        self.spec = spec
        self.row = row ?? [:]
        params = CmsCards.resolvedInputs(spec.inputs, row: row) // plain: each file types them as it is sent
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
    /// A file that was read first, and what is asked before it goes on.
    @State private var found: (file: CmsFormAttachment, title: String, message: String, label: String)?
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) { _, id in
                guard id != nil, !busy else { request = nil; return }
                current = request
                request = nil
                choosing = true
            }
            .modifier(CmsFilePicking(title: current?.spec.title, kinds: (current?.spec.accept ?? []).compactMap { UTType(filenameExtension: $0) },
                                     choosing: $choosing, busy: $busy, take: take))
            .ripulAlert(found?.title ?? "", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } })) {
                if let found { Button(found.label) { goOn(with: found.file) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(found?.message ?? "") }
            .ripulAlert(titled ?? "Attachments", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
    }

    private var titled: String? { current?.spec.accept.isEmpty == false ? current?.spec.title : nil }

    private func take(_ files: [CmsFormAttachment]) async -> String? {
        guard let upload = current, let file = files.first else { return nil }
        guard let check = upload.spec.check else { return await send(files) }
        runtime.showNotice("Checking your file…")
        let checked = await runtime.send(file, with: check.mutation, params: upload.params)
        runtime.notice = nil
        switch checked {
        case .failure(let refusal): return refusal.message
        case .success(let answer):
            let row = upload.row.merging(answer?.objectValue ?? [:]) { $1 }
            func words(_ text: String) -> String { CmsListRowLayout.fill(text, row: row) { CmsColumnPresentation(key: $0, json: [:]) } ?? text }
            found = (file, words(check.title ?? file.name), words(check.message), check.label ?? "Continue")
            return nil
        }
    }

    private func goOn(with file: CmsFormAttachment) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            problem = await send([file])
        }
    }

    private func send(_ files: [CmsFormAttachment]) async -> String? {
        guard let upload = current, !files.isEmpty else { return nil }
        for (sent, file) in files.enumerated() {
            runtime.showNotice(files.count == 1 ? "Adding your file…" : "Adding \(sent + 1) of \(files.count)…")
            if let refusal = await runtime.attach(file, with: upload.spec.mutation, params: upload.params) {
                return sent == 0 ? refusal : "\(sent) of \(files.count) were added. " + refusal
            }
        }
        runtime.showNotice(runtime.mutationDefs[upload.spec.mutation]?.successMessage ?? (files.count == 1 ? "File added" : "\(files.count) files added"))
        return nil
    }
}

/// `open: { file: address, title }`: a photo or a PDF the site's backend keeps, in the phone's own viewer on the tab's
/// stack, with Share. `title` is its name with the extension, which says what it is.
package enum CmsFilePage {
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
