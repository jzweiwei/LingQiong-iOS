import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Native UIKit Document Picker (asCopy: true + [.item] so NO file is ever greyed out!)

private struct UniversalFileCopyPicker: UIViewControllerRepresentable {
    var onPickCopy: (URL, String) -> Void
    var onError: (String) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPickCopy: onPickCopy, onError: onError, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // `asCopy: true` + `[.item]` guarantees iCloud Drive & "On My iPhone" .wav/.m4a/.mp3/.mp4 files
        // are ALWAYS selectable (never greyed out by open-in-place File Provider restrictions).
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPickCopy: (URL, String) -> Void
        let onError: (String) -> Void
        let onCancel: () -> Void

        init(
            onPickCopy: @escaping (URL, String) -> Void,
            onError: @escaping (String) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.onPickCopy = onPickCopy
            self.onError = onError
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                onCancel()
                return
            }
            // Copy synchronously before iOS cleans up the temporary `asCopy` inbox file
            let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension
            let originalName = url.deletingPathExtension().lastPathComponent
            let safeTemp = FileManager.default.temporaryDirectory
                .appendingPathComponent("zv_pick_\(UUID().uuidString).\(ext)")
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                try? FileManager.default.removeItem(at: safeTemp)
                try FileManager.default.copyItem(at: url, to: safeTemp)
                onPickCopy(safeTemp, originalName)
            } catch {
                onError("读取所选文件失败: \(error.localizedDescription)")
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

/// Modal sheet for managing offline ZipVoice zero-shot voice clone samples.
struct ZipVoiceCloneManagerSheet: View {
    @ObservedObject var zipVoiceManager: ZipVoiceTTSManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var voiceManager: VoiceManager
    @Environment(\.dismiss) private var dismiss

    @State private var showingFilePicker = false
    @State private var selectedVideoItem: PhotosPickerItem?
    @State private var isImportingAudio = false
    @State private var editingProfile: ZipVoiceProfile?
    @State private var testingProfileID: UUID?
    @State private var statusBanner = ""

    // Inline pending-sample editor (avoids nested-sheet collision after picker closes)
    @State private var draftAudioURL: URL?
    @State private var draftDuration: Double = 0
    @State private var draftName = ""
    @State private var draftRefText = ""

    var body: some View {
        NavigationStack {
            List {
                // 0. Inline Pending Sample Save Panel (appears immediately at top after Import or Record!)
                if let pendingURL = draftAudioURL {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(String(format: "音频样本已就绪（%.1f 秒 · 24kHz 单声道）", draftDuration))
                                .font(.caption.weight(.semibold))
                        }

                        TextField("音色名称（如：温柔女声 / 播音腔）", text: $draftName)

                        if zipVoiceManager.isTranscribingSample {
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.8)
                                Text("正在离线识别音频文字，也可直接手动填写...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("参考音频对应的精确文字（必填）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            TextEditor(text: $draftRefText)
                                .frame(minHeight: 72)
                        }

                        HStack(spacing: 12) {
                            Button("取消", role: .destructive) {
                                try? FileManager.default.removeItem(at: pendingURL)
                                clearDraft()
                            }
                            .buttonStyle(.borderless)

                            Spacer()

                            Button("保存为克隆音色") {
                                do {
                                    let saved = try zipVoiceManager.saveNormalizedWAVProfile(
                                        from: pendingURL,
                                        duration: draftDuration,
                                        name: draftName,
                                        referenceText: draftRefText
                                    )
                                    settings.zipVoiceProfileID = saved.id.uuidString
                                    settings.ttsProvider = .localZipVoice
                                    settings.voiceSpeakReplies = true
                                    statusBanner = "✅ 已保存并启用克隆音色「\(saved.name)」"
                                    clearDraft()
                                } catch {
                                    statusBanner = "❌ 保存失败: \(error.localizedDescription)"
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AetherTheme.hotPink)
                            .disabled(draftRefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    } header: {
                        Text("确认并保存新克隆音色")
                    }
                }

                // 1. Engine install & memory card
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: zipVoiceManager.isInstalled ? "checkmark.seal.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(zipVoiceManager.isInstalled ? .green : AetherTheme.hotPink)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(zipVoiceManager.isInstalled ? "ZipVoice-Distill-INT8 已就绪" : "需先下载 ZipVoice 离线克隆包 (~162 MB)")
                                .font(.subheadline.weight(.semibold))
                            Text("纯 CPU INT8 推理（~300 MB 内存 · 不占 GPU 显存），与 35B 大模型共存稳定")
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
                                .buttonStyle(.borderless)
                            }
                        }
                    } else if !zipVoiceManager.isInstalled {
                        Picker("下载线路", selection: $settings.zipVoiceUseProxy) {
                            Text("国外直连 (GitHub)").tag(false)
                            Text("国内镜像加速").tag(true)
                        }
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
                                .buttonStyle(.borderless)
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

                // 2. Add New Clone Sample — Separate List rows + native asCopy picker + Photos video extractor
                Section {
                    Button {
                        showingFilePicker = true
                    } label: {
                        HStack {
                            Label("从「文件 / iCloud 云盘」导入音频或视频", systemImage: "folder.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AetherTheme.electricViolet)
                            Spacer()
                            if isImportingAudio {
                                ProgressView().scaleEffect(0.8)
                            }
                        }
                    }
                    .disabled(zipVoiceManager.isRecordingSample || isImportingAudio)

                    PhotosPicker(selection: $selectedVideoItem, matching: .videos) {
                        HStack {
                            Label("从「相册」选短视频提取人声", systemImage: "film")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AetherTheme.cyanGlow)
                            Spacer()
                        }
                    }
                    .disabled(zipVoiceManager.isRecordingSample || isImportingAudio)

                    Button {
                        handleRecordToggle()
                    } label: {
                        HStack {
                            Label(
                                zipVoiceManager.isRecordingSample
                                    ? String(format: "停止录音 (%.1f 秒)", zipVoiceManager.recordingSeconds)
                                    : "使用麦克风现录 3–10 秒样本",
                                systemImage: zipVoiceManager.isRecordingSample ? "stop.circle.fill" : "mic.circle.fill"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(zipVoiceManager.isRecordingSample ? .red : AetherTheme.hotPink)
                            Spacer()
                        }
                    }
                    .disabled(isImportingAudio)
                } header: {
                    Text("新增克隆音色（WAV / M4A / MP3 / MP4 / MOV）")
                } footer: {
                    Text("已使用拷贝读取模式，iCloud 云盘与本机任意 WAV/M4A/MP3 均可直接选中；自动截取前 12 秒并转为 24kHz 单声道。")
                }

                // 3. Saved Cloned Profiles
                Section("已保存的克隆音色 (\(zipVoiceManager.profiles.count))") {
                    if zipVoiceManager.profiles.isEmpty {
                        Text("下载模型包后会自动附带开箱示例音色，也可点击上方导入音频或录音。")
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
                                            Text(profile.referenceText.isEmpty ? "⚠️ 未填写参考文本（左滑编辑补充）" : "参考文本：\(profile.referenceText)")
                                                .font(.caption2)
                                                .foregroundStyle(profile.referenceText.isEmpty ? .orange : .secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                }
                                .buttonStyle(.borderless)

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
                                .buttonStyle(.borderless)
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
            .sheet(isPresented: $showingFilePicker) {
                UniversalFileCopyPicker(
                    onPickCopy: { localTempFile, baseName in
                        showingFilePicker = false
                        processLocalMediaURL(localTempFile, suggestedName: baseName, deleteSourceAfter: true)
                    },
                    onError: { err in
                        showingFilePicker = false
                        statusBanner = "❌ \(err)"
                    },
                    onCancel: {
                        showingFilePicker = false
                    }
                )
                .ignoresSafeArea()
            }
            .onChange(of: selectedVideoItem) { _, newItem in
                guard let newItem else { return }
                isImportingAudio = true
                statusBanner = "正在从相册视频读取音轨..."
                Task {
                    defer { selectedVideoItem = nil }
                    do {
                        if let data = try await newItem.loadTransferable(type: Data.self), !data.isEmpty {
                            let tmpMov = FileManager.default.temporaryDirectory
                                .appendingPathComponent("zv_photo_\(UUID().uuidString).mov")
                            try data.write(to: tmpMov, options: .atomic)
                            processLocalMediaURL(tmpMov, suggestedName: "相册视频人声 \(zipVoiceManager.profiles.count + 1)", deleteSourceAfter: true)
                        } else {
                            isImportingAudio = false
                            statusBanner = "❌ 无法读取所选视频数据"
                        }
                    } catch {
                        isImportingAudio = false
                        statusBanner = "❌ 读取相册视频失败: \(error.localizedDescription)"
                    }
                }
            }
            .sheet(item: $editingProfile) { target in
                ZipVoiceProfileEditorSheet(profile: target) { updated in
                    zipVoiceManager.updateProfile(updated)
                }
                .presentationDetents([.medium])
            }
        }
    }

    private func clearDraft() {
        draftAudioURL = nil
        draftDuration = 0
        draftName = ""
        draftRefText = ""
    }

    private func handleRecordToggle() {
        if zipVoiceManager.isRecordingSample {
            if let rec = zipVoiceManager.stopSampleRecording() {
                if let old = draftAudioURL { try? FileManager.default.removeItem(at: old) }
                draftAudioURL = rec.url
                draftDuration = rec.duration
                draftName = "我的克隆音色 \(zipVoiceManager.profiles.count + 1)"
                draftRefText = ""
                statusBanner = "录音完成，请在顶部确认参考文字并点击保存"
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
                    statusBanner = "🎙️ 正在录音（建议清晰朗读 4–8 秒，再点一次停止）..."
                }
            }
        }
    }

    private func processLocalMediaURL(_ sourceURL: URL, suggestedName: String, deleteSourceAfter: Bool) {
        isImportingAudio = true
        statusBanner = "正在解码并转码音频样本..."
        Task {
            let tempWAV = ZipVoiceTTSManager.voicesDirectory.appendingPathComponent("imp_tmp_\(UUID().uuidString).wav")
            do {
                let duration = try await ZipVoiceTTSManager.convertTo24kMonoWAV(
                    from: sourceURL,
                    to: tempWAV,
                    maxSeconds: 12.0
                )
                if deleteSourceAfter {
                    try? FileManager.default.removeItem(at: sourceURL)
                }
                if let old = draftAudioURL { try? FileManager.default.removeItem(at: old) }
                draftAudioURL = tempWAV
                draftDuration = duration
                draftName = suggestedName.isEmpty ? "导入克隆音色 \(zipVoiceManager.profiles.count + 1)" : suggestedName
                draftRefText = ""
                statusBanner = "✅ 音频已转码就绪，请在顶部确认参考文字并点击「保存为克隆音色」"
                isImportingAudio = false

                let recognized = await zipVoiceManager.autoTranscribeSample(
                    url: tempWAV,
                    localeIdentifier: settings.voiceLocale
                )
                if draftRefText.isEmpty && !recognized.isEmpty {
                    draftRefText = recognized
                }
            } catch {
                if deleteSourceAfter {
                    try? FileManager.default.removeItem(at: sourceURL)
                }
                try? FileManager.default.removeItem(at: tempWAV)
                isImportingAudio = false
                statusBanner = "❌ 导入音频失败: \(error.localizedDescription)"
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
