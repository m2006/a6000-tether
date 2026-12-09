import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: TetherController
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var showHelp = false
    @State private var detailPhoto: CapturedPhoto?
    @State private var editingPhoto: CapturedPhoto?
    @State private var actionMessage: String?
    @State private var confirmDelete = false
    @State private var showEffectPolicy = false

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                Group {
                    if isLandscape {
                        landscapeBody
                    } else {
                        portraitBody
                    }
                }
            }
            .navigationTitle("A6000 联机拍摄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showEffectPolicy = true
                    } label: {
                        Image(systemName: "wand.and.stars")
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .accessibilityLabel("新照片效果")
                }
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
            .sheet(isPresented: $showEffectPolicy) {
                NewPhotoEffectPolicyView()
                    .environmentObject(controller)
            }
            .fullScreenCover(item: $detailPhoto) { photo in
                PhotoDetailView(
                    photos: controller.photos,
                    initialPhotoID: photo.id
                )
                .environmentObject(controller)
            }
            .fullScreenCover(item: $editingPhoto) { photo in
                PhotoEditorView(photo: photo)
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
                Text("会同时从本应用删除文件，无法恢复。原图与修图参数都会移除。")
            }
            .overlay(alignment: .bottom) {
                if let actionMessage {
                    Text(actionMessage)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, isLandscape ? 16 : 100)
                        .transition(.opacity)
                }
            }
            .onAppear {
                controller.start()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Portrait

    private var portraitBody: some View {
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

            filmStrip(axis: .horizontal)
                .padding(.top, 14)
                .padding(.bottom, 8)

            shutterBar
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
    }

    // MARK: - Landscape

    private var landscapeBody: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                connectionHeader
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                reviewStage
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 10) {
                if controller.selectedPhoto != nil {
                    actionRowCompact
                }
                filmStrip(axis: .vertical)
                    .frame(maxHeight: .infinity)
                shutterBarCompact
            }
            .frame(width: 168)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
        }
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
                    .lineLimit(isLandscape ? 1 : 2)
            }

            Spacer(minLength: 8)

            if controller.isDownloading {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isLandscape ? 8 : 10)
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
            if let photo = controller.selectedPhoto, let image = controller.displayImage(for: photo) {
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
                                metaChip(photo.fileName)
                                if !controller.adjustments(for: photo).isIdentity {
                                    metaChip("已修图")
                                }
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
            actionButton(title: "修图", systemImage: "slider.horizontal.3") {
                editingPhoto = controller.selectedPhoto
            }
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

    private var actionRowCompact: some View {
        VStack(spacing: 8) {
            compactAction(title: "修图", systemImage: "slider.horizontal.3") {
                editingPhoto = controller.selectedPhoto
            }
            compactAction(title: "保存", systemImage: "square.and.arrow.down") {
                guard let photo = controller.selectedPhoto else { return }
                Task {
                    let message = await controller.savePhotoToAlbum(photo)
                    flash(message)
                }
            }
            if let photo = controller.selectedPhoto {
                ShareLink(item: photo.fileURL) {
                    compactActionLabel(title: "分享", systemImage: "square.and.arrow.up")
                }
            }
            compactAction(title: "删除", systemImage: "trash", tint: Color.red.opacity(0.85)) {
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

    private func compactAction(title: String, systemImage: String, tint: Color = .white.opacity(0.9), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            compactActionLabel(title: title, systemImage: systemImage, tint: tint)
        }
        .buttonStyle(.plain)
    }

    private func compactActionLabel(title: String, systemImage: String, tint: Color = .white.opacity(0.9)) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
            Text(title)
                .font(.caption.weight(.semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
    }

    // MARK: - Film strip

    private func filmStrip(axis: Axis) -> some View {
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
            .padding(.horizontal, axis == .horizontal ? 16 : 4)

            if controller.photos.isEmpty {
                Text(axis == .horizontal ? "缩略图会沿胶片条排列，点选即可审片" : "暂无缩略图")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.horizontal, axis == .horizontal ? 16 : 4)
                    .padding(.vertical, 8)
            } else if axis == .horizontal {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(controller.photos) { photo in
                            filmButton(photo)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(controller.photos) { photo in
                            filmButton(photo)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func filmButton(_ photo: CapturedPhoto) -> some View {
        Button {
            controller.selectPhoto(photo)
        } label: {
            FilmFrame(
                photo: photo,
                image: controller.displayThumbnail(for: photo),
                selected: photo.id == controller.selectedPhotoID,
                edited: !controller.adjustments(for: photo).isIdentity
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("查看大图") { detailPhoto = photo }
            Button("修图") { editingPhoto = photo }
            Button("删除", role: .destructive) {
                controller.selectPhoto(photo)
                confirmDelete = true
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
                shutterCircle(enabled: enabled, size: 74, inner: 60)
            }
            .disabled(!enabled)
            .accessibilityLabel("拍摄")

            Text(controller.isCapturing ? "拍摄中…" : (enabled ? "轻触快门，或直接按机身" : "连接相机后可拍摄"))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity)
    }

    private var shutterBarCompact: some View {
        let enabled = controller.connectionState.isConnected && !controller.isCapturing
        return VStack(spacing: 6) {
            Button {
                controller.captureFromApp()
            } label: {
                shutterCircle(enabled: enabled, size: 64, inner: 50)
            }
            .disabled(!enabled)
            .accessibilityLabel("拍摄")

            Text(controller.isCapturing ? "拍摄中…" : "快门")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private func shutterCircle(enabled: Bool, size: CGFloat, inner: CGFloat) -> some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(enabled ? 0.9 : 0.25), lineWidth: 3)
                .frame(width: size, height: size)
            Circle()
                .fill(enabled ? Color.white : Color.white.opacity(0.2))
                .frame(width: inner, height: inner)
            if controller.isCapturing {
                ProgressView()
                    .tint(.black)
            }
        }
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
    let image: UIImage?
    let selected: Bool
    let edited: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                if let image {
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

            if edited {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 8, height: 8)
                    .padding(5)
            }
        }
    }
}

/// 新联机照片默认套用何种效果。
private struct NewPhotoEffectPolicyView: View {
    @EnvironmentObject private var controller: TetherController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(NewPhotoEffectPolicy.allCases) { policy in
                        Button {
                            controller.newPhotoEffectPolicy = policy
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(policy.title)
                                        .foregroundStyle(.primary)
                                    Text(policySubtitle(policy))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if controller.newPhotoEffectPolicy == policy {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                } header: {
                    Text("新联机照片")
                } footer: {
                    Text("只影响之后新收到的照片。不会改动相机传来的原文件；修图参数另存。不含像素蛋糕的云端 AI 人像、液化、衣物等能力。")
                }

                if controller.newPhotoEffectPolicy == .preset {
                    Section("选择预设") {
                        ForEach(controller.presets) { preset in
                            Button {
                                controller.newPhotoEffectPresetID = preset.id
                            } label: {
                                HStack {
                                    Text(preset.name)
                                    Spacer()
                                    if controller.newPhotoEffectPresetID == preset.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("新照片效果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func policySubtitle(_ policy: NewPhotoEffectPolicy) -> String {
        switch policy {
        case .none: return "保持原图进入审片"
        case .last: return "自动套用上一张完成修图时的参数"
        case .preset: return "自动套用你指定的色彩预设"
        }
    }
}
