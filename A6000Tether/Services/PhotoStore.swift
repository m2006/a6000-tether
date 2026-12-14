import Foundation
import UIKit
import ImageIO
import CryptoKit

enum PhotoStoreError: LocalizedError {
    case undecodableImage
    case invalidJPEG
    case invalidRAW

    var errorDescription: String? {
        switch self {
        case .undecodableImage: return "收到的数据无法解码为图片，已丢弃"
        case .invalidJPEG: return "JPEG 数据不完整（缺少 SOI/EOI），已丢弃"
        case .invalidRAW: return "RAW/TIFF 数据无效，已丢弃"
        }
    }
}

enum PhotoStore {
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 保存到指定项目目录。ARW/TIFF 完整保留，不抽内嵌 JPEG。
    static func saveImageData(
        _ data: Data,
        preferredName: String?,
        projectID: UUID,
        source: PhotoSource
    ) throws -> CapturedPhoto {
        let payload = ImagePayloadTrimmer.trimToImagePayload(data)
        let mediaKind: PhotoMediaKind
        let ext: String
        var finalPayload = payload

        if ImagePayloadTrimmer.isTIFFHeader(payload) {
            guard payload.count > 128 else { throw PhotoStoreError.invalidRAW }
            mediaKind = .raw
            ext = preferredRAWExtension(preferredName: preferredName)
        } else if payload.count >= 2, payload[0] == 0xFF, payload[1] == 0xD8 {
            guard let jpeg = ImagePayloadTrimmer.extractJPEG(payload) else {
                throw PhotoStoreError.invalidJPEG
            }
            guard UIImage(data: jpeg) != nil else {
                throw PhotoStoreError.undecodableImage
            }
            finalPayload = jpeg
            mediaKind = .jpeg
            ext = "jpg"
        } else {
            guard UIImage(data: payload) != nil else {
                throw PhotoStoreError.undecodableImage
            }
            mediaKind = .unknown
            ext = "bin"
        }

        return try writePhoto(
            payload: finalPayload,
            preferredName: preferredName,
            ext: ext,
            mediaKind: mediaKind,
            projectID: projectID,
            source: source
        )
    }

    /// 兼容旧调用：写入临时根目录（迁移用）。
    static func saveImageData(_ data: Data, preferredName: String?) throws -> CapturedPhoto {
        // 无项目时写入 Documents 根，仅供迁移扫描
        let payload = ImagePayloadTrimmer.trimToImagePayload(data)
        if ImagePayloadTrimmer.isTIFFHeader(payload) {
            return try writeToRoot(payload: payload, preferredName: preferredName, ext: preferredRAWExtension(preferredName: preferredName), mediaKind: .raw, source: .tether)
        }
        if payload.count >= 2, payload[0] == 0xFF, payload[1] == 0xD8 {
            guard let jpeg = ImagePayloadTrimmer.extractJPEG(payload), UIImage(data: jpeg) != nil else {
                throw PhotoStoreError.invalidJPEG
            }
            return try writeToRoot(payload: jpeg, preferredName: preferredName, ext: "jpg", mediaKind: .jpeg, source: .tether)
        }
        throw PhotoStoreError.undecodableImage
    }

    private static func preferredRAWExtension(preferredName: String?) -> String {
        if let preferredName {
            let ext = (preferredName as NSString).pathExtension.lowercased()
            if ["arw", "dng", "tif", "tiff"].contains(ext) { return ext }
        }
        return "arw"
    }

    private static func writePhoto(
        payload: Data,
        preferredName: String?,
        ext: String,
        mediaKind: PhotoMediaKind,
        projectID: UUID,
        source: PhotoSource
    ) throws -> CapturedPhoto {
        let dir = ProjectStore.photosDirectory(projectID: projectID)
        let baseName = makeBaseName(preferredName: preferredName, ext: ext, mediaKind: mediaKind)
        var fileURL = dir.appendingPathComponent(baseName)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let stem = (baseName as NSString).deletingPathExtension
            let fileExt = (baseName as NSString).pathExtension
            fileURL = dir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(fileExt)")
        }
        try payload.write(to: fileURL, options: .atomic)

        let (width, height) = measure(payload: payload, fileURL: fileURL, mediaKind: mediaKind)
        return CapturedPhoto(
            fileURL: fileURL,
            fileName: fileURL.lastPathComponent,
            byteCount: payload.count,
            pixelWidth: width,
            pixelHeight: height,
            contentHash: sha256Hex(payload),
            mediaKind: mediaKind,
            source: source,
            projectID: projectID
        )
    }

    private static func writeToRoot(
        payload: Data,
        preferredName: String?,
        ext: String,
        mediaKind: PhotoMediaKind,
        source: PhotoSource
    ) throws -> CapturedPhoto {
        let baseName = makeBaseName(preferredName: preferredName, ext: ext, mediaKind: mediaKind)
        var fileURL = documentsURL.appendingPathComponent(baseName)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let stem = (baseName as NSString).deletingPathExtension
            fileURL = documentsURL.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(ext)")
        }
        try payload.write(to: fileURL, options: .atomic)
        let (width, height) = measure(payload: payload, fileURL: fileURL, mediaKind: mediaKind)
        return CapturedPhoto(
            fileURL: fileURL,
            fileName: fileURL.lastPathComponent,
            byteCount: payload.count,
            pixelWidth: width,
            pixelHeight: height,
            contentHash: sha256Hex(payload),
            mediaKind: mediaKind,
            source: source
        )
    }

    private static func makeBaseName(preferredName: String?, ext: String, mediaKind: PhotoMediaKind) -> String {
        if let preferredName, !preferredName.isEmpty {
            let cleaned = (preferredName as NSString).lastPathComponent
            let nameExt = (cleaned as NSString).pathExtension.lowercased()
            if nameExt.isEmpty {
                return "\(cleaned).\(ext)"
            } else if mediaKind == .raw, ["jpg", "jpeg"].contains(nameExt) {
                return "\((cleaned as NSString).deletingPathExtension).\(ext)"
            } else if mediaKind == .jpeg, ["arw", "dng", "tif", "tiff"].contains(nameExt) {
                return "\((cleaned as NSString).deletingPathExtension).jpg"
            }
            return cleaned
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "A6000-\(formatter.string(from: Date())).\(ext)"
    }

    private static func measure(payload: Data, fileURL: URL, mediaKind: PhotoMediaKind) -> (Int?, Int?) {
        if mediaKind == .raw {
            if let size = RawImageDecoder.pixelSize(at: fileURL) {
                return (size.0, size.1)
            }
            if let preview = RawImageDecoder.decodePreview(at: fileURL, maxPixelSize: 1600) {
                return (Int(preview.size.width), Int(preview.size.height))
            }
            return (nil, nil)
        }
        // 只读图片头里的尺寸 / 方向，不再把整张大图重绘一遍。
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithData(payload as CFData, sourceOptions as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let width = props[kCGImagePropertyPixelWidth] as? Int
            let height = props[kCGImagePropertyPixelHeight] as? Int
            let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
            if let width, let height, width > 0, height > 0 {
                if (5...8).contains(orientation) {
                    return (height, width)
                }
                return (width, height)
            }
        }
        if let image = UIImage(data: payload) {
            return (Int(image.size.width * image.scale), Int(image.size.height * image.scale))
        }
        return (nil, nil)
    }

    static func deletePhoto(_ photo: CapturedPhoto) {
        try? FileManager.default.removeItem(at: photo.fileURL)
    }

    /// 扫描 Documents 根目录遗留照片（不含 Projects/）
    static func loadExistingPhotosFromRootDocuments() -> [CapturedPhoto] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let allowed = Set(["jpg", "jpeg", "arw", "dng", "tif", "tiff"])
        var photos: [CapturedPhoto] = []
        for url in files {
            let ext = url.pathExtension.lowercased()
            guard allowed.contains(ext) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = values?.contentModificationDate ?? Date()
            let size = values?.fileSize ?? 0
            let kind = CapturedPhoto.inferMediaKind(fileName: url.lastPathComponent, fileURL: url)
            var width: Int?
            var height: Int?
            var hash: String?
            if let data = try? Data(contentsOf: url) {
                hash = sha256Hex(data)
                if kind == .jpeg {
                    guard UIImage(data: data) != nil else { continue }
                    if let image = UIImage(data: data)?.normalizedUpOrientation() {
                        width = Int(image.size.width * image.scale)
                        height = Int(image.size.height * image.scale)
                    }
                } else if kind == .raw {
                    guard ImagePayloadTrimmer.isTIFFHeader(data) || data.count > 128 else { continue }
                    if let s = RawImageDecoder.pixelSize(at: url) {
                        width = s.0; height = s.1
                    }
                } else {
                    guard UIImage(data: data) != nil else { continue }
                }
            }
            photos.append(CapturedPhoto(
                fileURL: url,
                fileName: url.lastPathComponent,
                createdAt: date,
                byteCount: size,
                pixelWidth: width,
                pixelHeight: height,
                contentHash: hash,
                mediaKind: kind,
                source: .tether
            ))
        }
        return photos.sorted { $0.createdAt > $1.createdAt }
    }

    static func loadExistingPhotos() -> [CapturedPhoto] {
        loadExistingPhotosFromRootDocuments()
    }
}
