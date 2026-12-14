import SwiftUI

struct DeviceCameraView: View {
    @EnvironmentObject private var studio: StudioController
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = DeviceCameraModel()
    @State private var toast: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreviewView(session: camera.session)
                .ignoresSafeArea()

            if camera.showGrid {
                GridOverlay()
                    .stroke(Color.white.opacity(0.25), lineWidth: 0.5)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack {
                HStack {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(.white)
                    Spacer()
                    Button(camera.flashTitle) { camera.cycleFlash() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Button(camera.showGrid ? "网格开" : "网格关") { camera.showGrid.toggle() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.leading, 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                if let errorMessage = camera.errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(.bottom, 8)
                }

                HStack {
                    Button {
                        camera.flipCamera()
                    } label: {
                        Image(systemName: "camera.rotate")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                    }

                    Spacer()

                    Button {
                        Task { await shoot() }
                    } label: {
                        ZStack {
                            Circle().strokeBorder(.white, lineWidth: 3).frame(width: 74, height: 74)
                            Circle().fill(.white).frame(width: 60, height: 60)
                            if camera.isCapturing {
                                ProgressView().tint(.black)
                            }
                        }
                    }
                    .disabled(camera.isCapturing)

                    Spacer()
                    Color.clear.frame(width: 56, height: 56)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(.bottom, 110)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    private func shoot() async {
        do {
            let image = try await camera.capturePhoto()
            let name = "iPhone-\(Int(Date().timeIntervalSince1970)).jpg"
            let added = await studio.ingestJPEGImage(image, preferredName: name, source: .deviceCamera)
            toast = added != nil ? "已加入当前项目" : (studio.statusMessage ?? "未入库")
            try? await Task.sleep(nanoseconds: 900_000_000)
            toast = nil
        } catch {
            camera.errorMessage = error.localizedDescription
        }
    }
}

private struct GridOverlay: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let dw = rect.width / 3
        let dh = rect.height / 3
        for i in 1...2 {
            p.move(to: CGPoint(x: dw * CGFloat(i), y: 0))
            p.addLine(to: CGPoint(x: dw * CGFloat(i), y: rect.height))
            p.move(to: CGPoint(x: 0, y: dh * CGFloat(i)))
            p.addLine(to: CGPoint(x: rect.width, y: dh * CGFloat(i)))
        }
        return p
    }
}
