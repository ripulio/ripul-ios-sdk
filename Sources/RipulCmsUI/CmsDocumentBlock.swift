import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The site supplies a relative read and plain query values. A response
/// location, when needed, is extracted and consumed by the transport alone.
struct CmsDocumentBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    static func request(_ props: [String: CmsJSON], row: [String: CmsJSON]) -> CmsDocumentTransport.Request? {
        guard let path = props.string("path"), let format = props.string("format").flatMap(CmsDocumentTransport.Format.init(rawValue:)),
              let query = props["query"] == nil ? [:] : props.object("query") else { return nil }
        var values = [String: String]()
        for (name, source) in query {
            guard let key = source.stringValue, let field = row[key],
                  let value = try? CmsOperationValues.scalar(field), !value.isEmpty else { return nil }
            values[name] = value
        }
        guard let sources = props["pathParams"] == nil ? [:] : props.object("pathParams"),
              let aliases = props["mimeAliases"] == nil ? [:] : props.object("mimeAliases"),
              let types = try? CmsOperationValues.strings(aliases[format.rawValue]),
              let link = try? CmsOperationValues.strings(props["linkPath"]) else { return nil }
        var parameters: [String: CmsJSON] = [:]
        for (name, source) in sources {
            guard let field = source.stringValue, let value = row[field] else { return nil }
            parameters[name] = value
        }
        let request = CmsDocumentTransport.Request(path: path, query: values, format: format,
                                                   linkPath: link, pathParams: parameters, mimeAliases: types)
        guard request.resolvedPath != nil, request.acceptedTypes != nil else { return nil }
        return request
    }

    var body: some View {
        #if os(iOS)
        let slug = block.props.string("querySlug") ?? ""
        let row = runtime.selectedRow(slug) ?? [:]
        if let request = Self.request(block.props, row: row) {
            let resources = runtime.client.resources, cards = runtime.siteCards
            VStack(alignment: .leading, spacing: 12) {
                if let title = block.props.string("title") {
                    if let cards { Text(title).modifier(CmsCardWords(style: cards, look: "title")) }
                    else { Text(title).font(runtime.theme.font(.headline, weight: .semibold)).foregroundStyle(runtime.theme.ink) }
                }
                CmsSideBySide(spacing: cards?.number("buttons", "gap") ?? 8, wraps: true) {
                    // As the site's cards have their buttons: the one most come for filled, the others in outline.
                    ForEach(cards == nil ? CmsDocumentAction.allCases : [.share, .preview, .save], id: \.self) { action in
                        CmsDocumentButton(action: action, look: cards.map { .init(look: action == .share ? "filled" : "outlined", style: $0, accent: nil) }) {
                            try await resources.fetch(request)
                        } label: { Label(action.rawValue, systemImage: action.icon) }
                    }
                }
            }
        }
        #else
        EmptyView()
        #endif
    }
}

struct CmsSpreadsheetButton<Content: View>: View {
    let report: CmsReport
    @ViewBuilder let label: () -> Content
    @EnvironmentObject var runtime: CmsRuntime

    var body: some View {
        #if os(iOS)
        CmsDocumentButton(action: .share) {
            try await runtime.client.resources.prepare(Data(report.csv.utf8), name: report.fileName())
        } label: { label() }
        #else
        ShareLink(item: Spreadsheet(report: report), preview: SharePreview(report.title)) { label() }
        #endif
    }

    #if !os(iOS)
    private struct Spreadsheet: Transferable {
        let report: CmsReport
        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .commaSeparatedText) { item in Data(item.report.csv.utf8) }
                .suggestedFileName { $0.report.fileName() }
        }
    }
    #endif
}

#if os(iOS)
import QuickLook

private enum CmsDocumentAction: String, CaseIterable {
    case preview = "Preview", save = "Save", share = "Share"
    var icon: String {
        switch self {
        case .preview: return "doc"
        case .save: return "folder"
        case .share: return "square.and.arrow.up"
        }
    }
}

private struct CmsDocumentButton<Content: View>: View {
    typealias File = CmsSessionResources.Presentation
    let action: CmsDocumentAction
    /// As a card's button, where the site has cards of its own.
    var look: CmsCardButtonStyle?
    let prepare: () async throws -> File
    @ViewBuilder let label: () -> Content
    @State private var presented: File?
    @State private var task: Task<Void, Never>?
    @State private var failed = false
    @EnvironmentObject var runtime: CmsRuntime

    private func finish() {
        presented?.finish()
        presented = nil
    }

    @ViewBuilder private func dressed(_ button: some View) -> some View {
        if let look { button.buttonStyle(look) } else { button }
    }

    var body: some View {
        dressed(Button {
            guard task == nil, presented == nil else { return }
            task = Task { @MainActor in
                defer { task = nil }
                do {
                    let file = try await prepare()
                    guard !Task.isCancelled, !runtime.client.resources.isClosed else { await file.finish().value; return }
                    presented = file
                } catch {
                    failed = !Task.isCancelled && !runtime.client.resources.isClosed
                }
            }
        } label: {
            if task == nil { label() } else { ProgressView() }
        })
        .disabled(task != nil || presented != nil)
        .ripulAlert("This document couldn’t be opened. Refresh and try again.", isPresented: $failed) {}
        .cmsSheet(item: $presented, onDismiss: finish) { file in
            Group {
                if action == .preview {
                    NavigationStack {
                        CmsDocumentController(file: file, action: action, completed: finish)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: finish) } }
                    }
                } else {
                    CmsDocumentController(file: file, action: action, completed: finish)
                }
            }
            .onDisappear { _ = file.finish() }
        }
        .onDisappear { task?.cancel() }
        .onReceive(runtime.client.resources.changes.receive(on: DispatchQueue.main)) {
            if runtime.client.resources.isClosed { task?.cancel(); finish() }
        }
    }
}

private struct CmsDocumentController: UIViewControllerRepresentable {
    let file: CmsSessionResources.Presentation
    let action: CmsDocumentAction
    let completed: () -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate, QLPreviewControllerDataSource {
        let file: CmsSessionResources.Presentation
        let complete: () -> Void
        init(_ view: CmsDocumentController) {
            file = view.file
            complete = view.completed
        }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { file.url as NSURL }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { complete() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIViewController {
        switch action {
        case .share:
            let sheet = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
            sheet.completionWithItemsHandler = { _, _, _, _ in DispatchQueue.main.async { completed() } }
            return sheet
        case .save:
            let picker = UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
            picker.delegate = context.coordinator
            return picker
        case .preview:
            let preview = QLPreviewController()
            preview.dataSource = context.coordinator
            return preview
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
#endif
