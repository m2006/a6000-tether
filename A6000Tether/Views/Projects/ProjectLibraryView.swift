import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ProjectLibraryView: View {
    let projectID: UUID

    @EnvironmentObject private var studio: StudioController
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var editingPhoto: CapturedPhoto?
    @State private var showCamera = false
    @State private var showTether = false
    @State private var showImporter = false
    @State private var showFileImporter = false
    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var isSelecting = false
    @State private var selectedIDs: Set<CapturedPhoto.ID> = []
    @State private var confirmDelete = false
    @State private var showEffectPolicy = false
    @State private var showHelp = false

    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            StudioTheme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 6)

                if studio.photos.isEmpty {
                    emptyState
                } else {
                    photoGrid
                }

                bottomDock
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(StudioTheme.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(studio.currentProject?.name ?? "项目")
                    .font(.headline)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(isSelecting ? "取消选择" : "选择") {
                        isSelecting.toggle()
                        selectedIDs.removeAll()
                    }
                    Button(studio.sortFavoritesFirst ? "按时间排序" : "标星优先") {
                        studio.sortFavoritesFirst.toggle()
                        studio.reloadCurrentProjectPhotos()
                    }
                    Button("新照片效果") { showEffectPolicy = true }
                    Button("使用说明") { showHelp = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            if studio.currentProjectID != projectID,
               let p = studio.projects.first(where: { $0.id == projectID }) {
                studio.openProject(p)
            }
            studio.tether.start()
        }
        .fullScreenCover(item: $editingPhoto) { photo in
            PhotoEditorView(photo: photo)
                .environmentObject(studio)
        }
        .fullScreenCover(isPresented: $showCamera) {
            DeviceCameraView()
                .environmentObject(studio)
        }
        .fullScreenCover(isPresented: $showTether) {
            TetherCaptureView()
                .environmentObject(studio)
        }
        .photosPicker(isPresented: $showImporter, selection: $selectedItems, matching: .images, photoLibrary: .shared())
        .onChange(of: selectedItems) { _, items in
            Task { await importPicked(items) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image, .rawImage, .data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for url in urls {
                    studio.ingestFileURL(url, source: .importFile)
                }
            }
        }
        .sheet(isPresented: $showEffectPolicy) {
            NewPhotoEffectPolicyView().environmentObject(studio)
        }
        .sheet(isPresented: $showHelp) {
            HelpView()
        }
        .alert("删除所选照片？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                let targets = studio.photos.filter { selectedIDs.contains($0.id) }
                studio.deletePhotos(targets)
                selectedIDs.removeAll()
                isSelecting = false
            }
            Button("取消", role: .cancel) {}
        }
        .overlay(alignment: .top) {
            if let msg = studio.statusMessage {
                Text(msg)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.72), in: Capsule())
                    .padding(.top, 8)
                    .onAppear {
                        Task {
                            try? await Task.sleep(nanoseconds: 2_200_000_000)
                            if studio.statusMessage == msg { studio.statusMessage = nil }
                        }
                    }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tetherColor)
                .frame(width: 7, height: 7)
            Text(studio.tether.connectionState.shortText)
                .font(.caption.weight(.medium))
                .foregroundStyle(StudioTheme.secondary)
            if studio.tether.isDownloading {
                ProgressView().controlSize(.mini).tint(.white.opacity(0.7))
            }
            Spacer()
            Text("\(studio.photos.count) 张")
                .font(.caption.monospacedDigit())
                .foregroundStyle(StudioTheme.tertiary)
            if isSelecting && !selectedIDs.isEmpty {
                Button("删除", role: .destructive) { confirmDelete = true }
                    .font(.caption.weight(.semibold))
            }
        }
    }

    private var tetherColor: Color {
        switch studio.tether.connectionState {
        case .connected: return Color(red: 0.32, green: 0.86, blue: 0.52)
        case .handshaking, .browsing: return Color(red: 0.98, green: 0.78, blue: 0.28)
        case .failed: return Color(red: 0.95, green: 0.35, blue: 0.35)
        case .disconnected: return .gray
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "camera.aperture")
                .font(.system(size: 42, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.3))
            Text("项目还是空的")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.7))
            Text("联机拍摄、本机拍照或从相册导入")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.35))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var photoGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: isLandscape ? 118 : 112), spacing: 3)], spacing: 3) {
                ForEach(studio.photos) { photo in
                    Button {
                        if isSelecting {
                            if selectedIDs.contains(photo.id) { selectedIDs.remove(photo.id) }
                            else { selectedIDs.insert(photo.id) }
                        } else {
                            studio.selectPhoto(photo)
                            editingPhoto = photo
                        }
                    } label: {
                        ZStack(alignment: .topLeading) {
                            Group {
                                if let image = studio.displayThumbnail(for: photo) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    Color.white.opacity(0.06)
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fill)
                            .clipped()

                            HStack(spacing: 3) {
                                if photo.isRAW {
                                    Text("RAW")
                                        .font(.system(size: 8, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.95), in: RoundedRectangle(cornerRadius: 2))
                                        .foregroundStyle(.black)
                                }
                                if !studio.adjustments(for: photo).isIdentity {
                                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                                }
                                Spacer(minLength: 0)
                                if photo.isFavorite {
                                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow)
                                }
                                if isSelecting {
                                    Image(systemName: selectedIDs.contains(photo.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(.white)
                                        .padding(4)
                                }
                            }
                            .padding(4)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(photo.isFavorite ? "取消标星" : "标星") { studio.toggleFavorite(photo) }
                        Button("修图") { editingPhoto = photo }
                        Button("删除", role: .destructive) { studio.deletePhoto(photo) }
                    }
                }
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 8)
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 0) {
            StudioHairline()
            HStack(spacing: 0) {
                dockButton("联机", icon: "cable.connector") { showTether = true }
                dockButton("拍照", icon: "camera") { showCamera = true }
                dockButton("相册", icon: "photo.on.rectangle") { showImporter = true }
                dockButton("文件", icon: "folder") { showFileImporter = true }
            }
            .padding(.horizontal, 6)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
        .background(StudioTheme.panel)
    }

    private func dockButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .regular))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(StudioTheme.text.opacity(0.86))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func importPicked(_ items: [PhotosPickerItem]) async {
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                _ = studio.ingest(data: data, preferredName: nil, source: .importAlbum)
            } else if let data = try? await item.loadTransferable(type: DataImport.self)?.data {
                _ = studio.ingest(data: data, preferredName: nil, source: .importAlbum)
            }
        }
        selectedItems = []
    }
}

private struct DataImport: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            DataImport(data: data)
        }
        DataRepresentation(importedContentType: .rawImage) { data in
            DataImport(data: data)
        }
    }
}

/// 联机审片页：大图 + 底胶片 + 快门
struct TetherCaptureView: View {
    @EnvironmentObject private var studio: StudioController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var editingPhoto: CapturedPhoto?

    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            StudioTheme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button("完成") { dismiss() }.foregroundStyle(.white)
                    Spacer()
                    HStack(spacing: 6) {
                        Circle().fill(dotColor).frame(width: 7, height: 7)
                        Text(studio.tether.connectionState.statusText)
                            .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer()
                    if studio.selectedPhoto != nil {
                        Button("修图") { editingPhoto = studio.selectedPhoto }
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                review
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                film
                    .padding(.vertical, 6)

                Button {
                    studio.tether.captureFromApp()
                } label: {
                    ZStack {
                        Circle().strokeBorder(.white.opacity(studio.tether.connectionState.isConnected ? 0.9 : 0.25), lineWidth: 2.5)
                            .frame(width: 68, height: 68)
                        Circle().fill(studio.tether.connectionState.isConnected ? Color.white : Color.white.opacity(0.2))
                            .frame(width: 54, height: 54)
                        if studio.tether.isCapturing { ProgressView().tint(.black) }
                    }
                }
                .disabled(!studio.tether.connectionState.isConnected || studio.tether.isCapturing)
                .padding(.bottom, 12)
            }
        }
        .onAppear { studio.tether.start() }
        .fullScreenCover(item: $editingPhoto) { photo in
            PhotoEditorView(photo: photo).environmentObject(studio)
        }
        .preferredColorScheme(.dark)
    }

    private var dotColor: Color {
        switch studio.tether.connectionState {
        case .connected: return .green
        case .browsing, .handshaking: return .yellow
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    private var review: some View {
        Group {
            if let photo = studio.selectedPhoto, let image = studio.displayImage(for: photo) {
                GeometryReader { geo in
                    let s = min(geo.size.width / max(image.size.width, 1), geo.size.height / max(image.size.height, 1))
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: image.size.width * s, height: image.size.height * s)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        .onTapGesture { editingPhoto = photo }
                }
                .overlay(alignment: .bottom) {
                    HStack {
                        Text(photo.mediaKind.badgeTitle)
                        Text(photo.fileName)
                        Spacer()
                        Text(photo.formattedByteSize)
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(8)
                    .background(.black.opacity(0.35))
                }
            } else {
                VStack(spacing: 8) {
                    Text("等待联机照片")
                        .foregroundStyle(.white.opacity(0.6))
                    Text(studio.tether.statusDetail)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.35))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
            }
        }
    }

    private var film: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(studio.photos) { photo in
                    Button { studio.selectPhoto(photo) } label: {
                        ZStack {
                            if let thumb = studio.displayThumbnail(for: photo) {
                                Image(uiImage: thumb).resizable().scaledToFill()
                            } else {
                                Color.white.opacity(0.08)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(photo.id == studio.selectedPhotoID ? Color.white : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 56)
    }
}
