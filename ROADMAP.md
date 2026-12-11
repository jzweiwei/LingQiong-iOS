# 设计与演进路线图 · ROADMAP

**灵穹（LingQiong）** 的长期目标是成为 iOS 端最稳定、自由度最高且兼具美学质感的**大参数 MoE 本地离线 + 云端混合 AI 工作台**。

---

## Phase 1：端侧基石与稳定性（已完成 ✅）
- [x] 纯 SwiftUI + Swift 6 原生工程（零 Flutter / Zig 构建门槛）
- [x] 集成 `llama.cpp` + `qwen4exp` 专家流式与张量懒加载引擎（`PocketQwenNative.xcframework`）
- [x] 真机排查并修复 `qwen4exp.cpp` `size_data` 双重扣减导致的 `IQ2_XS` 预加载段错误
- [x] 支持本地 `Documents` 扫描与「文件」App 安全书签零拷贝导入多分片 GGUF + `mmproj`
- [x] 适配 `com.apple.developer.kernel.increased-memory-limit` 释放 12 GB 机型内存上限

## Phase 2：交互美学、混合语音与云端互联（已完成 ✅）
- [x] 自适应「夜间极光 / 白天晴空 / 跟随系统」主题与定制 1024px 图标
- [x] 原生 Markdown 渲染、代码块一键复制与 `<think>` 思考过程折叠卡片
- [x] 离线设备端语音识别 + 离线多音色选择/试听 + 在线 OpenAI 兼容 TTS（断网自动回落）
- [x] 标准 OpenAI 兼容云端 API：端点 / Key / `/models` 搜索点选自动填入 / 保存 / 对话 / 识图 / 生图
- [x] 内置 Hugging Face 多线程（1–8 线程 16 MB Range）可断点续传下载器 + 国内镜像支持
- [x] 多会话本地持久化、图片保存到相册、实时内存/温度/速度遥测

## Phase 3：端侧生态与交互深化（进行中 🚧）
- [x] **离线神经网络 TTS 引擎（端侧真人音色）**
  - 已于 `v1.4.0` 集成 `sherpa-onnx v2.0.4` + **Kokoro-82M v1.1**（~176 MB，103 种中英文真人音色，支持国内镜像直下与在线 TTS 断网优先回落），飞行模式下彻底告别苹果机械音。
- [ ] **本地工具调用（On-Device Tool Calling）**
  - 解析 Qwen4 `<tool_call>` 协议，安全接入本地 JavaScriptCore 计算、系统日历/提醒事项、剪贴板、快捷指令以及可选的联网网页抓取。
- [ ] **多配置档（API Profiles）管理**
  - 支持保存多组云端兼容端点配置（如 DeepSeek、硅基流动、自建中转站、本地 Mac LAN 引擎），在对话页一键切换不同云端/局域网模型。
- [ ] **会话导出与全文检索**
  - 支持将对话导出为 Markdown / JSON，支持历史会话关键词检索与单条消息重新生成/编辑。
- [ ] **后台 `URLSession` 锁屏下载增强**
  - 在现有前台多线程分块引擎基础上，增加可选的 iOS 后台 `URLSession` 下载模式，支持锁屏持续下载大体积模型。

## Phase 4：底层引擎与极致性能探索（长期研究 🔬）
- [ ] **Qwen4 内置 MTP（Multi-Token Prediction）投机解码**
  - 评估在 `llama.cpp` `qwen4exp` 路径中开启 MTP 预测头与 DeltaNet 双缓冲状态回滚，在 NVMe I/O 受限的手机端将有效解码吞吐提升 40%–50%。
- [ ] **Metal 3/4 `MTLIOCommandQueue` 与频次感知专家缓存（LFU / TinyLFU）**
  - 研究用抗循环扫描污染的频次缓存替换常规 LRU，降低 40 层 × 8 专家循环遍历导致的缓存抖动，进一步压低 SSD 读取量与机身发热。
- [ ] **多架构端侧拓展**
  - 随上游 `llama.cpp` 与 Metal 4 NAX 演进，平滑扩展对新一代端侧混合注意力 MoE 与多模态架构的支持。
