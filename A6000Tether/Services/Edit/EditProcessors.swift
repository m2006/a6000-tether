import Foundation
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

enum FaceDetector {
    static func primaryFace(in image: UIImage) -> VNFaceObservation? {
        guard let cg = image.cgImage else { return nil }
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        try? handler.perform([request])
        return (request.results as? [VNFaceObservation])?.sorted {
            ($0.boundingBox.width * $0.boundingBox.height) > ($1.boundingBox.width * $1.boundingBox.height)
        }.first
    }
}

enum BeautyProcessor {
    static func apply(
        _ input: CIImage,
        adjustments: PhotoEditAdjustments,
        face: VNFaceObservation?,
        context: CIContext
    ) -> CIImage {
        guard let face else { return input }
        var image = input
        let extent = image.extent

        // Face rect in image coords (Vision is bottom-left normalized)
        let box = face.boundingBox
        let faceRect = CGRect(
            x: extent.minX + box.minX * extent.width,
            y: extent.minY + box.minY * extent.height,
            width: box.width * extent.width,
            height: box.height * extent.height
        )

        if adjustments.beautySmooth > 0.001 {
            let blurred = image.applyingFilter("CIGaussianBlur", parameters: [
                kCIInputRadiusKey: adjustments.beautySmooth * 6
            ])
            // Soft mask ellipse over face
            let mask = softEllipseMask(in: extent, rect: faceRect.insetBy(dx: -faceRect.width * 0.05, dy: -faceRect.height * 0.05))
            let mix = CIFilter.blendWithMask()
            mix.inputImage = blurred
            mix.backgroundImage = image
            mix.maskImage = mask
            image = mix.outputImage?.cropped(to: extent) ?? image
        }

        if adjustments.beautyWhiten > 0.001 {
            let lifted = image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: adjustments.beautyWhiten * 0.12,
                kCIInputContrastKey: 1.0 - adjustments.beautyWhiten * 0.05,
                kCIInputSaturationKey: 1.0 - adjustments.beautyWhiten * 0.08
            ])
            let mask = softEllipseMask(in: extent, rect: faceRect)
            let mix = CIFilter.blendWithMask()
            mix.inputImage = lifted
            mix.backgroundImage = image
            mix.maskImage = mask
            image = mix.outputImage?.cropped(to: extent) ?? image
        }

        // Slim face / big eye via bump distortion at cheeks / eyes
        if adjustments.beautySlimFace > 0.001 {
            let cx = faceRect.midX
            let cy = faceRect.midY
            // Pinch cheeks slightly
            for sign in [-1.0, 1.0] {
                let filter = CIFilter.bumpDistortion()
                filter.inputImage = image
                filter.center = CGPoint(x: cx + CGFloat(sign) * faceRect.width * 0.28, y: cy)
                filter.radius = Float(faceRect.width * 0.22)
                filter.scale = Float(-adjustments.beautySlimFace * 0.35)
                image = filter.outputImage?.cropped(to: extent) ?? image
            }
        }

        if adjustments.beautyBigEye > 0.001, let landmarks = face.landmarks {
            let eyes = [landmarks.leftEye, landmarks.rightEye].compactMap { $0 }
            for eye in eyes {
                let pts = eye.normalizedPoints
                guard !pts.isEmpty else { continue }
                let avg = pts.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
                let nx = avg.x / CGFloat(pts.count)
                let ny = avg.y / CGFloat(pts.count)
                // Landmark points are in face bounding box space
                let px = faceRect.minX + nx * faceRect.width
                let py = faceRect.minY + ny * faceRect.height
                let filter = CIFilter.bumpDistortion()
                filter.inputImage = image
                filter.center = CGPoint(x: px, y: py)
                filter.radius = Float(faceRect.width * 0.12)
                filter.scale = Float(adjustments.beautyBigEye * 0.45)
                image = filter.outputImage?.cropped(to: extent) ?? image
            }
        }

        return image
    }

    private static func softEllipseMask(in extent: CGRect, rect: CGRect) -> CIImage {
        let generator = CIFilter.radialGradient()
        generator.center = CGPoint(x: rect.midX, y: rect.midY)
        generator.radius0 = Float(min(rect.width, rect.height) * 0.25)
        generator.radius1 = Float(min(rect.width, rect.height) * 0.55)
        generator.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        generator.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
        return (generator.outputImage ?? CIImage(color: .white)).cropped(to: extent)
    }
}

enum LiquifyProcessor {
    static func apply(_ input: CIImage, strokes: [LiquifyStroke], context: CIContext) -> CIImage {
        var image = input
        let extent = image.extent
        for stroke in strokes {
            guard stroke.points.count >= 1 else { continue }
            let radius = CGFloat(stroke.radius) * max(extent.width, extent.height)
            let strength = Float(stroke.strength)
            switch stroke.mode {
            case .push:
                // Chain small translations along path using bump with directional offset
                for i in 1..<stroke.points.count {
                    let a = stroke.points[i - 1].cgPoint
                    let b = stroke.points[i].cgPoint
                    let center = CGPoint(x: extent.minX + b.x * extent.width, y: extent.minY + (1 - b.y) * extent.height)
                    let dx = (b.x - a.x) * extent.width
                    let dy = -((b.y - a.y) * extent.height)
                    let filter = CIFilter.bumpDistortionLinear()
                    filter.inputImage = image
                    filter.center = center
                    filter.radius = Float(radius)
                    filter.scale = strength * 0.8
                    filter.angle = Float(atan2(dy, dx))
                    image = filter.outputImage?.cropped(to: extent) ?? image
                }
            case .expand:
                for p in stroke.points {
                    let center = CGPoint(x: extent.minX + p.x * extent.width, y: extent.minY + (1 - p.y) * extent.height)
                    let filter = CIFilter.bumpDistortion()
                    filter.inputImage = image
                    filter.center = center
                    filter.radius = Float(radius)
                    filter.scale = strength * 0.6
                    image = filter.outputImage?.cropped(to: extent) ?? image
                }
            case .shrink:
                for p in stroke.points {
                    let center = CGPoint(x: extent.minX + p.x * extent.width, y: extent.minY + (1 - p.y) * extent.height)
                    let filter = CIFilter.bumpDistortion()
                    filter.inputImage = image
                    filter.center = center
                    filter.radius = Float(radius)
                    filter.scale = -strength * 0.6
                    image = filter.outputImage?.cropped(to: extent) ?? image
                }
            }
        }
        return image
    }
}

enum SpotHealProcessor {
    /// 简单污点修复：从偏移采样区域 clone 并用羽化遮罩贴回。
    static func apply(_ input: CIImage, strokes: [HealStroke], context: CIContext) -> CIImage {
        var image = input
        let extent = image.extent
        for stroke in strokes {
            let center = CGPoint(
                x: extent.minX + stroke.center.x * extent.width,
                y: extent.minY + (1 - stroke.center.y) * extent.height
            )
            let radius = CGFloat(stroke.radius) * max(extent.width, extent.height)
            // Source offset to the right or left
            let offset: CGFloat = radius * 2.2
            let srcCenter = CGPoint(x: min(extent.maxX - radius, center.x + offset), y: center.y)

            let translated = image.transformed(by: CGAffineTransform(
                translationX: center.x - srcCenter.x,
                y: center.y - srcCenter.y
            ))

            let maskGrad = CIFilter.radialGradient()
            maskGrad.center = center
            maskGrad.radius0 = Float(radius * 0.3)
            maskGrad.radius1 = Float(radius)
            maskGrad.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            maskGrad.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
            let mask = (maskGrad.outputImage ?? CIImage()).cropped(to: extent)

            let blend = CIFilter.blendWithMask()
            blend.inputImage = translated
            blend.backgroundImage = image
            blend.maskImage = mask
            image = blend.outputImage?.cropped(to: extent) ?? image
        }
        return image
    }
}
