import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: TetherController
    @State private var showHelp = false
    @State private var detailPhoto: CapturedPhoto?
    @State private var actionMessage: String?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    connectionHeader
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .padding(.bottom, 10)

                    reviewStage
                        .padding(.horizontal, 16)
                        .frame(maxHeight: .infinity)

                    if controller.selectedPhoto != nil {
                        actionRow
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }

                    filmStrip
                        .padding(.top, 14)
                        .padding(.bottom, 8)

                    shutterBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
            }
            .navigationTitle("A6000 联机拍摄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHelp = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .sheet(isPresented: $showHelp) {
                HelpView()
            }
            .fullScreenCover(item: $detailPhoto) { photo in
                PhotoDetailView(
                    photos: controller.photos,
                    initialPhotoID: photo.id,
                    onDelete: { target in
                        controller.deletePhoto(target)
                    }
                )
                .environmentObject(controller)
            }
            .alert("删除这张照片？", isPresented: $confirmDelete) {
                Button("删除", role: .destructive) {
                    if let photo = controller.selectedPhoto {
                        controller.deletePhoto(photo)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会同时从本应用删除文件，无法恢复。")
            }
            .overlay(alignment: .bottom) {
                if let actionMessage {
                    Text(actionMessage)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 100)
                        .transition(.opacity)
                }
            }
            .onAppear {
                controller.start()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Connection

    private var connectionHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .shadow(color: statusColor.opacity(0.7), radius: 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.connectionState.statusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(controller.statusDetail)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if controller.isDownloading {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var statusColor: Color {
        switch controller.connectionState {
        case .connected:
            return Color(red: 0.35, green: 0.85, blue: 0.55)
        case .handshaking, .browsing:
            return Color(red: 0.98, green: 0.78, blue: 0.25)
        case .failed:
            return Color(red: 0.95, green: 0.35, blue: 0.35)
        case .disconnected:
            return .gray
        }
    }

    // MARK: - Review stage

    private var reviewStage: some View {
        Group {
            if let photo = controller.selectedPhoto, let image = photo.loadImage() {
                GeometryReader { geo in
                    let maxW = geo.size.width
                    let maxH = geo.size.height
                    let imgW = max(image.size.width, 1)
                    let imgH = max(image.size.height, 1)
                    let scale = min(maxW / imgW, maxH / imgH)
                    let drawW = imgW * scale
                    let drawH = imgH * scale

                    ZStack {
                        Color.black
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: drawW, height: drawH)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                            .onTapGesture {
                                detailPhoto = photo
                            }

                        VStack {
                            Spacer()
                            HStack {
                                metaChip("\(photo.fileName)")
                                Spacer()
                                metaChip("\(photo.dimensionText) · \(photo.formattedByteSize)")
                            }
                            .padding(10)
                        }
                        .frame(width: drawW, height: drawH)
                    }
                    .frame(width: maxW, height: maxH)
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                    Text("还没有收到照片")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.7))
                    Text("连接后按机身快门，大图会显示在这里")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.4))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
                )
            }
        }
    }

    private func metaChip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospaced())
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.black.opacity(0.55), in: Capsule())
    }

    // MARK: - Actions

    private var actionRow: some View {
        HStack(spacing: 10) {
            actionButton(title: "保存", systemImage: "square.and.arrow.down") {
                guard let photo = controller.selectedPhoto else { return }
                Task {
                    let message = await controller.savePhotoToAlbum(photo)
                    flash(message)
                }
            }
            if let photo = controller.selectedPhoto {
                ShareLink(item: photo.fileURL) {
                    actionLabel(title: "分享", systemImage: "square.and.arrow.up")
                }
            }

            actionButton(title: "删除", systemImage: "trash", tint: Color.red.opacity(0.85)) {
                confirmDelete = true
            }
        }
    }

    private func actionButton(title: String, systemImage: String, tint: Color = .white.opacity(0.9), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            actionLabel(title: title, systemImage: systemImage, tint: tint)
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(title: String, systemImage: String, tint: Color = .white.opacity(0.9)) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title)
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    // MARK: - Film strip

    private var filmStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("本次联机")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Text("\(controller.photos.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.4))
                Spacer()
            }
            .padding(.horizontal, 16)

            if controller.photos.isEmpty {
                Text("缩略图会沿胶片条排列，点选即可审片")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(controller.photos) { photo in
                            Button {
                                controller.selectPhoto(photo)
                            } label: {
                                FilmFrame(
                                    photo: photo,
                                    selected: photo.id == controller.selectedPhotoID
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("查看大图") { detailPhoto = photo }
                                Button("删除", role: .destructive) {
                                    controller.selectPhoto(photo)
                                    confirmDelete = true
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    // MARK: - Shutter

    private var shutterBar: some View {
        let enabled = controller.connectionState.isConnected && !controller.isCapturing
        return VStack(spacing: 8) {
            Button {
                controller.captureFromApp()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white.opacity(enabled ? 0.9 : 0.25), lineWidth: 3)
                        .frame(width: 74, height: 74)
                    Circle()
                        .fill(enabled ? Color.white : Color.white.opacity(0.2))
                        .frame(width: 60, height: 60)
                    if controller.isCapturing {
                        ProgressView()
                            .tint(.black)
                    }
                }
            }
            .disabled(!enabled)
            .accessibilityLabel("拍摄")

            Text(controller.isCapturing ? "拍摄中…" : (enabled ? "轻触快门，或直接按机身" : "连接相机后可拍摄"))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity)
    }

    private func flash(_ message: String) {
        withAnimation {
            actionMessage = message
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation {
                if actionMessage == message {
                    actionMessage = nil
                }
            }
        }
    }
}

private struct FilmFrame: View {
    let photo: CapturedPhoto
    let selected: Bool

    var body: some View {
        ZStack {
            if let image = photo.loadThumbnail() {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
                Image(systemName: "photo")
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? Color.white : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
        )
        .opacity(selected ? 1 : 0.72)
    }
}
