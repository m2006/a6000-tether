import Foundation
import UIKit
import CryptoKit

enum PhotoStoreError: LocalizedError {
    case undecodableImage
    case invalidJPEG

    var errorDescription: String? {
        switch self {
        case .undecodableImage:
            return "收到的数据无法解码为图片，已丢弃"
        case .invalidJPEG:
            return "JPEG 数据不完整（缺少 SOI/EOI），已丢弃"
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

    /// 保存前：校验 JPEG 头尾，并用 UIImage 确认可解码；解不开就不入库。
    static func saveImageData(_ data: Data, preferredName: String?) throws -> CapturedPhoto {
        var payload = ImagePayloadTrimmer.trimToImagePayload(data)

        let isJPEG = payload.count >= 2 && payload[0] == 0xFF && payload[1] == 0xD8
        if isJPEG {
            guard let jpeg = ImagePayloadTrimmer.extractJPEG(payload) else {
                throw PhotoStoreError.invalidJPEG
            }
            payload = jpeg
            guard UIImage(data: payload) != nil else {
                throw PhotoStoreError.undecodableImage
            }
        } else if payload.count >= 4,
                  (payload[0] == 0x49 && payload[1] == 0x49) || (payload[0] == 0x4D && payload[1] == 0x4D) {
            // ARW/TIFF：允许保存，预览可能为空
        } else {
            // 未知格式：若 UIImage 解得开当图，否则拒绝
            guard UIImage(data: payload) != nil else {
                throw PhotoStoreError.undecodableImage
            }
        }

        let ext: String
        if payload.count >= 2, payload[0] == 0xFF, payload[1] == 0xD8 {
            ext = "jpg"
        } else if payload.count >= 4,
                  (payload[0] == 0x49 && payload[1] == 0x49) || (payload[0] == 0x4D && payload[1] == 0x4D) {
            ext = "arw"
        } else {
            ext = "bin"
        }

        let baseName: String
        if let preferredName, !preferredName.isEmpty {
            let cleaned = (preferredName as NSString).lastPathComponent
            if (cleaned as NSString).pathExtension.isEmpty {
                baseName = "\(cleaned).\(ext)"
            } else {
                baseName = cleaned
            }
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            baseName = "A6000-\(formatter.string(from: Date())).\(ext)"
        }

        var fileURL = documentsURL.appendingPathComponent(baseName)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let stem = (baseName as NSString).deletingPathExtension
            let fileExt = (baseName as NSString).pathExtension
            fileURL = documentsURL.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(fileExt)")
        }

        try payload.write(to: fileURL, options: .atomic)

        var width: Int?
        var height: Int?
        if let image = UIImage(data: payload)?.normalizedUpOrientation() {
            width = Int(image.size.width * image.scale)
            height = Int(image.size.height * image.scale)
        }

        return CapturedPhoto(
            fileURL: fileURL,
            fileName: fileURL.lastPathComponent,
            byteCount: payload.count,
            pixelWidth: width,
            pixelHeight: height,
            contentHash: sha256Hex(payload)
        )
    }

    static func deletePhoto(_ photo: CapturedPhoto) {
        try? FileManager.default.removeItem(at: photo.fileURL)
    }

    static func loadExistingPhotos() -> [CapturedPhoto] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let allowed = Set(["jpg", "jpeg", "arw", "dng", "tif", "tiff"])
        var photos: [CapturedPhoto] = []
        for url in files {
            let ext = url.pathExtension.lowercased()
            guard allowed.contains(ext) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = values?.contentModificationDate ?? Date()
            let size = values?.fileSize ?? 0

            // 启动时丢掉解不开的坏文件，避免胶片条出现损坏缩略图
            var width: Int?
            var height: Int?
            var hash: String?
            if let data = try? Data(contentsOf: url) {
                hash = sha256Hex(data)
                if ["jpg", "jpeg"].contains(ext) {
                    guard UIImage(data: data) != nil else { continue }
                }
                if let image = UIImage(data: data)?.normalizedUpOrientation() {
                    width = Int(image.size.width * image.scale)
                    height = Int(image.size.height * image.scale)
                }
            }

            photos.append(
                CapturedPhoto(
                    fileURL: url,
                    fileName: url.lastPathComponent,
                    createdAt: date,
                    byteCount: size,
                    pixelWidth: width,
                    pixelHeight: height,
                    contentHash: hash
                )
            )
        }
        return photos.sorted { $0.createdAt > $1.createdAt }
    }
}
