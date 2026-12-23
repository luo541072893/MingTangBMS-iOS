import Foundation
import SwiftUI
import AVFoundation
import AudioToolbox
import UIKit

/// 快递单号相机扫码：支持一维码（Code128/39/93/EAN/ITF/Codabar）与二维码
struct BarcodeScannerView: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> ScannerVC {
        let vc = ScannerVC()
        vc.onScan = onScan
        vc.onCancel = onCancel
        vc.coordinator = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerVC, context: Context) {}

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let parent: BarcodeScannerView
        init(_ parent: BarcodeScannerView) { self.parent = parent }
        func metadataOutput(_ output: AVCaptureMetadataOutput,
                            didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = obj.stringValue, !value.isEmpty else { return }
            AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
            parent.onScan(value)
        }
    }
}

final class ScannerVC: UIViewController {
    var onScan: ((String) -> Void)?
    var onCancel: (() -> Void)?
    weak var coordinator: BarcodeScannerView.Coordinator?

    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupUI()
        setupCamera()
    }

    private func setupUI() {
        let cancel = UIButton(type: .system)
        cancel.setTitle("取消", for: .normal)
        cancel.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        cancel.tintColor = .white
        cancel.translatesAutoresizingMaskIntoConstraints = false
        cancel.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        view.addSubview(cancel)
        NSLayoutConstraint.activate([
            cancel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            cancel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16)
        ])

        let tip = UILabel()
        tip.text = "将快递单条码对准框内自动识别"
        tip.textColor = .white
        tip.font = .systemFont(ofSize: 14, weight: .medium)
        tip.textAlignment = .center
        tip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tip)
        NSLayoutConstraint.activate([
            tip.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            tip.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])

        // 扫描框
        let box = UIView()
        box.layer.borderColor = UIColor.systemCyan.cgColor
        box.layer.borderWidth = 2
        box.layer.cornerRadius = 10
        box.backgroundColor = .clear
        box.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(box)
        NSLayoutConstraint.activate([
            box.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            box.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            box.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.86),
            box.heightAnchor.constraint(equalToConstant: 160)
        ])
    }

    @objc private func cancelTapped() { onCancel?() }

    private func setupCamera() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            let lbl = UILabel()
            lbl.text = "无法打开相机，请检查相机权限"
            lbl.textColor = .white
            lbl.font = .systemFont(ofSize: 14)
            lbl.textAlignment = .center
            lbl.frame = view.bounds
            view.addSubview(lbl)
            return
        }
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        session.addOutput(out)
        out.setMetadataObjectsDelegate(coordinator, queue: DispatchQueue.main)
        out.metadataObjectTypes = [.ean13, .ean8, .code128, .code39, .code93, .itf14, .codabar, .qr, .pdf417, .aztec, .dataMatrix]
        let p = AVCaptureVideoPreviewLayer(session: session)
        p.videoGravity = .resizeAspectFill
        p.frame = view.bounds
        view.layer.insertSublayer(p, at: 0)
        preview = p
        session.startRunning()
    }

    override func viewDidLayoutSubviews() { preview?.frame = view.bounds }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.stopRunning()
    }
}
