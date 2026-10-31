# MiniCPM 云端增强识别

更新日期：2026-11-01。此文说明 MiniCPM，由 iPhone 直接访问 ModelBest，不需要用户的电脑运行模型。现也可选择无需密钥的 SoMark OXR 免费体验，详见 [OXR 接入与对比](OXR_INTEGRATION_AND_COMPARISON.md)；两套结果独立保存，本文构建37记录为 OXR 接入前的验证基线。

## 使用

1. 扫描界面右上方更多菜单或页面列表菜单选择“增强识别”。
2. 打开设置，选择国内站或国际站，通过“获取 API Key”进入相应 ModelBest 控制台，自行创建密钥并在 App 内保存。两个站点的密钥分别保存，不会互用。
3. 在任务页提交未完成的页面，或进入某一页点击“增强识别”。首次发送需要同意扫描图片离开本机。
4. 页面详情的“增强”标签查看渲染文档、PDF 或 Markdown 源码。原始图片、本地 OCR 文字与手动校对继续保留。
5. 从增强页面的分享菜单查看/分享 PDF，或导出 HTML、Markdown、JSON。整个任务的增强导出要求每页均有结果，避免静默漏页；部分区域失败的结果有明确提示。
6. 可选开启“新页面自动增强”，随后新采集及新导入页会在本地分析后排队。恢复旧任务或重新打开 App 不会把所有已有页面批量上传。

切换站点后会撤销上传授权、关闭自动增强并取消旧队列；需重新同意后才向新站点上传。队列执行及结果写入都复核站点，防止旧站点响应混入。

## 请求与数据

`MiniCPMOCR.swift` 使用 `POST /v1/document-parse`，固定模型 `MiniCPM-OCR-1.0`。输入为已校正的扫描 JPEG 的 Base64；`upright=false` 避免再次旋转已由相机/本地处理摆正的图片，`recognize_seal=true` 保留印章识别。支持站点：

- 国内站：`https://api.modelbest.cn/v1/document-parse`
- 国际站：`https://api.modelbest.ai/v1/document-parse`

保存整页 Markdown、`ocr.image_width/image_height`、旋转角、块顺序/类型/内容/像素框/状态、时间、站点及可用的 token 用量。块框是左上角原点的像素坐标，与 Vision 左下角原点的归一化文字行坐标不同；不会混用，也不会伪造逐行置信度。

单图限制 20 MiB，以免 Base64 请求超过平台 32 MiB 限制；响应限制 12 MiB，并检查文字长度、块数、尺寸和坐标。HTTP 401/403、402、429 分别展示密钥/权限、额度、限流错误。网络失败支持手工重试，不自动反复提交可能已被云端处理的请求。

## 并发和数据保护

`ScanLibrary` 的独立串行云端队列最多接受 100 个待处理页，既有本地 OCR 队列与相机状态门保持独立。每个请求绑定页面 UUID、图片文件名和请求 token；删除、重扫和图像调整后取消旧页请求，迟到结果不能写入新页。云端结果另存在 `ScanPage.enhancedOCR`，不会替换 `recognizedText` 或人工校对，也不参与自动判重删页。

成功结果与 `library.json` 一起原子保存。可选字段兼容旧索引；备份校验增强元数据，恢复时保留增强结果，同时重映射页面与资源 ID。回收站旧版本保留当时结果。待处理队列不持久化：App 进程被终止后，未完成页需要重新提交；当前不是 iOS 后台下载服务。

## 文档渲染和导出

`CloudOCRExporter` 生成自包含 HTML，内嵌 Markdown 解析、KaTeX、mhchem、HTML 清理代码和字体，预览和导出无需向第三方 CDN 请求资源。原始 HTML 使用受限标签/属性清理，允许受限大小的 PNG/JPEG 内嵌图，阻止远程图片和 SVG 数据图；公式使用 `trust=false`。最终结果再清理，并通过 CSP 禁止网络、框架、表单和外部脚本。WKWebView 使用临时数据存储并阻止外部导航。

构建源码位于 `tools/cloud-preview`，版本由 `package-lock.json` 锁定，生成的 `PageFlow/CloudOCRWeb` 作为 Xcode 资源随 App 发布：

```powershell
cd tools/cloud-preview
npm ci --ignore-scripts
npm run build
npm test
```

HTML 导出先由本机 WebKit 完成排版、等待字体及内嵌图加载，再保存清理掉脚本的完整 DOM 与内嵌样式/字体。导出文件的正文不依赖 JavaScript，禁用脚本的文件查看器也可显示。App 的“文档”预览仍使用同一渲染模板，保持内容一致。

Markdown 导出保留 HTML 表格与 LaTeX，单页不再添加页标题，与“源码”面板共用生成函数；多页使用二级页标题与分隔线，失败区域提示保留。MD 不是固定版面格式，外部阅读器对 HTML/LaTeX 的支持会影响显示；需要固定排版时使用增强 PDF 或静态 HTML。JSON 保留结构与坐标。

增强 PDF 使用相同文档渲染内容和 WebKit 打印格式器，按 A4、左右 28pt 和上下 36pt 页边距分页，宽表/公式按可用宽度缩放；长表格可跨页，续页暂不重复表头。PDFKit 提供连续查看和分享。排版在本机前台执行，取消或超时不会写入半个文件。原有本地 OCR PDF 和 TXT 不自动改用云端文本；DOCX、XLSX 仍未提供。插图保留在原扫描图中，不能把任意图案可靠转换为文字。

已有增强结果无需重新识别即可重新导出。PDFKit 提取复杂版面文字时，低基线的下划线可能被移到独立文字段；尾部回归保留实际文字检查并兼容这一符号排序，同时保存提取结果供复核。已用独立 PDF 解析器核对表格末行及尾页，并检查全部 5 页的可见内容。[PDF 样张](examples/enhanced-export-preview.pdf)与[静态 HTML 截图](examples/enhanced-html-no-javascript.png)均来自人工合成内容，没有用户私人扫描页。

## 隐私和价格

上传默认关闭，需要用户配置自己的 Key 并同意。密钥仅保存在按站点区分的 `WhenUnlockedThisDeviceOnly` 钥匙串项中，不存入 UserDefaults、索引、日志、备份或导出。授权和自动处理开关本地保存。关闭授权取消本机队列，但不能撤回已送达服务方的数据。详见 [隐私说明](PRIVACY.md)。

2026-10-30 核对两站的公开模型配置，识别主模型均标记 `is_free=true`，输入/输出价为 0。官方匿名体验用临时生成样本成功返回 HTTP 200，额度从 20 变为 19；这不是正式账号的总额度，也不是长期免费承诺。App 不集成匿名体验的临时密钥或网页内部接口。正式账户的额度、价格、限流和数据保留以服务方规则为准。Jev 评分模型未接入。

## 验证范围

- 浏览器：390×844、844×390 视口，文字/表格/公式显示，页面宽度约束，脚本和事件注入阻止，无远程资源请求，截图检查；实际导出的静态 HTML 在 JavaScript 禁用时也通过相同视口检查。
- XCTest：12 项增强测试覆盖请求和响应契约、权限/额度/限流、图片大小、非法坐标、默认不上传、切换站点重新授权和密钥隔离、人工编辑保护、删除后的迟到结果、索引重载、备份恢复、旧版兼容、WKWebView 表格/公式预览，以及新增的 MD 源码一致性、实际 HTML 禁用脚本显示、增强 PDF 长表分页和尾页内容。使用绑定 UIWindowScene 的窗口并检查截图纸张和文字像素，避免 DOM 存在但截图透明的假通过。
- CI：代码 `e69b766` 的 [构建37](https://github.com/HarvinX02/pageflow-ios/actions/runs/41068703899) 通过全部 137 项模拟器测试、Release 归档、签名导出及 TestFlight 上传，版本 `0.1.1 (37)`，上传日志为 `UPLOAD SUCCEEDED with no errors`。Apple 处理完成状态未在本轮确认。模拟器使用本地 ad-hoc 签名验证真实钥匙串；分发包仍采用已有 App Store 签名流程。
- 历史：首次接入的构建33通过 134 项测试并上传 `0.1.1 (33)`。本次构建34–36在导出回归阶段未通过、未上传；修正隐藏 WebKit 的等待流程，并通过导出的实际文件确认 PDFKit 会重排下划线后，保留末行/尾页检查并完成构建37验证。
- 真机待验证：个人 API Key 的站点权限，复杂中文表格/公式准确率，连续翻页时的网络积压、切后台恢复，以及真实书页耗时。单张合成图的请求耗时不代表真实扫描性能。

真实 API 契约验证使用临时生成的英文文本、数字和符号图，返回 HTTP 200、1200×600 尺寸、有效块坐标与 804 token 用量。没有上传用户私人扫描页。表格与公式显示测试使用构造的结构化输出，不等于已测得真实文档的识别准确率。[iPhone 17 Pro 模拟器原生预览样张](examples/MiniCPM-Preview-iOS.png)已检查表格、分数和上标的可见渲染。

来源：[实验参考](https://github.com/li-xiu-qi/XiaokeAILabs/tree/main/experiments/minicpm-ocr)、[官方项目](https://github.com/OpenBMB/MiniCPM-OCR)、[官方文档解析 API](https://platform.modelbest.cn/console/docs/api/document-parse)。
