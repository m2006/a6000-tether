import Foundation
import UIKit
import ImageIO
import CoreImage

/// 索尼 ARW / 通用 RAW 预览解码。UIImage 直接读 ARW 通常失败。
enum RawImageDecoder {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 解码用于显示的位图。优先 CIRAWFilter，其次 CGImageSource 嵌入预览 / 全图缩略。
    static func decodePreview(at url: URL, maxPixelSize: CGFloat = 2200) -> UIImage? {
        if let raw = decodeWithCIRAW(url: url, maxPixelSize: maxPixelSize) {
            return raw
        }
        if let embedded = decodeEmbeddedPreview(url: url, maxPixelSize: maxPixelSize) {
            return embedded
        }
        return decodeWithImageIOThumbnail(url: url, maxPixelSize: maxPixelSize)
    }

    static func decodePreview(data: Data, maxPixelSize: CGFloat = 2200) -> UIImage? {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("a6000-raw-\(UUID().uuidString).arw")
        do {
            try data.write(to: temp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: temp) }
            return decodePreview(at: temp, maxPixelSize: maxPixelSize)
        } catch {
            return nil
        }
    }

    /// 缩略图优先用 ImageIO 内嵌预览，避免小图也跑完整 RAW 解码。
    static func decodeThumbnail(at url: URL, maxPixelSize: CGFloat = 240) -> UIImage? {
        if let thumbnail = decodeWithImageIOThumbnail(url: url, maxPixelSize: maxPixelSize) {
            return thumbnail
        }
        if let embedded = decodeEmbeddedPreview(url: url, maxPixelSize: maxPixelSize) {
            return embedded
        }
        return decodeWithCIRAW(url: url, maxPixelSize: maxPixelSize)
    }

    /// 像素尺寸（若能从 ImageIO 读到）。
    static func pixelSize(at url: URL) -> (Int, Int)? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int
        let h = props?[kCGImagePropertyPixelHeight] as? Int
        if let w, let h, w > 0, h > 0 { return (w, h) }
        return nil
    }

    // MARK: - CIRAWFilter

    private static func decodeWithCIRAW(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        filter.isGamutMappingEnabled = false
        guard let ciImage = filter.outputImage else { return nil }
        let scaled = downscaled(ciImage, maxPixelSize: maxPixelSize)
        let extent = scaled.extent.integral
        guard extent.width > 1, extent.height > 1,
              let cg = ciContext.createCGImage(scaled, from: extent) else {
            return nil
        }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    // MARK: - Embedded preview / ImageIO

    private static func decodeEmbeddedPreview(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        if count > 1 {
            for index in 1 ..< count {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
                    return UIImage(cgImage: cg, scale: 1, orientation: .up)
                }
            }
        }
        return nil
    }

    private static func decodeWithImageIOThumbnail(url: URL, maxPixelSize: CGFloat) -> UIImage? {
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

    private static func downscaled(_ image: CIImage, maxPixelSize: CGFloat) -> CIImage {
        let extent = image.extent
        let longest = max(extent.width, extent.height)
        guard longest > maxPixelSize, maxPixelSize > 0 else {
            return image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        }
        let scale = maxPixelSize / longest
        var out = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        out = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return out
    }
}
