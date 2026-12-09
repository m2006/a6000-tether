import SwiftUI

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("这是什么", [
                        "澜影像是 iPhone 影像工作台：项目制管理照片，支持索尼 A6000 有线联机、本机拍照、相册/文件导入，以及本地修图。",
                        "修图在手机本地完成，不覆盖原图与 ARW。"
                    ])
                    section("三种来源", [
                        "联机：USB 连接 A6000，相机 USB 设为「电脑遥控」，按机身快门，照片进入当前项目。",
                        "拍照：未连相机时可用 iPhone 相机拍摄并入库。",
                        "导入：从系统相册或文件导入 JPEG / RAW。"
                    ])
                    section("修图能力", [
                        "色彩：曝光、对比、高光阴影、白黑、色温色调、自然饱和度/饱和度、清晰度、锐化、降噪、暗角；曲线与 HSL。",
                        "构图：裁剪比例、旋转、翻转、拉直。",
                        "美颜：本机 Vision 人脸检测后的磨皮/美白/瘦脸/大眼；检测不到人脸时不会假装生效。",
                        "液化与污点修复：预览上笔刷操作。",
                        "预设、撤销重做、按住对比原图、同步到项目其它照片、导出 JPEG。"
                    ])
                    section("做不到的", [
                        "像素蛋糕云端 AI 精修、商业级自动祛瑕、实时取景、未验证的机身曝光参数遥控。"
                    ])
                    section("RAW", [
                        "索尼 ARW 以 TIFF 头识别并完整保存为 .arw，不会只抽内嵌 JPEG。",
                        "预览优先 CIRAWFilter，其次嵌入预览。修图作用在预览，导出 JPEG，ARW 可分享。"
                    ])
                }
                .padding(20)
            }
            .background(Color.black)
            .navigationTitle("使用说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func section(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
