# 如何打出未签名 IPA

本机构建环境是 Linux，无法本地跑 Xcode。请用 GitHub Actions。

## 步骤

1. 把 `/workspace/a6000-tether` 推到 GitHub 账号 **m2006** 下的私有仓库（例如 `a6000-tether`）
2. GitHub → Actions → **Build Unsigned IPA** → **Run workflow**
3. 下载 artifact `a6000-tether-unsigned-ipa`
4. 用手机自签工具签名安装

Workflow：安装 XcodeGen → 生成 `.xcodeproj` → `xcodebuild`（`CODE_SIGNING_ALLOWED=NO`，`iphoneos`）→ 未签名 IPA。

最低系统 iOS 17。产物文件名：`A6000联机拍摄-unsigned.ipa`。
