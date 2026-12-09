import Foundation
import ImageCaptureCore
import Combine
import UIKit

@MainActor
final class TetherController: NSObject, ObservableObject {
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var photos: [CapturedPhoto] = []
    @Published private(set) var latestPhoto: CapturedPhoto?
    @Published private(set) var statusDetail: String = "用数据线连接 A6000，并把 USB 连接设为「电脑遥控」。"
    @Published private(set) var isCapturing = false
    @Published private(set) var isDownloading = false

    private let browser = CameraBrowser()
    private var session: SonyCameraSession?
    private var pollTask: Task<Void, Never>?
    private var activeCamera: ICCameraDevice?
    private var openSessionContinuation: CheckedContinuation<Void, Error>?

    override init() {
        super.init()
        browser.delegate = self
        photos = PhotoStore.loadExistingPhotos()
        latestPhoto = photos.first
    }

    func start() {
        guard !browser.isRunning else { return }
        connectionState = .browsing
        statusDetail = "正在寻找 USB 相机…"
        browser.start()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        if let camera = activeCamera {
            camera.delegate = nil
            camera.requestCloseSession()
        }
        activeCamera = nil
        session = nil
        browser.stop()
        connectionState = .disconnected
        statusDetail = "已停止监听。"
    }

    /// 机身快门是主路径；此按钮为辅助。失败不影响继续接收机身拍摄。
    func captureFromApp() {
        guard let session, connectionState.isConnected, !isCapturing else { return }
        isCapturing = true
        statusDetail = "正在触发快门…"
        Task {
            do {
                try await session.triggerShutter()
                statusDetail = "已触发快门，等待照片…"
                // 轮询循环会负责下载；这里再主动等一轮，提升手感。
                try await waitAndDownload(using: session, timeoutSeconds: 12)
            } catch {
                statusDetail = "应用内拍摄失败（可改用机身快门）：\(error.localizedDescription)"
            }
            isCapturing = false
        }
    }

    // MARK: - Connect

    private func attach(camera: ICCameraDevice) {
        if activeCamera != nil { return }
        activeCamera = camera
        camera.delegate = self
        let name = camera.name ?? "索尼相机"
        connectionState = .handshaking(cameraName: name)
        statusDetail = "正在打开会话并握手…"

        Task {
            do {
                try await openICSession(camera)
                let newSession = SonyCameraSession(camera: camera)
                newSession.onLog = { [weak self] message in
                    Task { @MainActor in
                        self?.statusDetail = message
                    }
                }
                try await newSession.prepare()
                self.session = newSession
                connectionState = .connected(cameraName: newSession.cameraName)
                statusDetail = "已连接。按机身快门即可，照片会直接进入本应用。"
                if let leftover = newSession.leftoverImage {
                    do {
                        let photo = try PhotoStore.saveImageData(leftover.data, preferredName: leftover.info.filename)
                        photos.insert(photo, at: 0)
                        latestPhoto = photo
                        statusDetail = "已连接，并取回相机里已有的一张照片：\(photo.fileName)"
                    } catch {
                        statusDetail = "已连接，但相机里已有的照片没能保存：\(error.localizedDescription)"
                    }
                }
                startPolling(with: newSession)
            } catch {
                connectionState = .failed(reason: error.localizedDescription)
                statusDetail = error.localizedDescription
                camera.delegate = nil
                activeCamera = nil
                session = nil
            }
        }
    }

    private func detach(camera: ICCameraDevice) {
        guard activeCamera === camera else { return }
        pollTask?.cancel()
        pollTask = nil
        session = nil
        activeCamera = nil
        camera.delegate = nil
        connectionState = .browsing
        statusDetail = "相机已断开，继续等待连接…"
    }

    private func openICSession(_ camera: ICCameraDevice) async throws {
        if camera.hasOpenSession {
            return
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.openSessionContinuation = continuation
            camera.requestOpenSession()
        }
    }

    // MARK: - Poll / Download

    private func startPolling(with session: SonyCameraSession) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    if !self.isDownloading {
                        let ready = try await session.isImageReady()
                        if ready {
                            await self.downloadOnce(using: session)
                        }
                    }
                } catch {
                    if !Task.isCancelled {
                        self.statusDetail = "轮询：\(error.localizedDescription)"
                    }
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
    }

    private func waitAndDownload(using session: SonyCameraSession, timeoutSeconds: Double) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if Task.isCancelled { return }
            if try await session.isImageReady() {
                await downloadOnce(using: session)
                return
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    private func downloadOnce(using session: SonyCameraSession) async {
        if isDownloading { return }
        isDownloading = true
        defer { isDownloading = false }
        do {
            let result = try await session.downloadCapturedImage()
            let photo = try PhotoStore.saveImageData(result.data, preferredName: result.info.filename)
            photos.insert(photo, at: 0)
            latestPhoto = photo
            statusDetail = "已收到 \(photo.fileName)"
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch PTPError.notReady {
            // 竞态下可能刚好被取走，忽略。
        } catch {
            statusDetail = "下载失败：\(error.localizedDescription)"
        }
    }
}

extension TetherController: CameraBrowserDelegate {
    nonisolated func cameraBrowser(_ browser: CameraBrowser, didAdd camera: ICCameraDevice) {
        Task { @MainActor in
            self.attach(camera: camera)
        }
    }

    nonisolated func cameraBrowser(_ browser: CameraBrowser, didRemove camera: ICCameraDevice) {
        Task { @MainActor in
            self.detach(camera: camera)
        }
    }

    nonisolated func cameraBrowser(_ browser: CameraBrowser, didFail errorMessage: String) {
        Task { @MainActor in
            self.connectionState = .failed(reason: errorMessage)
            self.statusDetail = errorMessage
        }
    }
}

extension TetherController: ICDeviceDelegate {
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        Task { @MainActor in
            guard let continuation = self.openSessionContinuation else { return }
            self.openSessionContinuation = nil
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume(returning: ())
            }
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        // 无需处理
    }

    nonisolated func didRemove(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        Task { @MainActor in
            self.detach(camera: camera)
        }
    }
}

extension TetherController: ICCameraDeviceDelegate {
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: (any Error)?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: (any Error)?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {}
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
