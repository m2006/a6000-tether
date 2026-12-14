import Foundation
import CoreGraphics

struct PhotoEditAdjustments: Codable, Equatable, Hashable {
    // Color
    var exposure: Double = 0
    var contrast: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var whites: Double = 0
    var blacks: Double = 0
    var temperature: Double = 0
    var tint: Double = 0
    var vibrance: Double = 0
    var saturation: Double = 0
    var clarity: Double = 0
    var sharpness: Double = 0
    var noiseReduction: Double = 0
    var vignette: Double = 0

    // Tone curve: 5 points y-values for input x = 0, 0.25, 0.5, 0.75, 1.0
    var curveMaster: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var curveRed: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var curveGreen: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var curveBlue: [Double] = [0, 0.25, 0.5, 0.75, 1]

    // HSL: 8 bands — red orange yellow green aqua blue purple magenta
    var hslHue: [Double] = Array(repeating: 0, count: 8)
    var hslSat: [Double] = Array(repeating: 0, count: 8)
    var hslLum: [Double] = Array(repeating: 0, count: 8)

    // Geometry
    var rotationQuarterTurns: Int = 0
    var flipHorizontal: Bool = false
    var straightenDegrees: Double = 0
    var cropRect: CodableRect? = nil

    // Beauty (Vision-based; no-op without face)
    var beautySmooth: Double = 0
    var beautyWhiten: Double = 0
    var beautySlimFace: Double = 0
    var beautyBigEye: Double = 0

    // Liquify strokes (normalized 0…1 brush path with mode)
    var liquifyStrokes: [LiquifyStroke] = []
    // Spot heal dabs
    var healStrokes: [HealStroke] = []

    static let identity = PhotoEditAdjustments()

    var isIdentity: Bool {
        self == .identity
    }

    var hasBeauty: Bool {
        beautySmooth > 0.001 || beautyWhiten > 0.001 || beautySlimFace > 0.001 || beautyBigEye > 0.001
    }

    var hasWarp: Bool {
        !liquifyStrokes.isEmpty || !healStrokes.isEmpty || abs(beautySlimFace) > 0.001 || abs(beautyBigEye) > 0.001
    }

    var normalizedRotation: Int {
        let r = rotationQuarterTurns % 4
        return r >= 0 ? r : r + 4
    }

    mutating func rotateLeft() {
        rotationQuarterTurns = (normalizedRotation + 3) % 4
        cropRect = nil
    }

    mutating func rotateRight() {
        rotationQuarterTurns = (normalizedRotation + 1) % 4
        cropRect = nil
    }

    func clamped() -> PhotoEditAdjustments {
        var c = self
        c.exposure = min(max(exposure, -2), 2)
        c.contrast = min(max(contrast, -1), 1)
        c.highlights = min(max(highlights, -1), 1)
        c.shadows = min(max(shadows, -1), 1)
        c.whites = min(max(whites, -1), 1)
        c.blacks = min(max(blacks, -1), 1)
        c.temperature = min(max(temperature, -1), 1)
        c.tint = min(max(tint, -1), 1)
        c.vibrance = min(max(vibrance, -1), 1)
        c.saturation = min(max(saturation, -1), 1)
        c.clarity = min(max(clarity, -1), 1)
        c.sharpness = min(max(sharpness, 0), 1)
        c.noiseReduction = min(max(noiseReduction, 0), 1)
        c.vignette = min(max(vignette, 0), 1)
        c.curveMaster = Self.clampCurve(curveMaster)
        c.curveRed = Self.clampCurve(curveRed)
        c.curveGreen = Self.clampCurve(curveGreen)
        c.curveBlue = Self.clampCurve(curveBlue)
        c.hslHue = hslHue.map { min(max($0, -1), 1) }
        c.hslSat = hslSat.map { min(max($0, -1), 1) }
        c.hslLum = hslLum.map { min(max($0, -1), 1) }
        while c.hslHue.count < 8 { c.hslHue.append(0) }
        while c.hslSat.count < 8 { c.hslSat.append(0) }
        while c.hslLum.count < 8 { c.hslLum.append(0) }
        c.hslHue = Array(c.hslHue.prefix(8))
        c.hslSat = Array(c.hslSat.prefix(8))
        c.hslLum = Array(c.hslLum.prefix(8))
        c.rotationQuarterTurns = c.normalizedRotation
        c.straightenDegrees = min(max(straightenDegrees, -45), 45)
        if let rect = cropRect { c.cropRect = rect.clamped() }
        c.beautySmooth = min(max(beautySmooth, 0), 1)
        c.beautyWhiten = min(max(beautyWhiten, 0), 1)
        c.beautySlimFace = min(max(beautySlimFace, 0), 1)
        c.beautyBigEye = min(max(beautyBigEye, 0), 1)
        return c
    }

    /// Color-only copy for presets (no geometry / liquify / heal)
    func colorOnly() -> PhotoEditAdjustments {
        var c = self
        c.rotationQuarterTurns = 0
        c.flipHorizontal = false
        c.straightenDegrees = 0
        c.cropRect = nil
        c.liquifyStrokes = []
        c.healStrokes = []
        return c
    }

    private static func clampCurve(_ values: [Double]) -> [Double] {
        var v = values
        while v.count < 5 { v.append(Double(v.count) * 0.25) }
        v = Array(v.prefix(5))
        return v.enumerated().map { idx, val in
            min(max(val, 0), 1)
        }
    }

    static func isDefaultCurve(_ values: [Double]) -> Bool {
        let def: [Double] = [0, 0.25, 0.5, 0.75, 1]
        guard values.count == 5 else { return false }
        for i in 0..<5 where abs(values[i] - def[i]) > 0.0001 { return false }
        return true
    }
}

struct CodableRect: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ rect: CGRect) {
        x = rect.origin.x
        y = rect.origin.y
        width = rect.size.width
        height = rect.size.height
    }

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    func clamped() -> CodableRect {
        let w = min(max(width, 0.05), 1)
        let h = min(max(height, 0.05), 1)
        let nx = min(max(x, 0), 1 - w)
        let ny = min(max(y, 0), 1 - h)
        return CodableRect(x: nx, y: ny, width: w, height: h)
    }
}

enum CropAspectPreset: String, CaseIterable, Identifiable {
    case free, square, threeTwo, fourThree, sixteenNine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: return "自由"
        case .square: return "1:1"
        case .threeTwo: return "3:2"
        case .fourThree: return "4:3"
        case .sixteenNine: return "16:9"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .threeTwo: return 3.0 / 2.0
        case .fourThree: return 4.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        }
    }
}

enum LiquifyMode: String, Codable, Hashable {
    case push, shrink, expand
}

struct LiquifyStroke: Codable, Equatable, Identifiable, Hashable {
    var id: UUID
    var mode: LiquifyMode
    var points: [CodablePoint]
    var radius: Double
    var strength: Double

    init(id: UUID = UUID(), mode: LiquifyMode, points: [CodablePoint], radius: Double, strength: Double) {
        self.id = id
        self.mode = mode
        self.points = points
        self.radius = radius
        self.strength = strength
    }
}

struct HealStroke: Codable, Equatable, Identifiable, Hashable {
    var id: UUID
    var center: CodablePoint
    var radius: Double

    init(id: UUID = UUID(), center: CodablePoint, radius: Double) {
        self.id = id
        self.center = center
        self.radius = radius
    }
}

struct CodablePoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    init(_ p: CGPoint) { x = p.x; y = p.y }
    init(x: Double, y: Double) { self.x = x; self.y = y }
}

enum HSLBand: Int, CaseIterable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .red: return "红"
        case .orange: return "橙"
        case .yellow: return "黄"
        case .green: return "绿"
        case .aqua: return "青"
        case .blue: return "蓝"
        case .purple: return "紫"
        case .magenta: return "品红"
        }
    }
}

struct EditPreset: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var adjustments: PhotoEditAdjustments
    var isBuiltIn: Bool

    init(id: UUID = UUID(), name: String, adjustments: PhotoEditAdjustments, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.adjustments = adjustments
        self.isBuiltIn = isBuiltIn
    }
}

enum NewPhotoEffectPolicy: String, CaseIterable, Identifiable {
    case none, last, preset
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "无效果"
        case .last: return "上一张效果"
        case .preset: return "指定预设"
        }
    }
}

enum PhotoEditBuiltInPresets {
    static let all: [EditPreset] = [
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            name: "通透",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.15; a.contrast = 0.12; a.highlights = -0.18; a.shadows = 0.12
                a.temperature = 0.05; a.vibrance = 0.1; a.saturation = 0.06; a.clarity = 0.08; a.sharpness = 0.25
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: "胶片",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.05; a.contrast = 0.22; a.highlights = -0.25; a.shadows = 0.2
                a.temperature = 0.18; a.tint = 0.06; a.saturation = -0.12; a.sharpness = 0.15; a.vignette = 0.25
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: "冷调",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.05; a.contrast = 0.1; a.highlights = -0.1; a.shadows = 0.08
                a.temperature = -0.28; a.tint = -0.05; a.saturation = -0.05; a.sharpness = 0.2
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
            name: "暖阳",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.2; a.contrast = 0.08; a.highlights = -0.12; a.shadows = 0.15
                a.temperature = 0.32; a.tint = 0.04; a.vibrance = 0.12; a.saturation = 0.12; a.sharpness = 0.18
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111105")!,
            name: "黑白",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.05; a.contrast = 0.28; a.highlights = -0.15; a.shadows = 0.1
                a.saturation = -1.0; a.clarity = 0.15; a.sharpness = 0.3
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111106")!,
            name: "电影感",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = -0.05; a.contrast = 0.2; a.highlights = -0.3; a.shadows = 0.18
                a.temperature = -0.08; a.tint = 0.08; a.saturation = -0.18; a.sharpness = 0.22; a.vignette = 0.35
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111107")!,
            name: "清新",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.18; a.contrast = 0.05; a.highlights = -0.08; a.shadows = 0.2
                a.whites = 0.08; a.temperature = -0.05; a.vibrance = 0.18; a.saturation = 0.05; a.clarity = -0.05
                return a
            }(),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111108")!,
            name: "人像柔光",
            adjustments: {
                var a = PhotoEditAdjustments()
                a.exposure = 0.12; a.contrast = -0.05; a.highlights = -0.15; a.shadows = 0.15
                a.temperature = 0.12; a.vibrance = 0.08; a.clarity = -0.1; a.sharpness = 0.1
                a.beautySmooth = 0.35; a.beautyWhiten = 0.25
                return a
            }(),
            isBuiltIn: true
        )
    ]
}
