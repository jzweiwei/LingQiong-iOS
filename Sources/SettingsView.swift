import SwiftUI

/// Searchable modal picker that immediately fills the target model name on tap.
struct ModelPickerSheet: View {
    let title: String
    let models: [String]
    let selectedModel: String
    var onPick: (String) -> Void

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return models }
        return models.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text("没有匹配的模型")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filtered, id: \.self) { model in
                        Button {
                            onPick(model)
                            dismiss()
                        } label: {
                            HStack {
                                Text(model)
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(AetherTheme.textPrimary)
                                Spacer()
                                if model == selectedModel {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AetherTheme.hotPink)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索模型名称...")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

/// Searchable modal picker that immediately fills the target voice name on tap.
struct VoicePickerSheet: View {
    let title: String
    let voices: [RemoteVoiceOption]
    let selectedVoice: String
    var onPick: (String) -> Void

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var filtered: [RemoteVoiceOption] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return voices }
        return voices.filter {
            $0.id.localizedCaseInsensitiveContains(q)
                || $0.label.localizedCaseInsensitiveContains(q)
                || $0.detail.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text("没有匹配的音色")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filtered) { item in
                        Button {
                            onPick(item.id)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AetherTheme.textPrimary)
                                    if item.label != item.id || !item.detail.isEmpty {
                                        Text(item.detail.isEmpty ? item.id : "\(item.id) · \(item.detail)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(AetherTheme.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if item.id == selectedVoice {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AetherTheme.hotPink)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索音色名称或特征...")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct SettingsTabView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var voiceManager: VoiceManager
    @ObservedObject var kokoroManager: KokoroTTSManager
    @ObservedObject var tavernStore: TavernStore

    // Local draft states for standard "endpoint -> key -> fetch -> select -> save" flow
    @State private var draftCloudURL = ""
    @State private var draftCloudKey = ""
    @State private var draftCloudChatModel = ""
    @State private var draftCloudImageModel = ""
    @State private var draftCloudImageSize = "1024x1024"
    @State private var cloudModels: [String] = []
    @State private var fetchingCloudModels = false
    @State private var cloudStatusNote = ""
    @State private var showingChatModelPicker = false
    @State private var showingImageModelPicker = false

    @State private var draftTTSURL = ""
    @State private var draftTTSKey = ""
    @State private var draftTTSModel = ""
    @State private var draftTTSVoice = ""
    @State private var ttsModels: [String] = []
    @State private var ttsVoices: [RemoteVoiceOption] = []
    @State private var fetchingTTSModels = false
    @State private var fetchingTTSVoices = false
    @State private var testingOnlineTTS = false
    @State private var testingKokoroTTS = false
    @State private var ttsStatusNote = ""
    @State private var kokoroTestNote = ""
    @State private var showingTTSModelPicker = false
    @State private var showingTTSVoicePicker = false

    @State private var offlineVoices: [OfflineVoiceOption] = []

    var body: some View {
        NavigationStack {
            Form {
                // 1. Appearance Mode (Light / Dark / System)
                Section("界面主题") {
                    Picker("配色模式", selection: $settings.appearanceModeRaw) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // 2. Distinct Mode Switcher Cards
                Section {
                    HStack(spacing: 10) {
                        modeCard(
                            mode: .local,
                            icon: "iphone.gen3",
                            title: "本地离线",
                            subtitle: "端侧 Qwen4 GGUF\n无需网络",
                            gradient: AetherTheme.accentGradient
                        )
                        modeCard(
                            mode: .cloud,
                            icon: "cloud.fill",
                            title: "云端 API",
                            subtitle: "兼容 OpenAI 端点\n对话 · 识图 · 生图",
                            gradient: AetherTheme.cloudGradient
                        )
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    .listRowBackground(Color.clear)
                } header: {
                    Text("对话运行模式（点选切换下方配置）")
                }

                // 3. Dynamic Section depending on selected backendMode
                if settings.backendMode == .local {
                    localInferenceSection
                } else {
                    cloudAPISection
                }

                // 4. Voice & Hybrid TTS (Standard OpenAI-Compatible Flow + Offline Voice Picker)
                voiceAndTTSSection

                // 5. System Prompt & Custom Presets
                Section("人设 / 系统提示词（可在「角色与酒馆模式」自定义更多预设）") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(tavernStore.presets) { preset in
                                Button(preset.title) {
                                    settings.systemPrompt = preset.systemPrompt
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AetherTheme.lavender)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(AetherTheme.surfaceRaised, in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    TextEditor(text: $settings.systemPrompt)
                        .frame(minHeight: 76)
                }

                Section {
                    Button("恢复默认推理与语音参数", role: .destructive) {
                        settings.resetDefaults()
                    }
                }
            }
            .navigationTitle("设置")
            .onAppear {
                loadDraftsFromSettings()
                if offlineVoices.isEmpty {
                    offlineVoices = VoiceManager.availableOfflineVoices()
                }
            }
            .sheet(isPresented: $showingChatModelPicker) {
                ModelPickerSheet(
                    title: "选择云端对话模型",
                    models: cloudModels,
                    selectedModel: draftCloudChatModel
                ) { picked in
                    draftCloudChatModel = picked
                    settings.cloudChatModel = picked
                    cloudStatusNote = "已自动填入对话模型: \(picked)"
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showingImageModelPicker) {
                ModelPickerSheet(
                    title: "选择云端生图模型",
                    models: prioritizedImageModels,
                    selectedModel: draftCloudImageModel
                ) { picked in
                    draftCloudImageModel = picked
                    settings.cloudImageModel = picked
                    cloudStatusNote = "已自动填入生图模型: \(picked)"
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showingTTSModelPicker) {
                ModelPickerSheet(
                    title: "选择在线 TTS 模型",
                    models: prioritizedTTSModels,
                    selectedModel: draftTTSModel
                ) { picked in
                    draftTTSModel = picked
                    settings.ttsModel = picked
                    ttsStatusNote = "已自动填入 TTS 模型: \(picked)"
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showingTTSVoicePicker) {
                VoicePickerSheet(
                    title: "选择在线 TTS 音色",
                    voices: ttsVoices,
                    selectedVoice: draftTTSVoice
                ) { picked in
                    draftTTSVoice = picked
                    settings.ttsVoiceName = picked
                    settings.rememberTTSVoice(picked)
                    ttsStatusNote = "已自动填入音色: \(picked)"
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
        }
    }

    // MARK: Mode Switcher Card

    private func modeCard(
        mode: ChatBackendMode,
        icon: String,
        title: String,
        subtitle: String,
        gradient: LinearGradient
    ) -> some View {
        let active = settings.backendMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                settings.backendMode = mode
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(active ? .white : AetherTheme.lavender)
                    Spacer()
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(active ? .white : AetherTheme.textMuted)
                }
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(active ? .white : AetherTheme.textPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(active ? .white.opacity(0.88) : AetherTheme.textMuted)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(gradient)
                } else {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AetherTheme.surface)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(active ? Color.clear : AetherTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: Local Mode Config Section

    private var localInferenceSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.green)
                Text("当前生效：本地离线 Qwen4 引擎（如需配置云端端点或生图，请点击上方「云端 API」）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("思考模式 (Thinking)", isOn: $settings.thinking)

            Picker("上下文长度", selection: $settings.contextRaw) {
                ForEach(AppSettings.contextChoices, id: \.1.rawValue) { title, ctx in
                    Text(title).tag(ctx.rawValue)
                }
            }

            Stepper("最大输出: \(settings.maxOutputTokens) tokens", value: $settings.maxOutputTokens, in: 64...2048, step: 128)

            Picker("本地视觉分辨率", selection: $settings.imageSizeRaw) {
                ForEach(AppSettings.imageSizeChoices, id: \.1.rawValue) { title, size in
                    Text(title).tag(size.rawValue)
                }
            }

            VStack(alignment: .leading) {
                Text(String(format: "Temperature: %.2f", settings.temperature))
                Slider(value: $settings.temperature, in: 0...1.5, step: 0.05)
            }

            VStack(alignment: .leading) {
                Text(String(format: "Top-P: %.2f", settings.topP))
                Slider(value: $settings.topP, in: 0.1...1.0, step: 0.05)
            }

            Stepper("Top-K: \(settings.topK)", value: $settings.topK, in: 0...200, step: 5)

            VStack(alignment: .leading) {
                Text(String(format: "Min-P: %.2f", settings.minP))
                Slider(value: $settings.minP, in: 0...0.5, step: 0.01)
            }

            VStack(alignment: .leading) {
                Text(String(format: "Repeat Penalty: %.2f", settings.repeatPenalty))
                Slider(value: $settings.repeatPenalty, in: 1.0...1.5, step: 0.05)
            }
        } header: {
            Text("本地离线 Qwen4 推理参数")
        }
    }

    // MARK: Cloud API Config Section (Endpoint -> Key -> Fetch -> Pick -> Save)

    private var cloudAPISection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "cloud.fill")
                    .foregroundStyle(AetherTheme.cyanGlow)
                Text("当前生效：标准 OpenAI 兼容端点（支持任意中转站、硅基流动、DeepSeek、OpenRouter 等）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("API 端点 (Base URL)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("https://your-api-host/v1", text: $draftCloudURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("API Key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                SecureField("sk-...", text: $draftCloudKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Button {
                fetchCloudModels()
            } label: {
                HStack {
                    Label("拉取模型列表 (/models)", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if fetchingCloudModels {
                        ProgressView()
                    } else if !cloudModels.isEmpty {
                        Text("\(cloudModels.count) 个")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(fetchingCloudModels || draftCloudURL.trimmingCharacters(in: .whitespaces).isEmpty || draftCloudKey.trimmingCharacters(in: .whitespaces).isEmpty)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("对话模型")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !cloudModels.isEmpty {
                        Button("从列表点选 ▾") {
                            showingChatModelPicker = true
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                TextField("手动输入或上方拉取后点选", text: $draftCloudChatModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("生图模型 (/images/generations)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !cloudModels.isEmpty {
                        Button("从列表点选 ▾") {
                            showingImageModelPicker = true
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                TextField("如 gpt-image-1 / flux / kolors", text: $draftCloudImageModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Picker("生图尺寸", selection: $draftCloudImageSize) {
                ForEach(AppSettings.cloudImageSizeChoices, id: \.self) { sz in
                    Text(sz).tag(sz)
                }
            }

            Stepper("云端最大输出: \(settings.maxOutputTokens) tokens", value: $settings.maxOutputTokens, in: 64...8192, step: 256)

            VStack(alignment: .leading) {
                Text(String(format: "Temperature: %.2f", settings.temperature))
                Slider(value: $settings.temperature, in: 0...1.5, step: 0.05)
            }

            Button {
                saveCloudConfig()
            } label: {
                HStack {
                    Spacer()
                    Label("保存云端 API 配置", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                }
            }
            .foregroundStyle(AetherTheme.cyanGlow)

            if !cloudStatusNote.isEmpty {
                Text(cloudStatusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("云端 OpenAI 兼容 API（端点 · Key · 拉取 · 保存）")
        }
    }

    // MARK: Voice & 3-Engine TTS Section

    private var voiceAndTTSSection: some View {
        Section {
            Toggle("边生成边朗读回复 (TTS)", isOn: $settings.voiceSpeakReplies)
            Toggle("免提连续对话（读完自动开麦）", isOn: $settings.voiceHandsFree)

            Picker("离线语音识别语言", selection: $settings.voiceLocale) {
                ForEach(AppSettings.voiceLocaleChoices, id: \.1) { title, code in
                    Text(title).tag(code)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("当前朗读引擎")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(settings.voiceSpeakReplies ? settings.ttsProvider.label : "已静音")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(settings.voiceSpeakReplies ? AetherTheme.hotPink : .secondary)
                }
                Picker("朗读引擎", selection: $settings.ttsProviderRaw) {
                    ForEach(VoiceTTSProvider.allCases) { p in
                        Text(p.shortBadge).tag(p.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }

            // Dynamic sub-form per selected TTS engine
            if settings.ttsProvider == .localKokoro {
                kokoroConfigControls
            } else if settings.ttsProvider == .onlineOpenAI {
                onlineTTSConfigControls
            } else {
                systemOfflineTTSControls
            }
        } header: {
            Text("语音与音色（Kokoro 离线神经 · 在线兼容 · 系统离线）")
        }
    }

    @ViewBuilder
    private var kokoroConfigControls: some View {
        HStack(spacing: 8) {
            Image(systemName: kokoroManager.isInstalled ? "checkmark.seal.fill" : "arrow.down.circle")
                .foregroundStyle(kokoroManager.isInstalled ? .green : AetherTheme.hotPink)
            Text(kokoroManager.isInstalled
                 ? "已安装 Kokoro v1.1 中文神经语音包（103 种中英真人音色 · 完全离线）"
                 : "未下载 Kokoro v1.1 离线语音包（约 176 MB，下载一次永久离线可用）")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Toggle("下载使用国内镜像 (hf-mirror.com)", isOn: $settings.kokoroUseMirror)

        if kokoroManager.isDownloading {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: kokoroManager.downloadProgress)
                    .tint(AetherTheme.hotPink)
                HStack {
                    Text(kokoroManager.downloadStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("取消", role: .destructive) {
                        kokoroManager.cancelDownload()
                    }
                    .font(.caption)
                }
            }
        } else if !kokoroManager.isInstalled {
            Button {
                kokoroManager.startDownload(useMirror: settings.kokoroUseMirror)
            } label: {
                HStack {
                    Spacer()
                    Label("一键下载 Kokoro v1.1 中文语音包 (~176 MB)", systemImage: "icloud.and.arrow.down.fill")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                }
            }
            .foregroundStyle(AetherTheme.hotPink)
        } else {
            Picker("精选中文/英文音色", selection: $settings.kokoroSpeakerID) {
                ForEach(KokoroSpeakerPreset.curated) { preset in
                    Text(preset.label).tag(preset.id)
                }
            }

            Stepper("全部音色微调: #\(settings.kokoroSpeakerID)（3-49女 / 50-102男）", value: $settings.kokoroSpeakerID, in: 0...102)

            VStack(alignment: .leading) {
                Text(String(format: "Kokoro 语速: %.2fx", settings.kokoroSpeed))
                Slider(value: $settings.kokoroSpeed, in: 0.7...1.5, step: 0.05)
            }

            Button {
                testingKokoroTTS = true
                kokoroTestNote = "正在本地合成试听..."
                let sid = settings.kokoroSpeakerID
                let spd = settings.kokoroSpeed
                Task {
                    let msg = await voiceManager.previewKokoroTTS(speakerID: sid, speed: spd)
                    kokoroTestNote = msg
                    testingKokoroTTS = false
                }
            } label: {
                HStack {
                    Label("试听 Kokoro 离线音色 (#\(settings.kokoroSpeakerID))", systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if testingKokoroTTS { ProgressView() }
                }
            }
            .disabled(testingKokoroTTS)

            if !kokoroTestNote.isEmpty {
                Text(kokoroTestNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if kokoroManager.isLoadedInMemory {
                    Button("释放语音内存") {
                        kokoroManager.unloadEngine()
                        kokoroTestNote = "已释放 Kokoro 语音内存"
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
                Spacer()
                Button("删除语音包", role: .destructive) {
                    kokoroManager.deleteModel()
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }
        }

        if !kokoroManager.downloadStatus.isEmpty && !kokoroManager.isDownloading {
            Text(kokoroManager.downloadStatus)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var onlineTTSConfigControls: some View {
        Toggle("断网 / 失败自动回落离线音色", isOn: $settings.ttsAutoFallbackOffline)

        Text(kokoroManager.isInstalled
             ? "回落优先级：在线失败时自动无缝切至 Kokoro 离线神经音色"
             : "回落优先级：在线失败时切至系统离线音色（下载 Kokoro 后优先回落至 Kokoro）")
            .font(.caption2)
            .foregroundStyle(.secondary)

        Button {
            draftTTSURL = draftCloudURL
            draftTTSKey = draftCloudKey
            ttsStatusNote = "已填入云端端点与 Key，请点击下方保存"
        } label: {
            Label("一键填入云端端点与 Key", systemImage: "doc.on.clipboard")
                .font(.caption)
        }

        VStack(alignment: .leading, spacing: 4) {
            Text("TTS 兼容端点 (Base URL)")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("如 https://api.xiaomimimo.com/v1 或 Gemini 端点", text: $draftTTSURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
        }

        VStack(alignment: .leading, spacing: 4) {
            Text("TTS API Key")
                .font(.caption)
                .foregroundStyle(.secondary)
            SecureField("填入平台 API Key", text: $draftTTSKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }

        Button {
            fetchTTSModels()
        } label: {
            HStack {
                Label("拉取 TTS 模型列表", systemImage: "arrow.triangle.2.circlepath")
                Spacer()
                if fetchingTTSModels {
                    ProgressView()
                } else if !ttsModels.isEmpty {
                    Text("\(ttsModels.count) 个")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(fetchingTTSModels || draftTTSURL.trimmingCharacters(in: .whitespaces).isEmpty || draftTTSKey.trimmingCharacters(in: .whitespaces).isEmpty)

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("TTS 模型名")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !ttsModels.isEmpty {
                    Button("从列表点选 ▾") {
                        showingTTSModelPicker = true
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            TextField("拉取后点选，或手动输入模型名", text: $draftTTSModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }

        Button {
            fetchTTSVoices()
        } label: {
            HStack {
                Label("读取 / 拉取可用音色", systemImage: "waveform.badge.magnifyingglass")
                Spacer()
                if fetchingTTSVoices {
                    ProgressView()
                } else if !ttsVoices.isEmpty {
                    Text("\(ttsVoices.count) 个")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(fetchingTTSVoices || draftTTSURL.trimmingCharacters(in: .whitespaces).isEmpty || draftTTSKey.trimmingCharacters(in: .whitespaces).isEmpty)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("音色名称 (voice 参数)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !ttsVoices.isEmpty {
                    Button("从列表点选 ▾") {
                        showingTTSVoicePicker = true
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            TextField("拉取后点选，或手动输入（voicedesign 可留空）", text: $draftTTSVoice)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            if !settings.savedTTSVoices.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(settings.savedTTSVoices, id: \.self) { v in
                            HStack(spacing: 4) {
                                Button(v) {
                                    draftTTSVoice = v
                                    settings.ttsVoiceName = v
                                }
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(draftTTSVoice == v ? .white : AetherTheme.lavender)

                                Button {
                                    settings.removeSavedTTSVoice(v)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(draftTTSVoice == v ? .white.opacity(0.8) : AetherTheme.textMuted)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                draftTTSVoice == v ? AnyShapeStyle(AetherTheme.hotPink) : AnyShapeStyle(AetherTheme.surfaceRaised),
                                in: Capsule()
                            )
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }

        Picker("接口协议", selection: $settings.ttsProtocolRaw) {
            ForEach(OnlineTTSProtocol.allCases) { proto in
                Text(proto.label).tag(proto.rawValue)
            }
        }

        VStack(alignment: .leading, spacing: 4) {
            Text("语气风格指令（可选 · 小米 MiMo / Gemini TTS 支持）")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("如：温柔自然的语气 / 沧桑低沉男声", text: $settings.ttsStyleInstruction)
        }

        VStack(alignment: .leading) {
            Text(String(format: "在线语速: %.2fx", settings.ttsOnlineSpeed))
            Slider(value: $settings.ttsOnlineSpeed, in: 0.6...1.6, step: 0.05)
        }

        HStack(spacing: 12) {
            Button {
                saveTTSConfig()
            } label: {
                Label("保存 TTS 配置", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AetherTheme.electricViolet)

            Button {
                saveTTSConfig(silent: true)
                testingOnlineTTS = true
                ttsStatusNote = "正在直连在线 TTS 接口试听..."
                let url = settings.ttsBaseURL
                let key = settings.ttsAPIKey
                let model = settings.ttsModel
                let voice = settings.ttsVoiceName
                let spd = settings.ttsOnlineSpeed
                let proto = settings.ttsProtocol
                let style = settings.ttsStyleInstruction
                Task {
                    let msg = await voiceManager.previewOnlineTTS(
                        baseURL: url,
                        apiKey: key,
                        model: model,
                        voice: voice,
                        speed: spd,
                        protocolMode: proto,
                        styleInstruction: style
                    )
                    ttsStatusNote = msg
                    testingOnlineTTS = false
                }
            } label: {
                HStack(spacing: 4) {
                    if testingOnlineTTS {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: "play.circle.fill")
                    }
                    Text("试听在线 TTS")
                        .font(.subheadline.weight(.bold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AetherTheme.hotPink)
            .disabled(testingOnlineTTS)
        }

        if !ttsStatusNote.isEmpty {
            Text(ttsStatusNote)
                .font(.caption)
                .foregroundStyle(ttsStatusNote.hasPrefix("❌") ? .red : .secondary)
        }
    }

    @ViewBuilder
    private var systemOfflineTTSControls: some View {
        Picker("苹果系统离线音色", selection: $settings.offlineVoiceIdentifier) {
            Text("自动（优先优质版中文/英文）").tag("")
            ForEach(offlineVoices) { v in
                Text(v.displayName).tag(v.id)
            }
        }

        VStack(alignment: .leading) {
            Text(String(format: "系统语速: %.2f", settings.voiceRate))
            Slider(value: $settings.voiceRate, in: 0.35...0.65, step: 0.02)
        }

        Button {
            voiceManager.previewSystemOfflineTTS(voiceID: settings.offlineVoiceIdentifier, rate: settings.voiceRate)
        } label: {
            Label("试听系统离线音色", systemImage: "play.circle.fill")
                .font(.subheadline.weight(.semibold))
        }

        Text("嫌系统音色偏机械？切到上方「Kokoro」下载 176 MB 离线神经语音包即可拥有真人级中文音色。")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    // MARK: Helpers

    private var prioritizedImageModels: [String] {
        let keywords = ["image", "dall", "flux", "kolors", "sdxl", "imagen", "midjourney", "recraft", "ideogram", "draw", "paint"]
        let matched = cloudModels.filter { m in keywords.contains(where: { m.lowercased().contains($0) }) }
        let rest = cloudModels.filter { !matched.contains($0) }
        return matched + rest
    }

    private var prioritizedTTSModels: [String] {
        let keywords = ["tts", "speech", "audio", "voice", "cosy", "fish", "kokoro", "whisper", "bark"]
        let matched = ttsModels.filter { m in keywords.contains(where: { m.lowercased().contains($0) }) }
        let rest = ttsModels.filter { !matched.contains($0) }
        return matched + rest
    }

    private func loadDraftsFromSettings() {
        draftCloudURL = settings.cloudBaseURL
        draftCloudKey = settings.cloudAPIKey
        draftCloudChatModel = settings.cloudChatModel
        draftCloudImageModel = settings.cloudImageModel
        draftCloudImageSize = settings.cloudImageSize

        draftTTSURL = settings.ttsBaseURL
        draftTTSKey = settings.ttsAPIKey
        draftTTSModel = settings.ttsModel
        draftTTSVoice = settings.ttsVoiceName
    }

    private func saveCloudConfig() {
        settings.cloudBaseURL = draftCloudURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.cloudAPIKey = draftCloudKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.cloudChatModel = draftCloudChatModel.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.cloudImageModel = draftCloudImageModel.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.cloudImageSize = draftCloudImageSize
        cloudStatusNote = "✅ 云端 API 配置已保存"
    }

    private func saveTTSConfig(silent: Bool = false) {
        settings.ttsUseSeparateEndpoint = true
        settings.ttsBaseURL = draftTTSURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.ttsAPIKey = draftTTSKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.ttsModel = draftTTSModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = draftTTSVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.ttsVoiceName = v
        settings.rememberTTSVoice(v)
        if !silent {
            ttsStatusNote = "✅ 在线兼容 TTS 配置已保存"
        }
    }

    private func fetchCloudModels() {
        fetchingCloudModels = true
        cloudStatusNote = "正在拉取模型列表..."
        let url = draftCloudURL
        let key = draftCloudKey
        Task {
            do {
                let list = try await OpenAIClient.fetchModels(baseURL: url, apiKey: key)
                cloudModels = list
                if list.isEmpty {
                    cloudStatusNote = "接口返回为空，请手动输入模型名"
                } else {
                    cloudStatusNote = "已拉取 \(list.count) 个模型，请点击上方「从列表点选」自动填入"
                    showingChatModelPicker = true
                }
            } catch {
                cloudStatusNote = error.localizedDescription
            }
            fetchingCloudModels = false
        }
    }

    private func fetchTTSModels() {
        fetchingTTSModels = true
        ttsStatusNote = "正在拉取 TTS 模型列表..."
        let url = draftTTSURL
        let key = draftTTSKey
        Task {
            do {
                let list = try await OpenAIClient.fetchModels(baseURL: url, apiKey: key)
                ttsModels = list
                if list.isEmpty {
                    ttsStatusNote = "接口未返回模型列表，请手动输入 TTS 模型名"
                } else {
                    ttsStatusNote = "已拉取 \(list.count) 个模型，已将语音类模型排在最前"
                    showingTTSModelPicker = true
                }
            } catch {
                ttsStatusNote = error.localizedDescription
            }
            fetchingTTSModels = false
        }
    }

    private func fetchTTSVoices() {
        fetchingTTSVoices = true
        ttsStatusNote = "正在读取平台音色..."
        let url = draftTTSURL
        let key = draftTTSKey
        let model = draftTTSModel
        Task {
            do {
                let result = try await OpenAIClient.fetchVoices(baseURL: url, apiKey: key, model: model)
                ttsVoices = result.voices
                ttsStatusNote = result.note
                if !result.voices.isEmpty {
                    showingTTSVoicePicker = true
                }
            } catch {
                ttsStatusNote = error.localizedDescription
            }
            fetchingTTSVoices = false
        }
    }
}
