import SwiftUI
import UIKit

struct ProjectListView: View {
    @EnvironmentObject private var studio: StudioController
    @State private var showNew = false
    @State private var newName = ""
    @State private var renameTarget: StudioProject?
    @State private var renameText = ""
    @State private var deleteTarget: StudioProject?

    var body: some View {
        NavigationStack {
            ZStack {
                StudioTheme.bg.ignoresSafeArea()
                if studio.projects.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            header
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 14)], spacing: 14) {
                                ForEach(studio.projects) { project in
                                    NavigationLink {
                                        ProjectLibraryView(projectID: project.id)
                                    } label: {
                                        ProjectCoverCard(project: project)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("重命名") {
                                            renameTarget = project
                                            renameText = project.name
                                        }
                                        Button("删除", role: .destructive) {
                                            deleteTarget = project
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .alert("新建项目", isPresented: $showNew) {
                TextField("项目名称", text: $newName)
                Button("创建") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    _ = studio.createProject(named: name.isEmpty ? "未命名项目" : name)
                    newName = ""
                }
                Button("取消", role: .cancel) { newName = "" }
            }
            .alert("重命名", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
                TextField("名称", text: $renameText)
                Button("保存") {
                    if let p = renameTarget {
                        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        studio.renameProject(p, to: trimmed.isEmpty ? p.name : trimmed)
                    }
                    renameTarget = nil
                }
                Button("取消", role: .cancel) { renameTarget = nil }
            }
            .alert("删除项目？", isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )) {
                Button("删除", role: .destructive) {
                    if let p = deleteTarget { studio.deleteProject(p) }
                    deleteTarget = nil
                }
                Button("取消", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("项目内照片与修图参数都会删除，无法恢复。")
            }
            .onAppear {
                studio.refreshProjects()
                studio.tether.start()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("澜影像")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(StudioTheme.text)
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(studio.tether.connectionState.shortText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudioTheme.secondary)
                }
            }
            Spacer()
            Button {
                showNew = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(StudioTheme.bg)
                    .frame(width: 36, height: 36)
                    .background(StudioTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            header
                .padding(.horizontal, 18)
            Spacer()
            Image(systemName: "rectangle.stack")
                .font(.system(size: 36, weight: .ultraLight))
                .foregroundStyle(StudioTheme.tertiary)
            Text("还没有项目")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(StudioTheme.text)
            Text("新建一个项目，联机、拍照或导入的照片都会放在这里")
                .font(.system(size: 13))
                .foregroundStyle(StudioTheme.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Button("新建项目") { showNew = true }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(StudioTheme.bg)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(StudioTheme.accent, in: Capsule())
            Spacer()
        }
    }

    private var statusColor: Color {
        switch studio.tether.connectionState {
        case .connected: return Color(red: 0.45, green: 0.82, blue: 0.58)
        case .handshaking, .browsing: return StudioTheme.accent
        case .failed: return Color(red: 0.90, green: 0.42, blue: 0.40)
        case .disconnected: return Color.white.opacity(0.28)
        }
    }
}

private struct ProjectCoverCard: View {
    let project: StudioProject
    @State private var cover: UIImage?

    init(project: StudioProject) {
        self.project = project
        if let name = project.coverFileName {
            let url = PhotoStore.documentsURL
                .appendingPathComponent("Projects", isDirectory: true)
                .appendingPathComponent(project.id.uuidString, isDirectory: true)
                .appendingPathComponent("photos", isDirectory: true)
                .appendingPathComponent(name)
            let photo = CapturedPhoto(fileURL: url, fileName: name, byteCount: 0)
            _cover = State(initialValue: PhotoImageCache.shared.cachedThumbnail(for: photo, maxPixelSize: 720))
        } else {
            _cover = State(initialValue: nil)
        }
    }

    private var coverTaskID: String {
        "\(project.id.uuidString)|\(project.coverFileName ?? "auto")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                StudioTheme.elevated
                if let cover {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 26, weight: .ultraLight))
                        .foregroundStyle(StudioTheme.tertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(4 / 5, contentMode: .fit)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(StudioTheme.text)
                    .lineLimit(1)
                Text("\(project.photoCount) 张")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioTheme.secondary)
            }
            .padding(.horizontal, 2)
        }
        .task(id: coverTaskID) {
            if let name = project.coverFileName {
                let url = PhotoStore.documentsURL
                    .appendingPathComponent("Projects", isDirectory: true)
                    .appendingPathComponent(project.id.uuidString, isDirectory: true)
                    .appendingPathComponent("photos", isDirectory: true)
                    .appendingPathComponent(name)
                let photo = CapturedPhoto(fileURL: url, fileName: name, byteCount: 0)
                if let cached = PhotoImageCache.shared.cachedThumbnail(for: photo, maxPixelSize: 720) {
                    cover = cached
                    return
                }
            }
            let loaded = await PhotoImageCache.shared.coverImage(for: project, maxPixelSize: 720)
            guard !Task.isCancelled else { return }
            cover = loaded
        }
    }
}
