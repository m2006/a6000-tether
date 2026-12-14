import Foundation
import UIKit
import Photos
import Combine

/// 影像工作台主控：项目、联机、本机相机入库、导入、修图参数。
@MainActor
final class StudioController: ObservableObject {
    @Published private(set) var projects: [StudioProject] = []
    @Published var currentProjectID: UUID?
    @Published private(set) var photos: [CapturedPhoto] = []
    @Published var selectedPhotoID: CapturedPhoto.ID?
    @Published private(set) var adjustmentsByFileName: [String: PhotoEditAdjustments] = [:]
    @Published private(set) var presets: [EditPreset] = []
    @Published var newPhotoEffectPolicy: NewPhotoEffectPolicy = PhotoEditStore.newPhotoEffectPolicy {
        didSet { PhotoEditStore.newPhotoEffectPolicy = newPhotoEffectPolicy }
    }
    @Published var newPhotoEffectPresetID: UUID? = PhotoEditStore.newPhotoEffectPresetID {
        didSet { PhotoEditStore.newPhotoEffectPresetID = newPhotoEffectPresetID }
    }
    @Published var sortFavoritesFirst = false
    @Published var statusMessage: String?

    let tether = TetherController()

    private var seenHashes: Set<String> = []
    private var cancellables = Set<AnyCancellable>()

    init() {
        projects = ProjectStore.loadProjects()
        if projects.isEmpty {
            let p = ProjectStore.createProject(name: "默认项目")
            projects = ProjectStore.loadProjects()
            currentProjectID = p.id
        } else {
            currentProjectID = projects.first?.id
        }
        presets = PhotoEditStore.allPresets()
        reloadCurrentProjectPhotos()

        tether.onIngested = { [weak self] data, name in
            Task { @MainActor in
                await self?.ingestAsync(data: data, preferredName: name, source: .tether)
            }
        }
        tether.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
    }

    var currentProject: StudioProject? {
        projects.first { $0.id == currentProjectID }
    }

    var selectedPhoto: CapturedPhoto? {
        if let selectedPhotoID,
           let match = photos.first(where: { $0.id == selectedPhotoID }) {
            return match
        }
        return photos.first
    }

    func refreshProjects() {
        projects = ProjectStore.loadProjects()
    }

    func openProject(_ project: StudioProject) {
        currentProjectID = project.id
        reloadCurrentProjectPhotos()
    }

    @discardableResult
    func createProject(named name: String) -> StudioProject {
        let p = ProjectStore.createProject(name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名项目" : name)
        refreshProjects()
        openProject(p)
        return p
    }

    func renameProject(_ project: StudioProject, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ProjectStore.renameProject(id: project.id, name: trimmed)
        refreshProjects()
    }

    func renameCurrentProject(_ name: String) {
        guard let id = currentProjectID else { return }
        ProjectStore.renameProject(id: id, name: name)
        refreshProjects()
    }

    func deleteProject(_ project: StudioProject) {
        ProjectStore.deleteProject(id: project.id)
        refreshProjects()
        if currentProjectID == project.id {
            currentProjectID = projects.first?.id
            reloadCurrentProjectPhotos()
        }
    }

    func reloadCurrentProjectPhotos() {
        guard let id = currentProjectID else {
            photos = []
            selectedPhotoID = nil
            adjustmentsByFileName = [:]
            seenHashes = []
            return
        }
        let meta = ProjectStore.loadPhotoMeta(projectID: id)
        var list = meta.map { CapturedPhoto.fromMeta($0, projectID: id) }
        if sortFavoritesFirst {
            list.sort {
                if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
                return $0.createdAt > $1.createdAt
            }
        } else {
            list.sort { $0.createdAt > $1.createdAt }
        }
        photos = list
        selectedPhotoID = list.first?.id
        seenHashes = Set(list.compactMap(\.contentHash))
        adjustmentsByFileName = [:]
        for photo in list {
            let adj = PhotoEditStore.loadAdjustments(forFileName: photo.fileName, projectID: id)
            if !adj.isIdentity {
                adjustmentsByFileName[photo.fileName] = adj
            }
        }
    }

    func selectPhoto(_ photo: CapturedPhoto) {
        selectedPhotoID = photo.id
    }

    func toggleFavorite(_ photo: CapturedPhoto) {
        guard let id = currentProjectID,
              let idx = photos.firstIndex(where: { $0.id == photo.id }) else { return }
        photos[idx].isFavorite.toggle()
        persistMeta()
        if sortFavoritesFirst { reloadCurrentProjectPhotos() }
    }

    func deletePhotos(_ targets: [CapturedPhoto]) {
        guard let projectID = currentProjectID else { return }
        for photo in targets {
            PhotoStore.deletePhoto(photo)
            PhotoEditStore.deleteAdjustments(forFileName: photo.fileName, projectID: projectID)
            adjustmentsByFileName.removeValue(forKey: photo.fileName)
            if let hash = photo.contentHash { seenHashes.remove(hash) }
        }
        let ids = Set(targets.map(\.id))
        photos.removeAll { ids.contains($0.id) }
        if let selectedPhotoID, ids.contains(selectedPhotoID) {
            self.selectedPhotoID = photos.first?.id
        }
        persistMeta()
        statusMessage = "已删除 \(targets.count) 张"
    }

    func deletePhoto(_ photo: CapturedPhoto) {
        deletePhotos([photo])
    }

    // MARK: - Ingest

    @discardableResult
    func ingest(data: Data, preferredName: String?, source: PhotoSource) -> CapturedPhoto? {
        guard let projectID = currentProjectID else {
            statusMessage = "请先打开一个项目"
            return nil
        }
        let trimmed = ImagePayloadTrimmer.trimToImagePayload(data)
        let hash = PhotoStore.sha256Hex(trimmed)
        if seenHashes.contains(hash) {
            statusMessage = "已忽略重复照片"
            return nil
        }
        do {
            let photo = try PhotoStore.saveImageData(trimmed, preferredName: preferredName, projectID: projectID, source: source)
            if let h = photo.contentHash {
                if seenHashes.contains(h) {
                    PhotoStore.deletePhoto(photo)
                    statusMessage = "已忽略重复照片"
                    return nil
                }
                seenHashes.insert(h)
            } else {
                seenHashes.insert(hash)
            }

            let incoming = PhotoEditStore.adjustmentsForIncomingPhoto()
            if !incoming.isIdentity {
                adjustmentsByFileName[photo.fileName] = incoming
                PhotoEditStore.saveAdjustments(incoming, forFileName: photo.fileName, projectID: projectID)
            }

            photos.insert(photo, at: 0)
            selectedPhotoID = photo.id
            persistMeta()
            let kind = photo.mediaKind.badgeTitle
            statusMessage = "已加入 \(photo.fileName) · \(kind) · \(photo.formattedByteSize)"
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return photo
        } catch {
            statusMessage = "未入库：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func ingestJPEGImage(_ image: UIImage, preferredName: String?, source: PhotoSource) async -> CapturedPhoto? {
        let data = await Task.detached(priority: .userInitiated) {
            image.jpegData(compressionQuality: 0.92)
        }.value
        guard let data else {
            statusMessage = "无法编码照片"
            return nil
        }
        return await ingestAsync(data: data, preferredName: preferredName, source: source)
    }

    func ingestFileURL(_ url: URL, source: PhotoSource) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = await Task.detached(priority: .userInitiated) {
            try? Data(contentsOf: url)
        }.value
        guard let data else {
            statusMessage = "无法读取文件"
            return
        }
        _ = await ingestAsync(data: data, preferredName: url.lastPathComponent, source: source)
    }

    /// 后台完成去重哈希、写文件、尺寸读取，避免导入 / 联机收图时卡住界面。
    @discardableResult
    func ingestAsync(data: Data, preferredName: String?, source: PhotoSource) async -> CapturedPhoto? {
        guard let projectID = currentProjectID else {
            statusMessage = "请先打开一个项目"
            return nil
        }

        let prepared = await Task.detached(priority: .userInitiated) { () -> (Data, String) in
            let trimmed = ImagePayloadTrimmer.trimToImagePayload(data)
            return (trimmed, PhotoStore.sha256Hex(trimmed))
        }.value
        let trimmed = prepared.0
        let hash = prepared.1
        if seenHashes.contains(hash) {
            statusMessage = "已忽略重复照片"
            return nil
        }

        do {
            let photo = try await Task.detached(priority: .userInitiated) {
                try PhotoStore.saveImageData(
                    trimmed,
                    preferredName: preferredName,
                    projectID: projectID,
                    source: source
                )
            }.value

            if let h = photo.contentHash {
                if seenHashes.contains(h) {
                    PhotoStore.deletePhoto(photo)
                    statusMessage = "已忽略重复照片"
                    return nil
                }
                seenHashes.insert(h)
            } else {
                seenHashes.insert(hash)
            }

            let incoming = PhotoEditStore.adjustmentsForIncomingPhoto()
            if currentProjectID == projectID {
                if !incoming.isIdentity {
                    adjustmentsByFileName[photo.fileName] = incoming
                    PhotoEditStore.saveAdjustments(incoming, forFileName: photo.fileName, projectID: projectID)
                }
                photos.insert(photo, at: 0)
                selectedPhotoID = photo.id
                persistMeta()
            } else {
                if !incoming.isIdentity {
                    PhotoEditStore.saveAdjustments(incoming, forFileName: photo.fileName, projectID: projectID)
                }
                var meta = ProjectStore.loadPhotoMeta(projectID: projectID)
                meta.insert(photo.toMeta(), at: 0)
                ProjectStore.savePhotoMeta(projectID: projectID, meta: meta)
                refreshProjects()
            }

            let kind = photo.mediaKind.badgeTitle
            statusMessage = "已加入 \(photo.fileName) · \(kind) · \(photo.formattedByteSize)"
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return photo
        } catch {
            statusMessage = "未入库：\(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Edits

    func adjustments(for photo: CapturedPhoto) -> PhotoEditAdjustments {
        adjustmentsByFileName[photo.fileName] ?? .identity
    }

    func saveAdjustments(_ adjustments: PhotoEditAdjustments, for photo: CapturedPhoto) {
        guard let projectID = photo.projectID ?? currentProjectID else { return }
        let clamped = adjustments.clamped()
        if clamped.isIdentity {
            adjustmentsByFileName.removeValue(forKey: photo.fileName)
        } else {
            adjustmentsByFileName[photo.fileName] = clamped
        }
        PhotoEditStore.saveAdjustments(clamped, forFileName: photo.fileName, projectID: projectID)
        if !clamped.isIdentity {
            PhotoEditStore.lastAdjustments = clamped
        }
    }

    @discardableResult
    func syncAdjustments(_ adjustments: PhotoEditAdjustments, from source: CapturedPhoto) -> Int {
        let clamped = adjustments.clamped()
        guard let currentID = currentProjectID else { return 0 }
        var updated = adjustmentsByFileName
        var count = 0
        for photo in photos where photo.id != source.id {
            let projectID = photo.projectID ?? currentID
            if clamped.isIdentity {
                updated.removeValue(forKey: photo.fileName)
            } else {
                updated[photo.fileName] = clamped
            }
            PhotoEditStore.saveAdjustments(clamped, forFileName: photo.fileName, projectID: projectID)
            count += 1
        }
        adjustmentsByFileName = updated
        if !clamped.isIdentity {
            PhotoEditStore.lastAdjustments = clamped
        }
        return count
    }

    func saveUserPreset(name: String, adjustments: PhotoEditAdjustments) {
        var user = PhotoEditStore.loadUserPresets()
        user.insert(EditPreset(name: name, adjustments: adjustments.colorOnly().clamped(), isBuiltIn: false), at: 0)
        PhotoEditStore.saveUserPresets(user)
        presets = PhotoEditStore.allPresets()
    }

    func deleteUserPreset(_ preset: EditPreset) {
        guard !preset.isBuiltIn else { return }
        var user = PhotoEditStore.loadUserPresets()
        user.removeAll { $0.id == preset.id }
        PhotoEditStore.saveUserPresets(user)
        if newPhotoEffectPresetID == preset.id { newPhotoEffectPresetID = nil }
        presets = PhotoEditStore.allPresets()
    }

    func displayImage(for photo: CapturedPhoto, maxPixelSize: CGFloat? = 2200) -> UIImage? {
        guard let base = photo.loadImage(maxPixelSize: maxPixelSize ?? 2200) else { return nil }
        let adj = adjustments(for: photo)
        if adj.isIdentity { return base }
        return PhotoEditEngine.render(image: base, adjustments: adj, maxPixelSize: maxPixelSize) ?? base
    }

    func coverImage(for project: StudioProject) -> UIImage? {
        let meta = ProjectStore.loadPhotoMeta(projectID: project.id)
        let name = project.coverFileName ?? meta.first?.fileName
        guard let name else { return nil }
        let url = ProjectStore.photosDirectory(projectID: project.id).appendingPathComponent(name)
        let photo = CapturedPhoto(
            fileURL: url,
            fileName: name,
            createdAt: project.updatedAt,
            byteCount: 0
        )
        return photo.loadThumbnail(maxPixelSize: 720)
    }

    func displayThumbnail(for photo: CapturedPhoto) -> UIImage? {
        let adj = adjustments(for: photo)
        if adj.isIdentity { return photo.loadThumbnail() }
        guard let base = photo.loadThumbnail(maxPixelSize: 480) else { return photo.loadThumbnail() }
        return PhotoEditEngine.render(image: base, adjustments: adj, maxPixelSize: 480) ?? base
    }

    func savePhotoToAlbum(_ photo: CapturedPhoto) async -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "没有相册写入权限"
        }
        // RAW：分享原文件；JPEG：可写原文件
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: photo.fileURL)
            }
            return "已保存到系统相册：\(photo.fileName)"
        } catch {
            // 有些 RAW 不能直接进相册，尝试导出预览 JPEG
            if photo.isRAW {
                let data = await Task.detached(priority: .userInitiated) { () -> Data? in
                    guard let preview = photo.loadImage(maxPixelSize: 4096) else { return nil }
                    return preview.jpegData(compressionQuality: 0.92)
                }.value
                if let data {
                    return await saveEditedJPEGToAlbum(data: data, suggestedName: photo.fileName)
                }
            }
            return "保存失败：\(error.localizedDescription)"
        }
    }

    func saveEditedJPEGToAlbum(data: Data, suggestedName: String) async -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "没有相册写入权限"
        }
        let stem = (suggestedName as NSString).deletingPathExtension
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(stem)-edited-\(UUID().uuidString.prefix(6)).jpg")
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            do {
                try data.write(to: temp, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
        guard written else {
            return "导出失败：无法写入临时文件"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: temp)
            }
            try? FileManager.default.removeItem(at: temp)
            return "已导出修图 JPEG（原图/ARW 未改动）"
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return "导出失败：\(error.localizedDescription)"
        }
    }

    private func persistMeta() {
        guard let id = currentProjectID else { return }
        ProjectStore.savePhotoMeta(projectID: id, meta: photos.map { $0.toMeta() })
        refreshProjects()
    }
}
