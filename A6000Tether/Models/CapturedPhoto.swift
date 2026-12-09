import Foundation
import UIKit
import ImageIO

struct CapturedPhoto: Identifiable, Hashable {
    let id: UUID
    let fileURL: URL
    let fileName: String
    let createdAt: Date
    let byteCount: Int
    let pixelWidth: Int?
    let pixelHeight: Int?
    let contentHash: String?

    init(
        fileURL: URL,
        fileName: String,
        createdAt: Date = Date(),
        byteCount: Int,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        contentHash: String? = nil
    ) {
        self.id = UUID()
        self.fileURL = fileURL
        self.fileName = fileName
        self.createdAt = createdAt
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.contentHash = contentHash
    }

    var formattedByteSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter.string(fromByteCount: Int64(byteCount))
    }

    var dimensionText: String {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else {
            return "尺寸未知"
        }
        return "\(pixelWidth)×\(pixelHeight)"
    }

    /// 解码并把 EXIF 方向烘焙进像素，保证主预览与详情方向一致。
    func loadImage() -> UIImage? {
        guard let image = UIImage(contentsOfFile: fileURL.path) else { return nil }
        return image.normalizedUpOrientation()
    }

    /// 胶片条用的降采样缩略图（ImageIO），避免每次解码整张大图。
    func loadThumbnail(maxPixelSize: CGFloat = 240) -> UIImage? {
        let url = fileURL as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return loadImage()
        }
        return UIImage(cgImage: cgImage)
    }
}

extension UIImage {
    /// 将 imageOrientation 烘焙为 .up，避免各处显示方向不一致。
    func normalizedUpOrientation() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

enum ConnectionState: Equatable {
    case disconnected
    case browsing
    case handshaking(cameraName: String)
    case connected(cameraName: String)
    case failed(reason: String)

    var statusText: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .browsing:
            return "正在寻找相机…"
        case .handshaking(let name):
            return "正在握手：\(name)"
        case .connected(let name):
            return "已连接：\(name)"
        case .failed(let reason):
            return "失败：\(reason)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
