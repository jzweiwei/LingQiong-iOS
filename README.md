<p align="center">
  <img src="docs/app-icon.png" alt="灵穹 LingQiong App Icon" width="128" style="border-radius: 28px;" />
</p>

<h1 align="center">灵穹 · LingQiong</h1>

<p align="center">
  <strong>纯原生 SwiftUI 打造的 iPhone 离线 35B MoE 大模型与云端混合 AI 助手</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2018%2B-blueviolet?style=flat-square" alt="iOS 18+" />
  <img src="https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?style=flat-square" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Engine-llama.cpp%20%2B%20MoE%20Streaming-0ea5e9?style=flat-square" alt="Engine" />
  <img src="https://img.shields.io/badge/Model-Qwen4--35B--A3B%20GGUF-ec4899?style=flat-square" alt="Qwen4-35B-A3B" />
  <img src="https://img.shields.io/badge/License-Apache%202.0-22c55e?style=flat-square" alt="Apache 2.0" />
</p>

<p align="center">
  <a href="#核心特性">核心特性</a> ·
  <a href="#快速开始与编译">快速编译</a> ·
  <a href="#模型推荐与下载">模型推荐</a> ·
  <a href="ARCHITECTURE.md">系统架构</a> ·
  <a href="CHANGELOG.md">迭代记录</a> ·
  <a href="ROADMAP.md">设计路线图</a>
</p>

---

**灵穹（LingQiong）** 是一款专为大内存 iPhone（如 12 GB 内存的 iPhone 17 Pro / iPhone Duo 等机型）打造的**零 Flutter 依赖、纯 SwiftUI 原生端侧 AI 客户端**。

通过底层集成修复后的 **`llama.cpp` + Qwen4 (`qwen4exp`) + 专家流式读取 + 懒加载张量引擎**，灵穹可以将 **24–37 GB 的 35B MoE 大模型（支持全系列去审查 / 原版分片 GGUF + 多模态视觉 `mmproj`）**直接装进手机完全离线运行；同时无缝支持**离线/在线双模式语音对话**与**标准 OpenAI 兼容云端 API（对话 / 识图 / 生图）**。

---

## 核心特性

### 1. 掌中 35B 离线大模型（完全断网可用）
* **通吃所有 `qwen4exp` GGUF**：自由加载单文件或多分片 GGUF（如 `IQ2_XS`、`UD-IQ3_S`、`UD-Q4_K_M`）与配套视觉投影器 `mmproj`，无需格式转换、不锁定单一仓库。
* **深度修复上游崩溃缺陷**：内置补丁 [patches/qwen4exp-size-data-fix.patch](patches/qwen4exp-size-data-fix.patch)，彻底修复 `llama.cpp` 专家流式跳过逻辑中 `size_data` 重复扣减导致小体积量化（如 `IQ2_XS`）在预加载时提前 `munmap` 引发 `SIGSEGV` 的隐蔽 Bug。
* **超长上下文与实时遥测**：支持最高 **128K** 实验上下文（64K 以下 FP16 KV Cache，128K 自动切换 8-bit KV Cache）；底部状态栏实时显示推理速度（`tok/s`）、首字延迟（TTFT）、剩余可用内存（`os_proc_available_memory`）与机身温度档位。
* **多模态拍照识图**：支持直接调用相机拍照或从相册选图，结合 `mmproj` 在飞行模式下完成离线视觉问答。

### 2. 内置 Hugging Face 多线程断点续传下载器
* **1–8 线程并发分块（16 MB HTTP Range）直写磁盘**：下载 30+ GB 模型全程低内存占用，不爆 RAM。
* **真正可暂停与杀后台续传**：持久化分片完成记录，网络中断、手动暂停或重开 App 均可从断点无缝继续。
* **智能分片聚合 + 国内镜像加速**：自动将 `00001-of-00002` 等分片归组一键下载，支持 `huggingface.co` 与 `hf-mirror.com` 镜像一键切换及可选 HF Token，内置热门去审查 Qwen4 仓库快捷列表。

### 3. 三引擎离线 / 在线混合语音对话（内置 Kokoro v1.1 真人离线音色）
* **离线设备端语音识别**：调用 iOS 本地 `SFSpeechRecognizer`（`requiresOnDeviceRecognition`），支持静默停顿自动发送、免提连续多轮语音对话。
* **边生成边分句朗读**：自动过滤 `<think>...</think>` 思考过程与 Markdown 符号，按句流式播报；对话页顶部直接显示当前语音状态胶囊（`Kokoro` / `在线语音` / `系统语音` / `静音`），点一下随时切换。
* **三档引擎自由切换 + 智能离线回落**：
  * **离线神经 TTS（Kokoro v1.1 · 推荐）**：集成 `sherpa-onnx v2.0.4`，App 内一键下载 ~176 MB 语音包（支持 `hf-mirror.com`），内置 **103 种中英文真人级音色**，飞行模式下彻底告别苹果机械音；
  * **在线兼容 TTS API**：标准「端点 → Key → 拉取模型 → 拉取可用音色 → 保存 + 独立直连试听」流程，自动适配标准 `/audio/speech`、**小米 MiMo Chat-Audio**（含 `voicedesign`）与 **Google Gemini TTS**（含 `/v1beta/voices` 读取），支持常用音色记忆，**断网或报错自动优先回落至 Kokoro 离线神经音色**；
  * **苹果系统离线音色**：列出本机全部系统音色并支持试听，作为零体积兜底方案。

### 4. 可选「角色与酒馆模式」（默认不打扰，按需开启）
* **保持纯净助手定位**：日常新建对话始终是干净的 AI 助手；需要离线互动扮演时，随时从菜单打开「角色工坊」一键开启。
* **SillyTavern 角色卡导入**：原生解析 PNG（`chara`/`ccv3`）与 JSON 角色卡（含头像与内置世界书），支持自定义角色卡、我的人设（`{{char}}`/`{{user}}`）、专属绑定音色与聊天背景图。
* **零 Token 客户端排版 + 可选轻量状态栏**：纯端侧实现对话分色高亮、动作斜体、小说排版切换；轻量 `[STATUS]` 原生卡片渲染自动剥离历史旧状态、不占上下文且不被 TTS 误读；并支持关键词世界书与重生成 Swipe / 续写 / 编辑 / 回溯操作。

### 5. 标准 OpenAI 兼容云端扩展（对话 · 识图 · 生图）
* 顶部一键在 **「本地离线 Qwen4」** 与 **「云端兼容 API」** 之间切换，支持任意 OpenAI 兼容中转、DeepSeek、硅基流动、OpenRouter 等。
* 支持一键拉取 `/models` 并带搜索框点选自动填入对话模型与生图模型。
* 支持云端流式对话（自动折叠 `reasoning_content`）、多模态发图、以及 `/images/generations` 云端 AI 生图（`/img 描述词` 或顶部魔法棒入口，支持保存到系统相册）。

### 5. 原生美学与实用体验
* **白天晴空 / 夜间极光 / 跟随系统** 三套自适应配色，夜间采用深邃暗夜底色 + 紫粉霓虹极光质感。
* **Markdown 富文本渲染**：原生支持标题、列表、粗斜体、语法代码块一键复制以及 `<think>` 思考过程折叠卡片。
* **多会话持久化 + 人设预设**：本地 JSON 持久化所有历史会话与图片，内置常用 System Prompt 预设。

---

## 运行环境要求

* **硬件设备**：建议 **12 GB 内存及以上 iPhone**（已在 iPhone Duo `iPhone19,4` 12 GB 实机验证通过），剩余存储空间 **30–45 GB**。
* **系统版本**：iOS 18.0+（推荐使用 Xcode 16+ / 26+ / 27+ 编译）。
* **开发者权限**：运行 35B MoE 需开启 `com.apple.developer.kernel.increased-memory-limit` 权限（需要付费 Apple Developer 证书或含该权限的描述文件）。

---

## 快速开始与编译

本仓库已自包含修复后的 `Packages/PocketQwen`（含 `PocketQwenNative.xcframework` 与 Metal 4.0 `.metallib`），**无需安装 Flutter，无需安装 Zig，克隆即可直接编译**。

### 前置工具（macOS）
```bash
brew install xcodegen
```

### 方式一：一键脚本打 `.ipa`（适用于自签名工具安装）
```bash
git clone https://github.com/jzweiwei/LingQiong-iOS.git
cd LingQiong-iOS
./scripts/build_ipa.sh
# 产物位置：build/LingQiong.ipa（已内嵌 increased-memory-limit 权限声明）
```
拿到 `.ipa` 后，使用你的签名工具配合含 `Increased Memory Limit` 的付费开发者证书重签安装即可。

### 方式二：Xcode 直接编译真机运行
```bash
git clone https://github.com/jzweiwei/LingQiong-iOS.git
cd LingQiong-iOS
xcodegen generate
open PocketQwen4.xcodeproj
```
1. 在 Xcode 中选中 `PocketQwen4` Target → **Signing & Capabilities**；
2. 选择你的付费开发者 **Team**，将 **Bundle Identifier** 改为你的唯一 ID（`Increased Memory Limit` 已预先配置好）；
3. 连接 iPhone 真机，按 `Cmd + R` 运行。

> **覆盖安装不丢模型说明**：后续升级版本时，只要保持**相同的 Bundle ID 与签名证书**直接覆盖安装，已导入 `Documents` 的几十 GB 模型文件和历史对话均会完整保留。

---

## 模型推荐与下载

在 App 的 **「模型 → Hugging Face 下载」** 中可直接一键拉取以下 `qwen4exp` GGUF 模型（或通过 Finder 拖入手机的 **我的 iPhone → 灵穹** 文件夹）：

| 量化档位 | 文本体积 | 视觉 `mmproj` | 推荐场景（12 GB 内存机型） |
| :--- | ---: | ---: | :--- |
| `AD-IQ2_XS` | ~24.2 GB | ~0.9 GB | 极省空间尝鲜，加载与流式切换最快 |
| **`UD-IQ3_S`（推荐平衡）** | **~30.8 GB** | **~0.9 GB** | **空间、速度与智商综合平衡最佳** |
| **`UD-Q4_K_M`（推荐高质）** | **~36.2 GB** | **~0.9 GB** | **最高日常问答、代码与长文质量** |

* 推荐去审查仓库：`AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF`、`OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF`、`SC117/Qwen4-35B-A3B-abliterated-UD-GGUF`
* 推荐原版仓库：`unsloth/Qwen4-35B-A3B-GGUF`

---

## 仓库目录结构

```text
LingQiong-iOS/
├── project.yml                         # XcodeGen 工程声明（Swift 6 / iOS 18+）
├── PocketQwen4.entitlements            # increased-memory-limit 权限声明
├── Sources/
│   ├── PocketQwen4App.swift            # SwiftUI App 入口
│   ├── ContentView.swift               # 对话主页、历史会话、生图弹窗、本地模型管理
│   ├── SettingsView.swift              # 主题切换、动态模式配置、标准 API/TTS 流程
│   ├── HFDownloaderView.swift          # Hugging Face 下载器界面
│   ├── Theme.swift                     # 自适应白天/夜间配色与 Markdown/<think> 渲染器
│   ├── ChatViewModel.swift             # 本地/云端统一推理状态机与遥测监控
│   ├── ModelManager.swift              # 本地 Documents 扫描与安全书签零拷贝管理
│   ├── HFModelDownloader.swift         # 16MB 分块多线程 HTTP Range 断点续传引擎
│   ├── OpenAIClient.swift              # 标准 OpenAI 兼容对话/识图/生图/TTS 客户端
│   ├── VoiceManager.swift              # 设备端离线 STT + 三引擎流式 TTS（Kokoro/在线/系统）
│   ├── KokoroTTSEngine.swift           # sherpa-onnx Kokoro v1.1 离线神经语音下载与合成引擎
│   ├── ConversationStore.swift         # 本地多会话与媒体持久化 + 相册保存
│   ├── CameraPicker.swift              # 系统相机拍照桥接
│   └── AppSettings.swift               # 配置持久化与人设预设
├── Packages/PocketQwen/                # 独立封装的 SwiftPM 与补丁版 XCFramework
├── patches/                            # 上游 llama.cpp 关键修复补丁
├── scripts/build_ipa.sh                # 一键构建与 IPA 打包脚本
├── ARCHITECTURE.md                     # 系统架构与数据流设计文档
├── CHANGELOG.md                        # 完整版本迭代与真机排障记录
├── ROADMAP.md                          # 产品与引擎演进路线图
├── LICENSE                             # Apache-2.0 开源协议
└── NOTICE                              # 第三方组件与上游致谢声明
```

---

## 致谢与协议

* 本项目应用层代码采用 [Apache-2.0](LICENSE) 协议开源。
* 底层端侧推理引擎与 `PocketQwen` 桥接基于 [Corvelis/Qwen4-iPhone](https://github.com/Corvelis/Qwen4-iPhone)（Apache-2.0），其内含 [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp)（MIT）、[tc-mb/llama.cpp-omni](https://github.com/tc-mb/llama.cpp-omni) 专家流式实现以及 Qwen4 架构支持，详见 [NOTICE](NOTICE)。
* 模型权重版权归属 Qwen Team 及各社区量化作者所有，本仓库不包含任何模型权重文件。
