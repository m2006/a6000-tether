import Foundation

/// 编辑参数与预设。按项目分目录，键用文件名。
enum PhotoEditStore {
    private static var legacyEditsDirectory: URL {
        let url = PhotoStore.documentsURL.appendingPathComponent("Edits", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var presetsURL: URL {
        PhotoStore.documentsURL.appendingPathComponent("user-presets.json")
    }

    private static let policyKey = "newPhotoEffectPolicy"
    private static let policyPresetKey = "newPhotoEffectPresetID"
    private static let lastAdjustmentsKey = "lastPhotoEditAdjustments"

    private static func editsDirectory(projectID: UUID?) -> URL {
        if let projectID {
            return ProjectStore.editsDirectory(projectID: projectID)
        }
        return legacyEditsDirectory
    }

    static func loadAdjustments(forFileName fileName: String, projectID: UUID? = nil) -> PhotoEditAdjustments {
        let url = editsDirectory(projectID: projectID).appendingPathComponent(stableKey(fileName) + ".json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(PhotoEditAdjustments.self, from: data) {
            return decoded.clamped()
        }
        // 兼容旧全局 Edits/
        if projectID != nil {
            let legacy = legacyEditsDirectory.appendingPathComponent(stableKey(fileName) + ".json")
            if let data = try? Data(contentsOf: legacy),
               let decoded = try? JSONDecoder().decode(PhotoEditAdjustments.self, from: data) {
                return decoded.clamped()
            }
        }
        return .identity
    }

    static func saveAdjustments(_ adjustments: PhotoEditAdjustments, forFileName fileName: String, projectID: UUID? = nil) {
        let url = editsDirectory(projectID: projectID).appendingPathComponent(stableKey(fileName) + ".json")
        if adjustments.isIdentity {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONEncoder().encode(adjustments.clamped()) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func deleteAdjustments(forFileName fileName: String, projectID: UUID? = nil) {
        let url = editsDirectory(projectID: projectID).appendingPathComponent(stableKey(fileName) + ".json")
        try? FileManager.default.removeItem(at: url)
    }

    static func loadUserPresets() -> [EditPreset] {
        guard let data = try? Data(contentsOf: presetsURL),
              let decoded = try? JSONDecoder().decode([EditPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    static func saveUserPresets(_ presets: [EditPreset]) {
        let onlyUser = presets.filter { !$0.isBuiltIn }
        guard let data = try? JSONEncoder().encode(onlyUser) else { return }
        try? data.write(to: presetsURL, options: .atomic)
    }

    static func allPresets() -> [EditPreset] {
        PhotoEditBuiltInPresets.all + loadUserPresets()
    }

    static var newPhotoEffectPolicy: NewPhotoEffectPolicy {
        get {
            let raw = UserDefaults.standard.string(forKey: policyKey) ?? NewPhotoEffectPolicy.none.rawValue
            return NewPhotoEffectPolicy(rawValue: raw) ?? .none
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: policyKey) }
    }

    static var newPhotoEffectPresetID: UUID? {
        get {
            guard let raw = UserDefaults.standard.string(forKey: policyPresetKey) else { return nil }
            return UUID(uuidString: raw)
        }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: policyPresetKey) }
    }

    static var lastAdjustments: PhotoEditAdjustments {
        get {
            guard let data = UserDefaults.standard.data(forKey: lastAdjustmentsKey),
                  let decoded = try? JSONDecoder().decode(PhotoEditAdjustments.self, from: data) else {
                return .identity
            }
            return decoded.clamped()
        }
        set {
            if newValue.isIdentity {
                UserDefaults.standard.removeObject(forKey: lastAdjustmentsKey)
                return
            }
            if let data = try? JSONEncoder().encode(newValue.clamped()) {
                UserDefaults.standard.set(data, forKey: lastAdjustmentsKey)
            }
        }
    }

    static func adjustmentsForIncomingPhoto() -> PhotoEditAdjustments {
        switch newPhotoEffectPolicy {
        case .none: return .identity
        case .last: return lastAdjustments
        case .preset:
            guard let id = newPhotoEffectPresetID,
                  let preset = allPresets().first(where: { $0.id == id }) else {
                return .identity
            }
            return preset.adjustments
        }
    }

    private static func stableKey(_ fileName: String) -> String {
        fileName.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }
}
