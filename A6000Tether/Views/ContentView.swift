import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: TetherController
    @State private var showHelp = false
    @State private var selectedPhoto: CapturedPhoto?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                connectionHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                latestPreview
                    .padding(.horizontal, 16)

                Divider().opacity(0.3).padding(.vertical, 12)

                photoGrid
                    .padding(.horizontal, 12)

                captureBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("A6000 联机拍摄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHelp = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
            }
            .sheet(isPresented: $showHelp) {
                HelpView()
            }
            .sheet(item: $selectedPhoto) { photo in
                PhotoDetailView(photo: photo)
            }
            .onAppear {
                controller.start()
            }
        }
    }

    private var connectionHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text(controller.connectionState.statusText)
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if controller.isDownloading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
            }
            Text(controller.statusDetail)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }

    private var statusColor: Color {
        switch controller.connectionState {
        case .connected:
            return .green
        case .handshaking, .browsing:
            return .yellow
        case .failed:
            return .red
        case .disconnected:
            return .gray
        }
    }

    private var latestPreview: some View {
        Group {
            if let latest = controller.latestPhoto, let image = latest.loadImage() {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text(latest.fileName)
                            .font(.caption.monospaced())
                            .padding(8)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(10)
                    }
                    .onTapGesture {
                        selectedPhoto = latest
                    }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 42))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("还没有收到照片")
                        .foregroundStyle(.white.opacity(0.65))
                    Text("连接后按机身快门，照片会显示在这里")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                )
            }
        }
    }

    private var photoGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("本次联机照片")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text("\(controller.photos.count) 张")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }

            if controller.photos.isEmpty {
                Text("缩略图会排列在这里，点开可查看和大图分享。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 18)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        ForEach(controller.photos) { photo in
                            Button {
                                selectedPhoto = photo
                            } label: {
                                PhotoThumbnail(photo: photo)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var captureBar: some View {
        Button {
            controller.captureFromApp()
        } label: {
            HStack(spacing: 10) {
                if controller.isCapturing {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "shutter.aperture")
                }
                Text(controller.isCapturing ? "拍摄中…" : "拍摄")
                    .font(.headline)
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                Capsule().fill(controller.connectionState.isConnected ? Color.accentColor : Color.gray)
            )
        }
        .disabled(!controller.connectionState.isConnected || controller.isCapturing)
    }
}

private struct PhotoThumbnail: View {
    let photo: CapturedPhoto

    var body: some View {
        ZStack {
            if let image = photo.loadImage() {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
                Image(systemName: "photo")
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
