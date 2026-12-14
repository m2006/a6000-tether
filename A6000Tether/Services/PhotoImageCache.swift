import Foundation
import SwiftUI
import UIKit

/// 标识一次图片请求；作为 SwiftUI `.task(id:)` 的 id，参数变化时自动重新加载。
struct PhotoImageRequestKey: Equatable {
    let photoID: UUID
    let path: String
    let maxPixelSize: Int
    let adjustments: PhotoEditAdjustments

    init(photo: CapturedPhoto, maxPixelSize: CGFloat, adjustments: PhotoEditAdjustments) {
        photoID = photo.id
        path = photo.fileURL.path
        self.maxPixelSize = Int(maxPixelSize)
        self.adjustments = adjustments
    }
}

/// 缩略图与预览图缓存。
///
/// 图片解码和 Core Image 渲染全部放在后台线程，主线程只取缓存或等待结果；
/// 同一张图 / 同一组参数的并发请求会合并成一次实际加载，避免列表滚动时重复解码。
final class PhotoImageCache: @unchecked Sendable {
    static let shared = PhotoImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inFlight: [String: (id: UUID, task: Task<UIImage?, Never>)] = [:]

    private init() {
        cache.countLimit = 600
        cache.totalCostLimit = 160 * 1024 * 1024
    }

    // MARK: - Synchronous cache lookups

    func cachedThumbnail(
        for photo: CapturedPhoto,
        maxPixelSize: CGFloat = 240,
        adjustments: PhotoEditAdjustments = .identity
    ) -> UIImage? {
        let key = Self.cacheKey(
            mode: "thumb",
            photo: photo,
            maxPixelSize: maxPixelSize,
            adjustments: adjustments.clamped()
        )
        return cache.object(forKey: key as NSString)
    }

    func cachedDisplayImage(
        for photo: CapturedPhoto,
        maxPixelSize: CGFloat = 2200,
        adjustments: PhotoEditAdjustments = .identity
    ) -> UIImage? {
        let key = Self.cacheKey(
            mode: "display",
            photo: photo,
            maxPixelSize: maxPixelSize,
            adjustments: adjustments.clamped()
        )
        return cache.object(forKey: key as NSString)
    }

    // MARK: - Async loads

    func thumbnail(
        for photo: CapturedPhoto,
        maxPixelSize: CGFloat = 240,
        adjustments raw: PhotoEditAdjustments = .identity
    ) async -> UIImage? {
        let adjustments = raw.clamped()
        let key = Self.cacheKey(mode: "thumb", photo: photo, maxPixelSize: maxPixelSize, adjustments: adjustments)
        if let hit = cache.object(forKey: key as NSString) { return hit }

        let baseKey = Self.cacheKey(mode: "thumb", photo: photo, maxPixelSize: maxPixelSize, adjustments: .identity)
        return await load(key: key) {
            let base = Self.shared.cachedBaseImage(key: baseKey) {
                photo.loadThumbnail(maxPixelSize: maxPixelSize)
            }
            guard let base else { return nil }
            if adjustments.isIdentity { return base }
            return PhotoEditEngine.render(image: base, adjustments: adjustments, maxPixelSize: maxPixelSize) ?? base
        }
    }

    func displayImage(
        for photo: CapturedPhoto,
        maxPixelSize: CGFloat = 2200,
        adjustments raw: PhotoEditAdjustments = .identity
    ) async -> UIImage? {
        let adjustments = raw.clamped()
        let key = Self.cacheKey(mode: "display", photo: photo, maxPixelSize: maxPixelSize, adjustments: adjustments)
        if let hit = cache.object(forKey: key as NSString) { return hit }

        let baseKey = Self.cacheKey(mode: "display", photo: photo, maxPixelSize: maxPixelSize, adjustments: .identity)
        return await load(key: key) {
            let base = Self.shared.cachedBaseImage(key: baseKey) {
                photo.loadImage(maxPixelSize: maxPixelSize)
            }
            guard let base else { return nil }
            if adjustments.isIdentity { return base }
            return PhotoEditEngine.render(image: base, adjustments: adjustments, maxPixelSize: maxPixelSize) ?? base
        }
    }

    func coverImage(for project: StudioProject, maxPixelSize: CGFloat = 720) async -> UIImage? {
        let coverName = project.coverFileName
        let projectID = project.id
        let key = "cover|\(projectID.uuidString)|\(coverName ?? "auto")|\(Int(maxPixelSize))"
        if let hit = cache.object(forKey: key as NSString) { return hit }

        return await load(key: key) {
            let name: String? = coverName ?? ProjectStore.loadPhotoMeta(projectID: projectID).first?.fileName
            guard let name else { return nil }
            let url = ProjectStore.photosDirectory(projectID: projectID).appendingPathComponent(name)
            let photo = CapturedPhoto(fileURL: url, fileName: name, byteCount: 0)
            return photo.loadThumbnail(maxPixelSize: maxPixelSize)
        }
    }

    // MARK: - Internals

    private func cachedBaseImage(key: String, loader: () -> UIImage?) -> UIImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let image = loader() else { return nil }
        cache.setObject(image, forKey: key as NSString, cost: Self.cost(image))
        return image
    }

    private func load(key: String, loader: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        var creatorToken: UUID?
        let task: Task<UIImage?, Never>
        lock.lock()
        if let existing = inFlight[key] {
            task = existing.task
        } else {
            let token = UUID()
            let newTask = Task.detached(priority: .userInitiated) { () -> UIImage? in
                loader()
            }
            inFlight[key] = (id: token, task: newTask)
            creatorToken = token
            task = newTask
        }
        lock.unlock()

        let image = await task.value

        guard let creatorToken else { return image }
        lock.lock()
        if let image {
            cache.setObject(image, forKey: key as NSString, cost: Self.cost(image))
        }
        if inFlight[key]?.id == creatorToken {
            inFlight[key] = nil
        }
        lock.unlock()
        return image
    }

    private static func cacheKey(
        mode: String,
        photo: CapturedPhoto,
        maxPixelSize: CGFloat,
        adjustments: PhotoEditAdjustments
    ) -> String {
        let signature = adjustments.isIdentity ? "id" : String(adjustments.hashValue)
        return "\(mode)|\(photo.fileURL.path)|\(Int(maxPixelSize))|\(signature)"
    }

    private static func cost(_ image: UIImage) -> Int {
        let width = image.cgImage?.width ?? Int(image.size.width * image.scale)
        let height = image.cgImage?.height ?? Int(image.size.height * image.scale)
        return max(1, width * height * 4)
    }
}

/// 网格 / 胶片条缩略图：后台解码 + 缓存，滚动时不会阻塞主线程。
struct AsyncPhotoThumbnail: View {
    let photo: CapturedPhoto
    let maxPixelSize: CGFloat
    let adjustments: PhotoEditAdjustments

    @State private var image: UIImage?

    init(photo: CapturedPhoto, maxPixelSize: CGFloat = 240, adjustments: PhotoEditAdjustments = .identity) {
        self.photo = photo
        self.maxPixelSize = maxPixelSize
        self.adjustments = adjustments
        _image = State(initialValue: PhotoImageCache.shared.cachedThumbnail(
            for: photo,
            maxPixelSize: maxPixelSize,
            adjustments: adjustments
        ))
    }

    var body: some View {
        Color.white.opacity(0.06)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: PhotoImageRequestKey(photo: photo, maxPixelSize: maxPixelSize, adjustments: adjustments)) {
                if let cached = PhotoImageCache.shared.cachedThumbnail(
                    for: photo,
                    maxPixelSize: maxPixelSize,
                    adjustments: adjustments
                ) {
                    image = cached
                    return
                }
                let loaded = await PhotoImageCache.shared.thumbnail(
                    for: photo,
                    maxPixelSize: maxPixelSize,
                    adjustments: adjustments
                )
                guard !Task.isCancelled else { return }
                if let loaded { image = loaded }
            }
    }
}

/// 大图预览：后台解码 / 渲染并缓存，点击回调用于进入修图。
struct AsyncPhotoDisplay: View {
    let photo: CapturedPhoto
    let maxPixelSize: CGFloat
    let adjustments: PhotoEditAdjustments
    let onTap: () -> Void

    @State private var image: UIImage?
    @State private var failed = false

    init(
        photo: CapturedPhoto,
        maxPixelSize: CGFloat = 2200,
        adjustments: PhotoEditAdjustments = .identity,
        onTap: @escaping () -> Void = {}
    ) {
        self.photo = photo
        self.maxPixelSize = maxPixelSize
        self.adjustments = adjustments
        self.onTap = onTap
        _image = State(initialValue: PhotoImageCache.shared.cachedDisplayImage(
            for: photo,
            maxPixelSize: maxPixelSize,
            adjustments: adjustments
        ))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let image {
                    let scale = min(
                        geo.size.width / max(image.size.width, 1),
                        geo.size.height / max(image.size.height, 1)
                    )
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: image.size.width * scale, height: image.size.height * scale)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        .onTapGesture { onTap() }
                } else if failed {
                    Text("无法打开图片")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task(id: PhotoImageRequestKey(photo: photo, maxPixelSize: maxPixelSize, adjustments: adjustments)) {
            failed = false
            if let cached = PhotoImageCache.shared.cachedDisplayImage(
                for: photo,
                maxPixelSize: maxPixelSize,
                adjustments: adjustments
            ) {
                image = cached
                return
            }
            image = nil
            let loaded = await PhotoImageCache.shared.displayImage(
                for: photo,
                maxPixelSize: maxPixelSize,
                adjustments: adjustments
            )
            guard !Task.isCancelled else { return }
            if let loaded {
                image = loaded
            } else {
                image = nil
                failed = true
            }
        }
    }
}
