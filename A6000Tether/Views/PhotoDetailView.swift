import SwiftUI

/// 全屏看图（从编辑器胶片也可直接进修图，此页保留作轻量浏览）。
struct PhotoDetailView: View {
    let photos: [CapturedPhoto]
    let initialPhotoID: CapturedPhoto.ID

    @EnvironmentObject private var studio: StudioController
    @Environment(\.dismiss) private var dismiss
    @State private var currentID: CapturedPhoto.ID
    @State private var editingPhoto: CapturedPhoto?

    init(photos: [CapturedPhoto], initialPhotoID: CapturedPhoto.ID) {
        self.photos = photos
        self.initialPhotoID = initialPhotoID
        _currentID = State(initialValue: initialPhotoID)
    }

    private var list: [CapturedPhoto] { studio.photos.isEmpty ? photos : studio.photos }
    private var current: CapturedPhoto? { list.first { $0.id == currentID } ?? list.first }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $currentID) {
                ForEach(list) { photo in
                    ZoomableImagePage(photo: photo, adjustments: studio.adjustments(for: photo))
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack {
                HStack {
                    Button("关闭") { dismiss() }.foregroundStyle(.white)
                    Spacer()
                    if let photo = current {
                        Text(photo.mediaKind.badgeTitle)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(photo.isRAW ? 0.95 : 0.3), in: Capsule())
                            .foregroundStyle(photo.isRAW ? .black : .white)
                        Button("修图") { editingPhoto = photo }.foregroundStyle(.white)
                    }
                }
                .padding()
                Spacer()
                HStack(spacing: 28) {
                    if let photo = current {
                        Button {
                            Task { _ = await studio.savePhotoToAlbum(photo) }
                        } label: {
                            Image(systemName: "square.and.arrow.down").font(.title3).foregroundStyle(.white)
                        }
                        ShareLink(item: photo.fileURL) {
                            Image(systemName: "square.and.arrow.up").font(.title3).foregroundStyle(.white)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .fullScreenCover(item: $editingPhoto) { photo in
            PhotoEditorView(photo: photo).environmentObject(studio)
        }
        .preferredColorScheme(.dark)
    }
}

private struct ZoomableImagePage: View {
    let photo: CapturedPhoto
    let adjustments: PhotoEditAdjustments
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    init(photo: CapturedPhoto, adjustments: PhotoEditAdjustments) {
        self.photo = photo
        self.adjustments = adjustments
        _image = State(initialValue: PhotoImageCache.shared.cachedDisplayImage(
            for: photo,
            maxPixelSize: 2200,
            adjustments: adjustments
        ))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                if let image {
                    let fit = fitted(image.size, in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: fit.width, height: fit.height)
                        .scaleEffect(scale)
                        .offset(offset)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { v in scale = min(max(lastScale * v, 1), 5) }
                                .onEnded { _ in lastScale = scale }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { v in
                                    guard scale > 1.01 else { return }
                                    offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                                }
                                .onEnded { _ in lastOffset = offset }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation {
                                scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
                            }
                        }
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task(id: PhotoImageRequestKey(photo: photo, maxPixelSize: 2200, adjustments: adjustments)) {
            if let cached = PhotoImageCache.shared.cachedDisplayImage(
                for: photo,
                maxPixelSize: 2200,
                adjustments: adjustments
            ) {
                image = cached
                return
            }
            let loaded = await PhotoImageCache.shared.displayImage(
                for: photo,
                maxPixelSize: 2200,
                adjustments: adjustments
            )
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded }
        }
        .onChange(of: photo.id) { _, _ in
            scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
        }
    }

    private func fitted(_ imageSize: CGSize, in container: CGSize) -> CGSize {
        let s = min(container.width / max(imageSize.width, 1), container.height / max(imageSize.height, 1))
        return CGSize(width: imageSize.width * s, height: imageSize.height * s)
    }
}
