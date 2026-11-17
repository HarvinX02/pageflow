# PP-OCRv5 微调模型本地接入

日期：2026-11-16。

## 交付物核验

用户提供 `ppocr5_delivery.zip`，含两个 `PP-OCRv5_mobile_rec` 行识别模型、样例和训练报告。已逐文件比对权重：

| 模型 | 实际来源 | 原 Paddle 权重 SHA256 |
| --- | --- | --- |
| 中文 | 本机 `PP-OCRv5_stage4_infer` 微调导出，哈希完全一致 | `34bd456f9abd7f05428ae6dcfbd752bc4e56267d2c5d4457656ff36d770efd8f` |
| 英文 / 通用 | 本机 `PP-OCRv5_mobile_rec_infer` 官方基线，哈希完全一致 | `2460da90875937c94db97eba74ae3d9e5d4c4c57c42f1f41531c09a26bcc771a` |

第 4 阶段训练日志存在，验证指标最高记录 `0.9745463685`。训练侧诊断文件记录测试集 4000 行中的 3914 行正确；本次没有重跑该数据集，也不把其指标当作整页书籍、相机画面或 iPhone 的准确率。

## 默认行为

新安装和原来未配置本地引擎的安装默认采用 **PP-OCRv5 中文微调 + 英文官方模型**。扫描菜单和页面列表菜单的“本地 OCR”可显式切回 Apple Vision。选择保存在本机，只影响后续识别；不主动覆盖已有文字或人工校对。每个排队任务固定使用入队时选中的引擎。

该交付只有识别模型，没有文本检测、版面分析、表格或公式结构模型。页面处理仍用本地 Vision 观察结果判断方向和文字行 / 字符范围；行图经透视校正后，**保存的最终文字由 PP-OCRv5 生成**。模型加载或推理失败会进入现有 OCR 失败与重试流程，不会静默换成 Apple 文字。

实时相机找页框、稳定门、轻量起始文字判重、图案页采集、照片保存及云端 MiniCPM / OXR 入口沿用现有逻辑。Paddle 推理只在已保存页面的后台识别队列执行，不对每个视频帧运行两套大模型。

## 长行与坐标

每个 Vision 物理文字行单独处理，不使用最多六块的局部补识别区域作为主输入。较长文字按最多 22 个字符规划分段，优先在英文空白处分开，使用实际字符范围对应的四角坐标裁图，再拼回一个原始行框；不会在分段交界删除重复汉字或数字。

部分系统 / 语言返回的字符范围可能重复整个行框，此时整行只处理一次，置信度最多记录为 0.74，提示用户对照核查。模型与 Vision 的置信度未做统一校准；分段、细字、倾斜、两栏、竖排、模糊与真实书页效果仍需真机复核。

文字行、版面坐标、指纹、段落整理与导出继续采用 `OCRPageAnalysis`。原图、回收恢复、逐行校对与云端结果保存方式不变。

## 移动端格式

原文件是 Paddle PIR JSON 与 `.pdiparams`，不能由 iOS 直接加载。Windows 上 Paddle2ONNX 2.1.0 存在本地 PIR DLL 符号不匹配，因此使用范围明确的 [转换脚本](../tools/convert_ppocr_pir.py)读取原图与权重，转为标准 ONNX 算子。转换不重新训练、不改变权重；未知算子直接失败，不能把此脚本当成通用 Paddle 转换器。

- ONNX opset 17，IR 8；单个模型约 16.5 MB，无外置权重。
- 输入 `x`：Float32 `[batch, 3, 48, width]`，BGR、NCHW，归一化 `(pixel / 255 - 0.5) / 0.5`；右侧填充归一化后的零。
- 输出 `probabilities`：Float32 `[batch, time, 18385]`，已经 softmax。
- CTC 字典精确保留 18383 项，加开头 blank 与结尾 ASCII 空格，共 18385 项；不能 trim 或重排字典。
- 默认先识别中文；结果不含 CJK 时再识别英文，英文分数大于或等于中文时采用英文，沿用交付路由。两模型分数并非全局校准概率。
- App 固定使用微软官方 ONNX Runtime Swift Package **1.24.2**，复用会话、串行访问，控制线程数和中间张量生命周期；无需电脑、网络或服务端。

模型与哈希清单位于 `PageFlow/PPOCRv5`。转换依赖锁定文件见 `tools/ppocr-conversion-requirements.txt`。复现示例：

```bash
python tools/convert_ppocr_pir.py --model-dir /path/to/delivery/model_cn --output recognizer-cn.onnx
python tools/convert_ppocr_pir.py --model-dir /path/to/delivery/model_en --output recognizer-en.onnx
```

## 已执行验证

原 Paddle CPU 与 ONNX 的 30 组数值等价检查全部通过，覆盖随机输入、全零 / 全白、中文 / 英文合成文本、宽度 8 至 1280、奇数宽度与 batch 2。每一步 argmax 和 CTC 文本一致；中文最大绝对差 `3.6061e-6`，英文 `8.0467e-6`。详见 [完整记录](examples/ppocr5-conversion-validation.json)。这是转换一致性检查，不是准确率测试。

另使用与 iOS 相同的 ONNX Runtime 1.24.2 CPU 跑了全部 6 张交付图片，中文样例输出“跳蚤市场以及其”，英文自动路由输出 `DISTILLERY`；详见 [交付样例检查](examples/ppocr5-delivery-smoke.json)。样例不证明每一行都识别正确。

新增 iOS 测试覆盖 CTC blank / 重复与空格、BGR 与行方向、动态宽度、缺失资源、模型真实推理、并发复用、引擎默认选择、长行切分、超过六行的处理和错误传播。代码 `9d4490a` 已通过 [构建48](https://github.com/HarvinX02/pageflow-ios/actions/runs/44079163251) 的全部 **174 项 iOS 测试**（含 31 项 PP-OCRv5 测试）及 9 项分发版本检查回归测试、Release 归档、App Store 签名导出、最低 iOS 版本与嵌套框架严格签名校验。Apple 已接收 **`0.2.1 (48)`**，App Store Connect API 确认处理状态为 **`VALID`**。ONNX 框架声明已从 iOS 15.1 对齐到占位二进制实际要求的 iOS 17.0；App 仍支持 iOS 17 及以上。中英文真实模型样例和 8 行中英文整页识别链路均通过。正式商店新版本审核仍需单独提交；历史构建38已正式发布。

## 分发签名与版本号

公开商店版本已为 `0.2.0`，本次更新使用 `0.2.1`。用户已接受新版 Apple 开发者协议，原 `PLA Update available` 阻碍解除。

Xcode 26 会给静态 / 无代码框架注入占位二进制。在无签名归档中，其临时标识可能保留为 `arm64-apple`，云签名导出后仍不满足指定要求，导致上传错误 `90035`。发布工作流现在先用 [签名准备脚本](../tools/archive_signing.py) 对照框架 Info.plist 修正标识；导出后解包检查整个 App 与嵌套框架的严格签名、标识和所属团队，通过后才上传。最终分发签名仍由 Xcode 云签名完成，没有新建开发证书或改动模型权重。

[处理状态查询脚本](../tools/check_app_store_build.py) 使用已有密钥执行只读 API 查询，凭据不写入状态产物。它分别报告上传、Apple 处理状态与测试分发状态，不能将上传成功自动等同于正式商店审核通过。

最低系统版本还必须与真实二进制一致。构建43在上传后收到 `ITMS-90208`：Xcode 生成的框架占位二进制面向 iOS 17，但复制的框架 Info.plist 仍声明更低的版本。现在归档准备阶段读取 Mach-O 的 `LC_BUILD_VERSION` / `LC_VERSION_MIN_IPHONEOS`，仅将过低的框架声明提高到真实需求，再重新签名；若框架实际需求高于 App 支持版本则直接失败，不能通过降低声明绕过。导出后再次检查 App 与每个框架的全部架构，并在上传后查询 Apple 处理状态，只有 `VALID` 才算处理完成。模型权重与 iOS 17 支持范围不变。


## 隐私与边界

两套权重随 App 打包，推理在设备本地。切换该默认模型不新增上传，不取消云端增强原有的明确授权。此模型只改善文字识别路径，不自动新增表格 / 公式结构恢复、背景移除、曲面展平或书脊分割能力。
