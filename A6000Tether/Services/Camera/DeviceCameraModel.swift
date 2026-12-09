import Foundation
import AVFoundation
import UIKit
import SwiftUI

final class DeviceCameraModel: NSObject, ObservableObject {
    @Published var isSessionRunning = false
    @Published var isFront = false
    @Published var flashMode: AVCaptureDevice.FlashMode = .off
    @Published var showGrid = true
    @Published var errorMessage: String?
    @Published var isCapturing = false

    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var continuation: CheckedContinuation<UIImage, Error>?
    private let sessionQueue = DispatchQueue(label: "device.camera.session")

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    if ok { self?.configureAndStart() }
                    else { self?.errorMessage = "没有相机权限" }
                }
            }
        default:
            errorMessage = "没有相机权限，请到设置中开启"
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async { self.isSessionRunning = false }
        }
    }

    func flipCamera() {
        isFront.toggle()
        configureAndStart()
    }

    func cycleFlash() {
        switch flashMode {
        case .off: flashMode = .on
        case .on: flashMode = .auto
        default: flashMode = .off
        }
    }

    var flashTitle: String {
        switch flashMode {
        case .on: return "闪灯开"
        case .auto: return "闪灯自动"
        default: return "闪灯关"
        }
    }

    func capturePhoto() async throws -> UIImage {
        isCapturing = true
        defer { isCapturing = false }
        guard let connection = photoOutput.connection(with: .video), connection.isEnabled else {
            throw CameraError.notReady
        }
        let settings = AVCapturePhotoSettings()
        if photoOutput.supportedFlashModes.contains(flashMode) {
            settings.flashMode = flashMode
        }
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func configureAndStart() {
        let useFront = isFront
        sessionQueue.async {
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            self.session.inputs.forEach { self.session.removeInput($0) }
            self.session.outputs.forEach { self.session.removeOutput($0) }

            let position: AVCaptureDevice.Position = useFront ? .front : .back
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.errorMessage = "无法打开相机" }
                return
            }
            self.session.addInput(input)
            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
            }
            self.session.commitConfiguration()
            self.session.startRunning()
            DispatchQueue.main.async {
                self.isSessionRunning = true
                self.errorMessage = nil
            }
        }
    }
}

extension DeviceCameraModel: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        DispatchQueue.main.async {
            if let error {
                self.continuation?.resume(throwing: error)
                self.continuation = nil
                return
            }
            guard let data = photo.fileDataRepresentation(),
                  let image = UIImage(data: data) else {
                self.continuation?.resume(throwing: CameraError.decodeFailed)
                self.continuation = nil
                return
            }
            self.continuation?.resume(returning: image.normalizedUpOrientation())
            self.continuation = nil
        }
    }
}

enum CameraError: LocalizedError {
    case notReady, decodeFailed
    var errorDescription: String? {
        switch self {
        case .notReady: return "相机未就绪"
        case .decodeFailed: return "拍照数据无法解码"
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.videoPreviewLayer.session = session
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
