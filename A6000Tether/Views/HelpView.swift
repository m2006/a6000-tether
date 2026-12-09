import SwiftUI

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(title: "连接前准备") {
                        labeled("1", "在相机菜单里把「USB 连接」设为「电脑遥控」。")
                        labeled("2", "用能传数据的线连接 iPhone 和相机。Lightning 机型需要带 OTG 的 Lightning 转 USB 母口转接头；USB-C 机型用 USB-C 转 USB-A/C 数据线即可。")
                        labeled("3", "存储卡可以装着。联机拍摄的照片会直接进入这个应用，不会写进卡里。")
                        labeled("4", "联机过程中请保持本应用在前台。")
                    }

                    section(title: "怎么拍与审片") {
                        labeled("•", "主路径：直接按相机机身快门，应用会自动收下照片。")
                        labeled("•", "也可以点底部圆形快门远程拍摄；若失败，仍可用机身快门。")
                        labeled("•", "点预览大图进入详情：可左右滑动切换、双指缩放、双击复位。")
                        labeled("•", "可保存到系统相册、系统分享，或删除本地文件。")
                        labeled("•", "照片也保存在应用 Documents，可在系统「文件」App 里查看。")
                    }

                    section(title: "说明") {
                        Text("本应用面向索尼 A6000（ILCE-6000）有线联机，不依赖实时取景。A6000 实时取景在开源实现里通常不可用。")
                            .font(.body)
                            .foregroundStyle(.secondary)
                        Text("索尼官方 Camera Remote SDK 不支持 A6000，也没有 iOS 版；这里使用系统 ImageCaptureCore + PTP 透传实现。")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle("连接说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func section(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    private func labeled(_ mark: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(mark)
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .topLeading)
            Text(text)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
