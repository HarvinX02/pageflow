# 卷页扫描 / PageFlow

一款面向书页和文件的 iPhone 连续扫描客户端。打开应用后，后置摄像头持续取景；用户选择单页或双页模式并点击“开始扫描”，应用会在页面稳定时自动采集高清图像。翻到下一页后，只要识别出新的页面内容，就会继续扫描，不需要每一页都按快门。

An iPhone client for continuous book-page and document scanning. The rear camera remains live after launch. Select single-page or two-page-spread mode, tap **Start scanning**, and PageFlow captures a high-quality image when a page is stable. After the page turns, it resumes automatically when it detects new page content; a shutter tap is not required for every page.

> 当前状态 / Status: iOS 17+，SwiftUI 原生实现，无第三方 iOS 依赖，支持手机竖屏和横屏扫描。最新构建通过模拟器测试、签名、IPA 导出和 TestFlight 上传；连续翻页效果、书脊裁切和复杂排版仍必须在真实 iPhone 上验证。
>
> iOS 17+ native SwiftUI implementation with no third-party iOS dependency, supporting both portrait and landscape scanning. The latest build passed simulator tests, signing, IPA export, and TestFlight upload. Continuous page turns, book-gutter splitting, and complex layouts still require verification on a physical iPhone.

---

## 目录 / Contents

1. [用户工作流 / User workflow](#用户工作流--user-workflow)
2. [功能与实现 / Features and implementation](#功能与实现--features-and-implementation)
3. [系统架构与数据流 / Architecture and data flow](#系统架构与数据流--architecture-and-data-flow)
4. [已知边界 / Current limits](#已知边界--current-limits)
5. [验证与测试 / Verification and tests](#验证与测试--verification-and-tests)
6. [每次迭代的维护规则 / Iteration maintenance rule](#每次迭代的维护规则--iteration-maintenance-rule)
7. [Windows、GitHub 与 TestFlight / Windows, GitHub, and TestFlight](#windowsgithub-与-testflight--windows-github-and-testflight)

## 用户工作流 / User workflow

1. 打开 App，允许摄像头权限；选择“单页”或“双页”。
2. 点击“开始扫描”。摄像头继续显示实时画面，自动采集会在页面稳定时启动。
3. 保持书页完整入镜。完成一页后状态会显示“已扫描，翻页继续”；翻页后应用会检测新内容并继续采集，**不会自动暂停**。
4. 需要停止自动采集时点击“暂停扫描”。暂停不关闭预览，方便重新定位书页；再次点击“开始扫描”才恢复自动采集。
5. 边缘不清、页框识别失败或漏页时，使用“补扫”手动加入一页。
6. 打开“页面”查看缩略图、排序、查看 OCR 文字、校对文字，或进入选择模式批量删除。
7. 点击“完成”，选择 A4 或 A5。App 等待当前保存和 OCR 队列清空后生成**纯文字 PDF 预览**；确认内容后，再在预览页点击“导出 PDF”。也可以直接导出 TXT。

1. Open the app, grant camera access, and choose **Single page** or **Two-page spread**.
2. Tap **Start scanning**. The camera stays live and automatic capture begins when a page is stable.
3. Keep the complete page inside the frame. After one page is captured, the status says “Scanned, turn page to continue.” PageFlow detects new content after a turn and keeps scanning; it **does not pause itself**.
4. Tap **Pause scanning** only when you want to stop automatic capture. The preview stays visible for repositioning. Tap **Start scanning** again to resume.
5. Use **Manual capture** when an edge is unclear, page detection fails, or a page was missed.
6. Open **Pages** to inspect thumbnails, reorder pages, review or edit OCR text, and select several pages for batch deletion.
7. Tap **Finish**, choose A4 or A5, and wait for saving and OCR to complete. The app creates a **text-only PDF preview**. Export only after reviewing it; TXT can also be exported directly.

## 功能与实现 / Features and implementation

### 1. 实时相机与连续自动扫描 / Live camera and continuous auto scanning

| 项目 / Item | 实现 / Implementation | 原理与目的 / Principle and purpose |
| --- | --- | --- |
| 后置摄像头 / Rear camera | `AVCaptureSession` 同时配置 `AVCaptureVideoDataOutput` 和 `AVCapturePhotoOutput`。视频帧用于快速判断，照片输出用于最终高清采集。/ One `AVCaptureSession` configures both `AVCaptureVideoDataOutput` and `AVCapturePhotoOutput`. Video frames are used for fast decisions; photo output provides the final high-quality capture. | 预览分析不必保存每一帧，最终图像也不受低分辨率分析帧限制。/ Analysis does not save every preview frame, while final images are not limited by preview-frame resolution. |
| 并发队列 / Work queues | 相机配置、画面分析、照片处理分别在独立队列执行，主线程只更新界面状态。/ Camera configuration, frame analysis, and photo processing run on separate queues; the main thread updates UI state only. | 避免 Vision 或图像处理卡住取景和按钮响应。/ Keeps Vision and image processing from blocking preview or controls. |
| 分析限频 / Analysis throttling | 最多每 `0.10` 秒分析一帧；`alwaysDiscardsLateVideoFrames` 丢弃积压帧。/ At most one frame is analyzed every `0.10` seconds, and `alwaysDiscardsLateVideoFrames` drops backlog. | 让算法处理最新画面，避免快速翻页时排队分析旧画面。/ Processes the newest scene instead of queueing stale frames during fast page turns. |
| 对焦与曝光 / Focus and exposure | 使用连续自动对焦、连续自动曝光，照片质量优先级为 balanced。/ Uses continuous autofocus, continuous autoexposure, and balanced photo quality. | 文本更容易清晰，同时避免最高质量模式造成不必要等待。/ Improves text clarity without the unnecessary delay of maximum quality. |
| 设备方向 / Device orientation | 应用支持竖屏和左右横屏。手机方向变化会同步更新预览、Vision 分析、绿框坐标和高清照片的旋转角度；横屏时隐藏下方状态栏、缩略图和操作区。/ The app supports portrait and both landscape orientations. A device rotation updates preview, Vision analysis, outline coordinates, and high-resolution photo rotation together; landscape hides the lower status, thumbnail, and control areas. | 双页摊开的宽度可在横屏中完整进入取景。必要操作移到顶部工具栏：开始/暂停和方式切换直接显示，补扫与完成位于更多菜单。/ A wide spread can fit in landscape preview. Essential actions move to the top toolbar: Start/Pause and mode selection remain visible, while Manual capture and Finish are in the More menu. |

核心代码在 [CameraScanner.swift](PageFlow/CameraScanner.swift)。`CameraScanner` 是 SwiftUI 可观察对象，负责把相机管线状态转换为界面上的“准备扫描 / 保持稳定 / 已扫描，翻页继续 / 扫描已暂停”等信息。`ContentView` 只在用户进入扫描、离开页面、打开导出预览或 App 退到后台时启动或停止相机。

The core code is in [CameraScanner.swift](PageFlow/CameraScanner.swift). `CameraScanner` is the observable bridge from the camera pipeline to SwiftUI status such as “Ready,” “Hold still,” “Scanned, turn page to continue,” and “Paused.” `ContentView` starts or stops the camera only when the user enters scanning, leaves the screen, opens export preview, or the app moves to the background.

### 2. 页面检测、稳定判定与翻页识别 / Page detection, stability, and turn detection

自动扫描不是“看到绿框就立即拍照”。它依次判断页面是否存在、是否稳定、是否已经采过同一页，以及是否出现新页面。这样可以减少抖动、对焦变化或轻微曝光变化造成的重扫。

Automatic capture does not take a photo as soon as an outline appears. It checks whether a page exists, whether it is stable, whether the same page was already captured, and whether a new page has arrived. This reduces duplicate captures caused by motion, refocus, or small exposure changes.

```text
实时视频帧 / live frame
  -> Vision 找四角 / detect page corners
  -> 页面灰度指纹 / build page fingerprint
  -> AutoCaptureGate 判断稳定 / stability decision
  -> 请求高清照片 / request high-resolution photo
  -> 照片透视校正和双页拆分 / correct and split photo
  -> 保存 + OCR / persist + OCR
  -> 等待不同页面，再继续 / wait for a different page, then continue
```

- **页框检测 / Page outline detection**：`VNDetectRectanglesRequest` 寻找页面四角。单页模式最多保留一个候选，双页模式允许多个候选并选择合理组合。/ `VNDetectRectanglesRequest` finds four page corners. Single-page mode keeps at most one candidate; spread mode can evaluate multiple candidates and select a plausible group.
- **文字兜底 / Text fallback**：连续两次未找到稳定页框时，应用以较低频率运行快速 `VNRecognizeTextRequest`。如果画面里有足够大的文字区域，就短时把全画面作为候选页。/ After two consecutive missing rectangle detections, the app runs a fast `VNRecognizeTextRequest` at a lower rate. Enough large text regions temporarily allow the full frame to act as a page candidate.
- **稳定门 / Stability gate**：`AutoCaptureGate` 同时比较连续帧的页框位置和低分辨率灰度指纹。首张至少持续约 `0.28` 秒，后续新页至少持续约 `0.36` 秒才请求照片。/ `AutoCaptureGate` compares both page-corner positions and a downsampled grayscale fingerprint across frames. The first page needs roughly `0.28` seconds of stability; a later new page needs roughly `0.36` seconds before a photo request.
- **翻页继续 / Continue after page turns**：完成一次采集后，状态机保存该页指纹并进入 `waitingForTurn`。相同内容不会再次拍摄；识别到不同内容时重新开始稳定计时，稳定后自动采集下一页。/ After a capture, the state machine stores that page fingerprint and enters `waitingForTurn`. Matching content is not captured again. Different content starts a fresh stability window and triggers the next automatic capture when stable.
- **开始和暂停的含义 / Meaning of Start and Pause**：开始按钮启用自动采集，暂停按钮只关闭自动采集，**不在每次成功扫描后自动触发**。/ Start enables automatic capture. Pause disables automatic capture only; it is **not triggered after each successful scan**.
- **横竖屏切换 / Portrait and landscape switching**：方向变化会要求当前画面重新完成一次稳定判定，但保留已扫描页的指纹，防止旋转手机时把同一页重复扫描。双页扫描建议使用横屏，使整个摊开书页进入取景框。/ A rotation requires a fresh stability decision for the current view while retaining the captured-page fingerprint, preventing a device rotation from duplicating the same page. Use landscape for a two-page spread so the complete spread fits in the frame.
- **存储背压 / Storage backpressure**：待保存页面达到阈值时，自动扫描暂缓请求新照片，避免照片数量超过写盘与 OCR 的处理能力。完成保存后继续。/ When pending saves reach a threshold, automatic capture temporarily holds new photo requests so storage and OCR are not overwhelmed. It resumes after the backlog clears.

这些参数是算法判定下限，不等于用户看到的完整扫描耗时。完整耗时还包括相机对焦、拍照、透视处理、磁盘写入和 OCR。真机迭代时应以实测延迟、漏扫率和重扫率共同判断，不能仅通过缩短阈值追求速度。

These parameters are decision thresholds, not a promise for end-to-end scan time. Total time also includes focusing, photo capture, perspective processing, disk writes, and OCR. Physical-device iterations must evaluate measured latency together with missed-page and duplicate-page rates; reducing thresholds alone is not a valid speed improvement.

### 3. 单页、双页与透视校正 / Single page, spreads, and perspective correction

- **单页 / Single page**：在高清照片上重新找四角，并通过 Core Image 的 `CIPerspectiveCorrection` 将斜拍的梯形页面拉正。若四角不可信，保留完整图像，避免把有效内容裁掉。/ Four corners are detected again on the high-resolution photo and Core Image `CIPerspectiveCorrection` flattens a trapezoidal page. If corners are unreliable, the full image is kept to avoid discarding content.
- **双页 / Two-page spread**：仅在照片中确认相邻两页或确认足够宽的书页时才拆分。优先根据较暗的书脊位置切分；没有可靠书脊时退回中线。只检测到一张竖页时保留完整页面，不会强制切成两半。/ A spread is split only after adjacent pages or a sufficiently wide book page are confirmed. The darker gutter is preferred as the split location; the midpoint is used only when no reliable gutter exists. A single portrait page remains whole and is not forcibly halved.

这部分仍受物理书本限制：弯曲书脊、手指、阴影、反光、页面没入镜都会损害四角和书脊判断。固定俯拍支架、均匀照明、页面完整入镜会显著提高稳定性。/ This stage still has physical limits: curved gutters, fingers, shadows, glare, and cropped edges reduce corner and gutter accuracy. An overhead stand, even light, and a complete page inside the frame improve stability substantially.

### 4. 本地保存与扫描任务 / Local persistence and scan jobs

`ScanLibrary` 管理扫描任务。原始页面 JPEG、缩略图和 `library.json` 索引保存在 iPhone 的 Application Support 目录。所有保存任务串行执行，索引以原子写入方式更新；索引损坏时会尝试保留备份。

`ScanLibrary` manages scan jobs. Original JPEG pages, thumbnails, and the `library.json` index live in the iPhone Application Support directory. Save operations run serially and the index is updated atomically; a damaged index is handled with a backup attempt.

- 扫描内容默认仅保留在设备本地。/ Scan content remains on-device by default.
- 只有用户导出时，iOS 分享面板才把选择的 TXT 或 PDF 交给用户指定的应用。/ Only export opens the iOS share sheet, which hands the selected TXT or PDF to an app chosen by the user.
- 采集完成后先写入页面和缩略图，再更新任务索引，降低索引指向不存在图片的风险。/ A page and thumbnail are written before the job index is updated, reducing the risk that the index references a missing image.

实现见 [ScanLibrary.swift](PageFlow/ScanLibrary.swift)。/ See [ScanLibrary.swift](PageFlow/ScanLibrary.swift).

### 5. OCR、阅读顺序与段落 / OCR, reading order, and paragraphs

| 过程 / Stage | 实现 / Implementation | 原理 / Principle |
| --- | --- | --- |
| 最终文字识别 / Final recognition | Vision `VNRecognizeTextRequest` 使用 accurate 模式，优先简体中文和英语。/ Vision `VNRecognizeTextRequest` uses accurate mode with Simplified Chinese and English preferred. | 最终 OCR 独立于实时检测；实时检测追求速度，保存后的 OCR 追求文字质量。/ Final OCR is separate from live detection: live detection favors speed, stored-page OCR favors text quality. |
| 后台处理 / Background work | 每一页在后台依次识别，界面显示“识别中”；旧页可以重新识别。/ Each page is recognized in the background, with an “Recognizing” status; an old page can be recognized again. | 扫描不会被 OCR 同步阻塞。/ Scanning is not synchronously blocked by OCR. |
| 文字校对 / Text correction | 页面详情的“文字”标签支持查看、选择、编辑和保存识别结果。/ The Text tab in page detail supports review, selection, editing, and saving corrected text. | OCR 不能保证没有错字，因此用户可修正最终可导出的文本。/ OCR cannot guarantee zero errors, so the user can correct the exportable text. |
| 段落重建 / Paragraph rebuilding | `OCRParagraphFormatter` 按纵向阅读顺序排序行，并用行距、缩进、短行判断段落；中文直接拼接，英文单词间补空格。/ `OCRParagraphFormatter` orders lines vertically and infers paragraph breaks from gaps, indentation, and short lines; Chinese joins directly and English inserts word spaces. | OCR 的原始坐标布局不适合文字 PDF，需要转换成自然阅读段落。/ OCR coordinate layout is unsuitable for a text PDF and needs conversion to naturally readable paragraphs. |

这套规则主要针对单栏连续正文。复杂双栏、表格、脚注、图片文字、数学公式、诗歌和跨页续段不属于完整的版面理解，可能需要在“文字”页人工校对。/ These rules primarily target continuous single-column body text. Complex columns, tables, footnotes, image text, formulas, poetry, and paragraphs continued across pages are not a full layout-understanding system and may need manual correction in the Text view.

### 6. 水印文字处理 / Watermark-text handling

用户可在页面列表的文字操作中输入一个水印字样。应用会在当前任务已识别文字和随后新页的 OCR 结果中，按不区分大小写的字面匹配删除该字样。纯文字 PDF 不嵌入扫描图像，因此原图中的图形水印本身不会作为图片出现在 PDF 中。

The user can enter a watermark phrase from the text actions in the page list. The app removes case-insensitive literal matches from existing OCR text in the current job and from OCR results of later pages. Text-only PDFs do not embed scan images, so a graphical watermark from the original image is not included as an image in the PDF.

当前能力有明确边界：它不是通用的“自动去水印”图像算法。若 OCR 将水印识别成不同字形，或水印与正文相同，应用不能可靠地区分；过滤后也不会自动恢复已删除的文字。导出前必须查看“文字”页和 PDF 预览。若误删正文，停止过滤后对原图重新识别或手工校对。

The current feature has a clear boundary: it is not a general automatic image-watermark removal algorithm. If OCR reads the watermark as different characters, or the watermark matches real body text, the app cannot reliably tell them apart. Removed text is not automatically restored. Review the Text page and PDF preview before export. If body text was removed, stop filtering and re-run OCR from the source image, or correct the text manually.

### 7. 批量删除与页面管理 / Batch deletion and page management

“扫描任务”列表顶部提供当前任务的垃圾桶按钮；也可长按或左滑任意任务后删除。删除前必须确认，操作会一并移除该任务的扫描页、缩略图和识别文字；删除最后一个任务时会自动新建一个空任务，让相机可以继续扫描。页面列表另提供选择模式、全选、批量删除确认和单页删除。删除前会验证所有选中的 ID 都仍属于当前任务，避免过期界面状态只删除一部分页面。删除时先更新内存与持久化索引，再清理对应的原图和缩略图；删除不可撤销。

The Scan Jobs list has a toolbar trash button for the current job, and any job can also be deleted by long press or swipe. Confirmation is required. Deleting a job removes its scan pages, thumbnails, and recognized text; deleting the last job automatically creates an empty job so the camera can keep scanning. The page list also provides selection mode, Select All, deletion confirmation, and single-page deletion. Before deletion, all selected IDs are verified to still belong to the active job, avoiding a stale UI state that deletes only part of the intended selection. Deletion updates memory and the persisted index, then removes matching originals and thumbnails. Deletion cannot be undone.

实现见 [PageViews.swift](PageFlow/PageViews.swift) 和 [ScanLibrary.swift](PageFlow/ScanLibrary.swift)。/ See [PageViews.swift](PageFlow/PageViews.swift) and [ScanLibrary.swift](PageFlow/ScanLibrary.swift).

### 8. PDF 预览、纯文字 PDF 与 TXT / PDF preview, text-only PDF, and TXT

- 点击“完成”会先停止自动扫描，并等待待保存页和待 OCR 页处理完成。/ **Finish** first stops automatic scanning and waits for pending saves and OCR to complete.
- 用户选择 A4 或 A5 后，`PDFExporter` 使用 `UIGraphicsPDFRenderer` 和 CoreText 将段落分页绘制成真正的文字 PDF。/ After A4 or A5 is selected, `PDFExporter` uses `UIGraphicsPDFRenderer` and CoreText to paginate paragraphs into a real text PDF.
- PDFKit 在 App 内展示生成的文件。关闭预览不会导出；只有点击“导出 PDF”才打开系统分享面板。/ PDFKit displays the generated file in-app. Closing preview does not export; only **Export PDF** opens the system share sheet.
- 文本是可选择和复制的，PDF 中没有扫描截图。/ Text is selectable and copyable, and the PDF contains no scan-image screenshots.
- TXT 导出复用已整理的 OCR 文字。/ TXT export reuses the formatted OCR text.

这满足“先预览，再决定是否导出”的流程，但不保证 OCR 本身绝对正确。预览是导出前的最后检查点。/ This implements “preview before deciding to export,” but does not guarantee perfect OCR. Preview is the final checkpoint before export.

## 系统架构与数据流 / Architecture and data flow

```text
SwiftUI ContentView
  |-- CameraScanner / CameraCapturePipeline
  |     |-- AVFoundation: live video + high-resolution photo
  |     |-- Vision: rectangle detection + live text fallback
  |     |-- AutoCaptureGate: stability + page-change state machine
  |     `-- Core Image: perspective correction + spread splitting
  |
  `-- ScanLibrary
        |-- local JPEG, thumbnails, and JSON job index
        |-- Vision accurate OCR + paragraph formatter
        |-- watermark phrase filter + manual correction
        `-- CoreText / UIGraphicsPDFRenderer -> PDFKit preview -> Share sheet
```

| 文件 / File | 职责 / Responsibility |
| --- | --- |
| [ContentView.swift](PageFlow/ContentView.swift) | 扫描主界面、开始/暂停、完成操作、PDF 准备和预览呈现。/ Main scan screen, Start/Pause, Finish actions, PDF preparation, and preview presentation. |
| [CameraScanner.swift](PageFlow/CameraScanner.swift) | 相机配置、实时分析、拍照、透视校正和双页切分。/ Camera setup, live analysis, photo capture, perspective correction, and spread splitting. |
| [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) | 连续扫描状态机：稳定、拍摄、等待翻页、防重扫。/ Continuous-scan state machine: stability, capture, waiting for a turn, duplicate prevention. |
| [ScanLibrary.swift](PageFlow/ScanLibrary.swift) | 本地任务、页面保存、OCR、文字格式化、水印文字过滤、PDF/TXT 导出。/ Local jobs, page persistence, OCR, text formatting, watermark-text filtering, and PDF/TXT export. |
| [PageViews.swift](PageFlow/PageViews.swift) | 扫描任务、页面详情、批量删除、文字查看与校对。/ Scan jobs, page detail, batch deletion, text review, and correction. |
| [AutoCaptureGateTests.swift](PageFlowTests/AutoCaptureGateTests.swift) | 自动扫描、段落、PDF、兼容性和批量删除的测试。/ Tests for auto capture, paragraphs, PDFs, compatibility, and batch deletion. |

## 已知边界 / Current limits

| 场景 / Scenario | 当前行为 / Current behavior | 建议 / Recommendation |
| --- | --- | --- |
| 页面边缘不明显 / Weak page edges | 使用文字区域兜底，仍可能不触发。/ Uses a text fallback but can still miss detection. | 使用“补扫”，改善光线和背景对比。/ Use Manual capture; improve light and background contrast. |
| 双页竖屏缺边 / Spread clipped in portrait | 竖屏可用于双页，但更窄的取景比例容易使书页未完整入镜。应用会按当前手机方向处理相机与照片。/ Portrait remains available for spreads, but its narrower preview can leave part of a book outside the frame. The app processes camera and photos in the current device orientation. | 双页优先横屏，并确保左右页和外侧边缘都在绿框内。/ Prefer landscape for spreads and keep both pages plus outer edges inside the outline. |
| 快速连续翻页 / Fast turns | 需先检测页面变化再等待稳定窗口。/ A page change must be detected before a fresh stable window. | 翻页后短暂停住书页；以漏页/重页实测调参。/ Hold the page briefly after turning; tune using measured misses and duplicates. |
| 弯曲书脊 / Curved gutter | 透视校正不能完全展平曲面。/ Perspective correction cannot fully flatten a curved surface. | 用支架压平书本，检查书脊附近文字。/ Use a stand or flatten the book; inspect gutter text. |
| 双栏、表格、公式 / Columns, tables, formulas | 段落算法可能合并顺序错误。/ Paragraph rules can combine content in the wrong order. | 在文字页编辑后再导出。/ Edit the text page before export. |
| 任意水印 / Arbitrary watermarks | 仅支持用户输入的文字字面过滤。/ Supports only user-supplied literal text filtering. | 导出前核对 OCR；复杂样本需人工校对。/ Check OCR before export; complex samples need manual correction. |
| App 退到后台 / App backgrounding | 相机停止，尚未完成的照片会按当前扫描会话令牌丢弃。/ Camera stops; an unfinished photo may be discarded by the active scan-session token. | 扫描时保持 App 前台，返回后检查页面列表。/ Keep the app foregrounded while scanning and inspect the page list on return. |

## 验证与测试 / Verification and tests

`PageFlowTests` 覆盖以下可重复的逻辑：

- 首张稳定页面只采集一次，之后等待不同页面。/ A stable first page captures once, then waits for a different page.
- 小幅抖动、短暂检测丢失和轻微曝光变化不会无故重置或重复采集。/ Small jitter, brief detection loss, and slight exposure changes do not unnecessarily reset or duplicate capture.
- 手动补扫不会与自动扫描并发重复。/ Manual capture does not duplicate automatic capture concurrently.
- 暂停后恢复需要新的稳定窗口，且仍保留上一页指纹防重扫。/ Resume requires a fresh stability window while retaining the last page fingerprint for duplicate prevention.
- 竖屏、倒竖屏和两种横屏下的方向映射与 Vision 坐标到相机坐标转换。/ Orientation mapping and Vision-to-camera coordinate conversion for portrait, upside-down portrait, and both landscape orientations.
- 中文和英文段落整理、跨页纯文字 PDF、旧任务数据兼容和批量删除持久化。/ Chinese and English paragraph formatting, multipage text-PDF export, old-job compatibility, and persisted batch deletion.

GitHub Actions 在 macOS runner 上执行 `xcodebuild test`，随后才进行签名、IPA 导出和 TestFlight 上传。该流程可以验证 Swift 编译、模拟器测试和发布配置；它不能替代真实 iPhone 上的摄像头、翻页速度、书脊和实际 OCR 验证。

GitHub Actions runs `xcodebuild test` on a macOS runner before signing, IPA export, and TestFlight upload. This validates Swift compilation, simulator tests, and release configuration. It cannot replace physical-iPhone testing for camera behavior, page-turn speed, gutters, and real OCR quality.

## 每次迭代的维护规则 / Iteration maintenance rule

README 是项目当前功能、原理和验证结果的主记录。每次功能迭代都会在同一提交中更新并推送本文件，至少包含：

1. 改了什么功能，以及面向的用户问题。/ What changed and which user problem it addresses.
2. 涉及的模块、API 或算法，以及为什么采用该实现。/ Modules, APIs, or algorithms involved and why that approach was chosen.
3. 对连续扫描、OCR、导出、数据兼容或隐私的影响。/ Effect on continuous scanning, OCR, export, data compatibility, or privacy.
4. 已运行的自动化测试、GitHub 构建结果，以及仍需真机验证的项目。/ Automated tests run, GitHub build result, and remaining physical-device checks.
5. 新的已知限制或参数调整，避免把计划误写成已完成。/ New known limits or parameter changes, so planned work is never presented as shipped.

建议的迭代闭环 / Recommended iteration loop:

```text
真实 iPhone 采样 / collect physical-device samples
  -> 记录速度、漏页、重页、OCR 和段落问题 / measure latency, misses, duplicates, OCR, paragraphs
  -> 只修改一个主要原因 / change one primary cause
  -> 自动化测试 + GitHub Actions / tests + GitHub Actions
  -> TestFlight 真机复测 / physical TestFlight re-test
  -> 更新本 README 与提交记录 / update this README and commit record
```

建议至少记录：设备型号、iOS 版本、单页/双页、书本厚度、桌面颜色、光线、页数、从页面稳定到拍摄完成的耗时、漏扫页、重扫页和 OCR 样本。没有这些基线数据时，不应只凭感觉调整时间阈值。

At minimum, record device model, iOS version, single/spread mode, book thickness, table color, lighting, page count, time from stable page to capture completion, missed pages, duplicates, and OCR samples. Without this baseline, timing thresholds should not be tuned from intuition alone.

## Windows、GitHub 与 TestFlight / Windows, GitHub, and TestFlight

项目可在 Windows 上编辑、提交和推送，但 Windows 不能本地运行 Xcode 或 iOS 模拟器。因此使用 GitHub Actions 的 macOS runner 执行构建与测试，并使用 App Store Connect API Key 完成 TestFlight 上传。

The project can be edited, committed, and pushed on Windows, but Windows cannot run Xcode or the iOS simulator locally. GitHub Actions macOS runners perform the build and tests, and an App Store Connect API key completes the TestFlight upload.

### 每次发布 / Each release

1. 推送代码和 README。/ Push code and README.
2. 打开 [GitHub Actions](https://github.com/HarvinX02/pageflow-ios/actions)，运行 **Publish PageFlow to TestFlight**。/ Open GitHub Actions and run **Publish PageFlow to TestFlight**.
3. 确认 `Run iOS tests`、签名归档、IPA 导出和 TestFlight 上传全部成功。/ Confirm that `Run iOS tests`, signing/archive, IPA export, and TestFlight upload all succeed.
4. 等待 App Store Connect 处理构建，再在 iPhone 的 TestFlight 安装并进行真机复测。/ Wait for App Store Connect to process the build, then install it through TestFlight and re-test on the iPhone.

工作流在 [.github/workflows/ios-testflight.yml](.github/workflows/ios-testflight.yml)。所需 GitHub Actions Secrets：`APPLE_TEAM_ID`、`APP_STORE_CONNECT_API_KEY_ID`、`APP_STORE_CONNECT_ISSUER_ID` 和 `APP_STORE_CONNECT_API_KEY_P8`。这些值只应保存在 GitHub Secrets 或安全的本地密码管理工具，绝不能提交到仓库、README、Issue 或聊天记录。

The workflow is in [.github/workflows/ios-testflight.yml](.github/workflows/ios-testflight.yml). Required GitHub Actions Secrets are `APPLE_TEAM_ID`, `APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, and `APP_STORE_CONNECT_API_KEY_P8`. Keep these values only in GitHub Secrets or secure local credential storage. Never commit them to the repository, README, Issues, or chat.

### 本地开发 / Local development

```powershell
git status
git add PageFlow README.md IMPLEMENTATION_AND_ITERATION.md
git commit -m "Describe the change"
git push origin main
```

仓库 / Repository: <https://github.com/HarvinX02/pageflow-ios>

## 相关记录 / Supporting record

更早的中文迭代记录仍保留在 [IMPLEMENTATION_AND_ITERATION.md](IMPLEMENTATION_AND_ITERATION.md)。README 是今后每轮迭代必须同步更新的面向 GitHub 的主文档；该记录保留用于追溯此前的决策。

The earlier Chinese iteration record remains at [IMPLEMENTATION_AND_ITERATION.md](IMPLEMENTATION_AND_ITERATION.md). README is the GitHub-facing primary document that must be updated with each future iteration; the earlier record is retained for historical decisions.
