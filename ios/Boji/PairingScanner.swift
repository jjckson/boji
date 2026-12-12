import SwiftUI
import AVFoundation

struct PairingScanner: UIViewControllerRepresentable {
    var completion: (Result<String, Error>) -> Void
    func makeUIViewController(context: Context) -> PairingCameraController {
        let controller = PairingCameraController(); controller.completion = completion; return controller
    }
    func updateUIViewController(_ controller: PairingCameraController, context: Context) {}
    static func dismantleUIViewController(_ controller: PairingCameraController, coordinator: ()) { controller.stop() }
}

final class PairingCameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var completion: ((Result<String, Error>) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "boji.pairing.camera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var finished = false
    private var cancelled = false // Accessed only by the capture queue.
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            guard allowed else { self.deliver(.failure(APIError(message: "请在系统设置中允许波吉使用相机，或使用手动配对。"))); return }
            self.queue.async { self.configure() }
        }
    }
    private func configure() {
        guard !cancelled else { return }
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            deliver(.failure(APIError(message: "此设备相机不可用，请使用手动配对。"))); return
        }
        session.beginConfiguration(); session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { session.commitConfiguration(); deliver(.failure(APIError(message: "无法启动扫码，请使用手动配对。"))); return }
        session.addOutput(output); output.setMetadataObjectsDelegate(self, queue: .main); output.metadataObjectTypes = [.qr]
        session.commitConfiguration()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.finished else { return }
            let layer = AVCaptureVideoPreviewLayer(session: self.session); layer.videoGravity = .resizeAspectFill
            self.preview = layer; self.view.layer.addSublayer(layer); layer.frame = self.view.bounds
        }
        session.startRunning()
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    func stop() { finished = true; queue.async { [self] in cancelled = true; if session.isRunning { session.stopRunning() } } }
    private func deliver(_ value: Result<String, Error>) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.finished else { return }
            self.stop(); self.completion?(value)
        }
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let text = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        deliver(.success(text))
    }
}

struct PairingConfirmationView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var invitation: PairingInvitation
    @State private var connecting = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BojiSectionCard(title: "核对资料服务") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(invitation.serviceName).font(.headline).foregroundStyle(BojiStyle.ink).accessibilityIdentifier("invitationServiceName")
                            Text(invitation.baseURL).font(.subheadline).foregroundStyle(BojiStyle.graphite).textSelection(.enabled).accessibilityIdentifier("invitationServiceURL")
                            if let expiry = invitation.expiry {
                                Text("邀请到期：" + expiry.formatted(date: .omitted, time: .standard))
                                    .font(.caption).foregroundStyle(BojiStyle.graphite)
                            }
                        }
                    }
                    BojiSectionCard(footer: "配对后会分别显示资料同步和手机保存状态。手机需要能访问此地址；自己的 Agent 需另行接入同一资料服务。") {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("确认后，这台 iPhone 将获得此资料服务的读写权限，并同步你的记录。请确认地址属于你信任的服务。")
                                .font(.subheadline).foregroundStyle(BojiStyle.ink)
                            Button(connecting ? "正在配对…" : "确认并配对") {
                                connecting = true; error = nil
                                Task {
                                    do { try invitation.validate(); try await store.pair(baseURL: invitation.baseURL, code: invitation.code); dismiss() }
                                    catch { self.error = error.localizedDescription }
                                    connecting = false
                                }
                            }
                            .buttonStyle(BojiPrimaryButtonStyle())
                            .disabled(connecting)
                            .accessibilityIdentifier("confirmInvitation")
                            ErrorNotice(message: error)
                        }
                    }
                }
                .padding(18)
            }
            .pageCanvas().navigationTitle("扫码接入").navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(connecting) }
            }.interactiveDismissDisabled(connecting)
        }.tint(BojiStyle.ink)
    }
}
