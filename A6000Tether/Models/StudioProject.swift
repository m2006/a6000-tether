import Foundation

struct StudioProject: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var photoCount: Int
    var coverFileName: String?

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), updatedAt: Date = Date(), photoCount: Int = 0, coverFileName: String? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.photoCount = photoCount
        self.coverFileName = coverFileName
    }
}

struct ProjectPhotoMeta: Identifiable, Codable, Hashable {
    var id: UUID
    var fileName: String
    var createdAt: Date
    var byteCount: Int
    var pixelWidth: Int?
    var pixelHeight: Int?
    var contentHash: String?
    var mediaKindRaw: String
    var sourceRaw: String
    var isFavorite: Bool
    var rating: Int

    var mediaKind: PhotoMediaKind {
        PhotoMediaKind(rawValue: mediaKindRaw) ?? .unknown
    }

    var source: PhotoSource {
        PhotoSource(rawValue: sourceRaw) ?? .importFile
    }
}

enum PhotoSource: String, Codable {
    case tether
    case deviceCamera
    case importAlbum
    case importFile
}
