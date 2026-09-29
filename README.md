# 卷页扫描 / PageFlow

<p>
  <a href="./README.md"><img alt="中文" src="https://img.shields.io/badge/中文-当前文档-1677ff?style=for-the-badge"></a>
  <a href="./README.en.md"><img alt="English" src="https://img.shields.io/badge/English-Read%20in%20English-5c6570?style=for-the-badge"></a>
</p>

面向书页和文件的 iPhone 连续扫描客户端。选择单页或双页模式并点击“开始扫描”后，后置摄像头持续分析画面；书页稳定时自动采集，翻到新页后继续工作，不需要逐页按快门。

当前支持 iOS 17 及以上系统、单页与双页扫描、竖屏与横屏、连续翻页、OCR 段落整理、文字水印过滤、页面和任务删除、纯文字 PDF 预览与 TXT 导出。项目使用 SwiftUI 与 Apple 原生框架，没有第三方 iOS 依赖。

## 使用流程

1. 打开 App，允许摄像头权限，选择“单页”或“双页”。
2. 点击“开始扫描”。当书页稳定时应用会自动采集高清图像。
3. 成功扫描后状态变为“已扫描，翻页继续”。翻到下一页并稳定后会自动扫描，**不会自动暂停**。
4. 需要停止自动采集时点击“暂停扫描”。预览仍保持开启，重新点击“开始扫描”可继续。
5. 页框不清、漏页或边缘识别失败时，使用“补扫”。
6. 在“页面”查看缩略图、调整顺序、校对 OCR 文字、批量删除页面。
7. 点击“完成”并选 A4/A5，等待保存与 OCR 完成后预览纯文字 PDF；确认内容后再导出。也可直接导出 TXT。

## 功能、实现与原理

### 实时相机与连续扫描

| 功能 | 如何实现 | 为什么这样做 |
| --- | --- | --- |
| 实时预览和高清采集 | `AVCaptureSession` 同时配置 `AVCaptureVideoDataOutput` 与 `AVCapturePhotoOutput`。视频帧用于实时判断，照片输出用于保存高清页。 | 不必保存每帧预览画面，同时最终扫描图不会受实时分析分辨率限制。 |
| 队列隔离 | 相机配置、Vision 分析、照片处理使用不同串行队列；主线程只处理 SwiftUI 状态。 | 防止 OCR、找框和图像处理卡住预览或按钮。 |
| 分析限频 | 最多每 `0.10` 秒分析一帧，并丢弃处理积压的旧帧。 | 快速翻页时始终优先判断最新画面，避免排队处理已过时的书页。 |
| 自动对焦和曝光 | 相机启用连续自动对焦、连续自动曝光；照片质量设为 balanced。 | 在清晰度与等待时间间取得平衡。 |
| 存储背压 | 待保存页面达到阈值时，暂缓请求新的自动照片。 | 防止拍摄速度超过写盘、缩略图和 OCR 的处理能力，减少丢页风险。 |

核心代码在 [CameraScanner.swift](PageFlow/CameraScanner.swift)。`CameraScanner` 将相机管线状态转换为“将书页放入取景框”“保持书页稳定”“已扫描，翻页继续”等界面状态。

### 页面检测、稳定判定与翻页

```text
实时视频帧
  -> Vision 找页框 / 文字区域兜底
  -> 页面灰度指纹
  -> AutoCaptureGate 判断稳定与页面变化
  -> 请求高清照片
  -> 透视校正、双页确认和拆分
  -> 本地保存、OCR、文字整理
  -> 等待不同页面后继续自动扫描
```

- **页框检测**：`VNDetectRectanglesRequest` 寻找四个页面角点。单页最多保留一个候选；双页允许多个候选，寻找相邻且尺寸相近的页面组合。
- **文字兜底**：连续找不到矩形时，低频运行快速 `VNRecognizeTextRequest`。检测到足够大的文字区域时，短时间使用全画面候选，帮助边缘不明显的书页进入稳定判断。
- **稳定门**：[AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) 同时比较角点移动和低分辨率灰度指纹。首张页至少稳定约 `0.28` 秒；翻页后的新页至少稳定约 `0.36` 秒后才请求拍照。
- **防重扫**：拍到一页后，状态机保存该页指纹并进入等待翻页状态。相同内容不会重拍；检测到显著不同的内容后才重新开始稳定计时。
- **开始与暂停**：开始按钮只启用连续自动采集，暂停按钮只停止自动采集。每次成功扫描后不会触发暂停。

上述时间是算法门槛，不是完整扫描耗时承诺。相机对焦、拍照、透视处理、文件写入和 OCR 都会影响用户看到的实际速度。任何提速都应同时检查漏页率、重页率和模糊页比例。

### 竖屏、横屏与双页

应用支持竖屏、倒竖屏和左右横屏。手机旋转时，同一方向映射会同时更新预览、Vision 检测、绿框坐标与高清照片旋转；旋转后当前画面需要重新稳定，但已扫描页指纹仍保留，避免因旋转重复扫描同一页。

双页建议使用横屏，使左右页和外侧边缘完整进入取景框。横屏时会隐藏下方状态栏、缩略图和操作区，让相机画面获得完整高度；顶部保留单页/双页切换和开始/暂停，`…` 菜单内提供补扫与完成操作。

### 透视校正与双页拆分

高清照片上会再次检测页框，并用 Core Image 的 `CIPerspectiveCorrection` 拉正斜拍页面。若页框不可靠，应用保留完整照片，避免裁掉正文。

双页模式只在确认两个相邻页框或确认足够宽的整幅书页时才拆分。优先根据较暗的书脊确定切点，找不到可靠书脊时才使用中线。仅检测到一张竖页时不会强制拆成两半。

弯曲书脊、反光、阴影、手指和页面没有完整入镜仍会影响结果。固定俯拍支架、均匀照明、完整露出四边能显著提高准确度。

### 本地保存、OCR 与段落

[ScanLibrary.swift](PageFlow/ScanLibrary.swift) 在 iPhone 的 Application Support 目录保存原始 JPEG、缩略图和 `library.json` 索引。保存任务串行处理，索引原子写入；扫描内容默认留在设备本地，只有导出时才交给 iOS 系统分享面板。

最终 OCR 使用 Vision `VNRecognizeTextRequest` 的 accurate 模式，优先支持简体中文和英语。每页在后台识别，避免阻塞扫描；页面详情的“文字”标签允许重新识别和人工编辑。

`OCRParagraphFormatter` 按纵向阅读顺序整理识别行，再根据缩进、行距和短行推断段落。中文行直接连接，英文单词间补空格，因此导出的文字不再机械保留原图坐标位置。规则主要适合单栏正文；双栏、表格、页脚、公式和跨页续段应在文字页复核。

### 水印文字、页面与任务删除

可在页面列表输入一个水印**字样**，应用会从当前任务已识别文字和之后新页的 OCR 中按不区分大小写的字面匹配删除它。纯文字 PDF 不嵌入扫描图片，所以原图上的图形水印不会作为图片进入 PDF。

这不是通用图像去水印算法。水印若被 OCR 识别成不同字符，或与正文相同，应用无法可靠区分；过滤过的文字不会自动恢复。导出前请检查文字页和 PDF 预览，必要时停止过滤后重新识别原图或手工校对。

“扫描任务”页右上角有垃圾桶按钮删除当前任务；也可长按或左滑任意任务后删除。确认后会清理该任务的扫描页、缩略图和 OCR 文字。删除最后一个任务时，应用自动创建空任务，让相机仍可继续扫描。页面列表还支持选择、多选、全选和批量删除页面。

### 纯文字 PDF、预览与 TXT

点击“完成”后，App 先停止自动扫描并等待待保存页和 OCR 队列清空。选择 A4/A5 后，`PDFExporter` 使用 CoreText 和 `UIGraphicsPDFRenderer` 将整理后的段落分页绘制成可选择、可复制的纯文字 PDF。PDFKit 在应用内预览，关闭预览不会导出，只有点击“导出 PDF”才会打开分享面板。TXT 使用同一份整理后的文字。

## 模块结构

| 文件 | 职责 |
| --- | --- |
| [ContentView.swift](PageFlow/ContentView.swift) | 扫描主界面、横竖屏布局、开始/暂停、完成与 PDF 预览。 |
| [CameraScanner.swift](PageFlow/CameraScanner.swift) | 相机配置、实时 Vision 分析、方向映射、拍照、透视校正和双页判断。 |
| [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) | 稳定判断、翻页检测、防重扫和连续扫描状态机。 |
| [ScanLibrary.swift](PageFlow/ScanLibrary.swift) | 本地任务、保存、OCR、段落、水印文字、任务和页面删除、PDF/TXT 导出。 |
| [PageViews.swift](PageFlow/PageViews.swift) | 扫描任务、页面列表、批量删除、文字查看和校对。 |
| [AutoCaptureGateTests.swift](PageFlowTests/AutoCaptureGateTests.swift) | 自动扫描、方向映射、段落、PDF、任务删除和页面删除测试。 |

## 验证与已知边界

GitHub Actions 在 macOS runner 上运行 `xcodebuild test`，再执行签名、IPA 导出和 TestFlight 上传。自动化测试覆盖稳定采集、防重扫、暂停恢复、方向坐标映射、中文英文段落、跨页纯文字 PDF、任务删除与页面删除持久化。

GitHub Actions 能验证 Swift 编译、模拟器测试和发布配置，不能代替真机验证。应在 iPhone 上用薄书、厚书、不同桌面和光线测试：页面稳定到拍摄完成的时间、漏扫、重扫、双页拆分、书脊附近文字、OCR 错字和复杂版面。

## 每次迭代的维护规则

README 是项目功能、原理和验证结果的主记录。每次功能迭代必须和代码一起更新中文与英文文档，并在同一次提交中推送，至少说明：

1. 面向的用户问题和功能改动。
2. 涉及的模块、框架或算法，以及采用原因。
3. 对连续扫描、OCR、导出、数据兼容或隐私的影响。
4. 已运行的自动化测试、GitHub 构建结果和仍需真机验证的项目。
5. 新的限制、参数变化或未完成计划，避免把计划写成已发布功能。

## Windows、TestFlight 与 App Store 发布

Windows 可以编辑、提交和推送本项目；GitHub Actions 的 macOS runner 负责 iOS 编译、测试、签名和 TestFlight 上传。发布工作流见 [.github/workflows/ios-testflight.yml](.github/workflows/ios-testflight.yml)，所需 Secrets 为 `APPLE_TEAM_ID`、`APP_STORE_CONNECT_API_KEY_ID`、`APP_STORE_CONNECT_ISSUER_ID` 与 `APP_STORE_CONNECT_API_KEY_P8`。这些值不得写入仓库或文档。

TestFlight 仅供测试，不能让普通用户在 App Store 搜索。要公开上架：在 App Store Connect 选择已处理完成的构建，完善商店名称、描述、关键词、分类、隐私政策 URL、支持 URL、截图、App 图标、年龄分级、App 隐私问卷和出口合规信息；创建 App Store 版本并选择构建，完成“App 审核信息”后点击“添加以供审核 / 提交审核”。审核通过并手动或自动发布后，用户才能在 App Store 搜索名称下载。

当前商店版本号为 `0.1.0`，Bundle ID 为 `cn.juanye.pageflow`。每次对外发布新版本时应提升商店版本号，并重新提交审核；只增加 TestFlight 构建号不会自动更新公开 App Store 版本。

仓库：<https://github.com/HarvinX02/pageflow-ios>

历史中文迭代记录见 [IMPLEMENTATION_AND_ITERATION.md](IMPLEMENTATION_AND_ITERATION.md)。
