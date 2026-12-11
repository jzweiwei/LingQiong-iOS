import SwiftUI

struct HFDownloaderSectionView: View {
    @ObservedObject var downloader: HFModelDownloader
    @ObservedObject var modelManager: ModelManager

    @State private var showAdvancedConfig = false

    var body: some View {
        List {
            // 1. Active / pending download queue pinned at the very top (only shown when non-empty)
            if !downloader.tasks.isEmpty {
                Section {
                    ForEach(downloader.tasks) { task in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Text(task.file.localFileName)
                                    .font(.caption.weight(.bold))
                                    .lineLimit(1)
                                Spacer()
                                Text(String(format: "%.1f%%", task.progress * 100))
                                    .font(.caption.monospaced().weight(.bold))
                                    .foregroundStyle(phaseColor(task.phase))
                                Text(task.phase.rawValue)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(phaseColor(task.phase), in: Capsule())
                            }

                            ProgressView(value: task.progress)
                                .tint(task.phase == .failed ? .red : AetherTheme.hotPink)

                            HStack {
                                Text(task.formattedProgress)
                                Spacer()
                                if task.phase == .downloading {
                                    Text("\(task.formattedSpeed) · \(task.formattedETA)")
                                        .foregroundStyle(AetherTheme.hotPink)
                                } else if task.phase == .queued {
                                    Text("等待前序任务完成...")
                                }
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)

                            if let err = task.errorMessage {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }

                            HStack(spacing: 10) {
                                if task.phase == .downloading || task.phase == .queued {
                                    Button("暂停") {
                                        downloader.pauseTask(id: task.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.caption)
                                } else if task.phase == .paused || task.phase == .failed {
                                    Button("继续续传") {
                                        downloader.resumeTask(id: task.id)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(AetherTheme.electricViolet)
                                    .font(.caption)
                                }

                                if task.phase != .completed {
                                    Button("取消并清理", role: .destructive) {
                                        downloader.cancelAndDeleteTask(id: task.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.caption)
                                } else {
                                    Button("一键加载此模型") {
                                        modelManager.scanDocuments(autoSelectIfEmpty: false)
                                        modelManager.applyDocumentsSelection()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.green)
                                    .font(.caption)
                                }
                            }
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("下载进度队列（保持亮屏 · 断点续传）")
                }
            }

            // 2. Compact Repo Picker + Fetch Section (no giant wall of cards)
            Section {
                HStack {
                    Text("可用存储 \(downloader.freeDiskSpaceString)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        ForEach(HFRepoPreset.curated) { preset in
                            Button {
                                downloader.repoInput = preset.repo
                                downloader.fetchRepo()
                            } label: {
                                Text("\(preset.repo)\n\(preset.subtitle)")
                            }
                        }
                    } label: {
                        Label("推荐去审查仓库 ▾", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AetherTheme.hotPink)
                    }
                }

                TextField("输入仓库 ID，如 nokeepai/Qwen4-35B-A3B-Unbound-GGUF", text: $downloader.repoInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)

                Button {
                    downloader.fetchRepo()
                } label: {
                    HStack {
                        Label("拉取仓库 GGUF 文件列表", systemImage: "arrow.down.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if downloader.isFetchingRepo {
                            ProgressView()
                        }
                    }
                }
                .disabled(downloader.isFetchingRepo)

                if let notice = downloader.fetchNotice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if let err = downloader.fetchError {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                        Button(downloader.useMirror ? "切换至官方直连 (huggingface.co) 重试" : "切换至国内镜像 (hf-mirror.com) 重试") {
                            downloader.useMirror.toggle()
                            downloader.fetchRepo()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(AetherTheme.hotPink)
                    }
                }

                DisclosureGroup(isExpanded: $showAdvancedConfig) {
                    Picker("连接源（失败自动容灾切换）", selection: $downloader.useMirror) {
                        Text("官方直连 (huggingface.co · 小火箭推荐)").tag(false)
                        Text("国内镜像 (hf-mirror.com)").tag(true)
                    }
                    .font(.caption)

                    Stepper("并发线程数: \(downloader.threadCount) 线程", value: $downloader.threadCount, in: 1...8)
                        .font(.caption)

                    SecureField("HF Token（公开模型留空即可）", text: $downloader.hfToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.caption)
                } label: {
                    HStack {
                        Text("连接源与高级设置")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(downloader.useMirror ? "镜像" : "直连") · \(downloader.threadCount) 线程")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Hugging Face 模型下载")
            }

            // 3. Fetched Quantization Groups (with inline live progress bar per group)
            if !downloader.groups.isEmpty {
                Section("可选量化版本 (\(downloader.groups.count) 组)") {
                    ForEach(downloader.groups) { group in
                        let allDone = group.files.allSatisfy { downloader.isAlreadyDownloaded($0) }
                        let anyResume = group.files.contains { downloader.hasPartialResume($0) }
                        let groupProgress = downloader.groupProgressInfo(for: group)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Image(systemName: group.isVision ? "eye.fill" : "cube.box.fill")
                                    .foregroundStyle(group.isVision ? AetherTheme.cyanGlow : AetherTheme.lavender)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(2)
                                    Text("\(group.files.count) 个文件 · \(group.formattedSize)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if allDone {
                                    Label("已入库", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.green)
                                } else if let gp = groupProgress, gp.activePhase == .downloading || gp.activePhase == .queued {
                                    let pct = gp.total > 0 ? Double(gp.downloaded) / Double(gp.total) * 100 : 0
                                    Text(gp.activePhase == .downloading ? String(format: "%.1f%%", pct) : "排队中")
                                        .font(.caption.monospaced().weight(.bold))
                                        .foregroundStyle(AetherTheme.hotPink)
                                } else {
                                    Button(anyResume ? "续传" : "下载") {
                                        downloader.enqueue(group: group)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(AetherTheme.hotPink)
                                    .font(.caption.weight(.semibold))
                                }
                            }

                            if let gp = groupProgress, !allDone, gp.total > 0 {
                                let frac = min(max(Double(gp.downloaded) / Double(gp.total), 0), 1)
                                ProgressView(value: frac)
                                    .tint(phaseColor(gp.activePhase))
                                HStack {
                                    let doneStr = ByteCountFormatter.string(fromByteCount: gp.downloaded, countStyle: .file)
                                    let totalStr = ByteCountFormatter.string(fromByteCount: gp.total, countStyle: .file)
                                    Text("\(doneStr) / \(totalStr)")
                                    Spacer()
                                    if gp.activePhase == .downloading && gp.speed > 1024 {
                                        let mb = gp.speed / (1024 * 1024)
                                        Text(mb >= 1 ? String(format: "%.1f MB/s", mb) : String(format: "%.0f KB/s", gp.speed / 1024))
                                            .foregroundStyle(AetherTheme.hotPink)
                                    } else {
                                        Text(gp.activePhase.rawValue)
                                    }
                                }
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private func phaseColor(_ phase: HFDownloadTaskState.Phase) -> Color {
        switch phase {
        case .downloading: return AetherTheme.hotPink
        case .queued: return AetherTheme.lavender
        case .paused: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }
}
