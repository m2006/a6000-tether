import Foundation
import UIKit
import ImageIO

enum PhotoMediaKind: String, Codable {
    case jpeg
    case raw
    case unknown

    var badgeTitle: String {
        switch self {
        case .jpeg: return "JPEG"
        case .raw: return "RAW"
        case .unknown: return "文件"
        }
    }
}

struct CapturedPhoto: Identifiable, Hashable {
    let id: UUID
    let fileURL: URL
    let fileName: String
    let createdAt: Date
    let byteCount: Int
    let pixelWidth: Int?
    let pixelHeight: Int?
    let contentHash: String?
    let mediaKind: PhotoMediaKind
    let source: PhotoSource
    var isFavorite: Bool
    var rating: Int
    var projectID: UUID?

    init(
        id: UUID = UUID(),
        fileURL: URL,
        fileName: String,
        createdAt: Date = Date(),
        byteCount: Int,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        contentHash: String? = nil,
        mediaKind: PhotoMediaKind? = nil,
        source: PhotoSource = .tether,
        isFavorite: Bool = false,
        rating: Int = 0,
        projectID: UUID? = nil
    ) {
        self.id = id
        self.fileURL = fileURL
        self.fileName = fileName
        self.createdAt = createdAt
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.contentHash = contentHash
        self.mediaKind = mediaKind ?? Self.inferMediaKind(fileName: fileName, fileURL: fileURL)
        self.source = source
        self.isFavorite = isFavorite
        self.rating = rating
        self.projectID = projectID
    }

    var isRAW: Bool { mediaKind == .raw }

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter
    }()

    var formattedByteSize: String {
        Self.byteFormatter.string(fromByteCount: Int64(byteCount))
    }

    var dimensionText: String {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else {
            return "尺寸未知"
        }
        return "\(pixelWidth)×\(pixelHeight)"
    }

    var sourceLabel: String {
        switch source {
        case .tether: return "联机"
        case .deviceCamera: return "本机"
        case .importAlbum: return "相册"
        case .importFile: return "导入"
        }
    }

    func loadImage(maxPixelSize: CGFloat = 4096) -> UIImage? {
        if isRAW {
            return RawImageDecoder.decodePreview(at: fileURL, maxPixelSize: maxPixelSize)
        }
        if let downsampled = Self.imageIODownsample(url: fileURL, maxPixelSize: maxPixelSize) {
            return downsampled.normalizedUpOrientation()
        }
        guard let image = UIImage(contentsOfFile: fileURL.path) else { return nil }
        return image.normalizedUpOrientation()
    }

    func loadThumbnail(maxPixelSize: CGFloat = 240) -> UIImage? {
        if isRAW {
            return RawImageDecoder.decodeThumbnail(at: fileURL, maxPixelSize: maxPixelSize)
        }
        let url = fileURL as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return loadImage(maxPixelSize: maxPixelSize)
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    func toMeta() -> ProjectPhotoMeta {
        ProjectPhotoMeta(
            id: id,
            fileName: fileName,
            createdAt: createdAt,
            byteCount: byteCount,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            contentHash: contentHash,
            mediaKindRaw: mediaKind.rawValue,
            sourceRaw: source.rawValue,
            isFavorite: isFavorite,
            rating: rating
        )
    }

    static func fromMeta(_ meta: ProjectPhotoMeta, projectID: UUID) -> CapturedPhoto {
        let url = ProjectStore.photosDirectory(projectID: projectID).appendingPathComponent(meta.fileName)
        return CapturedPhoto(
            id: meta.id,
            fileURL: url,
            fileName: meta.fileName,
            createdAt: meta.createdAt,
            byteCount: meta.byteCount,
            pixelWidth: meta.pixelWidth,
            pixelHeight: meta.pixelHeight,
            contentHash: meta.contentHash,
            mediaKind: meta.mediaKind,
            source: meta.source,
            isFavorite: meta.isFavorite,
            rating: meta.rating,
            projectID: projectID
        )
    }

    static func inferMediaKind(fileName: String, fileURL: URL) -> PhotoMediaKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ["arw", "dng", "tif", "tiff", "cr2", "nef", "raf", "orf", "rw2"].contains(ext) {
            return .raw
        }
        if ["jpg", "jpeg"].contains(ext) {
            return .jpeg
        }
        if let handle = try? FileHandle(forReadingFrom: fileURL) {
            defer { try? handle.close() }
            let head = (try? handle.read(upToCount: 4)) ?? Data()
            if head.count >= 4 {
                if ImagePayloadTrimmer.isTIFFHeader(head) { return .raw }
                if head[0] == 0xFF && head[1] == 0xD8 { return .jpeg }
            }
        }
        return .unknown
    }

    static func imageIODownsample(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard maxPixelSize > 0 else { return nil }
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }
}

extension UIImage {
    func normalizedUpOrientation() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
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
        case .disconnected: return "未连接"
        case .browsing: return "正在寻找相机…"
        case .handshaking(let name): return "正在握手：\(name)"
        case .connected(let name): return "已连接：\(name)"
        case .failed(let reason): return "失败：\(reason)"
        }
    }

    var shortText: String {
        switch self {
        case .disconnected: return "A6000 未连接"
        case .browsing: return "寻找 A6000…"
        case .handshaking: return "握手中…"
        case .connected: return "A6000 已连接"
        case .failed: return "连接失败"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
