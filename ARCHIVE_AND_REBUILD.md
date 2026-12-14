# PocketQwen4App（LingQiong iOS）归档与重建说明

> 整理日期：2026-12-14

## 1. 项目概览与当前状态
- **项目定位**：面向 iPhone 的本地 Qwen4-35B GGUF 推理客户端（LingQiong iOS），支持原生 Fish Audio TTS 协议、引擎列表与 `/model` 语音选择。
- **Git 远端**：`https://github.com/jzweiwei/LingQiong-iOS.git`（分支 `main`，工作区干净）
- **最新提交**：`feat(v1.7.1): native Fish Audio TTS protocol, engine list, and /model voice picker`（2026-12-11）
- **配套模型位置**：原本地 `Qwen4-GGUF-Ready` 已清理，本地大模型统一存放于外置盘 `/Volumes/DATA/本地大模型数据包/Qwen4-35B/`。

## 2. 已归档至移动硬盘的内容
- **归档路径**：`/Volumes/DATA/AI_Archive/Google/PocketQwen4App/releases/`
- **内容**：原散落在 `/Users/weiwei/AI/Google/` 根目录的 10 个历史版本安装包（共 226 MB）：
  - `LingQiong-v1.3.0.ipa` ~ `LingQiong-v1.7.1.ipa`

## 3. 已清理的本地缓存（可无损重建）
- `build/`（476 MB，Xcode DerivedData 与 IPA 打包临时目录）

## 4. 一键恢复与重新编译
```bash
cd /Users/weiwei/AI/Google/PocketQwen4App
# 直接调用内置打包脚本（自动执行 xcodegen generate + xcodebuild Release arm64 + 打包 IPA）
bash scripts/build_ipa.sh
# 或指定输出路径：
bash scripts/build_ipa.sh ./build/LingQiong-custom.ipa
```
> 依赖工具：Xcode、`xcodegen`。本机已完整保留 `Sources/`、`Packages/`、`project.yml`、`PocketQwen4.entitlements`、`scripts/build_ipa.sh`。
