import SwiftUI

struct HFDownloaderSectionView: View {
    @ObservedObject var downloader: HFModelDownloader
    @ObservedObject var modelManager: ModelManager

    var body: some View {
        List {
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

                if let err = downloader.fetchError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("下载配置（16MB 分块 · 多线程 · 断点续传）")
            }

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

            if !downloader.tasks.isEmpty {
                Section("下载队列（支持随时暂停与杀后台续传）") {
                    ForEach(downloader.tasks) { task in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(task.file.localFileName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(task.phase.rawValue)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(phaseColor(task.phase))
                            }

                            ProgressView(value: task.progress)
                                .tint(task.phase == .failed ? .red : AetherTheme.hotPink)

                            HStack {
                                Text(task.formattedProgress)
                                Spacer()
                                if task.phase == .downloading {
                                    Text("\(task.formattedSpeed) \(task.formattedETA)")
                                } else {
                                    Text(String(format: "%.1f%%", task.progress * 100))
                                }
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)

                            if let err = task.errorMessage {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }

                            HStack(spacing: 12) {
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
                }
            }

            if !downloader.groups.isEmpty {
                Section("仓库可选量化版本 (\(downloader.groups.count) 组)") {
                    ForEach(downloader.groups) { group in
                        let allDone = group.files.allSatisfy { downloader.isAlreadyDownloaded($0) }
                        let anyResume = group.files.contains { downloader.hasPartialResume($0) }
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
                            } else {
                                Button(anyResume ? "续传" : "下载") {
                                    downloader.enqueue(group: group)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AetherTheme.hotPink)
                                .font(.caption.weight(.semibold))
                            }
                        }
                        .padding(.vertical, 2)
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
