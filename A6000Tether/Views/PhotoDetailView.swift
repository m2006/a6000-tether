import SwiftUI

struct PhotoDetailView: View {
    let initialPhotoID: CapturedPhoto.ID

    @EnvironmentObject private var controller: TetherController
    @Environment(\.dismiss) private var dismiss
    @State private var currentID: CapturedPhoto.ID
    @State private var confirmDelete = false
    @State private var saveMessage: String?
    @State private var editingPhoto: CapturedPhoto?

    init(photos: [CapturedPhoto], initialPhotoID: CapturedPhoto.ID, onDelete: ((CapturedPhoto) -> Void)? = nil) {
        // photos / onDelete 保留参数以兼容调用处；实际以 controller 为准
        self.initialPhotoID = initialPhotoID
        _currentID = State(initialValue: initialPhotoID)
        _ = photos
        _ = onDelete
    }

    private var photos: [CapturedPhoto] { controller.photos }

    private var currentPhoto: CapturedPhoto? {
        photos.first(where: { $0.id == currentID }) ?? photos.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if photos.isEmpty {
                    ContentUnavailableView("没有照片", systemImage: "photo")
                        .foregroundStyle(.white)
                } else {
                    TabView(selection: $currentID) {
                        ForEach(photos) { photo in
                            ZoomableImagePage(
                                photo: photo,
                                image: controller.displayImage(for: photo)
                            )
                            .tag(photo.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .automatic))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    if let photo = currentPhoto {
                        VStack(spacing: 1) {
                            Text(photo.fileName)
                                .font(.footnote.weight(.semibold))
                            Text("\(photo.dimensionText) · \(photo.formattedByteSize)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let photo = currentPhoto {
                        ShareLink(item: photo.fileURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let photo = currentPhoto {
                    HStack(spacing: 12) {
                        Button {
                            editingPhoto = photo
                        } label: {
                            Label("修图", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task {
                                let message = await controller.savePhotoToAlbum(photo)
                                saveMessage = message
                            }
                        } label: {
                            Label("保存原图", systemImage: "square.and.arrow.down")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("删除", systemImage: "trash")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.red.opacity(0.2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                }
            }
            .alert("删除这张照片？", isPresented: $confirmDelete) {
                Button("删除", role: .destructive) {
                    if let photo = currentPhoto {
                        let idx = photos.firstIndex(where: { $0.id == photo.id }) ?? 0
                        controller.deletePhoto(photo)
                        let remaining = controller.photos
                        if remaining.isEmpty {
                            dismiss()
                        } else {
                            currentID = remaining[min(idx, remaining.count - 1)].id
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会从本应用删除该文件。")
            }
            .fullScreenCover(item: $editingPhoto) { photo in
                PhotoEditorView(photo: photo)
                    .environmentObject(controller)
            }
            .overlay(alignment: .top) {
                if let saveMessage {
                    Text(saveMessage)
                        .font(.footnote)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 8)
                        .onAppear {
                            Task {
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                self.saveMessage = nil
                            }
                        }
                }
            }
            .onChange(of: controller.photos.count) { _, count in
                if count == 0 {
                    dismiss()
                    return
                }
                if !controller.photos.contains(where: { $0.id == currentID }) {
                    currentID = controller.photos[0].id
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// 适配进屏幕，支持双指缩放、拖动、双击复位。
private struct ZoomableImagePage: View {
    let photo: CapturedPhoto
    let image: UIImage?

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            if let image {
                let fit = fittedSize(imageSize: image.size, in: geo.size)
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fit.width, height: fit.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .gesture(magnifyGesture)
                    .simultaneousGesture(dragGesture)
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            scale = 1
                            lastScale = 1
                            offset = .zero
                            lastOffset = .zero
                        }
                    }
            } else {
                ContentUnavailableView("无法打开图片", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .background(Color.black)
        .onChange(of: photo.id) { _, _ in
            scale = 1
            lastScale = 1
            offset = .zero
            lastOffset = .zero
        }
    }

    private var magnifyGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let next = lastScale * value
                scale = min(max(next, 1), 5)
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1.01 {
                    withAnimation(.easeOut(duration: 0.2)) {
                        scale = 1
                        lastScale = 1
                        offset = .zero
                        lastOffset = .zero
                    }
                }
            }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1.01 else { return }
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }

    private func fittedSize(imageSize: CGSize, in container: CGSize) -> CGSize {
        let iw = max(imageSize.width, 1)
        let ih = max(imageSize.height, 1)
        let scale = min(container.width / iw, container.height / ih)
        return CGSize(width: iw * scale, height: ih * scale)
    }
}
