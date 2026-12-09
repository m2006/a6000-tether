import SwiftUI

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
                Color.black.ignoresSafeArea()
                if studio.projects.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "rectangle.stack.badge.plus")
                            .font(.system(size: 40, weight: .ultraLight))
                            .foregroundStyle(.white.opacity(0.35))
                        Text("还没有项目")
                            .foregroundStyle(.white.opacity(0.7))
                        Button("新建项目") { showNew = true }
                            .buttonStyle(.borderedProminent)
                            .tint(.white)
                            .foregroundStyle(.black)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(studio.projects) { project in
                                NavigationLink {
                                    ProjectLibraryView(projectID: project.id)
                                } label: {
                                    ProjectRow(project: project)
                                }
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
                        .padding(16)
                    }
                }
            }
            .navigationTitle("澜影像")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    tetherChip
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNew = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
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
                        studio.openProject(p)
                        studio.renameCurrentProject(renameText)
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

    private var tetherChip: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(studio.tether.connectionState.shortText)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    private var statusColor: Color {
        switch studio.tether.connectionState {
        case .connected: return Color(red: 0.32, green: 0.86, blue: 0.52)
        case .handshaking, .browsing: return Color(red: 0.98, green: 0.78, blue: 0.28)
        case .failed: return Color(red: 0.95, green: 0.35, blue: 0.35)
        case .disconnected: return .gray
        }
    }
}

private struct ProjectRow: View {
    let project: StudioProject

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .frame(width: 56, height: 56)
                .overlay(
                    Image(systemName: "photo.on.rectangle")
                        .foregroundStyle(.white.opacity(0.35))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("\(project.photoCount) 张 · \(project.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.25))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
    }
}
