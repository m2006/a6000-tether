import Foundation
import ImageCaptureCore

protocol CameraBrowserDelegate: AnyObject {
    func cameraBrowser(_ browser: CameraBrowser, didAdd camera: ICCameraDevice)
    func cameraBrowser(_ browser: CameraBrowser, didRemove camera: ICCameraDevice)
    func cameraBrowser(_ browser: CameraBrowser, didFail errorMessage: String)
}

/// 用 ImageCaptureCore 发现 USB 连接的 PTP 相机。
final class CameraBrowser: NSObject, ICDeviceBrowserDelegate {
    weak var delegate: CameraBrowserDelegate?

    private let browser = ICDeviceBrowser()
    private(set) var isRunning = false

    override init() {
        super.init()
        browser.delegate = self
        // 本地 USB 相机（Lightning / USB-C OTG）
        let combined = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: combined) ?? .camera
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        Task {
            // iOS 14+ 需要先拿到外接相机的控制权和内容访问权，否则可能一直发现不了相机。
            if #available(iOS 14.0, *) {
                _ = await browser.requestControlAuthorization()
                _ = await browser.requestContentsAuthorization()
            }
            await MainActor.run {
                guard self.isRunning else { return }
                self.browser.start()
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        browser.stop()
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        delegate?.cameraBrowser(self, didAdd: camera)
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        delegate?.cameraBrowser(self, didRemove: camera)
    }
}
