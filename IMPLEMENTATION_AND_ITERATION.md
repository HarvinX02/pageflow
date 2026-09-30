# 卷页扫描：实现方法与迭代计划

本文保留迭代历史；当前完整功能与参数以 [中文 README](README.md) / [English README](README.en.md) 为准。项目只做书页与文件扫描，暂不涉及宠物功能。Windows 用于修改代码，GitHub Actions 的 macOS 运行器负责 iOS 编译、测试和 TestFlight 上传。下面旧章节保留当时状态，不应将旧版永久删除等行为理解为当前实现。

## 2026-09-30：OCR 阅读顺序、1 秒间隔、图片输出与回收站

### 问题与处理链路

用户提供的样本是一幅方向旋转的双页书本与阅读顺序错误的 OCR。双页边框兜底曾将全幅照片交给单页识别；文字只按纵坐标排序，还会交错左右页以及倾斜行的碎片。

当前链路：实时稳定/翻页门 → 高清采集 → 至少1秒内禁止下次采集 → 方向归一 → 左右页确认/透视裁剪 → 每叶保存与恢复清单 → 后台 OCR → 倾斜补偿/栏顺序/行聚合/段落 → 页眉页脚过滤 → 多条件判重/保守手部遮挡 → 正常页面或回收站 → 文字/图片预览与导出。实时分析继续进行，成功采集后不会自动暂停。

### 实现方法和选择原因

1. **阅读顺序**：新增 `OCRProcessing.swift`，使用 Apple Vision accurate OCR 探测方向，再依据几何分栏与容差聚合行。保留原始识别文本、行框和置信度，方便对照和重排。无需将书页上传给外部模型。复杂表格与竖排仍需校对。
2. **页眉页脚**：跨页相同边缘短文字结合字号、隔离距离识别；单页不同页脚使用更严格的“小字、极边缘、明显隔开”规则。脚注标记、相邻脚注块、大标题与正文同名词有保护规则。原图和 rawText 不被这些文字规则改写。
3. **间隔**：`AutoCaptureGate` 用 `ProcessInfo.systemUptime` 统一时基，成功照片回调后设置1秒截止时间。自动和手动补扫共同检查；暂停和重启会话保留截止时间。以完成回调计时，防止拍摄本身耗时让“间隔”提前消耗。
4. **防重**：正文长度、三字符片段相似度、有序编辑差异先筛选；正文数字变化直接否决；再联合开头、首段结尾和位置、灰度指纹的至少两项证据。与前6页比较，少字或不确定页保留。已采集疑似重复只移回收站，恢复后免于再次自动移走。
5. **图片输出**：`PageImageProcessor` 完成校正与裁边。`PageImageExporter` 将图片复制导出，或按1242像素宽、最大14000像素高分段拼接，ImageIO按需解码以控制内存。图片PDF保存版式，纯文字PDF仍用CoreText排版。所有图片/PDF先预览再分享；图片不依赖OCR成功。
6. **可恢复删除**：`RecycledScanItem` 保存页面及原任务、顺序、删除原因与时间。索引提交串行且原子，失败回滚删除/恢复事务；采集清单覆盖照片与索引间的中断，双页部分写入失败不清理已写入的一页。永久清理与导出串行，避免正在导出的来源文件被移除。回收站不自动过期。

### 旧数据与用户操作

旧索引无需手工迁移，原文字不会在启动时被覆盖。想应用新排版规则，在“页面”菜单执行“重新整理本任务文字”；批量操作保留手动校对页。单页重新识别在确认后可覆盖人工编辑。旧版已经永久删除的页、旧图被裁掉的内容无法恢复。

回收站入口位于任务页和页面菜单。可查看原图/文字和移入原因，分批恢复顺序不变。这里的“遮挡”仅指有足够Vision手部关键点与正文交叠证据，不承诺识别所有遮挡；从未触发拍照的视频帧不逐帧保存。图片导出保留原稿水印，文字水印字样过滤继续作用于文字PDF/TXT。

### 验证与下一轮迭代

新增/更新测试覆盖1秒边界、暂停不绕过间隔、连续翻页、左右列/同一行碎片排序、独有页脚/脚注保护、金额不同不误判、旋转合成页实际Vision识别、奇数宽拆分、旧索引解码、恢复重启顺序、原任务重建、明确永久删除、写入失败回滚、恢复清单和分段图片导出。用户照片不进入公开仓库。

本地Windows完成静态差异与工程引用检查，Xcode测试、签名和上传由 [GitHub Actions](https://github.com/HarvinX02/pageflow-ios/actions/workflows/ios-testflight.yml) 执行，具体通过状态以运行记录为准。构建保留测试日志/xcresult，失败时按实际错误修复后重新验证。

真机验收建议：同一本书横竖方向各翻10页，检查左右叶顺序、首段/尾段、页脚、1秒间隔、重扫进入回收站、恢复后保持内容、文字与图片三种输出。下一轮基于实际错例调整阈值并加入匿名合成回归样本；如需手工四角裁剪、书脊曲面展开、表格结构或通用物体遮挡检测，作为独立功能开发，不能把本轮启发式当作这些能力已完成。

English summary: This iteration normalizes text direction before spread splitting, reconstructs reading order and paragraphs, filters marginal labels with footnote safeguards, enforces a one-second post-capture interval without pausing, combines full-text/layout/image evidence for duplicate review, adds bounded image exports, and replaces deletion with a recoverable bin. See [README.en.md](README.en.md) for equivalent implementation details and limits.

## 历史记录：1. 用户流程与当时状态

打开 App 后，后置摄像头持续显示书页。选择「双页」或「单页」，点「开始扫描」进入连续采集；「暂停扫描」保留取景但停止自动拍摄。书页稳定时 App 自动采集，翻页并检测到不同内容后继续采集。边界不清或漏页时可在扫描中点「补扫」。扫描页保存在手机本地，可查看、排序、批量删除；后台 OCR 后可查看和校对文字。点「完成」并选 A4/A5 后先预览纯文字 PDF，再决定是否导出；TXT 仍可直接导出。

本轮已针对四个问题做了以下修改：

| 问题 | 当前处理 | 仍需验证或改进 |
| --- | --- | --- |
| 首张扫描等待久 | 缩短稳定判定时间，减少单帧漏检和轻微抖动造成的重等，页面边框失效时尝试文字区域兜底 | 真实耗时还包括对焦、视觉分析、拍照和保存；必须在 iPhone 上测量 |
| OCR 严格照原图位置排字 | 根据阅读顺序、行距、缩进和短行合并自然段 | 复杂双栏、表格、图注、页脚及跨页续段可能出错 |
| PDF 是扫描截图 | 生成可预览的纯文字 PDF（A4/A5）和 TXT；PDF 文字可选择、复制 | 导出前须等 OCR 完成并检查错字、段落 |
| 水印进入识别文字 | 可输入固定水印字样，批量从当前任务 OCR 文字中剔除，后续 OCR 继续过滤 | 尚不能自动发现任意水印；若 OCR 把水印识别成别的字，须手动校对 |

## 2. 技术实现

```text
后置摄像头实时取景
  -> 限频分析视频帧 -> 找页框/判断稳定与翻页
  -> 自动触发高清照片 -> 透视校正/确认双页后拆分
  -> 本地保存原图和缩略图 -> 后台 OCR -> 按段落整理
  -> 可选水印文字过滤/人工校对 -> 纯文字 PDF 或 TXT
```

### 摄像头与自动采集

- [CameraScanner.swift](PageFlow/CameraScanner.swift) 用 AVFoundation 的 `AVCaptureVideoDataOutput` 分析实时画面，用 `AVCapturePhotoOutput` 拍高清图。取景、分析、照片处理分队列执行；连续自动对焦和曝光。分析至多每 0.10 秒取一帧，避免逐帧运算堵住预览。
- Vision 的 `VNDetectRectanglesRequest` 优先找页面四角。连续找不到页框时，间隔至少 0.9 秒用快速文字识别判断画面中是否有足够的文字区域，短时间启用全帧兜底。这是找页辅助，不等于这一步已完成最终 OCR。
- [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) 同时比较页框位置、页面内灰度指纹和连续帧。页面稳定至少 3 个分析帧，首张稳定判定下限约 0.28 秒，后续页面约 0.36 秒；采过的同一页不会因轻微曝光变化立即重拍，检测到翻页和新内容后再拍。上述数字只是判定下限，并非从翻页到保存完成的保证时间。
- 保存任务有背压：待保存页增多时暂停继续自动采集，避免拍摄速度超过存储处理能力。用户暂停时保留取景；手动补扫只在扫描进行中可用。

### 图像处理与双页

高清照片上重新检测四角，使用 Core Image 的 `CIPerspectiveCorrection` 透视校正；找不到可靠边框时保留完整照片，避免直接丢页。双页模式只在检测到相邻两页或足够宽的整幅书页时确认双页，再按较暗的书脊位置拆分；找不到明显书脊则以中线拆分。只检测到一张竖页时不强行拆成两半。曲面书脊、眩光和遮挡仍可能影响结果。

### 本地存储、OCR 和段落

- [ScanLibrary.swift](PageFlow/ScanLibrary.swift) 在 iPhone 的 Application Support 目录保存 JPEG 页面、缩略图，以及 `library.json` 中的任务、顺序和识别文字。保存任务串行执行，索引原子写入；损坏的索引尝试备份。页面列表可多选、全选并确认批量删除，所选图片在索引保存后清理。资料默认留在本机，导出时才通过 iOS 分享面板交给用户选择的目标。
- 最终 OCR 使用 Vision `VNRecognizeTextRequest` 的准确模式，优先支持简体中文和英语，在后台逐页识别。旧扫描页可在文字视图中「重新识别」，也可手动校对。
- `OCRParagraphFormatter` 先按纵向阅读顺序排列识别行，再通过缩进、行距、上一行末尾是否较短推断段界。中文跨行直接连接，英文词之间补空格，段落间使用空行。当前规则主要适合单栏正文，没有复杂版面理解或跨页续段判断。

### 水印和文字导出

在扫描页面列表右上角的文字操作菜单中输入水印**字样**后，App 会对当前任务已识别的文字做不区分大小写的字面替换；后续新页 OCR 也使用同一字样过滤。扫描图片本身不会被修复或擦除，停止过滤也不会自动还原已经从文字中删掉的字。若误删正文，先停止水印过滤，再对原图重新识别，或逐页校对文字。

当前界面只提供纯文字 PDF（A4/A5）和 TXT。点「完成」后会等待当前扫描页保存和 OCR，生成 PDFKit 预览；预览页的「导出 PDF」才打开 iOS 分享面板，关闭预览不会导出，返回取景时保持暂停。PDF 由 CoreText 分页、`UIGraphicsPDFRenderer` 绘制真实文字，不嵌入扫描图片，因此图片上的图形水印不会随原图进入 PDF。**但 OCR 若把水印当成正文，未被过滤的字仍会进入导出文件；导出前应检查文字页。**内部保留原图 PDF 的渲染代码，当前导出菜单不提供该选项。

## 3. 下一轮如何迭代

按一次只改一个主要问题的方式循环，避免无法判断哪项改动影响了漏扫或重扫：

1. **采集样本**：在真实 iPhone 上用薄书、厚书、单页文件、不同桌面与光线各录一组翻页过程。记录设备型号、iOS 版本、页面数量、是否双页、漏页/重页、模糊页、带水印样本。样本包含真实文字时，先取得使用许可，并避免把私人文件上传到公开仓库。
2. **建立基线**：记录从页面稳定到拍摄完成的延迟（中位数和较慢的 95% 情况）、漏扫率、重扫率、双页拆分错误率、OCR 错字率和段落错误数。现在没有可信的真机基线，不把代码里的 0.28/0.36 秒当作实测速度。
3. **定位与修改**：慢扫描先区分相机对焦、Vision 找框、稳定门槛、照片处理和写盘；漏扫检查页边检测及翻页指纹；段落错误按单栏/双栏/标题/页脚分类；水印样本区分固定文字、变化文字和纯图形水印。修改对应算法和 UI，并保留人工补扫、校对路径。
4. **回归验证**：先跑状态机、段落和 PDF 自动化测试，再在同一组样本与多部 iPhone 上重复扫描，比较基线。任何提速都要同时检查漏页、重页、模糊页是否增加。
5. **灰度发布**：提交到 GitHub，手动运行 TestFlight 工作流；通过模拟器测试、签名和上传后，在 TestFlight 安装新构建真机复测。记录构建号、改动、测试结果及仍存在的问题，再决定下一轮参数或方案。

建议的优先顺序：

| 优先级 | 工作 | 完成判据 |
| --- | --- | --- |
| 1 | 真机扫描速度与漏/重扫测量，优化慢点 | 相同样本可复现测量结果，速度改善且漏/重扫不恶化 |
| 2 | OCR 版面分类与段落校对 | 单栏正文稳定成段；双栏、表格等异常能被发现并修改 |
| 3 | 多种水印样本处理 | 已识别文字和导出 PDF 均不含样本水印；误删正文可发现、可恢复 |
| 4 | 更多设备、光照和大任务压力测试 | 多机型翻页、后台切换、长任务保存与导出结果可核对 |

第 3 项的改进方向是先保留原始 OCR 结果，按位置、重复频次和用户确认的水印模板标记候选文字，再生成可编辑的清理后文本；每次过滤都应能撤销。对纯图形水印，纯文字 PDF 天然不包含原始图像，但仍要验证它是否干扰 OCR。以上是**计划**，当前版本尚未实现自动识别、自动擦除任意水印。

## 4. Windows 上的开发与发布

仓库为 [HarvinX02/pageflow-ios](https://github.com/HarvinX02/pageflow-ios)，最低运行系统为 iOS 17。主要文件为 [CameraScanner.swift](PageFlow/CameraScanner.swift)、[AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift)、[ScanLibrary.swift](PageFlow/ScanLibrary.swift)、[ContentView.swift](PageFlow/ContentView.swift) 和 [PageViews.swift](PageFlow/PageViews.swift)；自动化测试在 [AutoCaptureGateTests.swift](PageFlowTests/AutoCaptureGateTests.swift)。

Windows 可以编辑、提交和推送 Swift 代码，但不能本地运行 Xcode/iOS 模拟器。每轮改动建议：检查 Git 差异，提交并推送；在 GitHub 的 [Actions 页面](https://github.com/HarvinX02/pageflow-ios/actions) 手动运行 **Publish PageFlow to TestFlight**；查看模拟器测试、归档和上传步骤的结果；待 App Store Connect 处理完构建后在 TestFlight 真机安装。推送代码本身不会自动触发当前发布工作流。

TestFlight 工作流见 [ios-testflight.yml](.github/workflows/ios-testflight.yml)：`macos-26` 运行器先执行 `xcodebuild test`，再自动签名、导出 IPA 并上传。仓库 Actions Secrets 需要 `APPLE_TEAM_ID`、`APP_STORE_CONNECT_API_KEY_ID`、`APP_STORE_CONNECT_ISSUER_ID`、`APP_STORE_CONNECT_API_KEY_P8`。这里只记录名称，不应把密码、证书或 `.p8` 私钥写入代码、Issue 或文档。无签名 IPA 的备用流程见 [ios-unsigned.yml](.github/workflows/ios-unsigned.yml)，安装步骤另见 [README](README.md)。

现有自动化测试覆盖自动采集状态、轻微抖动/曝光变化、手动补扫防重复、段落合并、跨页纯文字 PDF、批量删除持久化和旧任务数据兼容。摄像头方向、真实翻页速度、页框与书脊判断、PDF 预览交互以及复杂水印效果仍需 TestFlight 真机验证；GitHub Actions 通过只能证明对应模拟器测试和构建、上传流程成功。
