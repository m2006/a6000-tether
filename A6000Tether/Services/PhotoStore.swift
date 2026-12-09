import Foundation

enum PhotoStore {
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func saveImageData(_ data: Data, preferredName: String?) throws -> CapturedPhoto {
        let ext: String
        if data.count >= 2, data[0] == 0xFF, data[1] == 0xD8 {
            ext = "jpg"
        } else if data.count >= 4,
                  (data[0] == 0x49 && data[1] == 0x49) || (data[0] == 0x4D && data[1] == 0x4D) {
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

        try data.write(to: fileURL, options: .atomic)
        return CapturedPhoto(
            fileURL: fileURL,
            fileName: fileURL.lastPathComponent,
            byteCount: data.count
        )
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
            photos.append(
                CapturedPhoto(
                    fileURL: url,
                    fileName: url.lastPathComponent,
                    createdAt: date,
                    byteCount: size
                )
            )
        }
        return photos.sorted { $0.createdAt > $1.createdAt }
    }
}
