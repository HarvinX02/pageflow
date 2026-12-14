# 卷页扫描 / PageFlow 版本迭代记录

更新日期：2026-12-14（北京时间）。

## 2.0.0 · 2026-12-14

- 首页把新建与继续编辑分开。文件扫描和文字识别各有入口，相册及文件导入均可选择处理方式。
- 最近文档、分类、收藏、全文检索和回收站统一管理。收藏随文档备份，旧文档按未收藏读取。
- 文件预览默认显示增强图；缩略图切页，支持四角裁剪、旋转、指定页重扫、排序和删除。原图与增强图均可全屏缩放。
- 导出前可选择名称和页码范围，预览后确认导出 PDF 或图片版 Word。选页只影响导出副本。
- 文字识别默认单页，仍可切换双页；详情先显示识别文字，可切换图像、对照和云端识别。设置新增外观、拍摄反馈和文件扫描默认手动拍摄。
- iOS 2.0.0（63）已进入 TestFlight 内部测试，不代表 App Store 公开版已更新。Android 2.0.0（版本代码 4）沿用原签名。

## 历史状态 · 2026-11-17

- 本次更新：**0.2.1（48）**，源代码提交 `9d4490ac2c5f13a7e7e3297f517b178ad289b8bb`。
- TestFlight：已上传；App Store Connect 处理状态 **`VALID`**，未过期。
- 测试分发状态：内部 `IN_BETA_TESTING`；外部 `READY_FOR_BETA_SUBMISSION`。
- 正式商店：用户已确认构建 38 正式发布；本次更新不据上传或 VALID 自动记为正式审核通过。
- 商店公开营销版本目前为 `0.2.0`；历史构建号、当时上传的营销版本、商店当前版本分别按原始来源记录。
- [本次发布工作流](https://github.com/HarvinX02/pageflow-ios/actions/runs/44079163251)；[可复现代码与步骤](https://github.com/HarvinX02/pageflow-ios/blob/main/docs/APP_REPRODUCIBILITY.md)。

## 主要功能迭代

| 阶段 / 代表构建 | 解决的问题 | 形成的能力 |
| --- | --- | --- |
| 1–9：初始客户端 | 逐页按快门和手工整理 | 后置相机、稳定自动采集、单/双页、任务管理、暂停与补扫、横竖屏、PDF/TXT |
| 11–13：资料整理 | 阅读顺序、错误裁切与误删无法恢复 | OCR 行和段落整理、原图共享、四角裁剪、文字校对、图片/PDF 导入、搜索标签、备份恢复 |
| 16–22：相机与界面 | 轻微抖动重复等待、旋转方向不一致、锁定后横屏控件消失 | 稳定门改进、实时四角映射、相机协调旋转、取景填充、物理方向兜底、签名流程整理 |
| 24–25：横屏交互 | 控件位置和顺逆时针映射不符 | 两个横屏方向分别布局，状态、图标和开始/暂停同步旋转，保留安全区域 |
| 27：采集质量 | 重复采集、翻页中误拍、书脊误切、文字 PDF 倾斜 | 成功处理后最小 1.5 秒、起始 8 字与视觉联合判重、连续暗带书脊定位、统一行基线 |
| 28：图案页 | 没有文字时找不到页面 | 低分辨率视觉结构兜底，不以 OCR 非空作为保存图片的前提 |
| 33：MiniCPM | 复杂表格、公式与阅读顺序需要增强 | iPhone 直接请求云端 API、上传授权、钥匙串、独立增强结果、队列与重试 |
| 37：增强导出 | MD 与预览不一致、HTML 空白、缺少增强 PDF | 统一文本来源、无脚本静态 HTML、表格/公式渲染、A4 增强 PDF 查看与分享 |
| 38：SoMark OXR | 增加不同的文档增强服务 | 国内/国际免费体验入口，双引擎分别保存，插图按坐标从原图内嵌 |
| 39–48：本地微调模型 | 替换默认 OCR 并解决分发兼容性 | PP-OCRv5 中文微调/英文基线离线运行、整页裁行、长行分段、CTC、签名与最低系统版本双检查 |

## 历次构建明细

日期按工作流创建时间转换为北京时间。CI 成功只说明当时工作流通过；除本次 VALID 和用户确认的正式发布外，不补写未经确认的苹果处理状态。

| 构建 | 北京日期 | 当时营销版本 | 提交 | 主要变更 | 结果 |
| --- | --- | --- | --- | --- | --- |
| [1](https://github.com/HarvinX02/pageflow-ios/actions/runs/36549652868) | 2026-09-29 | `0.1.0` | `d1e0eb2` | 标准加密声明与首轮 TestFlight 发布校验 | 工作流失败 |
| [2](https://github.com/HarvinX02/pageflow-ios/actions/runs/36550324831) | 2026-09-29 | `0.1.0` | `da9f5cf` | 切换 iOS 26 SDK 完成首次发布流程 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [3](https://github.com/HarvinX02/pageflow-ios/actions/runs/36556180484) | 2026-09-29 | `0.1.0` | `0f362a4` | 扫描效率、段落整理、纯文字 PDF / TXT | 工作流成功；未在本轮复核历史 Apple 处理 |
| [4](https://github.com/HarvinX02/pageflow-ios/actions/runs/36561038002) | 2026-09-29 | `0.1.0` | `0120c69` | 扫描控制、批量删除和 PDF 预览初次接入 | 工作流失败 |
| [5](https://github.com/HarvinX02/pageflow-ios/actions/runs/36561931314) | 2026-09-29 | `0.1.0` | `338bcc8` | 拆分 SwiftUI 视图以修复编译 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [6](https://github.com/HarvinX02/pageflow-ios/actions/runs/36565656701) | 2026-09-29 | `0.1.0` | `e5f2b58` | 竖屏与横屏扫描初次接入 | 工作流失败 |
| [7](https://github.com/HarvinX02/pageflow-ios/actions/runs/36566590270) | 2026-09-29 | `0.1.0` | `e80d4e3` | 修正方向坐标测试的浮点容差 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [8](https://github.com/HarvinX02/pageflow-ios/actions/runs/36572190344) | 2026-09-29 | `0.1.0` | `d7e662a` | 横屏下方工具栏收起 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [9](https://github.com/HarvinX02/pageflow-ios/actions/runs/36575075031) | 2026-09-29 | `0.1.0` | `28b0534` | 任务删除入口 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [10](https://github.com/HarvinX02/pageflow-ios/actions/runs/36695074634) | 2026-09-30 | `0.1.0` | `9d45708` | 阅读顺序、可恢复删除和图片导出初次接入 | 工作流失败 |
| [11](https://github.com/HarvinX02/pageflow-ios/actions/runs/36696664484) | 2026-09-30 | `0.1.0` | `e44811c` | 拆分页面列表视图；46 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [12](https://github.com/HarvinX02/pageflow-ios/actions/runs/36705812217) | 2026-09-30 | `0.1.0` | `fb20d19` | 按实时四角采集、排版与方向校正；67 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [13](https://github.com/HarvinX02/pageflow-ios/actions/runs/36709963084) | 2026-09-30 | `0.1.0` | `b4d760e` | 原图、四角裁剪、逐行校对、导入、备份恢复；91 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [14](https://github.com/HarvinX02/pageflow-ios/actions/runs/36715937585) | 2026-09-30 | `0.1.0` | `3d667d0` | 稳定采集、旋转锁定与 OCR 排版修正的首次构建 | 工作流失败 |
| [15](https://github.com/HarvinX02/pageflow-ios/actions/runs/36716261544) | 2026-09-30 | `0.1.0` | `cef8895` | 修正测试类型推断；115 项测试通过，归档受开发证书数量限制 | 工作流失败 |
| [16](https://github.com/HarvinX02/pageflow-ios/actions/runs/36717734290) | 2026-09-30 | `0.1.0` | `71c7bb5` | 中间归档不签名、导出时云签名；115 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [17](https://github.com/HarvinX02/pageflow-ios/actions/runs/36738457235) | 2026-09-30 | `0.1.0` | `62f6893` | 取景填充和扫描控件布局调整 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [18](https://github.com/HarvinX02/pageflow-ios/actions/runs/37193162861) | 2026-10-04 | `0.1.0` | `4b8c6b7` | 按方向调整控件角度和位置 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [19](https://github.com/HarvinX02/pageflow-ios/actions/runs/37195105905) | 2026-10-04 | `0.1.0` | `04de89b` | 竖屏布局整理 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [20](https://github.com/HarvinX02/pageflow-ios/actions/runs/37197294226) | 2026-10-04 | `0.1.0` | `baebfa5` | 相机 RotationCoordinator 角度联动 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [21](https://github.com/HarvinX02/pageflow-ios/actions/runs/37199547140) | 2026-10-04 | `0.1.0` | `b46874f` | 按实际界面尺寸切换横屏布局 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [22](https://github.com/HarvinX02/pageflow-ios/actions/runs/37201807141) | 2026-10-04 | `0.1.0` | `4700cd6` | 系统竖屏锁定时使用物理方向兜底 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [23](https://github.com/HarvinX02/pageflow-ios/actions/runs/37224367704) | 2026-10-05 | `0.1.0` | `04fbe01` | 横屏工具栏、状态与开始/暂停重排的首次构建 | 工作流失败 |
| [24](https://github.com/HarvinX02/pageflow-ios/actions/runs/37224779065) | 2026-10-05 | `0.1.0` | `b7f029f` | 修正横屏视图返回并完成重排验证 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [25](https://github.com/HarvinX02/pageflow-ios/actions/runs/37225801976) | 2026-10-05 | `0.1.0` | `e8571bb` | 交换横屏顺逆时针映射 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [26](https://github.com/HarvinX02/pageflow-ios/actions/runs/37889616329) | 2026-10-09 | `0.1.0` | `1b76451` | 起始 8 字判重、书脊与 PDF 排版修复的首次构建 | 工作流失败 |
| [27](https://github.com/HarvinX02/pageflow-ios/actions/runs/37890531333) | 2026-10-09 | `0.1.0` | `c0960e0` | 修正时序测试期望；1.5 秒间隔、双页、判重与排版，122 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [28](https://github.com/HarvinX02/pageflow-ios/actions/runs/38196159915) | 2026-10-12 | `0.1.0` | `2c913e7` | 无文字图案页视觉兜底；125 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [29](https://github.com/HarvinX02/pageflow-ios/actions/runs/40914280329) | 2026-10-30 | `0.1.0` | `4c4f5e4` | MiniCPM 手机直连云端增强的首次构建 | 工作流失败 |
| [30](https://github.com/HarvinX02/pageflow-ios/actions/runs/40915927642) | 2026-10-30 | `0.1.0` | `b02bbde` | 切换服务站点重新授权；构建取消 | 已取消 |
| [31](https://github.com/HarvinX02/pageflow-ios/actions/runs/40916516219) | 2026-10-30 | `0.1.0` | `82e10b4` | 模拟器钥匙串改为 ad-hoc 签名；旧营销版本上传被拒 | 工作流失败 |
| [32](https://github.com/HarvinX02/pageflow-ios/actions/runs/40917110635) | 2026-10-30 | `0.1.0` | `8b16587` | 补充原生增强预览绘制检查；构建取消 | 已取消 |
| [33](https://github.com/HarvinX02/pageflow-ios/actions/runs/40918159346) | 2026-10-30 | `0.1.1` | `1082a5d` | 营销版本升至 0.1.1；MiniCPM 增强，134 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [34](https://github.com/HarvinX02/pageflow-ios/actions/runs/41061533105) | 2026-10-30 | `0.1.1` | `2142b8b` | 静态 HTML、统一 Markdown 与增强 PDF 导出的首次构建 | 工作流失败 |
| [35](https://github.com/HarvinX02/pageflow-ios/actions/runs/41064418761) | 2026-10-30 | `0.1.1` | `51b61d8` | 修正被遮挡 WebKit 的等待方式；导出回归继续修正 | 工作流失败 |
| [36](https://github.com/HarvinX02/pageflow-ios/actions/runs/41067136058) | 2026-10-30 | `0.1.1` | `06ab454` | 保留 PDF 文字诊断；继续处理 PDFKit 符号顺序差异 | 工作流失败 |
| [37](https://github.com/HarvinX02/pageflow-ios/actions/runs/41068703899) | 2026-10-30 | `0.1.1` | `e69b766` | 静态 HTML、Markdown 一致性、增强 PDF；137 项测试通过 | 工作流成功；未在本轮复核历史 Apple 处理 |
| [38](https://github.com/HarvinX02/pageflow-ios/actions/runs/41217833765) | 2026-11-01 | `0.1.1` | `fd6d6b9` | SoMark OXR 直连和双引擎独立结果；143 项测试通过 | 历史 CI 上传成功；正式发布由用户确认 |
| [39](https://github.com/HarvinX02/pageflow-ios/actions/runs/43877374410) | 2026-11-16 | `0.1.1` | `93b3fc3` | 默认离线 OCR 接入 PP-OCRv5 中文微调与英文基线，新增测试编译待修正 | 工作流失败 |
| [40](https://github.com/HarvinX02/pageflow-ios/actions/runs/43879117463) | 2026-11-16 | `0.1.1` | `a8ba239` | 修正新测试编译；174 项测试通过，签名受新版 Apple 协议阻挡 | 174 测试通过；Apple 协议阻挡签名导出，未上传 |
| [41](https://github.com/HarvinX02/pageflow-ios/actions/runs/43898110333) | 2026-11-16 | `0.1.1` | `e9e44d5` | 版本与发布流程调整期间取消，未完成上传 | 已取消 |
| [42](https://github.com/HarvinX02/pageflow-ios/actions/runs/43898595306) | 2026-11-16 | `0.2.1` | `f6161f0` | 目标营销版本改为 0.2.1；上传因框架签名 ITMS-90035 被拒 | 签名校验拒收 ITMS-90035 |
| [43](https://github.com/HarvinX02/pageflow-ios/actions/runs/43903296796) | 2026-11-17 | `0.2.1` | `6e4fc8a` | 修正框架签名标识；上传成功，后续因最低 iOS 版本 ITMS-90208 被拒 | 上传成功；后续 ITMS-90208 拒绝，不可安装 |
| [44](https://github.com/HarvinX02/pageflow-ios/actions/runs/43911758383) | 2026-11-17 | `0.2.1` | `46db07e` | 加入 Mach-O / Info.plist 最低系统版本修复和检查；排队时取消 | 已取消 |
| [45](https://github.com/HarvinX02/pageflow-ios/actions/runs/43913701044) | 2026-11-17 | `0.2.1` | `6a3a35a` | 尝试 macos-15；ARM 执行机容量不足，未开始打包 | ARM 执行机容量不足；未编译、未上传 |
| [46](https://github.com/HarvinX02/pageflow-ios/actions/runs/44074034502) | 2026-11-17 | `0.2.1` | `9e6d02c` | 明确使用 macos-15-intel；Xcode 26.3 在 CTC 测试断言中发生类型推断超时，未上传 | 工作流失败 |
| [47](https://github.com/HarvinX02/pageflow-ios/actions/runs/44075715749) | 2026-11-17 | `0.2.1` | `9999e4c` | 173 项测试通过，含全部 31 项 PP-OCRv5；最后一项 Vision 方向测试发生 Intel 模拟器 XPC 崩溃，未上传 | 173 项通过；Vision 方向测试进程崩溃，未上传 |
| [48](https://github.com/HarvinX02/pageflow-ios/actions/runs/44079163251) | 2026-11-17 | `0.2.1` | `9d4490a` | 切回 Apple Silicon 发布环境；完成全部测试、版本修复、签名、上传与 Apple VALID 验证 | 174 iOS 测试 + 9 分发测试通过；上传成功；Apple VALID |

## 本次发布修复

1. 修正占位框架签名标识：归档准备时将 Xcode 临时标识对齐到框架 CFBundleIdentifier，再由导出阶段完成分发签名。
2. 修正最低系统版本：官方 ONNX 框架 Info.plist 为 iOS 15.1，而注入的占位二进制面向 iOS 17.0；签名前提高声明至真实要求，App 仍支持 iOS 17 及以上。
3. 上传前同时核对 App / 框架的 Mach-O 平台、最低版本、全部架构、签名标识及团队；不通过则不上传。
4. 上传后查询 App Store Connect；`UPLOAD SUCCEEDED` 和 `VALID` 分别记录，正式商店审核另行处理。
5. macos-15 当前默认同样选择 ARM。构建 45 因容量不足未取得执行机；46–47 尝试显式 Intel 池，47 的 Vision 方向测试发生 XPC 崩溃。最终恢复 macos-26 Apple Silicon，并保留完整 174 项测试后重新发布。

## 关联资料

- [实现原理与完整历史说明](https://github.com/HarvinX02/pageflow-ios/blob/main/IMPLEMENTATION_AND_ITERATION.md)
- [本地微调模型接入](https://github.com/HarvinX02/pageflow-ios/blob/main/docs/PPOCRV5_LOCAL_INTEGRATION.md)
- [可复现代码、资源与命令](https://github.com/HarvinX02/pageflow-ios/blob/main/docs/APP_REPRODUCIBILITY.md)

真实 iPhone 的相机画面、翻页速度、曲面书脊、复杂光照和 OCR 准确率仍需真机对照。训练侧 4000 行指标未在本轮重跑。
