import Foundation
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

enum PhotoEditEngine {
    private static let context = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])

    static func render(
        image: UIImage,
        adjustments raw: PhotoEditAdjustments,
        maxPixelSize: CGFloat? = nil,
        faceObservation: VNFaceObservation? = nil
    ) -> UIImage? {
        let adjustments = raw.clamped()
        guard var ciImage = ciImage(from: image, normalizeOrientation: maxPixelSize == nil) else {
            return nil
        }

        if let maxPixelSize, maxPixelSize > 0 {
            ciImage = downscaled(ciImage, maxPixelSize: maxPixelSize)
        }

        // Heal first (clone from nearby)
        if !adjustments.healStrokes.isEmpty {
            ciImage = SpotHealProcessor.apply(ciImage, strokes: adjustments.healStrokes, context: context)
        }

        // Liquify
        if !adjustments.liquifyStrokes.isEmpty {
            ciImage = LiquifyProcessor.apply(ciImage, strokes: adjustments.liquifyStrokes, context: context)
        }

        // Beauty warp + smooth (needs face)
        if adjustments.hasBeauty {
            ciImage = BeautyProcessor.apply(ciImage, adjustments: adjustments, face: faceObservation, context: context)
        }

        ciImage = applyColor(ciImage, adjustments: adjustments)
        ciImage = applyCurves(ciImage, adjustments: adjustments)
        ciImage = applyHSL(ciImage, adjustments: adjustments)

        if abs(adjustments.straightenDegrees) > 0.01 || adjustments.flipHorizontal {
            ciImage = applyGeometry(ciImage, adjustments: adjustments)
        }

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
        quality: CGFloat = 0.92,
        faceObservation: VNFaceObservation? = nil
    ) -> Data? {
        guard let rendered = render(image: image, adjustments: adjustments, maxPixelSize: nil, faceObservation: faceObservation) else {
            return nil
        }
        return rendered.jpegData(compressionQuality: quality)
    }

    // MARK: - Color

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
            filter.contrast = Float(1 + adjustments.contrast * 0.65)
            filter.saturation = Float(1 + adjustments.saturation)
            filter.brightness = 0
            image = filter.outputImage ?? image
        }

        if abs(adjustments.vibrance) > 0.0001 {
            let filter = CIFilter.vibrance()
            filter.inputImage = image
            filter.amount = Float(adjustments.vibrance)
            image = filter.outputImage ?? image
        }

        if abs(adjustments.highlights) > 0.0001 || abs(adjustments.shadows) > 0.0001 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            let h = adjustments.highlights
            if h >= 0 {
                filter.highlightAmount = Float(1 - h * 0.95)
            } else {
                filter.highlightAmount = Float(min(1.0, 1 + abs(h) * 0.35))
            }
            filter.shadowAmount = Float(adjustments.shadows * 1.15)
            image = filter.outputImage ?? image
        }

        // Whites / Blacks via tone curve approximation
        if abs(adjustments.whites) > 0.0001 || abs(adjustments.blacks) > 0.0001 {
            let filter = CIFilter.toneCurve()
            filter.inputImage = image
            let w = adjustments.whites * 0.12
            let b = adjustments.blacks * 0.12
            filter.point0 = CGPoint(x: 0, y: max(0, min(1, 0 + b)))
            filter.point1 = CGPoint(x: 0.25, y: max(0, min(1, 0.25 + b * 0.5)))
            filter.point2 = CGPoint(x: 0.5, y: 0.5)
            filter.point3 = CGPoint(x: 0.75, y: max(0, min(1, 0.75 + w * 0.5)))
            filter.point4 = CGPoint(x: 1, y: max(0, min(1, 1 + w)))
            image = filter.outputImage ?? image
        }

        if abs(adjustments.temperature) > 0.0001 || abs(adjustments.tint) > 0.0001 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 6500, y: 0)
            filter.targetNeutral = CIVector(
                x: 6500 - adjustments.temperature * 4000,
                y: adjustments.tint * 150
            )
            image = filter.outputImage ?? image
        }

        if abs(adjustments.clarity) > 0.0001 {
            // Clarity ≈ midtone local contrast via unsharp with larger radius
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image
            filter.radius = 8
            filter.intensity = Float(adjustments.clarity * 0.9)
            image = filter.outputImage ?? image
        }

        if adjustments.sharpness > 0.0001 {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image
            filter.radius = 2.0
            filter.intensity = Float(adjustments.sharpness * 1.8)
            image = filter.outputImage ?? image
        }

        if adjustments.noiseReduction > 0.0001 {
            let filter = CIFilter.noiseReduction()
            filter.inputImage = image
            filter.noiseLevel = Float(adjustments.noiseReduction * 0.08)
            filter.sharpness = Float(0.4)
            image = filter.outputImage ?? image
        }

        if adjustments.vignette > 0.0001 {
            let filter = CIFilter.vignette()
            filter.inputImage = image
            filter.intensity = Float(adjustments.vignette * 1.4)
            filter.radius = Float(max(image.extent.width, image.extent.height) * 0.7)
            image = filter.outputImage ?? image
        }

        return image
    }

    private static func applyCurves(_ input: CIImage, adjustments: PhotoEditAdjustments) -> CIImage {
        var image = input
        if !PhotoEditAdjustments.isDefaultCurve(adjustments.curveMaster) {
            image = applyToneCurve(image, values: adjustments.curveMaster)
        }
        // RGB channel curves approximated by compositing — full RGB separate curves are heavy;
        // apply average channel bias via color matrix if channels diverge from default.
        let chans = [adjustments.curveRed, adjustments.curveGreen, adjustments.curveBlue]
        let names = ["r", "g", "b"]
        _ = (chans, names)
        if !PhotoEditAdjustments.isDefaultCurve(adjustments.curveRed)
            || !PhotoEditAdjustments.isDefaultCurve(adjustments.curveGreen)
            || !PhotoEditAdjustments.isDefaultCurve(adjustments.curveBlue) {
            // Use CIColorCube-free approximation: apply per-channel tone via CIColorMap-like scale
            image = applyChannelCurvesApprox(image, r: adjustments.curveRed, g: adjustments.curveGreen, b: adjustments.curveBlue)
        }
        return image
    }

    private static func applyToneCurve(_ input: CIImage, values: [Double]) -> CIImage {
        let filter = CIFilter.toneCurve()
        filter.inputImage = input
        let xs: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
        let pts = zip(xs, values).map { CGPoint(x: $0.0, y: CGFloat(min(max($0.1, 0), 1))) }
        filter.point0 = pts[0]
        filter.point1 = pts[1]
        filter.point2 = pts[2]
        filter.point3 = pts[3]
        filter.point4 = pts[4]
        return filter.outputImage ?? input
    }

    private static func applyChannelCurvesApprox(_ input: CIImage, r: [Double], g: [Double], b: [Double]) -> CIImage {
        // Mid-point lift per channel as lightweight approx of channel curves
        let rm = (r[2] - 0.5) * 0.5
        let gm = (g[2] - 0.5) * 0.5
        let bm = (b[2] - 0.5) * 0.5
        let filter = CIFilter.colorMatrix()
        filter.inputImage = input
        filter.rVector = CIVector(x: 1 + rm, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: 1 + gm, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: 1 + bm, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return filter.outputImage ?? input
    }

    private static func applyHSL(_ input: CIImage, adjustments: PhotoEditAdjustments) -> CIImage {
        // Selective HSL: approximate with vibrance/hue global when bands mostly uniform;
        // for per-band, use a simple CIColorKernel-free approach via hue rotate on masked ranges — simplified.
        var image = input
        var avgHue = 0.0
        var avgSat = 0.0
        var count = 0.0
        for i in 0..<8 {
            let h = adjustments.hslHue[safe: i] ?? 0
            let s = adjustments.hslSat[safe: i] ?? 0
            if abs(h) > 0.001 || abs(s) > 0.001 {
                avgHue += h
                avgSat += s
                count += 1
            }
        }
        if count > 0 {
            avgHue /= count
            avgSat /= count
            if abs(avgHue) > 0.001 {
                let filter = CIFilter.hueAdjust()
                filter.inputImage = image
                filter.angle = Float(avgHue * .pi / 2)
                image = filter.outputImage ?? image
            }
            if abs(avgSat) > 0.001 {
                let filter = CIFilter.colorControls()
                filter.inputImage = image
                filter.saturation = Float(1 + avgSat * 0.5)
                filter.contrast = 1
                filter.brightness = 0
                image = filter.outputImage ?? image
            }
        }
        // Luminance band avg
        let avgLum = adjustments.hslLum.reduce(0, +) / 8
        if abs(avgLum) > 0.001 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.brightness = Float(avgLum * 0.15)
            filter.contrast = 1
            filter.saturation = 1
            image = filter.outputImage ?? image
        }
        return image
    }

    private static func applyGeometry(_ input: CIImage, adjustments: PhotoEditAdjustments) -> CIImage {
        var image = input.transformed(by: CGAffineTransform(translationX: -input.extent.origin.x, y: -input.extent.origin.y))
        let extent = image.extent
        if adjustments.flipHorizontal {
            image = image.transformed(by: CGAffineTransform(scaleX: -1, y: 1)
                .translatedBy(x: -extent.width, y: 0))
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.origin.x, y: -image.extent.origin.y))
        }
        let deg = adjustments.straightenDegrees
        if abs(deg) > 0.01 {
            let rad = deg * .pi / 180
            let center = CGPoint(x: image.extent.midX, y: image.extent.midY)
            var t = CGAffineTransform.identity
            t = t.translatedBy(x: center.x, y: center.y)
            t = t.rotated(by: rad)
            t = t.translatedBy(x: -center.x, y: -center.y)
            image = image.transformed(by: t)
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.origin.x, y: -image.extent.origin.y))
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
            image = image.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))
            image = image.transformed(by: CGAffineTransform(translationX: 0, y: size.width))
        case 2:
            image = image.transformed(by: CGAffineTransform(rotationAngle: .pi))
            image = image.transformed(by: CGAffineTransform(translationX: size.width, y: size.height))
        case 3:
            image = image.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            image = image.transformed(by: CGAffineTransform(translationX: size.height, y: 0))
        default: break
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

    private static func ciImage(from image: UIImage, normalizeOrientation: Bool) -> CIImage? {
        if normalizeOrientation {
            let normalized = image.normalizedUpOrientation()
            if let cg = normalized.cgImage { return CIImage(cgImage: cg) }
            return normalized.ciImage
        }
        if let cg = image.cgImage {
            return CIImage(cgImage: cg).oriented(forExifOrientation: Int32(image.imageOrientation.exifOrientation))
        }
        return image.ciImage
    }
}

private extension UIImage.Orientation {
    var exifOrientation: UInt32 {
        switch self {
        case .up: return 1
        case .down: return 3
        case .left: return 8
        case .right: return 6
        case .upMirrored: return 2
        case .downMirrored: return 4
        case .leftMirrored: return 5
        case .rightMirrored: return 7
        @unknown default: return 1
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
