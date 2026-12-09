# A6000 联机拍摄

索尼 A6000（ILCE-6000）有线联机拍摄 iOS 应用。用 USB 线连接 iPhone，把相机 USB 连接设为「电脑遥控」后，按机身快门，照片直接进入本应用（不写进 SD 卡）。

## 功能

- USB 发现相机（ImageCaptureCore）
- 索尼 SDIO 旧协议握手（A6000 / protocol 2.00）
- 轮询 `0xD215 ObjectInMemory` / 事件 `0xC201`，下载虚拟对象 `0xFFFFC001`
- 应用内快门（半按 / 全按）
- 中文 SwiftUI 审片界面：连接状态、按比例大图、胶片条、圆形快门
- 详情页缩放/滑动、保存到相册、分享、删除
- 照片保存在 Documents，可在「文件」App 中查看；JPEG 校验与内容去重

## 要求

- iOS 17+
- 能传数据的线；Lightning 机型需要 OTG 转接头
- 应用保持前台
- 未签名 IPA，需用自签工具安装

## 工程

- Bundle ID：`com.xlan7.a6000-tether`
- 显示名：A6000联机拍摄
- 用 XcodeGen 生成工程：`xcodegen generate`

本机是 Linux，不能本地编译。请把仓库推到 GitHub 后跑 Actions，见 `PACKAGING.md`。
