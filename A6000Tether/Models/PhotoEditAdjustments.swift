import Foundation
import CoreGraphics

/// 本地修图参数。原图文件不改动，参数另存。
struct PhotoEditAdjustments: Codable, Equatable {
    /// 曝光，单位近似 EV，范围约 -2…2
    var exposure: Double = 0
    /// 对比度，-1…1，0 为原图
    var contrast: Double = 0
    /// 高光，-1…1
    var highlights: Double = 0
    /// 阴影，-1…1
    var shadows: Double = 0
    /// 饱和度，-1…1
    var saturation: Double = 0
    /// 色温，-1…1（冷 → 暖）
    var temperature: Double = 0
    /// 色调，-1…1（绿 → 品红）
    var tint: Double = 0
    /// 锐度，0…1
    var sharpness: Double = 0
    /// 顺时针 90° 次数，取模 4
    var rotationQuarterTurns: Int = 0
    /// 相对「旋转后」图像的归一化裁剪框（0…1）。nil 表示不裁。
    var cropRect: CodableRect? = nil

    static let identity = PhotoEditAdjustments()

    var isIdentity: Bool {
        self == .identity
    }

    var normalizedRotation: Int {
        let r = rotationQuarterTurns % 4
        return r >= 0 ? r : r + 4
    }

    mutating func rotateLeft() {
        rotationQuarterTurns = (normalizedRotation + 3) % 4
        // 旋转后旧裁剪框坐标系失效，清空以免错位
        cropRect = nil
    }

    mutating func rotateRight() {
        rotationQuarterTurns = (normalizedRotation + 1) % 4
        cropRect = nil
    }

    func clamped() -> PhotoEditAdjustments {
        var copy = self
        copy.exposure = min(max(exposure, -2), 2)
        copy.contrast = min(max(contrast, -1), 1)
        copy.highlights = min(max(highlights, -1), 1)
        copy.shadows = min(max(shadows, -1), 1)
        copy.saturation = min(max(saturation, -1), 1)
        copy.temperature = min(max(temperature, -1), 1)
        copy.tint = min(max(tint, -1), 1)
        copy.sharpness = min(max(sharpness, 0), 1)
        copy.rotationQuarterTurns = copy.normalizedRotation
        if let rect = cropRect {
            copy.cropRect = rect.clamped()
        }
        return copy
    }
}

struct CodableRect: Codable, Equatable {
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
        self.x = x
        self.y = y
        self.width = width
        self.height = height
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
    case free
    case square
    case threeTwo
    case fourThree
    case sixteenNine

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

    /// 宽/高。nil 表示自由。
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
    case none
    case last
    case preset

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
            adjustments: PhotoEditAdjustments(
                exposure: 0.15,
                contrast: 0.12,
                highlights: -0.18,
                shadows: 0.12,
                saturation: 0.08,
                temperature: 0.05,
                tint: 0,
                sharpness: 0.25
            ),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: "胶片",
            adjustments: PhotoEditAdjustments(
                exposure: 0.05,
                contrast: 0.22,
                highlights: -0.25,
                shadows: 0.2,
                saturation: -0.12,
                temperature: 0.18,
                tint: 0.06,
                sharpness: 0.15
            ),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: "冷调",
            adjustments: PhotoEditAdjustments(
                exposure: 0.05,
                contrast: 0.1,
                highlights: -0.1,
                shadows: 0.08,
                saturation: -0.05,
                temperature: -0.28,
                tint: -0.05,
                sharpness: 0.2
            ),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
            name: "暖阳",
            adjustments: PhotoEditAdjustments(
                exposure: 0.2,
                contrast: 0.08,
                highlights: -0.12,
                shadows: 0.15,
                saturation: 0.15,
                temperature: 0.32,
                tint: 0.04,
                sharpness: 0.18
            ),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111105")!,
            name: "黑白",
            adjustments: PhotoEditAdjustments(
                exposure: 0.05,
                contrast: 0.28,
                highlights: -0.15,
                shadows: 0.1,
                saturation: -1.0,
                temperature: 0,
                tint: 0,
                sharpness: 0.3
            ),
            isBuiltIn: true
        ),
        EditPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111106")!,
            name: "电影感",
            adjustments: PhotoEditAdjustments(
                exposure: -0.05,
                contrast: 0.2,
                highlights: -0.3,
                shadows: 0.18,
                saturation: -0.18,
                temperature: -0.08,
                tint: 0.08,
                sharpness: 0.22
            ),
            isBuiltIn: true
        )
    ]
}
