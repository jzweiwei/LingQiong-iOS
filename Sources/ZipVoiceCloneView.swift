import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Modal sheet for managing offline ZipVoice zero-shot voice clone samples (Import audio or Live Record 3-10s + Auto-Transcribe).
struct ZipVoiceCloneManagerSheet: View {
    @ObservedObject var zipVoiceManager: ZipVoiceTTSManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var voiceManager: VoiceManager
    @Environment(\.dismiss) private var dismiss

    @State private var showingAudioImporter = false
    @State private var showingNewVoiceSheet = false
    @State private var editingProfile: ZipVoiceProfile?
    @State private var testingProfileID: UUID?
    @State private var statusBanner = ""

    @State private var draftAudioURL: URL?
    @State private var draftName = ""
    @State private var draftRefText = ""

    var body: some View {
        NavigationStack {
            List {
                // Engine install & memory card
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: zipVoiceManager.isInstalled ? "checkmark.seal.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(zipVoiceManager.isInstalled ? .green : AetherTheme.hotPink)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(zipVoiceManager.isInstalled ? "ZipVoice-Distill-INT8 已就绪" : "需先下载 ZipVoice 离线克隆包 (~162 MB)")
                                .font(.subheadline.weight(.semibold))
                            Text("纯 CPU INT8 推理（~300 MB 内存 · 0 GPU 显存占用），与 35B 大模型共存不爆内存")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if zipVoiceManager.isDownloading {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: zipVoiceManager.downloadProgress)
                                .tint(AetherTheme.hotPink)
                            HStack {
                                Text(zipVoiceManager.downloadStatus)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("取消", role: .destructive) {
                                    zipVoiceManager.cancelDownload()
                                }
                                .font(.caption)
                            }
                        }
                    } else if !zipVoiceManager.isInstalled {
                        Toggle("使用代理镜像下载（小火箭直连请关闭）", isOn: $settings.zipVoiceUseProxy)
                            .font(.caption)
                        Button {
                            zipVoiceManager.startDownload(useGitHubProxy: settings.zipVoiceUseProxy)
                        } label: {
                            HStack {
                                Spacer()
                                Label("一键下载 ZipVoice 克隆模型 (~162 MB)", systemImage: "icloud.and.arrow.down.fill")
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                            }
                        }
                        .foregroundStyle(AetherTheme.hotPink)
                    } else {
                        HStack {
                            if zipVoiceManager.isLoadedInMemory {
                                Button("释放语音内存 (~300 MB)") {
                                    zipVoiceManager.unloadEngine()
                                    statusBanner = "已释放 ZipVoice 语音内存"
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            } else {
                                Text("当前未占内存（朗读时自动按需加载）")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("删除模型包", role: .destructive) {
                                zipVoiceManager.deleteModel()
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                    }

                    if !zipVoiceManager.downloadStatus.isEmpty && !zipVoiceManager.isDownloading {
                        Text(zipVoiceManager.downloadStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("离线克隆引擎状态")
                }

                // Add New Clone Sample (Record or Import)
                Section {
                    HStack(spacing: 10) {
                        Button {
                            if zipVoiceManager.isRecordingSample {
                                if let rec = zipVoiceManager.stopSampleRecording() {
                                    draftAudioURL = rec.url
                                    draftName = "我的克隆音色 \(zipVoiceManager.profiles.count + 1)"
                                    draftRefText = ""
                                    showingNewVoiceSheet = true
                                    Task {
                                        let recognized = await zipVoiceManager.autoTranscribeSample(
                                            url: rec.url,
                                            localeIdentifier: settings.voiceLocale
                                        )
                                        if draftRefText.isEmpty && !recognized.isEmpty {
                                            draftRefText = recognized
                                        }
                                    }
                                }
                            } else {
                                Task {
                                    if let err = await zipVoiceManager.startSampleRecording() {
                                        statusBanner = "❌ \(err)"
                                    } else {
                                        statusBanner = "🎙️ 正在录音（建议清晰朗读 4–8 秒）..."
                                    }
                                }
                            }
                        } label: {
                            Label(
                                zipVoiceManager.isRecordingSample
                                    ? String(format: "停止录音 (%.1fs)", zipVoiceManager.recordingSeconds)
                                    : "现录 5 秒样本",
                                systemImage: zipVoiceManager.isRecordingSample ? "stop.circle.fill" : "mic.circle.fill"
                            )
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(zipVoiceManager.isRecordingSample ? .red : AetherTheme.hotPink)

                        Button {
                            showingAudioImporter = true
                        } label: {
                            Label("导入音频样本", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(AetherTheme.electricViolet)
                        .disabled(zipVoiceManager.isRecordingSample)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                } header: {
                    Text("新增克隆音色（支持 WAV / M4A / MP3 自动转 24kHz）")
                } footer: {
                    Text("导入或录制 3–10 秒干净人声后，系统会自动离线识别对应文字，无需手打即可立即克隆。")
                }

                // Saved Cloned Profiles
                Section("已保存的克隆音色 (\(zipVoiceManager.profiles.count))") {
                    if zipVoiceManager.profiles.isEmpty {
                        Text("下载模型包后会自动附带开箱示例音色，也可随时点击上方录制或导入任意音频。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(zipVoiceManager.profiles) { profile in
                            let isActive = (settings.zipVoiceProfileID == profile.id.uuidString)
                                || (settings.zipVoiceProfileID.isEmpty && profile.id == zipVoiceManager.profiles.first?.id)
                            HStack(spacing: 10) {
                                Button {
                                    settings.zipVoiceProfileID = profile.id.uuidString
                                    settings.ttsProvider = .localZipVoice
                                    settings.voiceSpeakReplies = true
                                    statusBanner = "✅ 已切换当前克隆音色：\(profile.name)"
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isActive ? AetherTheme.hotPink : AetherTheme.textMuted)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(profile.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(AetherTheme.textPrimary)
                                                if profile.durationSeconds > 0 {
                                                    Text(String(format: "%.1fs", profile.durationSeconds))
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            Text(profile.referenceText.isEmpty ? "⚠️ 未填写参考文本（点编辑补充）" : "参考文本：\(profile.referenceText)")
                                                .font(.caption2)
                                                .foregroundStyle(profile.referenceText.isEmpty ? .orange : .secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button {
                                    testingProfileID = profile.id
                                    statusBanner = "正在离线克隆合成试听「\(profile.name)」..."
                                    Task {
                                        let msg = await voiceManager.previewZipVoiceTTS(
                                            profile: profile,
                                            speed: settings.zipVoiceSpeed,
                                            numSteps: settings.zipVoiceNumSteps
                                        )
                                        statusBanner = msg
                                        testingProfileID = nil
                                    }
                                } label: {
                                    if testingProfileID == profile.id {
                                        ProgressView().scaleEffect(0.8)
                                    } else {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(AetherTheme.hotPink)
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(!zipVoiceManager.isInstalled || testingProfileID != nil)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("删除", role: .destructive) {
                                    zipVoiceManager.deleteProfile(profile)
                                }
                                Button("编辑") {
                                    editingProfile = profile
                                }
                                .tint(.blue)
                            }
                        }
                    }
                }

                if !statusBanner.isEmpty {
                    Section {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(statusBanner.hasPrefix("❌") ? .red : .secondary)
                    }
                }
            }
            .navigationTitle("ZipVoice 离线克隆音色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingAudioImporter,
                allowedContentTypes: [.audio, .wav, .mp3, .mpeg4Audio],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    let tempCopy = ZipVoiceTTSManager.voicesDirectory.appendingPathComponent("imp_tmp_\(UUID().uuidString).wav")
                    do {
                        _ = try ZipVoiceTTSManager.convertTo24kMonoWAV(from: url, to: tempCopy, maxSeconds: 12.0)
                        if accessed { url.stopAccessingSecurityScopedResource() }
                        draftAudioURL = tempCopy
                        draftName = url.deletingPathExtension().lastPathComponent
                        draftRefText = ""
                        showingNewVoiceSheet = true
                        Task {
                            let recognized = await zipVoiceManager.autoTranscribeSample(
                                url: tempCopy,
                                localeIdentifier: settings.voiceLocale
                            )
                            if draftRefText.isEmpty && !recognized.isEmpty {
                                draftRefText = recognized
                            }
                        }
                    } catch {
                        if accessed { url.stopAccessingSecurityScopedResource() }
                        statusBanner = "❌ 导入音频失败: \(error.localizedDescription)"
                    }
                case .failure(let error):
                    statusBanner = "❌ 选择文件失败: \(error.localizedDescription)"
                }
            }
            .sheet(isPresented: $showingNewVoiceSheet) {
                NavigationStack {
                    Form {
                        Section("克隆音色名称") {
                            TextField("如：温柔女声 / 播音腔 / 自己声音", text: $draftName)
                        }
                        Section {
                            if zipVoiceManager.isTranscribingSample {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("正在离线识别参考音频文字...")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            TextEditor(text: $draftRefText)
                                .frame(minHeight: 80)
                        } header: {
                            Text("参考音频对应的精确文字（必填，可自动识别后微调）")
                        }
                    }
                    .navigationTitle("保存克隆音色")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") {
                                if let tmp = draftAudioURL { try? FileManager.default.removeItem(at: tmp) }
                                draftAudioURL = nil
                                showingNewVoiceSheet = false
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("保存") {
                                guard let src = draftAudioURL else { return }
                                do {
                                    let saved = try zipVoiceManager.importReferenceAudio(
                                        from: src,
                                        name: draftName,
                                        referenceText: draftRefText
                                    )
                                    try? FileManager.default.removeItem(at: src)
                                    settings.zipVoiceProfileID = saved.id.uuidString
                                    statusBanner = "✅ 已新增克隆音色「\(saved.name)」"
                                } catch {
                                    statusBanner = "❌ 保存失败: \(error.localizedDescription)"
                                }
                                draftAudioURL = nil
                                showingNewVoiceSheet = false
                            }
                            .fontWeight(.bold)
                            .disabled(draftRefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .sheet(item: $editingProfile) { target in
                ZipVoiceProfileEditorSheet(profile: target) { updated in
                    zipVoiceManager.updateProfile(updated)
                }
                .presentationDetents([.medium])
            }
        }
    }
}

private struct ZipVoiceProfileEditorSheet: View {
    let profile: ZipVoiceProfile
    var onSave: (ZipVoiceProfile) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var refText: String

    init(profile: ZipVoiceProfile, onSave: @escaping (ZipVoiceProfile) -> Void) {
        self.profile = profile
        self.onSave = onSave
        _name = State(initialValue: profile.name)
        _refText = State(initialValue: profile.referenceText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("音色名称") {
                    TextField("音色名称", text: $name)
                }
                Section("参考音频对应的精确文字") {
                    TextEditor(text: $refText)
                        .frame(minHeight: 90)
                }
            }
            .navigationTitle("编辑克隆音色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        var updated = profile
                        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.referenceText = refText.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(updated)
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || refText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
