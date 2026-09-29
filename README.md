# 卷页扫描 iPhone 版

这是独立的 SwiftUI iOS 工程，首屏直接显示后置摄像头取景。AVFoundation 连续分析画面；检测到页面稳定约 0.45 秒后自动采集高清图，翻页并识别出新内容后继续采集，不需要逐页按快门。

## 只有 Windows：云端编译与安装

需要 GitHub 账号、Apple Account、一部 iOS 17 或更新系统的 iPhone。个人测试无需自己拥有 Mac，也无需付费 Apple Developer Program；GitHub 私有仓库的 macOS Actions 使用量受账号额度与计费规则限制。

1. 在 GitHub 创建空的私人仓库，将本文件夹中的内容上传到仓库根目录，**包括 `.github/workflows/ios-unsigned.yml`**。可使用 Windows 上的 GitHub Desktop，或用下方 Git 命令。
2. 打开仓库 **Actions → Build unsigned iPhone IPA → Run workflow**。成功后下载名为 `PageFlow-unsigned-iphoneos` 的 artifact ZIP，解压得到 `PageFlow-unsigned.ipa`。
3. 按 [AltStore Classic 的 Windows 安装指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows.md) 安装 AltServer 与 AltStore Classic。指南要求从 Apple 官网安装 iTunes 和 iCloud，USB 连接并信任 iPhone，配置 Wi-Fi 同步；iOS 16 及更新系统还需打开开发者模式。
4. 将 `PageFlow-unsigned.ipa` 放进 iPhone 的“文件”App（例如通过 iCloud Drive），在 AltStore Classic 的 **My Apps → +** 选择它。AltStore 在本地使用你的 Apple Account 签名并安装，首次启动允许摄像头访问。
5. 免费 Apple Account 的签名有效期约 7 天。到期前让 Windows 上的 AltServer 保持运行，并通过相同 Wi-Fi 或 USB 在 AltStore 中刷新。详见 [AltStore 刷新说明](https://faq.altstore.io/altstore-classic/your-altstore.md)。

`PageFlow-unsigned.ipa` 不能直接点击安装；它需要在安装时签名。不要将 Apple Account 密码、证书或私钥放入 GitHub 仓库或 Actions。AltStore **Classic** 可安装 IPA，AltStore PAL 不适用。通过 TestFlight/App Store 分发则需要付费 Apple Developer Program 和另一套签名上传流程。

已有 Git for Windows 时，也可以在本目录运行以下命令；把最后一行的仓库地址换成你创建的私人仓库地址：

```powershell
git init
git add .
git commit -m "iPhone scanner"
git branch -M main
git remote add origin https://github.com/你的用户名/你的仓库名.git
git push -u origin main
```

## 使用 Mac 的备用方式

在 Mac 上用 Xcode 16 或更新版本打开 `PageFlow.xcodeproj`，为 `PageFlow` target 选择 Apple Developer Team 和 iPhone，然后运行。项目不依赖第三方 iOS 库。

## 扫描流程

- **双页**：用于摊开的书。优先寻找相邻的两页边框；识别到横向的整幅书页时，会尝试按较暗的书脊位置拆成左、右两页，找不到明显书脊时回退到中线。只检测到单张竖页时保留整幅图，避免把一页误切成两半。
- **单页**：用于 A4 卷宗、单张纸和逐页扫描；自动检测四角并透视校正。
- **自动**开关可暂停连续采集；**补扫**用于边缘无法识别或漏页的情况。
- 扫描任务和原图保存在设备本地。页面列表可以查看、排序、删除；Vision 在后台识别中文和英文文字。可通过 iOS 分享面板导出 A4/A5 PDF 或 TXT。

自动捕获依赖画面稳定和页面内容变化。页边不明显时会尝试用画面中的文字区域判断是否有书页；识别不到足够文字时仍需使用补扫。固定俯拍支架、均匀照明、书页完整入镜会明显改善结果。四角透视校正不能完全消除书脊附近的曲面变形。模糊、眩光、遮挡或极相似的连续页面仍需在页面列表中复核，必要时补扫。

## 验证

`PageFlowTests` 包含自动捕获状态机测试。可在 Xcode 中运行测试；摄像头采集、翻页识别和双页裁切仍需要在真实 iPhone 与实际书本上测试。建议至少覆盖薄书/厚书、浅色/深色桌面、不同照明及连续快速翻页。
