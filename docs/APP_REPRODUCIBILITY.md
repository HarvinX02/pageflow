# 书页快扫 / PageFlow 可复现代码与构建说明

更新日期：2026-11-17（北京时间）。

## 复现对象

- 已验证更新：**0.2.1（48）**，Apple 处理状态 `VALID`。
- 应用源代码提交：`9d4490ac2c5f13a7e7e3297f517b178ad289b8bb`。本文及版本记录后续的纯文档提交不改变这份应用源码。
- [发布记录](https://github.com/HarvinX02/pageflow-ios/actions/runs/44079163251)；仓库为私有，克隆或打开代码链接需要已有访问权限。
- 商店名为“书页快扫”，工程名 PageFlow、代码内显示名“卷页扫描”；Bundle ID 为 `cn.juanye.pageflow`。
- 随附完整源代码包：`PageFlow-iOS-0.2.1-build48-source.zip`，25,249,942 字节，包含全部 94 个 Git 跟踪文件。
- 源码 ZIP SHA256：`047f700a81b689df3a505d389ef292b19518f55709a90b8aaf64851c467a61a6`。
- 源码包包括 App、工程、测试、两个 ONNX 模型、字典、静态预览资源、脚本和当时文档；不包含安装 IPA、账户私钥或个人扫描资料。
- 源码包保留该提交时的文档；最新发布结果以随附的两份 Markdown 为准。

“可复现”指从指定源码和资源重新编译、测试并运行相同行为；签名、时间戳、构建编号和 Apple 服务响应会变化，不承诺重新签名 IPA 的字节完全一致。

## 运行环境与固定依赖

| 项目 | 版本 / 条件 | 来源 |
| --- | --- | --- |
| 宿主 | GitHub 标准池 `macos-26`，`arm64` | 本次 CI |
| Xcode | 26.6（17F113），路径 `/Applications/Xcode_26.6.app`；iOS SDK 26.5 | 本次 CI 日志 |
| 部署目标 | iPhone，iOS 17.0 及以上 | project.pbxproj |
| Swift | 语言模式 5.0，编译器随 Xcode 提供 | project.pbxproj |
| Swift Package | Microsoft ONNX Runtime 1.24.2，exactVersion | Package.resolved |
| 依赖提交 | b7fb7f7dea8a2469e6335d95a61b8f36d0dc83b2 | Package.resolved |
| Python | 3.9+，分发检查只需标准库 | tools/*.py |
| Node.js | 仅重新生成增强预览资源或运行前端测试时需要 | tools/cloud-preview/package-lock.json |
| 初次联网 | Swift Package 与官方二进制下载；签名/上传需要 Apple 服务 | 构建阶段 |
| 本地使用 | 相机、本地 OCR、编辑与基础导出无需云端 | App 功能 |

已生成的 preview.js、内嵌字体 katex.css 均在仓库；普通 Xcode 编译无需重新运行 npm。云端 MiniCPM / OXR 服务的效果、额度与可用性不能由本地源码固定。

## 全部 App Swift 源码

共 22 个文件。链接固定到本次实际构建的提交，可直接查看完整实现。

| 代码 | 模块 | 职责 |
| --- | --- | --- |
| [PageFlow/AutoCaptureGate.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/AutoCaptureGate.swift#L5) | 自动拍摄决策 | 运动、对焦、稳定、新页、起始文字判重与 1.5 秒冷却 |
| [PageFlow/CameraPreview.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CameraPreview.swift#L4) | 相机预览 | AVCaptureVideoPreviewLayer 与预览填充、旋转衔接 |
| [PageFlow/CameraScanner.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CameraScanner.swift#L9) | 相机管线 | 视频分析、矩形/图案找页、方向、高清拍摄与实时四角回映 |
| [PageFlow/CloudOCRExporter.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CloudOCRExporter.swift#L24) | 增强导出 | MD/JSON、静态 HTML、本地 WebKit 增强 PDF |
| [PageFlow/CloudOCRViews.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CloudOCRViews.swift#L5) | 增强交互 | 服务设置、进度、结果预览、PDF 查看和分享 |
| [PageFlow/ContentView.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/ContentView.swift#L53) | 扫描主界面 | 扫描模式、开始/暂停、方向布局、工具栏与菜单 |
| [PageFlow/CropEditorView.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CropEditorView.swift#L46) | 裁剪与质量界面 | 四角交互、原图显示和质量参考 |
| [PageFlow/DocumentArchive.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/DocumentArchive.swift#L4) | 备份恢复 | JSONL、资产、哈希与结束标记校验 |
| [PageFlow/ImageEditProcessing.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/ImageEditProcessing.swift#L25) | 图像编辑 | 四角、旋转、滤镜与版本保留 |
| [PageFlow/ImportProcessing.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/ImportProcessing.swift#L13) | 导入 | 图片/PDF 分页导入及处理摘要 |
| [PageFlow/LayoutTextExporter.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/LayoutTextExporter.swift#L13) | 文字导出 | 统一行基线、按识别几何排文字、人工校对文本的排版 |
| [PageFlow/LibraryManagementViews.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/LibraryManagementViews.swift#L5) | 资料管理界面 | 标签、导入、备份与恢复交互 |
| [PageFlow/LocalOCR.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/LocalOCR.swift#L4) | 本地 OCR 选择 | 默认 PP-OCRv5、显式切换 Vision、偏好保存 |
| [PageFlow/MiniCPMOCR.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/MiniCPMOCR.swift#L7) | 云端文档增强 | MiniCPM / OXR 站点、授权、钥匙串、HTTP 和任务模型 |
| [PageFlow/OCRProcessing.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/OCRProcessing.swift#L9) | 方向与文字整理 | OCR 行、阅读顺序、自然段、边缘文字、保存后判重 |
| [PageFlow/OCRRegionRefinement.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/OCRRegionRefinement.swift#L6) | 局部补识别 | 局部区域规划与质量改善，配合 OCR 流程 |
| [PageFlow/PPOCRPageRecognition.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRPageRecognition.swift#L7) | 整页识别 | Vision 行几何、四角裁行与最多 22 字长行分段 |
| [PageFlow/PPOCRRecognizer.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRRecognizer.swift#L30) | 模型推理 | ONNX 会话、BGR 张量、中文/英文路由和 CTC 解码 |
| [PageFlow/PageFlowApp.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PageFlowApp.swift#L4) | App 入口 | 应用启动，注入资料库状态 |
| [PageFlow/PageImageProcessor.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PageImageProcessor.swift#L4) | 页面处理 | 透视校正、边界、双页确认与书脊暗带分割 |
| [PageFlow/PageViews.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PageViews.swift#L216) | 页面管理 | 任务列表、页面查看、文字对照、校对和回收站 |
| [PageFlow/ScanLibrary.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/ScanLibrary.swift#L202) | 数据与任务调度 | 索引、照片/OCR 队列、回收、搜索、页序、导入与导出 |

## 核心处理链路与入口

```text
PageFlowApp → ContentView → CameraScanner
  → 实时视频找页 / 视觉指纹 / 轻量起始文字 → AutoCaptureGate
  → 页面稳定且为新内容 → AVCapturePhotoOutput 高清照片
  → 实时四角映射 / 透视裁切 / 双页按书脊拆分
  → ScanLibrary 保存原图与页面，后台 OCR
  → Vision 方向与行几何 → PPOCRPageRecognition 裁行
  → PPOCRRecognizer 本地推理与 CTC → 行坐标 / 段落 / 判重
  → 人工校对 / 可选 MiniCPM 或 OXR 增强 → 图片、文字及结构文档导出
```

| 要复核的行为 | 查看的入口 |
| --- | --- |
| 为什么不按固定时间盲拍 | [PageFlow/AutoCaptureGate.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/AutoCaptureGate.swift#L83)；时间间隔是门槛之一，仍需新页与稳定证据 |
| 如何调用微调模型 | [PageFlow/PPOCRRecognizer.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRRecognizer.swift#L97) |
| 如何从整页裁行并处理长行 | [PageFlow/PPOCRPageRecognition.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRPageRecognition.swift#L11) |
| 如何按书脊拆分 | [PageFlow/PageImageProcessor.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PageImageProcessor.swift#L111) |
| 如何在保存后复核最近两页 | [PageFlow/OCRProcessing.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/OCRProcessing.swift#L689) |
| 如何写入并排队识别 | [PageFlow/ScanLibrary.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/ScanLibrary.swift#L467) |
| 如何导出无脚本 HTML 和增强 PDF | [PageFlow/CloudOCRExporter.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CloudOCRExporter.swift#L24) |

## 工程、资源、模型与辅助脚本

| 路径 | 用途 |
| --- | --- |
| [PageFlow.xcodeproj/project.pbxproj](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow.xcodeproj/project.pbxproj) | Xcode targets、源文件/资源注册、部署版本、包依赖与 Bundle ID |
| [PageFlow.xcodeproj/xcshareddata/xcschemes/PageFlow.xcscheme](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow.xcodeproj/xcshareddata/xcschemes/PageFlow.xcscheme) | 共享 Scheme，App 与测试目标 |
| [PageFlow.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) | ONNX Runtime 精确版本与提交 |
| [PageFlow/Info.plist](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/Info.plist) | 相机用途、方向、营销/构建版本与标准加密声明 |
| [PageFlow/PPOCRv5/recognizer-cn.onnx](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRv5/recognizer-cn.onnx) | 中文第 4 阶段微调行识别模型 |
| [PageFlow/PPOCRv5/recognizer-en.onnx](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRv5/recognizer-en.onnx) | 英文/通用官方基线行识别模型 |
| [PageFlow/PPOCRv5/characters.json](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRv5/characters.json) | CTC 原始索引字典，不可删空格、重排或 trim |
| [PageFlow/PPOCRv5/manifest.json](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRv5/manifest.json) | 模型输入、路由、来源和 SHA256 |
| [PageFlow/PPOCRv5/NOTICE.md](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/PPOCRv5/NOTICE.md) | 权重来源和上游许可说明 |
| [PageFlow/Assets.xcassets/AppIcon.appiconset/AppIcon.png](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/Assets.xcassets/AppIcon.appiconset/AppIcon.png) | App 图标 |
| [PageFlow/CloudOCRWeb/preview.js](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CloudOCRWeb/preview.js) | 随 App 打包的增强预览脚本 |
| [PageFlow/CloudOCRWeb/katex.css](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CloudOCRWeb/katex.css) | 含内嵌字体的公式样式 |
| [PageFlow/CloudOCRWeb/THIRD_PARTY_NOTICES.txt](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlow/CloudOCRWeb/THIRD_PARTY_NOTICES.txt) | 前端依赖许可 |
| [tools/cloud-preview/preview.js](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/cloud-preview/preview.js) | 增强预览源代码 |
| [tools/cloud-preview/build.mjs](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/cloud-preview/build.mjs) | 打包 JS、内嵌字体和生成许可文本 |
| [tools/cloud-preview/package.json](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/cloud-preview/package.json) | 固定的前端直接依赖与 npm scripts |
| [tools/cloud-preview/package-lock.json](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/cloud-preview/package-lock.json) | 完整前端依赖锁 |
| [tools/convert_ppocr_pir.py](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/convert_ppocr_pir.py) | 给定交付 PIR 模型到 ONNX 的受限转换器 |
| [tools/ppocr-conversion-requirements.txt](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/ppocr-conversion-requirements.txt) | 转换环境锁；不要求安装后才能构建 App |
| [tools/apple_bundle_versions.py](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/apple_bundle_versions.py) | 检查 Mach-O 平台、全部架构和最低 iOS；修复过低的框架声明 |
| [tools/archive_signing.py](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/archive_signing.py) | 归档签名前准备与导出后严格签名检查 |
| [tools/check_app_store_build.py](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/check_app_store_build.py) | 只读查询 Apple 处理和 beta 分发状态 |
| [scripts/build-unsigned-ipa.sh](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/scripts/build-unsigned-ipa.sh) | 生成未签名诊断产物；不能直接安装或提交 App Store |
| [.github/workflows/ios-testflight.yml](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/.github/workflows/ios-testflight.yml) | 完整测试、归档、修复、云签名、上传、Apple VALID 查询 |
| [.github/workflows/ios-build-status.yml](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/.github/workflows/ios-build-status.yml) | 独立查询已上传构建的 Apple 处理状态 |
| [.github/workflows/ios-unsigned.yml](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/.github/workflows/ios-unsigned.yml) | 历史未签名构建工作流，使用前应显式核对 runner / Xcode |

### 模型与字典校验值

| 文件 | SHA256 |
| --- | --- |
| `PageFlow/PPOCRv5/recognizer-cn.onnx` | `a9033409339817389a6b32cb9020e08ffc9f5d4dfc279d3bb39167d9ad5f61c5` |
| `PageFlow/PPOCRv5/recognizer-en.onnx` | `9908bbf7dd230930e2f16bf11cc98c1fd64ca58b5f003fe7486e47888335e300` |
| `PageFlow/PPOCRv5/characters.json` | `b6a811efc57fd609fd420abb7ca2b45d428b53cc4e408502fa12823da67df66d` |
| `PageFlow.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` | `f2a85628dc3e88cd90e75a906f36f8e5b9fc9b2f95741e304ea6988c69b483d0` |

原始 Paddle 权重、训练数据和完整训练日志不在 App 仓库。重建 App 可直接使用已提交 ONNX；重新转换需原始交付目录，重新训练还需训练代码、数据划分及参数。ONNX Runtime 的 iOS 固定版本是 1.24.2，转换环境锁中的 Python onnxruntime 版本是另一套工具依赖，不能混为一谈。

## 测试代码

| 代码 | 验证范围 |
| --- | --- |
| [PageFlowTests/AutoCaptureGateTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/AutoCaptureGateTests.swift) | 新页、稳定、时间间隔、方向、图案页与实时判重 |
| [PageFlowTests/CropQualityTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/CropQualityTests.swift) | 裁剪几何和质量参考 |
| [PageFlowTests/DocumentArchiveTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/DocumentArchiveTests.swift) | 备份、校验、恢复与数据完整性 |
| [PageFlowTests/ImportProcessingTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/ImportProcessingTests.swift) | 图片和 PDF 导入 |
| [PageFlowTests/LayoutTextExporterTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/LayoutTextExporterTests.swift) | 文字 PDF、原布局和行基线 |
| [PageFlowTests/MiniCPMOCRTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/MiniCPMOCRTests.swift) | MiniCPM / OXR、授权、请求、结果隔离和增强导出 |
| [PageFlowTests/OCRProcessingTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/OCRProcessingTests.swift) | 文字行、段落、数字保护和保存后判重 |
| [PageFlowTests/OCRRegionRefinementTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/OCRRegionRefinementTests.swift) | 局部补识别区域和处理 |
| [PageFlowTests/PPOCRPageRecognitionTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/PPOCRPageRecognitionTests.swift) | 整页识别、长行、引擎默认与失败传播 |
| [PageFlowTests/PPOCRRecognizerTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/PPOCRRecognizerTests.swift) | 真实 ONNX、预处理、CTC、语言路由和并发 |
| [PageFlowTests/PageImageProcessorTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/PageImageProcessorTests.swift) | 透视、书脊与双页切分 |
| [PageFlowTests/RecycleBinTests.swift](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/RecycleBinTests.swift) | 页面与任务回收、恢复和兼容 |
| [tools/tests/test_apple_bundle_versions.py](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/tests/test_apple_bundle_versions.py) | 9 项最低系统版本、架构、模拟器混入和损坏输入回归 |
| [tools/cloud-preview/preview.test.mjs](https://github.com/HarvinX02/pageflow-ios/blob/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/tools/cloud-preview/preview.test.mjs) | 浏览器增强预览、公式、表格、无脚本导出和请求拦截 |
| [PageFlowTests/PPOCRSamples](https://github.com/HarvinX02/pageflow-ios/tree/9d4490ac2c5f13a7e7e3297f517b178ad289b8bb/PageFlowTests/PPOCRSamples) | 6 张交付样例，随测试目标打包 |

本次 CI 已通过 174 项 iOS 测试及 9 项 Python 分发测试。浏览器测试使用独立命令；不将历史浏览器验证写成本次重新运行。

## 从源码复现构建

### 1. 取得固定源码并检查模型

在装有 Xcode 的 Mac 执行。也可解压随附源码包，进入其中的 PageFlow 文件夹，跳过 git clone / checkout。

```bash
git clone https://github.com/HarvinX02/pageflow-ios.git PageFlow-repro
cd PageFlow-repro
git checkout --detach 9d4490ac2c5f13a7e7e3297f517b178ad289b8bb
export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer
xcodebuild -version
xcodebuild -showsdks
shasum -a 256 PageFlow/PPOCRv5/recognizer-cn.onnx PageFlow/PPOCRv5/recognizer-en.onnx PageFlow/PPOCRv5/characters.json
```

### 2. 解析锁定依赖

```bash
xcodebuild -resolvePackageDependencies \
  -project PageFlow.xcodeproj -scheme PageFlow \
  -onlyUsePackageVersionsFromResolvedFile
```

### 3. 运行自动测试

```bash
python3 -m unittest discover -s tools/tests -p "test_*.py" -v
PAGEFLOW_SIM_ID="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for devices in json.load(sys.stdin)["devices"].values() for d in devices if d.get("isAvailable") and d["name"].startswith("iPhone")))')"
xcodebuild test \
  -project PageFlow.xcodeproj -scheme PageFlow \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$PAGEFLOW_SIM_ID" \
  -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
```

模拟器可验证界面、模型、数据和导出；实际相机取景、翻页、对焦和触控需要 iPhone。使用本地 ad-hoc 测试签名是为了正常访问模拟器钥匙串，不需要开发私钥。

### 4. 无签名归档与框架准备

```bash
mkdir -p build
xcodebuild archive \
  -project PageFlow.xcodeproj -scheme PageFlow \
  -configuration Release -destination "generic/platform=iOS" \
  -archivePath "$PWD/build/PageFlow.xcarchive" \
  CURRENT_PROJECT_VERSION=48 \
  CODE_SIGNING_ALLOWED=NO
python3 tools/archive_signing.py prepare \
  "$PWD/build/PageFlow.xcarchive/Products/Applications/PageFlow.app"
```

成功日志应显示 onnxruntime.framework 的声明由 15.1 提高至 17.0，随后签名标识修正。此时只是中间归档，不能将它当作已经签名并可安装的 App。

### 5. TestFlight 分发复现

优先使用已提交发布工作流，它包含真实执行的全部签名和验证步骤：

1. 在 GitHub 的 Actions 中选择 Publish PageFlow to TestFlight。
2. 选择要复现的分支；runner 选 `macos-26`。工作流 ref 是分支或标签；要固定到本次提交，应先从该提交建立独立分支。
3. 仓库需要既有 Secrets：`APPLE_TEAM_ID`、`APP_STORE_CONNECT_API_KEY_ID`、`APP_STORE_CONNECT_ISSUER_ID`、`APP_STORE_CONNECT_API_KEY_P8`。本文不包含密钥值。
4. 工作流先完成测试与无签名归档，再生成 ExportOptions.plist，通过 Xcode 云签名导出 IPA，严格检查后才运行 altool 上传。
5. 上传后查询 App Store Connect，目标营销版本从最终 IPA 读取，构建号也以最终 IPA 为准；`VALID` 且未过期才视为 Apple 处理完成。
6. 新工作流的构建号取 GitHub Run Number；Apple 不接受重复上传相同版本/构建号，因此重发时构建编号会增加。正式 App Store 送审需另行选择对应构建。

固定源码后手动触发的示例（需要已登录 gh 和仓库写权限）：

```bash
git switch --create codex/reproduce-build-48 9d4490ac2c5f13a7e7e3297f517b178ad289b8bb
git push origin codex/reproduce-build-48
gh workflow run ios-testflight.yml --ref codex/reproduce-build-48 -f runner=macos-26
```

### 6. 可选：重新生成增强预览资源

```bash
cd tools/cloud-preview
npm ci
npm run build
npx playwright install chromium
npm test
```

前端直接依赖固定为 markdown-it 15.0.3、KaTeX 0.19.1、DOMPurify 3.4.17、@mdit/plugin-katex 1.1.4；完整传递依赖以 package-lock.json 为准。生成结果写回 PageFlow/CloudOCRWeb；如重建造成内容差异，应单独比较差异后再决定是否提交。

## 真机复核清单

| 场景 | 应观察到的结果 |
| --- | --- |
| 连续翻页 | 翻页过程中等待，稳定的新页才触发；成功保存处理后最少 1.5 秒间隔 |
| 维持同一页 | 不因时间达到阈值而连续重复拍摄 |
| 双页 | 优先按可信书脊暗带切分；无可信线索回退中线，必要时人工调整 |
| 图案和少字页 | 可进入视觉页面判断，允许没有 OCR 文字的图片被保存 |
| 默认离线识别 | 使用 PP-OCRv5；无网络仍可识别已保存页，失败明确提示 |
| 原图与校对 | 旧页和人工修改不被新引擎选择自动覆盖 |
| 三种方向 | 竖屏、顺时针和逆时针横屏分别检查布局、图标、状态和相机运动 |
| 增强导出 | 本地预览与静态 HTML、MD、增强 PDF 来源一致；外部 Markdown 阅读器支持可能不同 |

## 本次源码逐文件清单

以下覆盖全部 App Swift、测试、工程、脚本和构建必需资源，便于核对源码包。历史介绍文档与截图也随完整 Git 快照提供；不计入下表的应用构建文件。

| 路径 | 字节数 | SHA256 |
| --- | ---: | --- |
| `.github/workflows/ios-build-status.yml` | 1426 | `d8640542323480189ddbf8983c5e7076dd427823999f0c3a4d9b143ae7af01a6` |
| `.github/workflows/ios-testflight.yml` | 8880 | `587e70e65c642e0a0e2e833e2c6a435c75605bd2fc3121f9fd76b19637945806` |
| `.github/workflows/ios-unsigned.yml` | 1033 | `7180f66719f3a0100927bd7db16ab72756601d445e82af1789ac5428753b34cc` |
| `PageFlow.xcodeproj/project.pbxproj` | 28391 | `a03ffb86765313b492c114d5918bf1f2715d54829b68cb89bd617a609623764f` |
| `PageFlow.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` | 363 | `f2a85628dc3e88cd90e75a906f36f8e5b9fc9b2f95741e304ea6988c69b483d0` |
| `PageFlow.xcodeproj/xcshareddata/xcschemes/PageFlow.xcscheme` | 2534 | `20c13b35c8c25134af87ac8e0c111dbd4d545054c5489b95d41fcfe9bbdf4457` |
| `PageFlow/Assets.xcassets/AppIcon.appiconset/AppIcon.png` | 13958 | `f8e2c5e3efc5672b3616a547d6497dfa9f1cc4ef0e62945c1dea4a6ea6de8587` |
| `PageFlow/Assets.xcassets/AppIcon.appiconset/Contents.json` | 217 | `7dd13173667206bbd858ff45143033edfc7cfd110a10d363daa10ca7a07ad8ec` |
| `PageFlow/Assets.xcassets/Contents.json` | 66 | `26f9d6bcb345989bb8b3429ba7a5b1859fd1febd08002a303dae5b6814a9a6b3` |
| `PageFlow/AutoCaptureGate.swift` | 14675 | `b49ce5b976fe6c82317ac690532537909f52f8a3098adafc14489f1f2eff2309` |
| `PageFlow/CameraPreview.swift` | 4544 | `4e8b836adcab64ea98b1867e1bc6a54b2a41db78c33b9c6b13ff6502e08a0d4a` |
| `PageFlow/CameraScanner.swift` | 53470 | `248b2ea5f9a409269123bb14f3c490be85f6ba344c342da94b40e110cf418066` |
| `PageFlow/CloudOCRExporter.swift` | 10569 | `0480467cbc823c1afbf3c4abe4301b3899aa3becde51a290abfb9f165056c35d` |
| `PageFlow/CloudOCRViews.swift` | 21115 | `25d33b1a1f3137829e0e44b8e49ef7f360d2a4ec2a3ee42ca83435078ee127e0` |
| `PageFlow/CloudOCRWeb/THIRD_PARTY_NOTICES.txt` | 29364 | `694389dce5b60fbb35b782ae44d114c6eef80cce817d95f1922ae2a2d95e9d0e` |
| `PageFlow/CloudOCRWeb/dompurify-LICENSE.txt` | 11560 | `3ddf9be5c28fe27dad143a5dc76eea25222ad1dd68934a047064e56ed2fa40c5` |
| `PageFlow/CloudOCRWeb/katex-LICENSE.txt` | 1128 | `4313255416487a4a7602f134a7cdd2b33dd9f7e7b41d3af63dc9f785bca425a0` |
| `PageFlow/CloudOCRWeb/katex.css` | 1459767 | `715b406e44102d56d2826533eef3a000369171f826f51c7ca0487cacef727e6d` |
| `PageFlow/CloudOCRWeb/markdown-it-LICENSE.txt` | 1095 | `89ac00f52256c00cb1f48943f778ed2e873f11f9a0529e0b8242221f40dbc741` |
| `PageFlow/CloudOCRWeb/mdit-plugin-katex-LICENSE.txt` | 1107 | `69b5933c27d81eeb701125acab7c898b158b73441dbf95c2d6b5e98b6fb9a11b` |
| `PageFlow/CloudOCRWeb/preview.js` | 443341 | `70d826a8bedd078b7446cfcbceb24a0e92cef330abf07065e6b717a57ea60dac` |
| `PageFlow/ContentView.swift` | 41425 | `74505ee843a62809bd0c5fbc55bddd584941862415a3ec3a4cf30421b4706a7f` |
| `PageFlow/CropEditorView.swift` | 11145 | `a86f9d26db9e7ab8d47dedcf43a7eb6b439e17d444af5695240947db63599ff7` |
| `PageFlow/DocumentArchive.swift` | 12239 | `ccba63f4b23963686d66a75080994277f9dd34180322b5e721415d20696a6066` |
| `PageFlow/ImageEditProcessing.swift` | 4750 | `205e8329e52d12b7b6708bb47933ba1d2242fb28fb451313683cfae9c3afe953` |
| `PageFlow/ImportProcessing.swift` | 8059 | `214cb532238bea25520f0a014e02c02aca13d975c33e2385359627b11828997f` |
| `PageFlow/Info.plist` | 1654 | `b183642decfe96ede44351ee0e8a165bac3ef4522f317d314c667969175bdfc0` |
| `PageFlow/LayoutTextExporter.swift` | 18899 | `fd0f2e76919e865c9ad6a930c97e111e0e4914f9840ff0389b9612bdaa98d5d5` |
| `PageFlow/LibraryManagementViews.swift` | 11388 | `26d2032301cca9e129fd96a9e47f0eab54b7986132d0b541293d4845022027f1` |
| `PageFlow/LocalOCR.swift` | 1292 | `15f78742b8ec9e720c9758e75827fcbb5f4418be2f271f84264c8fdad16ec2e0` |
| `PageFlow/MiniCPMOCR.swift` | 20372 | `ac7301c6721da0ddeb4eba9cd56d564b3b97494e5b53637d5c30780960537edb` |
| `PageFlow/OCRProcessing.swift` | 44152 | `de61a0831ed508a1f24287625027a5a33a740cac62714fb384888b93622f89c6` |
| `PageFlow/OCRRegionRefinement.swift` | 5005 | `0ea13edde2a0c7a6c910f26cdd8a2e64fdaa0ac5e0bb60307e2fa95f6636b81a` |
| `PageFlow/PPOCRPageRecognition.swift` | 6301 | `da809da3339ef71016f7f02aef925ed9203f34e3bc83f2820e9a1b62c6eccdc8` |
| `PageFlow/PPOCRRecognizer.swift` | 13684 | `5b01a0df58430f6ff6c8327894267aceb61fb4d4ebaf2fac5f112055c3fd2edb` |
| `PageFlow/PPOCRv5/NOTICE.md` | 1029 | `5c9da028815257b69db2e3cf0b04a3ab4b91d047d9eb8e6b484c820a9cdf2748` |
| `PageFlow/PPOCRv5/characters.json` | 129172 | `b6a811efc57fd609fd420abb7ca2b45d428b53cc4e408502fa12823da67df66d` |
| `PageFlow/PPOCRv5/manifest.json` | 1000 | `df3f6f646c1b7c699992e93273695c574c12c71ae7f90ceb37c8876249a83c1b` |
| `PageFlow/PPOCRv5/recognizer-cn.onnx` | 16483937 | `a9033409339817389a6b32cb9020e08ffc9f5d4dfc279d3bb39167d9ad5f61c5` |
| `PageFlow/PPOCRv5/recognizer-en.onnx` | 16483802 | `9908bbf7dd230930e2f16bf11cc98c1fd64ca58b5f003fe7486e47888335e300` |
| `PageFlow/PageFlowApp.swift` | 311 | `aca23d4e2cd80c0f06c786c80e033f29857c62e517414ddb7141c57d807976ea` |
| `PageFlow/PageImageProcessor.swift` | 7996 | `54b1cd2293435f1fb6f33eb1b3e989dc1271d2ca3775c36da656677518d22c22` |
| `PageFlow/PageViews.swift` | 47366 | `a1602026cf5f8b713d84fb33ffed4059a223132f49e51da7fe7a3b7ea9a8a62f` |
| `PageFlow/ScanLibrary.swift` | 101605 | `197e108760cdf8f00fe741bb4e98a320cda629443495b472b74feaea2b4a385d` |
| `PageFlowTests/AutoCaptureGateTests.swift` | 33754 | `bd9e6aefad3852593b41b6a48218098aa826139a9c3bfe579a62ffac82874870` |
| `PageFlowTests/CropQualityTests.swift` | 4617 | `3937a7200261dc83fe56b594f3029032c3ca7bfd3165022d1b12af40a5470a64` |
| `PageFlowTests/DocumentArchiveTests.swift` | 12226 | `68d8e3595b6a04ffb5d40c4aa75f8dde5556c0151ca1950d74fec37e540e5430` |
| `PageFlowTests/ImportProcessingTests.swift` | 5896 | `6ff659175ef53d34d692e8763604300dbe7571a66fc512f067e68df029760b6e` |
| `PageFlowTests/LayoutTextExporterTests.swift` | 19181 | `1bdbb507907e7d7d4b8a783f666e16011a07b74e0bc435c12f095b5354896216` |
| `PageFlowTests/MiniCPMOCRTests.swift` | 33435 | `e4b0818f544c761857ea2f4819b5df920e50e939d615a2ad8a62da8a329059e6` |
| `PageFlowTests/OCRProcessingTests.swift` | 16473 | `d73a82cd16d0ca59ef5631924397f0d6c80e30f511177b0a4c125dfab248aae7` |
| `PageFlowTests/OCRRegionRefinementTests.swift` | 7185 | `fa5d7b1390ae590394ce5ef0f7d295dd184c859c5411b771c9b4ebd38a9667cd` |
| `PageFlowTests/PPOCRPageRecognitionTests.swift` | 5260 | `f13b5f40774434e153bc824293386a3217fad698fcbb4937e444bb6143069539` |
| `PageFlowTests/PPOCRRecognizerTests.swift` | 17901 | `02ac4815ffb6b8c1b27af9e1d65ed80bc611bfe3af86cdb251b28c5028872cf1` |
| `PageFlowTests/PPOCRSamples/en_sample.png` | 16939 | `b266fc43fb52e9934d5fc35be48517af3acf539044a1c75790df18b0b45a9748` |
| `PageFlowTests/PPOCRSamples/sample_1.png` | 1533 | `f94063837b147ac483ac9c2ab37446a9057c27cfcf0e2bbc5a3fabba6d618e5c` |
| `PageFlowTests/PPOCRSamples/sample_2.png` | 801 | `a928779b3ae4ad3ed0a5135a4f85a4444adfd4c095abed8a3157a5bfe2cd33f2` |
| `PageFlowTests/PPOCRSamples/sample_3.png` | 2087 | `0f3d0f41736d49f9bdb564ee5c2ec68343ca95d361132deb58d2e27458a3d50f` |
| `PageFlowTests/PPOCRSamples/sample_4.png` | 1961 | `bfad561f82134fbf4995e9010192a0a0c1b9d885bcac86804320d54df55caa3f` |
| `PageFlowTests/PPOCRSamples/sample_5.png` | 1193 | `98dd321c59042b2cd5206a229ee0e1580ca76b307bed3c289275014e8bac1f8a` |
| `PageFlowTests/PageImageProcessorTests.swift` | 11142 | `7efe23f141ab27d49355afe0eb9b3f112276c10ccd1f03156b84c69bc3f21408` |
| `PageFlowTests/RecycleBinTests.swift` | 15352 | `6dff8e8b32da221519274d11c88e4560819e67eda759e9ccf02881aee2fb3b55` |
| `scripts/build-unsigned-ipa.sh` | 2069 | `88eb5e4d4c0ef3859ee2e55c9f8cf1c2812fb42ceb61e1cb6c82732b8364fafc` |
| `scripts/generate-icon.ps1` | 2399 | `829e40408d6fab988d2af3c6fea51420d6e1d35c7c2ca7689021a978cc30af9a` |
| `tools/apple_bundle_versions.py` | 5574 | `bd724d64712e0c1f9e029c1ce5d2fef5b73f7ed047adac336a6c6a7ebf93c426` |
| `tools/archive_signing.py` | 3954 | `9c3470fd988a04a786055e1e9b62a2bc79cc932a77a9f2006bb4b9169b77b142` |
| `tools/check_app_store_build.py` | 6332 | `28625d44c982b922674940a4057cc27f24dc0fa7a166915dfb5b7c305f9883a9` |
| `tools/cloud-preview/build.mjs` | 2256 | `b99a52b1120a95d5ac2ce149b5717f9bccb0b970775d8585e96cf342120c7347` |
| `tools/cloud-preview/package-lock.json` | 23976 | `3a020ddb5a899c56e9f61143aee476e43a2d9c441c0d37e2177a937552e0eabc` |
| `tools/cloud-preview/package.json` | 415 | `4c26352d6cb13b85a036ebd41968ff2aa74ccc1c8e6345c160c0c9a8e1cbefd7` |
| `tools/cloud-preview/preview.js` | 3533 | `86ef637cf5f2ed398219e19d3d398f1e57ae913fdac10ecbed248a0a15079173` |
| `tools/cloud-preview/preview.test.mjs` | 5001 | `98fcc33b8cc452163023f2a30c423b265ea14acb9756571b19429a3a077d4626` |
| `tools/convert_ppocr_pir.py` | 12701 | `c621b4a462b4aa395f859dea9e493cd2283119142c5be19e96876a1ceac7a027` |
| `tools/ppocr-conversion-requirements.txt` | 371 | `2756009a2457578359423da753b48f52c137d6489de0256f840c18ac6cf60e92` |
| `tools/tests/test_apple_bundle_versions.py` | 4838 | `41c331cbc18a1d8a038b33fa8ef9298424dabf0016b7a9f0d4faf5b4d8aabb65` |

## 复现范围

可以复现 App 源码、已交付模型推理、本地规则、测试和构建流程。无法仅凭此仓库复现原始训练数据及训练过程、远程服务权重、免费额度、第三方 API 当时响应、已签名 IPA 的完全相同字节，或尚未测量的真机准确率和吞吐。
