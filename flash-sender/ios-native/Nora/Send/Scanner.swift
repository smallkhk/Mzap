import AVFoundation
import SwiftUI
import UIKit

struct Scanner: UIViewControllerRepresentable {
    let onAddress: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onAddress = onAddress
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {}

    final class Controller: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "tech.nora.scanner")
        private var preview: AVCaptureVideoPreviewLayer?
        private var active = false
        var onAddress: ((String) -> Void)?
        var onError: ((String) -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            active = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.active else { return }
                    if granted { self.configure() }
                    else { self.onError?("Camera access is off. Paste the recipient or allow camera access in Settings.") }
                }
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            active = false
            let capture = session
            queue.async { capture.stopRunning() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        private func configure() {
            if preview == nil {
                guard let camera = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
                    onError?("Camera unavailable. Paste the recipient address.")
                    return
                }
                session.addInput(input)
                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else {
                    session.removeInput(input)
                    onError?("QR scanning unavailable. Paste the recipient address.")
                    return
                }
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
                let layer = AVCaptureVideoPreviewLayer(session: session)
                layer.videoGravity = .resizeAspectFill
                layer.frame = view.bounds
                view.layer.addSublayer(layer)
                preview = layer
            }
            let capture = session
            queue.async { capture.startRunning() }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard active, let code = objects.first as? AVMetadataMachineReadableCodeObject,
                  let value = code.stringValue else { return }
            active = false
            onAddress?(value)
        }
    }
}
