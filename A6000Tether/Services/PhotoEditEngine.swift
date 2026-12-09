import Foundation
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum PhotoEditEngine {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// 生成预览或导出图。maxPixelSize 用于滑杆实时预览降采样。
    static func render(
        image: UIImage,
        adjustments raw: PhotoEditAdjustments,
        maxPixelSize: CGFloat? = nil
    ) -> UIImage? {
        let adjustments = raw.clamped()
        guard var ciImage = ciImage(from: image) else { return nil }

        if let maxPixelSize, maxPixelSize > 0 {
            ciImage = downscaled(ciImage, maxPixelSize: maxPixelSize)
        }

        ciImage = applyColor(ciImage, adjustments: adjustments)
        ciImage = applyRotation(ciImage, quarterTurns: adjustments.normalizedRotation)
        if let crop = adjustments.cropRect {
            ciImage = applyCrop(ciImage, normalized: crop.cgRect)
        }

        let extent = ciImage.extent.integral
        guard extent.width > 1, extent.height > 1,
              let cgImage = context.createCGImage(ciImage, from: extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    static func exportJPEG(
        image: UIImage,
        adjustments: PhotoEditAdjustments,
        quality: CGFloat = 0.92
    ) -> Data? {
        guard let rendered = render(image: image, adjustments: adjustments, maxPixelSize: nil) else {
            return nil
        }
        return rendered.jpegData(compressionQuality: quality)
    }

    // MARK: - Pipeline

    private static func applyColor(_ input: CIImage, adjustments: PhotoEditAdjustments) -> CIImage {
        var image = input

        if abs(adjustments.exposure) > 0.0001 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = image
            filter.ev = Float(adjustments.exposure)
            image = filter.outputImage ?? image
        }

        if abs(adjustments.contrast) > 0.0001 || abs(adjustments.saturation) > 0.0001 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            // CI 默认 contrast=1；这里把 -1…1 映射到 0.5…1.5
            filter.contrast = Float(1 + adjustments.contrast * 0.5)
            filter.saturation = Float(1 + adjustments.saturation)
            filter.brightness = 0
            image = filter.outputImage ?? image
        }

        if abs(adjustments.highlights) > 0.0001 || abs(adjustments.shadows) > 0.0001 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            // highlightAmount: 0…1，1 保留高光；向左压高光 → 减小
            filter.highlightAmount = Float(1 - max(adjustments.highlights, 0) * 0.85)
            // shadowAmount: -1…1
            filter.shadowAmount = Float(adjustments.shadows)
            image = filter.outputImage ?? image
        }

        if abs(adjustments.temperature) > 0.0001 || abs(adjustments.tint) > 0.0001 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            // 以 D65 为中性点，偏移目标白点
            let neutral = CIVector(x: 6500, y: 0)
            let target = CIVector(
                x: 6500 - adjustments.temperature * 2500,
                y: adjustments.tint * 100
            )
            filter.neutral = neutral
            filter.targetNeutral = target
            image = filter.outputImage ?? image
        }

        if adjustments.sharpness > 0.0001 {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image
            filter.radius = 1.5
            filter.intensity = Float(adjustments.sharpness * 1.2)
            image = filter.outputImage ?? image
        }

        return image
    }

    private static func applyRotation(_ input: CIImage, quarterTurns: Int) -> CIImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else { return input }

        var image = input.transformed(by: CGAffineTransform(translationX: -input.extent.origin.x, y: -input.extent.origin.y))
        let size = image.extent.size

        switch turns {
        case 1:
            // 顺时针 90：先旋转，再平移回正
            image = image.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))
            image = image.transformed(by: CGAffineTransform(translationX: 0, y: size.width))
        case 2:
            image = image.transformed(by: CGAffineTransform(rotationAngle: .pi))
            image = image.transformed(by: CGAffineTransform(translationX: size.width, y: size.height))
        case 3:
            image = image.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            image = image.transformed(by: CGAffineTransform(translationX: size.height, y: 0))
        default:
            break
        }

        return image.transformed(by: CGAffineTransform(translationX: -image.extent.origin.x, y: -image.extent.origin.y))
    }

    private static func applyCrop(_ input: CIImage, normalized: CGRect) -> CIImage {
        let extent = input.extent
        let rect = CGRect(
            x: extent.minX + normalized.minX * extent.width,
            y: extent.minY + (1 - normalized.maxY) * extent.height,
            width: normalized.width * extent.width,
            height: normalized.height * extent.height
        ).integral
        return input.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y))
    }

    private static func downscaled(_ image: CIImage, maxPixelSize: CGFloat) -> CIImage {
        let extent = image.extent
        let longest = max(extent.width, extent.height)
        guard longest > maxPixelSize else { return image }
        let scale = maxPixelSize / longest
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    private static func ciImage(from image: UIImage) -> CIImage? {
        let normalized = image.normalizedUpOrientation()
        if let cg = normalized.cgImage {
            return CIImage(cgImage: cg)
        }
        if let ci = normalized.ciImage {
            return ci
        }
        return nil
    }
}
