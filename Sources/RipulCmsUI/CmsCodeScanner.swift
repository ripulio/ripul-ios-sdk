#if os(iOS)
import AVFoundation
import PhotosUI
import SwiftUI
import Vision
#if !targetEnvironment(macCatalyst)
import VisionKit
#endif

/// The camera, looking for a barcode or QR code until it sees one, or a photo of one.
struct CmsCodeScanner: View {
    let theme: CmsPortalTheme
    let title: String
    let formats: [String]
    /// Given the code as it is written (`CmsScan.text`).
    let read: (String) -> Void

    private enum Camera { case starting, live, refused, none }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var camera = Camera.starting
    @State private var photo: PhotosPickerItem?
    @State private var looking = false
    @State private var note: String?
    @State private var finished = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.surfaceMuted)
                    switch camera {
                    case .starting: ProgressView()
                    case .live:
                        Group {
                            #if !targetEnvironment(macCatalyst)
                            if DataScannerViewController.isSupported { CmsLiveScanner(formats: formats, seen: seen) }
                            else { CmsPlainScanner(formats: formats, seen: seen) }
                            #endif
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) // scroll-ok: a sheet that doesn't scroll
                        .accessibilityLabel("What the camera sees")
                    case .refused, .none:
                        VStack(spacing: 12) {
                            Image(systemName: "barcode.viewfinder").font(.largeTitle).foregroundStyle(theme.textSecondary)
                            Text(camera == .refused ? "This app may not use the camera. Allow it in Settings, or use a photo of the code."
                                 : Self.noCamera)
                                .font(theme.words(.body)).foregroundStyle(theme.textSecondary).multilineTextAlignment(.center)
                            if camera == .refused {
                                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                                    .frame(minHeight: 44)
                            }
                        }
                        .padding(24)
                    }
                }
                Text(note ?? (camera == .live ? "Point the camera at the code." : " "))
                    .font(theme.words(.subheadline)).foregroundStyle(note == nil ? theme.textSecondary : theme.textPrimary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .cmsInspectorID("Cms.scanner.note")
                PhotosPicker(selection: $photo, matching: .images) {
                    HStack(spacing: 8) {
                        if looking { ProgressView() } else { Image(systemName: "photo") }
                        Text("Use a photo")
                    }
                    .font(theme.words(.body, weight: .medium)).frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(looking)
                .cmsInspectorID("Cms.scanner.photo")
            }
            .padding(16)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.cmsInspectorID("Cms.scanner.cancel") }
            }
        }
        .tint(theme.primary)
        .task { camera = await Self.cameraNow() }
        .onChange(of: photo) { _, picked in if let picked { look(in: picked) } }
    }

    #if targetEnvironment(macCatalyst)
    /// The system's scanner isn't on a Mac: a photo of the code is.
    static let noCamera = "The camera can’t scan on a Mac. Use a photo of the code, or type it instead."
    static let canScanLive = false
    #else
    static let noCamera = "There is no camera to use here. Use a photo of the code, or type it instead."
    static let canScanLive = true
    #endif

    private static func cameraNow() async -> Camera {
        guard canScanLive else { return .none }
        guard AVCaptureDevice.default(for: .video) != nil, Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { return .none }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .live
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) ? .live : .refused
        default: return .refused
        }
    }

    /// Whether it was one that was asked for. The first ends the scan.
    private func seen(_ code: String, _ format: String) {
        guard !finished, let text = CmsScan.text(code, format: format, formats: formats) else { return }
        finished = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        read(text)
        dismiss()
    }

    private func look(in picked: PhotosPickerItem) {
        (looking, note) = (true, nil)
        let formats = formats
        Task { @MainActor in
            defer { (looking, photo) = (false, nil) }
            let file = try? await picked.loadTransferable(type: CmsUntouchedPhoto.self)?.file
            let found = await Task.detached(priority: .userInitiated) { file.map { CmsCodeReader.codes(in: $0.url, formats: formats) } ?? [] }.value
            if let first = found.first(where: { CmsScan.text($0.code, format: $0.format, formats: formats) != nil }) { seen(first.code, first.format) }
            else { note = "No code was found in that photo. Try one taken closer, with the whole code in it." }
        }
    }
}

/// Apple's readers, by the names a site uses.
enum CmsCodeReader {
    private static let symbologies: [String: [VNBarcodeSymbology]] = [
        "qr": [.qr, .microQR], "ean13": [.ean13], "ean8": [.ean8], "upce": [.upce], "code128": [.code128],
        "code39": [.code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum], "code93": [.code93, .code93i],
        "itf": [.itf14, .i2of5, .i2of5Checksum], "codabar": [.codabar], "pdf417": [.pdf417, .microPDF417], "aztec": [.aztec], "datamatrix": [.dataMatrix],
    ]
    private static let objects: [String: [AVMetadataObject.ObjectType]] = [
        "qr": [.qr, .microQR], "ean13": [.ean13], "ean8": [.ean8], "upce": [.upce], "code128": [.code128], "code39": [.code39, .code39Mod43],
        "code93": [.code93], "itf": [.itf14, .interleaved2of5], "codabar": [.codabar], "pdf417": [.pdf417, .microPDF417], "aztec": [.aztec], "datamatrix": [.dataMatrix],
    ]

    static func symbologies(_ formats: [String]) -> [VNBarcodeSymbology] { CmsScan.looksFor(formats).flatMap { symbologies[$0] ?? [] } }
    static func objects(_ formats: [String]) -> [AVMetadataObject.ObjectType] { CmsScan.looksFor(formats).flatMap { objects[$0] ?? [] } }
    static func format(_ symbology: VNBarcodeSymbology) -> String { symbologies.first { $0.value.contains(symbology) }?.key ?? "" }
    static func format(_ object: AVMetadataObject.ObjectType) -> String { objects.first { $0.value.contains(object) }?.key ?? "" }

    /// The codes in a photo, the surest first. Off the main thread.
    static func codes(in photo: URL, formats: [String]) -> [(code: String, format: String)] {
        // The newest reader, then the ones before it: they see some codes the newest doesn't, and only the first runs in a simulator.
        for revision in VNDetectBarcodesRequest.supportedRevisions.reversed() {
            let request = VNDetectBarcodesRequest()
            request.revision = revision
            let known = (try? request.supportedSymbologies()) ?? []
            request.symbologies = symbologies(formats).filter(known.contains)
            try? VNImageRequestHandler(url: photo).perform([request])
            let seen = (request.results ?? []).sorted { $0.confidence > $1.confidence }
                .compactMap { code in code.payloadStringValue.map { ($0, format(code.symbology)) } }
            if !seen.isEmpty { return seen }
        }
        return []
    }
}

#if !targetEnvironment(macCatalyst)
/// The system's own scanner, on every phone iOS 17 runs on.
private struct CmsLiveScanner: UIViewControllerRepresentable {
    let formats: [String]
    let seen: (String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(seen) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: CmsCodeReader.symbologies(formats))], qualityLevel: .balanced,
                                                recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let seen: (String, String) -> Void
        init(_ seen: @escaping (String, String) -> Void) { self.seen = seen }
        private func take(_ items: [RecognizedItem]) {
            for case .barcode(let code) in items { if let text = code.payloadStringValue { seen(text, CmsCodeReader.format(code.observation.symbology)) } }
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) { take(added) }
        func dataScanner(_ scanner: DataScannerViewController, didUpdate updated: [RecognizedItem], allItems: [RecognizedItem]) { take(updated) }
    }
}

/// The camera's own reader, for an older iPad.
private struct CmsPlainScanner: UIViewRepresentable {
    let formats: [String]
    let seen: (String, String) -> Void

    func makeUIView(context: Context) -> Preview { Preview(formats, seen) }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: ()) { view.stop() }

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private let session = AVCaptureSession()
        /// Starting and stopping wait for the camera.
        private let queue = DispatchQueue(label: "io.ripul.cms.scanner")
        private let seen: (String, String) -> Void

        init(_ formats: [String], _ seen: @escaping (String, String) -> Void) {
            self.seen = seen
            super.init(frame: .zero)
            if let preview = layer as? AVCaptureVideoPreviewLayer { (preview.session, preview.videoGravity) = (session, .resizeAspectFill) }
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = CmsCodeReader.objects(formats).filter(output.availableMetadataObjectTypes.contains)
            queue.async { [session] in session.startRunning() }
        }

        required init?(coder: NSCoder) { nil }

        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            for case let code as AVMetadataMachineReadableCodeObject in objects {
                if let text = code.stringValue { seen(text, CmsCodeReader.format(code.type)) }
            }
        }
    }
}
#endif

/// A button beside a text or a choice that reads a code into it (`scan`). On a choice the code picks the row that holds it, and says
/// so when none does. Around every such field, so it draws nothing of its own without a `scan`.
struct CmsScanning: ViewModifier {
    struct Choices {
        /// Nil while they haven't come.
        var rows: [[String: CmsJSON]]?
        var valueColumn: String
    }

    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    @Binding var value: String
    /// Nil for a text.
    let choices: () -> Choices?
    @State private var scanning = false
    /// A code read before the choices came.
    @State private var held: String?
    @State private var none: String?
    @State private var asked = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if let scan = CmsScan(input.scan), [.text, .choice].contains(CmsActionForm.control(for: input)) {
            let choices = choices()
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    content.frame(maxWidth: .infinity)
                    if isEnabled {
                        Button { scanning = true } label: {
                            Image(systemName: "barcode.viewfinder").font(.title3).foregroundStyle(theme.primary)
                                .frame(width: 44, height: 44)
                                .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Scan " + input.displayLabel)
                        .cmsInspectorID("Cms.scan.open")
                    }
                }
                if let none {
                    Text("None of the choices has the code \(none).")
                        .font(theme.words(.footnote)).foregroundStyle(.ripul(.danger)).fixedSize(horizontal: false, vertical: true)
                        .cmsInspectorID("Cms.scan.none")
                }
            }
            .onAppear {
                guard !asked else { return }
                asked = true
                if scan.auto, value.isEmpty, isEnabled, CmsCodeScanner.canScanLive, CmsCamera.isAvailable { scanning = true }
            }
            // What was picked or typed since says more than the last scan does.
            .onChange(of: value) { none = nil }
            .onChange(of: choices?.rows == nil) { if let code = held, let choices, choices.rows != nil { held = nil; choose(code, choices, scan) } }
            .cmsSheet(isPresented: $scanning) {
                CmsCodeScanner(theme: theme, title: "Scan " + input.displayLabel, formats: scan.formats) { code in
                    none = nil
                    if let choices { if choices.rows == nil { held = code } else { choose(code, choices, scan) } } else { value = code }
                }
            }
        } else {
            content
        }
    }

    private func choose(_ code: String, _ choices: Choices, _ scan: CmsScan) {
        let rows = choices.rows ?? []
        let found = CmsScan.row(rows, column: scan.column ?? choices.valueColumn, code: code).flatMap { rows[$0][choices.valueColumn] }.map { CmsCards.text($0) } ?? ""
        if found.isEmpty { none = code } else { value = found }
    }
}
#endif
