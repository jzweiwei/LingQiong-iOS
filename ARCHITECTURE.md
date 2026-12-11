# 系统架构设计 · ARCHITECTURE

本文档说明 **灵穹（LingQiong）** 的模块分层、端侧 35B MoE 推理内存策略、混合语音回落链路以及多线程断点续传下载机制。

---

## 1. 总体分层架构

```mermaid
flowchart TD
    UI["SwiftUI 表示层<br/>ContentView · SettingsView · HFDownloaderView · Theme"]
    VM["业务与状态编排层<br/>ChatViewModel · ModelManager · AppSettings · ConversationStore"]
    VOICE["混合语音子系统<br/>VoiceManager (离线 STT + 混合 TTS)"]
    CLOUD["云端兼容子系统<br/>OpenAIClient (/models · /chat · /images · /audio/speech)"]
    DL["模型下载子系统<br/>HFModelDownloader (16MB Range 多线程分块)"]
    LOCAL["端侧推理桥接层<br/>PocketQwen (Swift 6) -> PocketQwenNative.xcframework"]
    METAL["底层引擎<br/>llama.cpp + qwen4exp + MoE Expert Streaming + Metal 4.0"]

    UI --> VM
    UI --> VOICE
    UI --> DL
    VM --> LOCAL
    VM --> CLOUD
    VM --> VOICE
    LOCAL --> METAL
    DL -->|"原子落盘至 Documents/"| VM
```

---

## 2. 端侧 35B MoE 如何在 12 GB iPhone 上运行

`Qwen4-35B-A3B` 具有 **35B 总参数 / 3B 激活参数**、**30 层 Gated DeltaNet 线性注意力 + 10 层稀疏全注意力** 以及一块巨大的 **Layer 1 PLE n-gram 查表权重（约 11–19 GB）**。直接全量载入内存会瞬间触发 iOS Jetsam 杀进程。

灵穹底层通过四项机制协同控制内存水位：
1. **常驻稠密主干（Metal GPU）**：将每 token 必经的注意力、DeltaNet、Router、Shared Expert 与 Output Head 载入 GPU 内存。
2. **PLE n-gram 大表懒加载（Lazy Tensor Read）**：保持独立分片（如 `00002-of-00002.gguf`）以随机按需读方式访问，避免把十几 GB 词表全部预读进常驻物理内存。
3. **路由专家流式窗口（Expert Streaming）**：40 层 × 256 个专家不常驻内存，仅按 `os_proc_available_memory()` 动态开辟有界专家缓存窗口（16–32 slots），推理时按需加载激活的 8 个专家。
4. **上游 `size_data` 双重扣减修复**：详见 [patches/qwen4exp-size-data-fix.patch](patches/qwen4exp-size-data-fix.patch)，避免跳过流式专家后误触发提前 `munmap`，确保 `IQ2_XS` / `IQ3_S` / `Q4_K_M` 全量化档位稳定加载。

---

## 3. 混合语音流式管线（在线优先 + 离线兜底）

```mermaid
flowchart LR
    MIC["麦克风离线 STT<br/>SFSpeechRecognizer (nonisolated 桥接)"] -->|"停顿 1.6s 自动提交"| GEN["本地 Qwen4 / 云端 SSE<br/>流式 Token 输出"]
    GEN -->|"过滤 &lt;think&gt; 并按句切分"| ROUTE{"TTS 引擎选择"}
    ROUTE -->|"离线模式"| OFFLINE["AVSpeechSynthesizer<br/>用户指定离线音色"]
    ROUTE -->|"在线兼容模式"| ONLINE["并发请求 /audio/speech<br/>FIFO 队列 -> AVAudioPlayer"]
    ONLINE -->|"断网 / 超时 / HTTP 错误"| OFFLINE
```

* 所有 Objective-C 异步回调（权限、音频采集 tap、识别任务、播放器代理）均经过 `nonisolated` 桥接后显式切回 `@MainActor`，满足 **Swift 6 严格并发安全**。

---

## 4. Hugging Face 多线程断点续传设计

1. **分片规划**：通过 `Range: bytes=0-0` 探测文件总长与 `HTTP 206` 支持，按 **16 MB** 切分任务池。
2. **零拷贝预分配与并发写入**：预先在 `Documents/.hf_downloads/<file>.part` 占位，由 `ChunkCoordinator`（Swift `actor`）向 1–8 个并发 Worker 派发互不重叠的字节区间；每个 Worker 持有独立 `FileHandle`，按 256 KB 缓冲定位写入，避免共享句柄竞争与内存飙升。
3. **断点持久化**：每完成一个 16 MB 分块，原子更新 `<file>.state.json` 记录已完成分块索引；暂停或进程重启后自动恢复队列并跳过已完成分块。
4. **原子入库**：全部分块校验完成后，原子移动至 `Documents/<file>.gguf` 并自动触发 `ModelManager` 刷新。
