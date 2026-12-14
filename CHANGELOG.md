# 迭代记录 · CHANGELOG

本文档记录 **灵穹（LingQiong）** 从最初原型到当前版本的每一次功能迭代、架构调整以及真机排障修复记录。

---

## [v1.8.0] - 2026-12-14

### 底层极速推理引擎升级（`PocketQwenNative.framework` 重编）
* **动态扩大 MoE 专家常驻缓存窗口（`moe_gguf_decode_window`）**：
  * 突破此前 12 GB iPhone 仅缓存 24 专家/层的保守限制，新增 **「自动均衡 / 省内存 (24) / 均衡加速 (48) / 极速 (72) / 满血实验 (96)」** 档位选择；
  * 底层自动结合真实模型体积（`stat`）与 `os_proc_available_memory()` 计算安全上限并保留防闪退余量，大幅减少 NVMe 闪存重复读取、提升解码 `tok/s`。
* **全上下文默认启用 `Flash Attention + Q8_0 KV Cache`**：
  * 不再仅限 128K 启用，8K / 16K / 32K / 64K 全面支持 Q8_0 KV 量化（KV 内存直接砍半，腾出空间给 MoE 专家缓存）与 Metal Flash Attention。
* **放开文本 Prefill 批大小 + 启用底层 NVMe 流式加速开关**：
  * 文本 `n_batch` 由硬编码 `128` 放开至 `256 / 512`（长上下文首字延迟 TTFT 显著降低）；
  * 将 `llama-moe-slot.cpp` 中的 `LLAMA_MOE_IO_THREADS` 与 `LLAMA_MOE_F_NOCACHE` 改为动态读取，默认启用 **6 线程 NVMe 并发读盘** 与 **`F_NOCACHE=auto` 防 Prefill 缓存污染**，并提供 **异步专家前瞻预读（`LOOKAHEAD_PREFETCH`）** 实验开关。
* **原生 4 档思考力度 + 实时内存安全仪表盘**：
  * 接入 Qwen4 原生 4 档 `reasoning_effort`（`关闭 / 轻度 / 深度 / 极限`）；
  * 模型页新增 3 栏式「物理内存 / App 实占（`phys_footprint`）/ 安全余量（Headroom）」实时仪表盘，聊天遥测条同步展示实占与余量及实际生效的专家缓存窗口。

---

## [v1.7.1] - 2026-12-11

### 新增
* **原生支持 Fish Audio (`https://api.fish.audio/v1/tts`) 云端 TTS 与音色拉取**（`OpenAIClient.swift` / `AppSettings.swift`）：
  * 自动识别 `fish.audio` 端点（支持直接粘贴 `https://api.fish.audio/v1/tts` 或 `https://api.fish.audio`），无需手动改协议；
  * 点击「拉取模型」校验 API Key 并列出 Fish Audio 引擎模型（`s3-pro-free`、`s3-pro`、`s2-pro`、`s2.1-pro`、`drama-3`、`s1`）；
  * 点击「读取音色」自动调用 `GET /model` 拉取**你的私有克隆音色**与热门中文音色列表，按中文标题点选后自动填入 32 位 `reference_id`；
  * 合成走原生 `POST /v1/tts`（带 `model` 请求头、语速 `prosody.speed` 与 MP3 输出），支持试听与边聊边流式朗读。

---

## [v1.7.0] - 2026-12-11

### 精简瘦身与温控优化
* **移除端侧重型神经 TTS（Kokoro & ZipVoice）与 `sherpa-onnx` / `onnxruntime` 依赖**：
  * 实测在手机端与 35B MoE 大模型并行时，CPU 端神经 TTS 难以实时跟读且会明显加剧发热；移除后安装包体积从 **26 MB 回落至 ~14 MB**，彻底释放 CPU 与内存余量给 35B LLM，发热更可控；
  * 首次启动自动清理此前下载遗留的 `KokoroTTS_v1_1` 与 `ZipVoiceTTS` 模型缓存目录（自动腾出 ~340 MB 手机存储），已选旧引擎的用户自动平滑迁移至系统离线语音；
  * 语音系统回归精简双模式：**在线兼容 TTS（小米 MiMo / Google Gemini / OpenAI 兼容 · 联网高音质 0 发热）** + **苹果系统离线语音（飞行模式毫秒级跟读 · 0 发热 · 可免费下载系统增强/优质中文音色）**。

---

## [v1.6.2] - 2026-12-11

### 修复与新增
* **根治 iCloud 云盘与本机 `.wav` 音频灰显无法选中的问题**（`ZipVoiceCloneView.swift`）：
  * 将 SwiftUI `.fileImporter`（默认 open-in-place 模式，在 iOS 上会因文件提供者权限限制把 iCloud 云盘与本机 `.wav` 置灰）替换为原生 UIKit `UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)` 拷贝模式，确保任意位置的 `.wav / .m4a / .mp3 / .mp4` 均可直接点选并自动下载；
  * 新增 **「从相册选短视频提取人声」** 入口（`PhotosPicker(matching: .videos)`），支持直接从相册录屏或短视频里提取人声做克隆样本。

---

## [v1.6.1] - 2026-12-11

### 修复与精简
* **彻底修复 ZipVoice 无法导入音频样本的问题**（`ZipVoiceTTSEngine.swift` / `ZipVoiceCloneView.swift`）：
  * 将「导入音频/视频」与「现录样本」拆分为独立列表行，彻底解决 SwiftUI `List` 内双按钮点击冲突；
  * 底层转码由 `AVAudioFile` 升级为全格式 `AVAssetReader`（先拷贝至本地临时目录再解码），全面兼容 `WAV / M4A / MP3 / AAC / CAF / FLAC` 以及 `MP4 / MOV` 视频音轨提取（自动截取前 12 秒并转为 24 kHz 单声道 WAV）；
  * 将确认保存面板改为页面顶部内联卡片，彻底消除 iOS 上 `.fileImporter` 关闭瞬间弹出嵌套 `.sheet` 被系统吞掉的问题。
* **精简下载线路文案**：统一改为简洁中性的「国内镜像 / 国外直连」选项，去除冗余说明文字。

---

## [v1.6.0] - 2026-12-11

### 新增
* **内置 ZipVoice-Distill-INT8 离线零样本声音克隆引擎**（`ZipVoiceTTSEngine.swift` / `ZipVoiceCloneView.swift` / `BZ2Decompressor.c`）：
  * 基于已集成的 `sherpa-onnx v2.0.4` 原生接入 `sherpa-onnx-zipvoice-distill-int8-zh-en-emilia` + `vocos_24khz.onnx`（总下载仅 **~162 MB**，使用系统 `libbz2` 流式解压低内存零依赖）；
  * 纯 CPU INT8 4 步流匹配蒸馏推理，运行内存仅 **~250–350 MB**，**完全不抢占 Metal GPU 显存**，并与 Kokoro 引擎互斥自动释放内存，可与 35B MoE 大模型安全并行不爆显存；
  * 支持 **现场录制 3–10 秒人声样本** 或 **导入任意 WAV / M4A / MP3 音频**（自动转码 24 kHz 单声道 WAV），并调用 iOS 离线语音识别自动转写参考文本，下载完成亦自带开箱试听样本；
  * 支持多套克隆音色管理、试听、语速/步数调节、一键释放语音内存，以及在在线 TTS 断网时作为最高优先级离线回落引擎。

### 界面精简与交互优化
* **全面遵循渐进式披露原则（下拉框 + 折叠分组），告别首屏凌乱**：
  * **对话页**：精简顶栏为「历史 / 模型菜单 / 语音胶囊」三段式，欢迎页将「角色与酒馆 / 云端生图 / 离线克隆音色」收归统一的「扩展功能 ▾」下拉菜单；
  * **模型页**：本地模型管理采用「当前模型 + 预加载/释放」精简首卡 + 折叠式「导入与本地文件管理」与「离线语音引擎包」；HF 下载页将推荐仓库改为下拉菜单，高级连接源设置（支持 **官方直连 `huggingface.co`（小火箭推荐）** 与 **国内镜像 `hf-mirror.com`** 下拉切换 + 自动容灾）默认折叠；
  * **设置页**：朗读引擎升级为 4 选 1 下拉菜单，高级采样参数、云端生图配置、语音详细参数、免提输入设置与系统提示词全部改用可折叠分组（`DisclosureGroup`），首屏一目了然。

---

## [v1.5.1] - 2026-12-11

### 修复与体验优化
* **修复国内 5G/Wi-Fi 拉取 Hugging Face 报 TLS 错误（`A TLS error caused the secure connection to fail`）**（`HFModelDownloader.swift`）：
  * 默认启用并持久化国内镜像源（`hf-mirror.com`），同时新增 **TLS/网络错误自动容灾切换**（拉取文件列表与下载分块若当前源报 TLS/超时错误，自动切换至另一源重试）；
  * 推荐仓库新增 `nokeepai/Qwen4-35B-A3B-Unbound-GGUF`（日常聊天高口碑无腔调）；报错时提供中文诊断提示与一键切源重试按钮。
* **全方位下载进度提示**（`HFDownloaderView.swift` / `ContentView.swift`）：
  * 底部「模型」Tab 图标新增实时百分比角标（如 `42%`），切回聊天页也能一眼看到下载进度；
  * 「模型」页顶部新增**常驻悬浮下载进度条**（本地管理页与下载页均可见，显示文件名、百分比、已下载/总大小、实时网速、预计剩余时间与一键暂停）；
  * 下载队列置顶展示，且仓库量化列表每一行内联实时进度条与网速显示。

---

## [v1.5.0] - 2026-12-11

### 新增与优化
* **精简在线 TTS + 动态音色拉取 + Google Gemini TTS 协议支持**（`OpenAIClient.swift` / `SettingsView.swift` / `AppSettings.swift`）：
  * 移除硬编码通用音色预设菜单，改为标准 **「端点 + Key → 拉取模型 → 读取/拉取音色 → 点选自动填入」** 流程，并新增本地常用音色标签记忆（一键点选/删除）；
  * 新增 **「读取 / 拉取可用音色」**：原生支持 Google Gemini `/v1beta/voices`、兼容服务端 `/audio/voices` / `/voices` / `/audio/voice/list`，并在小米 MiMo 等未暴露 `/voices` 接口的平台自动回退为平台官方音色清单（同时支持 `mimo-v2.5-tts-voicedesign` 留空音色 + 风格指令捏音色）；
  * 新增 **Google Gemini TTS** 协议支持（`POST /v1beta/interactions`，自动识别 `generativelanguage.googleapis.com` 与 `gemini` 模型，兼容免费层 Flash TTS）。
* **可选「角色与酒馆模式」功能模块**（`TavernStore.swift` / `TavernWorkshopView.swift` / `ChatViewModel.swift` / `Theme.swift`）：
  * **严守助手定位**：默认新建对话保持纯净的通用 AI 助手体验；仅在用户主动从顶部菜单或欢迎页「角色工坊」选择角色开聊时启用；
  * **角色卡系统 & SillyTavern 导入**：支持创建/编辑角色卡（头像、聊天背景图、人设、场景、开场白、作者注释、绑定专属在线/Kokoro 音色），原生解析并导入 **SillyTavern V1/V2/V3 PNG（`chara`/`ccv3` 元数据）与 JSON 角色卡**（自动同步导入内置世界书）；
  * **自定义提示词预设库 & 我的人设（User Persona）**：支持增删改多套文风/扮演预设并支持 `{{char}}` / `{{user}}` 宏替换；
  * **轻量关键词世界书（Lorebook）**：仅在最近 3 轮对话命中关键词时动态注入，平时 **0 Token 占用**；
  * **零 Token 沉浸渲染 & 可选轻量原生状态栏**：
    * 客户端零开销实现对话高亮（`「」` / `“”`）、动作斜体（`*...*`）、内心独白折叠及「气泡 / 小说排版」一键切换；
    * 可选轻量状态栏（默认关闭），通过极简 `[STATUS] k=v [/STATUS]` 由原生 SwiftUI 卡片 + 进度条渲染，**自动剥离历史楼层旧状态块**防止上下文膨胀，且自动过滤不进入 TTS 朗读；
  * **通用楼层交互增强**（普通对话与扮演对话均可用）：支持 **重生成并左右切换多版本（Swipe）**、**续写（Continue）**、**就地编辑任意楼层**、**朗读单条消息**与**回溯至指定楼层**。

---

## [v1.4.1] - 2026-12-11

### 新增与修复
* **原生兼容小米 MiMo TTS 与 Chat-Completions Audio 协议**（`OpenAIClient.swift` / `SettingsView.swift`）：
  * 修复小米 MiMo TTS（如 `mimo-v2.5-tts` / `mimo-v2-tts`）调用 `/v1/audio/speech` 返回 **HTTP 404** 的问题；
  * 新增 **「自动识别 / 标准 `/audio/speech` / 小米 MiMo Chat Audio」** 协议选项，遇到 `xiaomimimo` 端点、`mimo` 模型或 `/audio/speech` 返回 404 时，自动切换为 `POST /v1/chat/completions` + `audio: { voice, format: "wav" }` 并解码 `choices[0].message.audio.data` Base64 音频播放；
  * 内置小米 MiMo 官方音色预设菜单（`mimo_default`、`茉莉`、`冰糖`、`苏打`、`白桦`、`Mia`、`Chloe`、`Milo`、`Dean`）与可选「语气风格指令」输入框，点选 MiMo 模型时自动把默认的 `nova` 切换为 `茉莉`。

---

## [v1.4.0] - 2026-12-11

### 新增
* **内置端侧离线神经 TTS 引擎（Kokoro-82M v1.1 · 103 种中英真人音色）**（`KokoroTTSEngine.swift`）：
  * 通过 SwiftPM 接入 `k2-fsa/sherpa-onnx` (`v2.0.4`) 官方 iOS 静态库；
  * 支持 App 内一键直下 `csukuangfj/kokoro-int8-multi-lang-v1_1` 所需的 8 个精简文件（共约 **176 MB**，无需 `espeak-ng-data`、无需解压 `.tar.bz2`，支持 `hf-mirror.com` 国内镜像加速）；
  * 内置精选中文温柔女声 / 甜美女声 / 知性女声 / 磁性男声 / 英文音色，并支持 `0–102` 全部音色编号微调、语速调节、独立试听与一键释放语音内存；
  * 运行内存仅 ~200–300 MB，可与 35B MoE 大模型在 12 GB iPhone 上完全离线共存，彻底告别苹果系统机械音。
* **对话页顶部显式语音引擎胶囊与一键切换**：
  * 顶部栏直接显示当前语音状态（`Kokoro` / `在线语音` / `系统语音` / `静音`），底部遥测条同步标注；
  * 点击胶囊弹出快捷菜单，可当场一键切换三种朗读引擎、静音或立即打断朗读，无需跳转设置页。
* **在线兼容 TTS 专属直连试听与智能回落链**：
  * 在线 TTS 配置块内新增独立「试听在线 TTS」按钮（直连测试不偷偷回落，实时展示成功提示或精确报错信息）；
  * 在线 TTS 断网/报错自动回落时，若已安装 Kokoro 语音包则**优先无缝回落至 Kokoro 离线神经音色**，否则兜底至系统离线音色。

### 优化
* `scripts/build_ipa.sh` 统一对 `Frameworks/` 目录下所有嵌入框架执行签名，确保 `SherpaOnnxC.framework`、`onnxruntime.framework` 与 `PocketQwenNative.framework` 均完整签名。

---

## [v1.3.0] - 2026-12-11

### 新增
* **正式中文命名与独立开源仓库整理**：应用更名为 **灵穹（LingQiong）**，仓库自包含 `Packages/PocketQwen` 与一键脚本 `scripts/build_ipa.sh`，克隆即可独立编译，无外部路径依赖（保留原 Bundle ID 以支持无缝覆盖升级）。
* **Hugging Face 多线程断点续传下载器**（`HFModelDownloader.swift` / `HFDownloaderView.swift`）：
  * 支持 1–8 线程（16 MB 分块 HTTP Range）并发直写磁盘，低内存占用；
  * 支持持久化分片进度（`.state.json`），支持随时暂停、杀后台重开断点续传与单分片自动重试；
  * 自动将多分片 `.gguf` 按量化档位分组一键下载，内置热门 Qwen4-35B-A3B 去审查仓库快捷列表；
  * 支持官方源与国内镜像 `hf-mirror.com` 一键切换及可选 HF Token。
* **白天 / 夜间 / 跟随系统三套自适应配色**（`Theme.swift`）：全面替换静态深色文字为 `UIColor` 动态色彩，支持浅色晴空与夜间极光无缝切换。
* **通用 OpenAI 兼容 API 与 TTS 标准流程**（`SettingsView.swift`）：
  * 重构为「端点 → Key → 拉取 `/models` → 带搜索框点选自动填入 → 显式保存反馈」标准闭环；
  * 在线兼容 TTS 独立支持端点、Key（支持一键复用云端配置）、拉取并优先置顶语音类模型、点选自动填入、音色名配置与显式保存。

### 优化与修复
* **修复左下角拍照与图库图标未对齐问题**：统一底部操作栏所有按钮为 `36×36` 圆形玻璃控件并水平居中对齐。
* **优化设置页「本地离线 / 云端 API」切换体验**：顶部升级为高区分度渐变模式卡片，切换后下方表单动态切换对应引擎配置。

---

## [v1.2.0] - 2026-12-11

### 新增
* **全新暗夜紫粉霓虹极光 UI**（`Theme.swift`）：发光圆形徽标、紫粉渐变用户气泡、磨砂紫边 AI 气泡、首页快捷提示卡片与底部实时遥测条（速度、剩余内存 `os_proc_available_memory`、机身温度状态）。
* **Markdown 富文本与 `<think>` 折叠渲染器**：支持标题、列表、行内样式、代码块语法标签与一键复制，自动折叠展示本地 Qwen4 思考过程与云端 `reasoning_content`。
* **标准 OpenAI 兼容云端客户端**（`OpenAIClient.swift`）：支持云端 SSE 流式对话、多模态发图识图、`/models` 模型列表拉取以及 `/images/generations` 云端 AI 生图（兼容 `b64_json` 与 `url` 返回并支持保存到系统相册）。
* **离线/在线混合 TTS 引擎升级**（`VoiceManager.swift`）：支持枚举并点选试听 iPhone 本机全部离线音色；支持在线兼容 TTS 并发按句排队播放，并支持断网/报错自动无缝回落到离线音色。
* **多会话历史持久化与相机直拍**（`ConversationStore.swift` / `CameraPicker.swift`）：JSON 本地持久化多会话记录与媒体文件，新增常用 System Prompt 人设预设。

---

## [v1.1.3] - 2026-12-10

### 优化
* **模型管理精细化删除与移除**：为每个已选文本 GGUF 分片补齐单独「移除」按钮，并为本地 `Documents` 目录下的每个模型文件新增「删除」按钮与左滑删除（带二次确认弹窗），便于后续换高量化版本时释放手机空间。

---

## [v1.1.2] - 2026-12-10

### 修复（真机崩溃定位）
* **修复点击麦克风按钮触发 Swift 6 并发断言闪退（`SIGTRAP`）**：
  * **现象**：在 iPhone Duo 真机上点击麦克风申请权限时立即崩溃，崩溃日志 `PocketQwen4-2026-12-10-234646.ips` 指向 `_dispatch_assert_queue_fail` ← `_swift_task_checkIsolatedSwift` ← `VoiceManager.requestPermissions()`。
  * **根因**：Swift 6 严格并发模式下，`@MainActor` 类内创建的 Objective-C 回调闭包会自动继承主线程执行器检查，而 `TCC` 权限回调、`AVAudioInputNode.installTap` 音频实时线程与 `SFSpeechRecognizer.recognitionTask` 回调均在后台线程触发。
  * **修复**：将三处系统回调全部抽取为 `nonisolated static` 桥接方法，并在启动音频采集前增加 `sampleRate > 0 && channelCount > 0` 防护。

---

## [v1.1.1] - 2026-12-10

### 修复（上游引擎关键 Bug 修复）
* **修复 `IQ2_XS` 等小体积 MoE 量化模型预加载即闪退（`SIGSEGV`）**：
  * **现象**：在 iPhone Duo 上加载 `AtomicChat/Qwen4-35B-A3B-Uncensored-AD-IQ2_XS`（双分片 24.2 GB）时稳定崩溃于 `llama_model_loader::load_all_data` → `_platform_memmove`，错误地址固定为 `0x70199fd320`（恰好对应 `output_hc_norm.weight` 偏移 `0x199fd320`）。
  * **根因**：上游 `models/qwen4exp.cpp` 在跳过流式专家张量时先调用 `create_tensor(..., TENSOR_SKIP)` 从 `ml.size_data` 减去了专家字节数，紧接着又调用 `ml.weights_map.erase(label)` 将其移出 `weights_map`，导致 `init_mappings()` 汇总总字节数时少加一次（双重扣减）。在 `IQ3_S/Q4_K_M` 中因专家体积大于常驻权重导致 `size_t` 下溢成极大值而侥幸躲过；但在 `IQ2_XS` 中 `size_data` 缩水至 ~3.1 GB，加载完 CPU 上下文（11 GB PLE 表）后触发 `size_done >= size_data`，提前将 `00001` 文件 `munmap`，随后 GPU 上下文首张张量读取即触发段错误。
  * **修复**：在 `models/qwen4exp.cpp` 中补回 `ml.size_data += entry->tensor_bytes;`（见 [patches/qwen4exp-size-data-fix.patch](patches/qwen4exp-size-data-fix.patch)），重新交叉编译 `ios-arm64` 版 `PocketQwenNative.framework` 后，真机预加载与推理彻底恢复正常。

---

## [v1.1.0] - 2026-12-10

### 新增
* **全离线语音对话初版**：接入 iOS 设备端 `SFSpeechRecognizer` 与流式分句 `AVSpeechSynthesizer`，支持静默自动发送与免提连续对话。
* **全新定制 App 图标**：使用 CoreGraphics + CoreImage 渲染 1024×1024 极光星环晶球图标并编译进 `Assets.car`。

---

## [v1.0.0] - 2026-12-10

### 初始发布
* 摆脱 Flutter 依赖，从零构建纯原生 SwiftUI + XcodeGen (`Swift 6`) iOS 客户端。
* 集成 `PocketQwenNative.xcframework`（`llama.cpp` + `qwen4exp` + 专家流式 + 张量懒加载 + Metal 4.0 `.metallib`）。
* 实现本地 `Documents` 自动扫描分片 GGUF、文件 App 安全书签零拷贝导入、流式文本生成、视觉 `mmproj` 识图、参数配置以及 `increased-memory-limit` 权限集成。
