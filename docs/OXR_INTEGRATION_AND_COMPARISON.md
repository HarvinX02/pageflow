# SoMark OXR 接入与 MiniCPM 对比

更新：2026-11-01。公开材料核对于本次接入；不同团队报告的成绩不是本项目统一条件下的实测。

## 手机如何直接使用

在“增强识别”或单页增强界面选择 `OXR 免费体验 · 国内站/国际站`，确认允许上传后即可提交。无需电脑或个人密钥；国内地址为 `https://free-oxr.somark.cn/api/v1/parse/sync`，国际地址为对应的 `.ai` 域名。使用官方公开的 multipart API，字段 `api_key=dummy` 只是协议所需的占位值，不是借用账号或网页内部凭据。

这条路径是“iPhone → SoMark 官方云端 → iPhone”，需要网络，不是手机离线运行模型。OXR 官方源码部署要求 Linux、NVIDIA BF16/CUDA 环境，起步显存 24GB、推荐至少 48GB；不把 1.3B 参数量理解为当前可直接在 iPhone 上运行整套服务。

MiniCPM 与 OXR 分别保留同一页的结果，切换引擎即可查看和导出对应内容。PDF、静态 HTML、MD 和 JSON 复用现有导出流程；JSON 标记实际模型。整个任务须当前引擎的所有页均有结果，避免混用另一引擎或漏页。每次切换服务均取消旧队列、关闭自动增强、要求重新授权；默认不上传，人工校对仍独立。

## 能力与强度

| 项目 | MiniCPM-OCR 1.0 | OXR-1.0 |
| --- | --- | --- |
| 识别模型参数 | 1.3B | 1.3B，另有独立版面模型 |
| 处理流程 | PP-DocLayoutV3 检测版面与阅读顺序，再分区识别 | 可插拔版面分析；识别模型同时承担阅读顺序 |
| 通用文档 | 中英文、文字、表格、公式、图表、印章、字段抽取 | 13 类元素，包含表格、公式、代码、化学方程式及化学结构 |
| 公开重点 | 拍照、弯曲/倾斜、翻拍等真实采集场景；另有 Jev 质检模型 | 复杂版面、表格、试卷、手写、化学内容 |
| OmniDocBench 公开总分 | 96.51（v1.6） | 97.18 |
| olmOCR-bench 公开总分 | 82.7 | 87.84 |
| 其他公开结果 | Real5 93.68、Wild 92.39、OCRBench v2 54.7 | DocParsingBench 87.76 |
| 免费 API 接入 | 需要用户账号 API Key，额度按平台规则 | 官方免费体验无需账号/Key，但排队且不保证稳定 |
| 自部署许可 | Apache 2.0，包含模型权重 | Apache 2.0 加自定义附加条款，非无限制商用 |

按各自公布的总分，OXR 在上表共同基准中更高，值得用于复杂表格、试卷等文档；不能据此保证每一张手机拍摄书页都更准。OXR 的对比列表未包含 MiniCPM，双方也不是本项目在同一数据、版本和参数下复测。MiniCPM 公开强调真实拍照与弯页场景，并不等于已证明它在用户书页上领先 OXR。

速度也不能直接排名：OXR 报告在 RTX PRO 6000 Blackwell 96GB、100 页固定子集上约 0.990 页/秒；MiniCPM 报告在 RTX 5090、完整 1651 页、DSpark 加速且图像并发 1 时约 1.217 页/秒。硬件、样本和加速方案不同，公共 API 的排队和网络时间也不在这些数字里。

对本 App 的建议是保留两套引擎：用相同的实际书页分别识别，再比较错字/漏字、表格行列和合并单元格、公式符号、阅读顺序以及上传到完成的 P50/P95 耗时。没有人工真值和同批结果时，不给出“准确率提高多少”或“速度快几倍”的结论。本次未接入 MiniCPM Jev，也未实现自动选优或合并两套结果。

## 图片、化学与导出

OXR 请求使用 HTML 表格、LaTeX 公式、图片输出，保留页眉页脚及服务警告。化学结构选图片保留，不将结构图当成已生成的 SMILES 或可编辑分子结构。

OXR 的一些图片结果会引用服务器本地文件。App 不访问这些路径，而是先校验坐标和尺寸，再从本机当前扫描图裁出对应区域，生成最长边不超过 1600 像素的 JPEG 内嵌图。预览/HTML/PDF 不依赖临时远程图片。坐标必须与返回的页尺寸匹配；不能可靠裁出时报告失败，不静默丢图。此处理保留可视内容，不会识别任意图案的语义，也不做弯曲纸面展开。

预览新增 KaTeX mhchem 扩展支持 `\ce{...}`，只允许受限大小的 PNG/JPEG 数据图片，阻止远程图片、SVG 数据图片和脚本。PDF 等待字体与图片解码后分页。Markdown 保留源码和内嵌图片，但外部阅读器仍须支持 HTML、LaTeX/mhchem 和数据图片；固定版面优先使用 PDF。

## 免费与许可

官方 README 明确表示免费 API 不建议用于线上环境，没有稳定性保证，服务器压力大时可能排队或停止。本次作为可选免费体验接入，保留 MiniCPM 和本地 Vision，不承诺长期免费或无限量，也不自动切换服务上传。

OXR LICENSE 的附加条款包括：关联方合并累计融资或年度收入超过 200 万美元时须取得商业许可；在线服务须显著标明 SoMark OXR；提供竞争性托管 OCR/文档解析 API 须另行获得书面许可。本次调用官方 API，没有分发模型或自建中转 API；未来若改为自部署，须单独评估这些条款，不能按纯 Apache 2.0 处理。

## 验证记录

- 官方国内免费接口：人工生成的 1200×800 英文文字/数字图片，无账号密钥，HTTP 200、`code=0`，返回正确尺寸、文字、三列表格 HTML 及块坐标。一次请求约 2.39 秒，仅为连通性样本，不是速度或准确率基准。未上传私人扫描图片。
- 浏览器：390×844、844×390，表格、常规公式、mhchem 化学方程式、PNG 插图、提示文字可见；SVG/远程图片与脚本被阻止，无远程资源请求。
- 新增 6 项 XCTest：multipart 与密钥隔离、HTTP 200 业务失败/坏坐标/限流、插图路径转本机内嵌图、真实模型 JSON 与提示、双引擎独立保存/备份恢复、服务切换后取消与迟到结果保护。
- 代码 `fd6d6b9` 的 [GitHub Actions 构建38](https://github.com/HarvinX02/pageflow-ios/actions/runs/41217833765) 已通过 143 项 iOS 测试（其中 18 项为增强测试）、Release 归档、App Store 签名导出和 TestFlight 上传。Apple 返回 `UPLOAD SUCCEEDED with no errors`，当时上传版本 `0.1.1 (38)`；该历史功能版本现已正式发布。
- 已检查 iPhone 17 Pro 模拟器原生表格/公式样张，关闭脚本后的静态 HTML 正常显示化学方程式。真实书页的准确率、复杂化学式和连续翻页网络积压仍需 iPhone 对照测试。

## 来源

- [OXR 中文 README](https://github.com/SoMarkAI/OXR/blob/main/README_CN.md)、[公开基准及测试配置](https://github.com/SoMarkAI/OXR/blob/main/docs/benchmark.md)、[许可全文](https://github.com/SoMarkAI/OXR/blob/main/LICENSE)。
- [OXR 请求/响应源码](https://github.com/SoMarkAI/OXR/blob/main/oxr/server/routes.py)、[JSON 装配](https://github.com/SoMarkAI/OXR/blob/main/oxr/pipeline/orchestrator.py)。
- [MiniCPM 模型与部署说明](https://github.com/OpenBMB/MiniCPM-OCR/blob/main/docs/minicpm_ocr_1dot0_en.md)、[完整公开成绩图](https://github.com/OpenBMB/MiniCPM-OCR/blob/main/assets/minicpm-ocr/ocr-benchmarks.png)、[Apache 2.0 许可](https://github.com/OpenBMB/MiniCPM-OCR/blob/main/LICENSE)。
