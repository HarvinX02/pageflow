# 卷页扫描 iPhone 版

这是独立的 SwiftUI iOS 工程，首屏直接显示后置摄像头取景。点「开始扫描」后，AVFoundation 连续分析画面；检测到页面稳定约 0.3 秒后自动采集高清图，翻页并识别出新内容后继续采集，不需要逐页按快门。

当前实现方法、四项扫描问题的处理边界与后续迭代流程见 [实现方法与迭代计划](IMPLEMENTATION_AND_ITERATION.md)。

## 只有 Windows：云端编译与安装

需要 GitHub 账号、Apple Account、一部 iOS 17 或更新系统的 iPhone。个人测试无需自己拥有 Mac，也无需付费 Apple Developer Program；GitHub 私有仓库的 macOS Actions 使用量受账号额度与计费规则限制。

1. 在 GitHub 创建空的私人仓库，将本文件夹中的内容上传到仓库根目录，**包括 `.github/workflows/ios-unsigned.yml`**。可使用 Windows 上的 GitHub Desktop，或用下方 Git 命令。
2. 打开仓库 **Actions → Build unsigned iPhone IPA → Run workflow**。成功后下载名为 `PageFlow-unsigned-iphoneos` 的 artifact ZIP，解压得到 `PageFlow-unsigned.ipa`。
3. 按 [AltStore Classic 的 Windows 安装指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows.md) 安装 AltServer 与 AltStore Classic。指南要求从 Apple 官网安装 iTunes 和 iCloud，USB 连接并信任 iPhone，配置 Wi-Fi 同步；iOS 16 及更新系统还需打开开发者模式。
4. 将 `PageFlow-unsigned.ipa` 放进 iPhone 的“文件”App（例如通过 iCloud Drive），在 AltStore Classic 的 **My Apps → +** 选择它。AltStore 在本地使用你的 Apple Account 签名并安装，首次启动允许摄像头访问。
5. 免费 Apple Account 的签名有效期约 7 天。到期前让 Windows 上的 AltServer 保持运行，并通过相同 Wi-Fi 或 USB 在 AltStore 中刷新。详见 [AltStore 刷新说明](https://faq.altstore.io/altstore-classic/your-altstore.md)。

`PageFlow-unsigned.ipa` 不能直接点击安装；它需要在安装时签名。不要将 Apple Account 密码、证书或私钥放入 GitHub 仓库或 Actions。AltStore **Classic** 可安装 IPA，AltStore PAL 不适用。通过 TestFlight/App Store 分发则需要付费 Apple Developer Program 和另一套签名上传流程。

## 付费开发者账号：TestFlight

已加入 Apple Developer Program 时，使用 TestFlight 安装更合适：不需要 AltStore 或开发者模式，也不需要 7 天刷新；每个测试构建可使用 90 天。

1. 在 [Apple Developer Identifiers](https://developer.apple.com/account/resources/identifiers/list) 新建 App ID：`cn.juanye.pageflow`。
2. 在 [App Store Connect](https://appstoreconnect.apple.com/apps) 点击“+ → 新建 App”，平台选 iOS，名称填 `PageFlow`，Bundle ID 选择 `cn.juanye.pageflow`，SKU 可填 `pageflow-ios`。
3. 在 App Store Connect 的“用户和访问 → 集成 → 密钥”创建 API Key，权限选“管理员”，下载一次性的 `.p8` 文件并妥善保存。
4. 打开 GitHub 仓库的 **Settings → Secrets and variables → Actions**，添加以下四个 Repository secrets：
   - `APPLE_TEAM_ID`：Developer 网站 Membership 页显示的 Team ID。
   - `APP_STORE_CONNECT_API_KEY_ID`：刚创建的 API Key 的 Key ID。
   - `APP_STORE_CONNECT_ISSUER_ID`：Keys 页面显示的 Issuer ID。
   - `APP_STORE_CONNECT_API_KEY_P8`：`.p8` 文件的完整内容，包含首尾 `BEGIN PRIVATE KEY` 与 `END PRIVATE KEY` 行。
5. 打开 **Actions → Publish PageFlow to TestFlight → Run workflow**。工作流会使用 GitHub 的 macOS 运行器签名、上传；上传完成且 Apple 处理完构建后，在 iPhone 安装 TestFlight，从 TestFlight 中安装 PageFlow。

API Key 的 `.p8` 文件只能下载一次。它只应保存在你的本机和 GitHub Secret 中，绝不能提交到仓库。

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

在 Mac 上用兼容当前 iOS SDK 的 Xcode 打开 `PageFlow.xcodeproj`，为 `PageFlow` target 选择 Apple Developer Team 和 iPhone，然后运行。当前 TestFlight 工作流使用 Xcode 26 / iOS 26 SDK；项目不依赖第三方 iOS 库。

## 扫描流程

- **双页**：用于摊开的书。优先寻找相邻的两页边框；识别到横向的整幅书页时，会尝试按较暗的书脊位置拆成左、右两页，找不到明显书脊时回退到中线。只检测到单张竖页时保留整幅图，避免把一页误切成两半。
- **单页**：用于 A4 卷宗、单张纸和逐页扫描；自动检测四角并透视校正。
- **开始扫描 / 暂停扫描**按钮控制连续采集；暂停时仍能看到摄像头画面。扫描中可用**补扫**处理边缘无法识别或漏页的情况。
- 扫描任务和原图保存在设备本地。页面列表可以查看、排序、单页删除或选择多页后批量删除；Vision 在后台识别中文和英文文字，并按段落合并。
- 点**完成**后选择 A4/A5，等待文字识别结束即可预览纯文字 PDF；检查后再点**导出 PDF**打开分享面板。不导出可返回暂停的取景界面，准备好后再点「开始扫描」。完成菜单仍可直接导出 TXT。
- 在页面的“文字”视图中，可用右上角菜单重新识别旧扫描页或校对文字。在页面列表的右上角菜单输入水印字样后，当前任务的已识别文字和之后新扫描页的文字都会过滤该字样。纯文字 PDF 不嵌入原始扫描图像，因此不会带入图像水印；导出前仍应检查识别结果。

自动捕获依赖画面稳定和页面内容变化。页边不明显时会尝试用画面中的文字区域判断是否有书页；识别不到足够文字时仍需使用补扫。固定俯拍支架、均匀照明、书页完整入镜会明显改善结果。四角透视校正不能完全消除书脊附近的曲面变形。模糊、眩光、遮挡或极相似的连续页面仍需在页面列表中复核，必要时补扫。

## 验证

`PageFlowTests` 包含自动捕获状态机测试。可在 Xcode 中运行测试；摄像头采集、翻页识别和双页裁切仍需要在真实 iPhone 与实际书本上测试。建议至少覆盖薄书/厚书、浅色/深色桌面、不同照明及连续快速翻页。
