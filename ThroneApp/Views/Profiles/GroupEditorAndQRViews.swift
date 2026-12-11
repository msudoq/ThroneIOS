import AVFoundation
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI

public struct GroupEditorSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var group: ProxyGroup
    private let isNew: Bool

    public init(group: ProxyGroup, isNew: Bool) {
        _group = State(initialValue: group)
        self.isNew = isNew
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(appState.isRussian ? "Основные" : "General") {
                    TextField(appState.isRussian ? "Название" : "Name", text: $group.name)
                    Picker(appState.isRussian ? "Сортировка" : "Sort By", selection: $group.sortMethod) {
                        Text(appState.isRussian ? "По умолчанию" : "Default").tag(0)
                        Text(appState.isRussian ? "По задержке" : "Latency").tag(1)
                        Text(appState.isRussian ? "По имени" : "Name").tag(2)
                    }
                    Toggle(appState.isRussian ? "По убыванию" : "Descending", isOn: $group.sortDescending)
                }

                Section(appState.isRussian ? "Подписка" : "Subscription") {
                    TextField("https://...", text: $group.url)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Toggle(appState.isRussian ? "Пропустить автообновление" : "Skip Auto Update", isOn: $group.skipAutoUpdate)
                    Toggle(appState.isRussian ? "Удалять недоступные" : "Auto-clear Unavailable", isOn: $group.autoClearUnavailable)
                }

                if !isNew && group.id != 0 {
                    Section {
                        Button(role: .destructive) {
                            appState.deleteGroup(id: group.id)
                            dismiss()
                        } label: {
                            Text(appState.t("action.delete"))
                        }
                    }
                }
            }
            .navigationTitle(isNew ? appState.t("profiles.new_group") : appState.t("profiles.edit_group"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("action.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appState.t("action.save")) {
                        if group.name.trimmingCharacters(in: .whitespaces).isEmpty {
                            group.name = group.isSubscription ? "Subscription" : "Group"
                        }
                        appState.saveGroup(group)
                        dismiss()
                    }
                }
            }
        }
    }
}

public struct QRCodeShareSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let profile: ProxyProfile
    private var shareURI: String { ProxyShareLinkEncoder.encode(profile) }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let image = generateQR(from: shareURI) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding()
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                Text(profile.name)
                    .font(.headline)
                Text(shareURI)
                    .font(.caption.monospaced())
                    .lineLimit(4)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = shareURI
                        appState.toastMessage = appState.isRussian ? "Ссылка скопирована" : "Link copied"
                    } label: {
                        Label(appState.t("action.copy"), systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)

                    ShareLink(item: shareURI) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            }
            .padding()
            .navigationTitle(appState.t("action.share"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(appState.t("action.done")) { dismiss() }
                }
            }
        }
    }

    private func generateQR(from text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

public struct QRScannerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let onScanned: (String) -> Void
    @State private var selectedPhoto: PhotosPickerItem?

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                CameraQRPreview { code in
                    onScanned(code)
                    dismiss()
                }
                .ignoresSafeArea()

                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label(appState.isRussian ? "Выбрать фото из галереи" : "Choose QR from Photos", systemImage: "photo.on.rectangle")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                }
                .padding(.bottom, 24)
            }
            .navigationTitle(appState.t("profiles.scan_qr"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("action.cancel")) { dismiss() }
                }
            }
            .onChange(of: selectedPhoto) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data),
                       let ciImage = CIImage(image: uiImage),
                       let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]),
                       let feature = detector.features(in: ciImage).compactMap({ $0 as? CIQRCodeFeature }).first,
                       let payload = feature.messageString {
                        await MainActor.run {
                            onScanned(payload)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

private struct CameraQRPreview: UIViewControllerRepresentable {
    let onDetect: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let vc = QRScannerController()
        vc.onDetect = onDetect
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerController, context: Context) {}
}

private final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onDetect: ((String) -> Void)?
    private var session: AVCaptureSession?
    private var didEmit = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        self.session = session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session?.stopRunning()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !didEmit,
              let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let val = obj.stringValue, !val.isEmpty else { return }
        didEmit = true
        session?.stopRunning()
        onDetect?(val)
    }
}
