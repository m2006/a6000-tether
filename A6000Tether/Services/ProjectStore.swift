import Foundation
import UIKit

enum ProjectStore {
    private static var root: URL {
        let url = PhotoStore.documentsURL.appendingPathComponent("Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var indexURL: URL {
        PhotoStore.documentsURL.appendingPathComponent("projects-index.json")
    }

    static func projectDirectory(id: UUID) -> URL {
        let url = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: url.appendingPathComponent("photos", isDirectory: true), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: url.appendingPathComponent("edits", isDirectory: true), withIntermediateDirectories: true)
        return url
    }

    static func photosDirectory(projectID: UUID) -> URL {
        projectDirectory(id: projectID).appendingPathComponent("photos", isDirectory: true)
    }

    static func editsDirectory(projectID: UUID) -> URL {
        projectDirectory(id: projectID).appendingPathComponent("edits", isDirectory: true)
    }

    static func metaURL(projectID: UUID) -> URL {
        projectDirectory(id: projectID).appendingPathComponent("photos-meta.json")
    }

    // MARK: - Index

    static func loadProjects() -> [StudioProject] {
        migrateLegacyIfNeeded()
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([StudioProject].self, from: data) else {
            return []
        }
        return list.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func saveProjects(_ projects: [StudioProject]) {
        guard let data = try? JSONEncoder().encode(projects) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    @discardableResult
    static func createProject(name: String) -> StudioProject {
        var list = loadProjects()
        let project = StudioProject(name: name)
        _ = projectDirectory(id: project.id)
        list.insert(project, at: 0)
        saveProjects(list)
        return project
    }

    static func renameProject(id: UUID, name: String) {
        var list = loadProjects()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].name = name
        list[idx].updatedAt = Date()
        saveProjects(list)
    }

    static func touchProject(id: UUID, photoCount: Int, coverFileName: String?) {
        var list = loadProjects()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].updatedAt = Date()
        list[idx].photoCount = photoCount
        list[idx].coverFileName = coverFileName
        saveProjects(list)
    }

    static func deleteProject(id: UUID) {
        var list = loadProjects()
        list.removeAll { $0.id == id }
        saveProjects(list)
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Photos meta

    static func loadPhotoMeta(projectID: UUID) -> [ProjectPhotoMeta] {
        let url = metaURL(projectID: projectID)
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([ProjectPhotoMeta].self, from: data) else {
            return []
        }
        return list
    }

    static func savePhotoMeta(projectID: UUID, meta: [ProjectPhotoMeta]) {
        let url = metaURL(projectID: projectID)
        guard let data = try? JSONEncoder().encode(meta) else { return }
        try? data.write(to: url, options: .atomic)
        touchProject(id: projectID, photoCount: meta.count, coverFileName: meta.first?.fileName)
    }

    // MARK: - Legacy migration (flat Documents → default project)

    private static let migratedKey = "legacyPhotosMigratedV1"
    /// savePhotoMeta -> touchProject -> loadProjects -> migrateLegacyIfNeeded。
    /// 迁移尚未写完成标记时会再次进入迁移，造成无限递归，启动即栈溢出闪退、黑屏。
    private static var isMigratingLegacy = false

    static func migrateLegacyIfNeeded() {
        guard !isMigratingLegacy else { return }
        guard !UserDefaults.standard.bool(forKey: migratedKey) else { return }
        isMigratingLegacy = true
        defer { isMigratingLegacy = false }
        let legacy = PhotoStore.loadExistingPhotosFromRootDocuments()
        if legacy.isEmpty {
            UserDefaults.standard.set(true, forKey: migratedKey)
            return
        }
        var list = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([StudioProject].self, from: $0) } ?? []
        let project = StudioProject(name: "历史联机照片")
        _ = projectDirectory(id: project.id)
        let photosDir = photosDirectory(projectID: project.id)
        var meta: [ProjectPhotoMeta] = []
        for photo in legacy {
            let dest = photosDir.appendingPathComponent(photo.fileName)
            if !FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.copyItem(at: photo.fileURL, to: dest)
            }
            // move edit json if any
            let oldEdit = PhotoStore.documentsURL
                .appendingPathComponent("Edits", isDirectory: true)
                .appendingPathComponent(photo.fileName
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: ":", with: "_") + ".json")
            if FileManager.default.fileExists(atPath: oldEdit.path) {
                let newEdit = editsDirectory(projectID: project.id).appendingPathComponent(oldEdit.lastPathComponent)
                try? FileManager.default.copyItem(at: oldEdit, to: newEdit)
            }
            meta.append(ProjectPhotoMeta(
                id: photo.id,
                fileName: photo.fileName,
                createdAt: photo.createdAt,
                byteCount: photo.byteCount,
                pixelWidth: photo.pixelWidth,
                pixelHeight: photo.pixelHeight,
                contentHash: photo.contentHash,
                mediaKindRaw: photo.mediaKind.rawValue,
                sourceRaw: PhotoSource.tether.rawValue,
                isFavorite: false,
                rating: 0
            ))
        }
        savePhotoMeta(projectID: project.id, meta: meta)
        list.insert(project, at: 0)
        saveProjects(list)
        UserDefaults.standard.set(true, forKey: migratedKey)
    }
}
