import SwiftUI

struct HFDownloaderSectionView: View {
    @ObservedObject var downloader: HFModelDownloader
    @ObservedObject var modelManager: ModelManager

    var body: some View {
        List {
            // 1. Always pin active / pending download queue to the VERY TOP for immediate progress visibility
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
                    Text("下载进度队列（保持亮屏 · 支持暂停与杀后台续传）")
                }
            }

            // 2. Download Config & Fetch Repo
            Section {
                HStack {
                    Label("手机可用存储", systemImage: "internaldrive")
                    Spacer()
                    Text(downloader.freeDiskSpaceString)
                        .font(.subheadline.monospaced().weight(.semibold))
                        .foregroundStyle(AetherTheme.lavender)
                }

                Toggle("使用国内镜像加速 (hf-mirror.com)", isOn: $downloader.useMirror)

                Stepper("多线程并发数: \(downloader.threadCount) 线程", value: $downloader.threadCount, in: 1...8)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Hugging Face 仓库 ID")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("owner/repo", text: $downloader.repoInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                SecureField("HF Token（公开模型留空即可）", text: $downloader.hfToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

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
                        Button(downloader.useMirror ? "切换至官方源 huggingface.co 重试" : "切换至国内镜像 hf-mirror.com 重试") {
                            downloader.useMirror.toggle()
                            downloader.fetchRepo()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(AetherTheme.hotPink)
                    }
                }
            } header: {
                Text("下载配置（16MB 分块 · 自动镜像容灾 · 断点续传）")
            }

            // 3. Fetched Quantization Groups (with inline live progress bar per group!)
            if !downloader.groups.isEmpty {
                Section("仓库可选量化版本 (\(downloader.groups.count) 组)") {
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

            // 4. Recommended Uncensored Qwen4 Repos
            Section("推荐去审查 Qwen4-35B-A3B 仓库（点选即拉取）") {
                ForEach(HFRepoPreset.curated) { preset in
                    Button {
                        downloader.repoInput = preset.repo
                        downloader.fetchRepo()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.repo)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(AetherTheme.textPrimary)
                                Text(preset.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right.circle")
                                .foregroundStyle(AetherTheme.hotPink)
                        }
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
