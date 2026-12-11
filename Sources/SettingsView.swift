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
    @ObservedObject var zipVoiceManager: ZipVoiceTTSManager
    @ObservedObject var tavernStore: TavernStore

    // Progressive-disclosure folding states (keep first screen clean & airy)
    @State private var expandLocalAdvanced = false
    @State private var expandCloudAdvanced = false
    @State private var expandTTSDetail = false
    @State private var expandVoiceInput = false
    @State private var expandSystemPrompt = false

    // Cloud API drafts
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

    // Online TTS drafts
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
    @State private var testingZipVoiceTTS = false
    @State private var ttsStatusNote = ""
    @State private var kokoroTestNote = ""
    @State private var zipVoiceTestNote = ""
    @State private var showingTTSModelPicker = false
    @State private var showingTTSVoicePicker = false
    @State private var showingZipVoiceManager = false

    @State private var offlineVoices: [OfflineVoiceOption] = []

    var body: some View {
        NavigationStack {
            Form {
                // 1. Appearance & Mode (compact core section)
                Section("界面与运行模式") {
                    Picker("配色模式", selection: $settings.appearanceModeRaw) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 10) {
                        modeCard(
                            mode: .local,
                            icon: "iphone.gen3",
                            title: "本地离线",
                            subtitle: "端侧 Qwen4 GGUF",
                            gradient: AetherTheme.accentGradient
                        )
                        modeCard(
                            mode: .cloud,
                            icon: "cloud.fill",
                            title: "云端 API",
                            subtitle: "OpenAI 兼容 · 生图",
                            gradient: AetherTheme.cloudGradient
                        )
                    }
                    .padding(.vertical, 4)
                }

                // 2. Active Backend Section (core items visible, advanced folded)
                if settings.backendMode == .local {
                    localInferenceSection
                } else {
                    cloudAPISection
                }

                // 3. Voice & 4-Engine TTS (dropdown Picker + collapsible details)
                voiceAndTTSSection

                // 4. Collapsible System Prompt & Custom Presets
                Section {
                    DisclosureGroup(isExpanded: $expandSystemPrompt) {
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
                    } label: {
                        HStack {
                            Label("系统提示词 / 预设", systemImage: "text.quote")
                            Spacer()
                            Text(promptSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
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
            .sheet(isPresented: $showingZipVoiceManager) {
                ZipVoiceCloneManagerSheet(
                    zipVoiceManager: zipVoiceManager,
                    settings: settings,
                    voiceManager: voiceManager
                )
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
        }
    }

    private var promptSummary: String {
        let s = settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "自由无限制" }
        if let match = tavernStore.presets.first(where: { $0.systemPrompt == settings.systemPrompt }) {
            return match.title
        }
        return "自定义 (\(s.count)字)"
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
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(active ? .white : AetherTheme.lavender)
                    Spacer()
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(active ? .white : AetherTheme.textMuted)
                }
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(active ? .white : AetherTheme.textPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(active ? .white.opacity(0.88) : AetherTheme.textMuted)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(gradient)
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AetherTheme.surfaceRaised.opacity(0.6))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(active ? Color.clear : AetherTheme.border, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: Local Mode Config (Core + Folded Advanced)

    private var localInferenceSection: some View {
        Section("本地离线 Qwen4 参数") {
            Toggle("思考模式 (Thinking)", isOn: $settings.thinking)

            Picker("上下文长度", selection: $settings.contextRaw) {
                ForEach(AppSettings.contextChoices, id: \.1.rawValue) { title, ctx in
                    Text(title).tag(ctx.rawValue)
                }
            }

            Stepper("最大输出: \(settings.maxOutputTokens) tokens", value: $settings.maxOutputTokens, in: 64...2048, step: 128)

            DisclosureGroup(isExpanded: $expandLocalAdvanced) {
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
            } label: {
                HStack {
                    Text("高级采样与视觉参数")
                        .font(.subheadline)
                    Spacer()
                    Text(String(format: "T=%.2f · %dpx", settings.temperature, settings.imageSizeRaw))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Cloud API Config (Compact + Folded Image Gen & Sampling)

    private var cloudAPISection: some View {
        Section("云端 OpenAI 兼容 API") {
            TextField("API 端点 (https://.../v1)", text: $draftCloudURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)

            SecureField("API Key (sk-...)", text: $draftCloudKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            HStack {
                Button {
                    fetchCloudModels()
                } label: {
                    Label("拉取模型", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(fetchingCloudModels || draftCloudURL.trimmingCharacters(in: .whitespaces).isEmpty || draftCloudKey.trimmingCharacters(in: .whitespaces).isEmpty)

                if fetchingCloudModels {
                    ProgressView().scaleEffect(0.8)
                } else if !cloudModels.isEmpty {
                    Button("点选对话模型 (\(cloudModels.count)) ▾") {
                        showingChatModelPicker = true
                    }
                    .font(.caption.weight(.semibold))
                }

                Spacer()

                Button("保存") {
                    saveCloudConfig()
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.borderedProminent)
                .tint(AetherTheme.cyanGlow)
            }

            TextField("对话模型名（拉取后点选或手填）", text: $draftCloudChatModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.subheadline)

            DisclosureGroup(isExpanded: $expandCloudAdvanced) {
                HStack {
                    TextField("生图模型（如 gpt-image-1 / flux）", text: $draftCloudImageModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !cloudModels.isEmpty {
                        Button("点选 ▾") { showingImageModelPicker = true }
                            .font(.caption)
                    }
                }

                Picker("生图尺寸", selection: $draftCloudImageSize) {
                    ForEach(AppSettings.cloudImageSizeChoices, id: \.self) { sz in
                        Text(sz).tag(sz)
                    }
                }

                Stepper("最大输出: \(settings.maxOutputTokens) tokens", value: $settings.maxOutputTokens, in: 64...8192, step: 256)

                VStack(alignment: .leading) {
                    Text(String(format: "Temperature: %.2f", settings.temperature))
                    Slider(value: $settings.temperature, in: 0...1.5, step: 0.05)
                }
            } label: {
                HStack {
                    Text("云端生图与采样参数")
                        .font(.subheadline)
                    Spacer()
                    Text(draftCloudImageModel.isEmpty ? "未设生图" : draftCloudImageModel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if !cloudStatusNote.isEmpty {
                Text(cloudStatusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Voice & 4-Engine TTS (Dropdown + Collapsible Details)

    private var voiceAndTTSSection: some View {
        Section("语音与音色") {
            Toggle("边生成边朗读回复 (TTS)", isOn: $settings.voiceSpeakReplies)

            Picker("当前朗读引擎", selection: $settings.ttsProviderRaw) {
                ForEach(VoiceTTSProvider.allCases) { p in
                    Text(p.label).tag(p.rawValue)
                }
            }

            // Quick primary action row for the selected TTS engine
            ttsQuickSummaryRow

            // Collapsible detail config for the selected TTS engine
            DisclosureGroup(isExpanded: $expandTTSDetail) {
                switch settings.ttsProvider {
                case .localZipVoice:
                    zipVoiceConfigControls
                case .localKokoro:
                    kokoroConfigControls
                case .onlineOpenAI:
                    onlineTTSConfigControls
                case .offlineSystem:
                    systemOfflineTTSControls
                }
            } label: {
                HStack {
                    Text("配置「\(settings.ttsProvider.shortBadge)」详细参数")
                        .font(.subheadline)
                    Spacer()
                    Text(expandTTSDetail ? "收起" : "展开")
                        .font(.caption2)
                        .foregroundStyle(AetherTheme.lavender)
                }
            }

            // Folded STT / Hands-Free settings
            DisclosureGroup(isExpanded: $expandVoiceInput) {
                Toggle("免提连续对话（读完自动开麦）", isOn: $settings.voiceHandsFree)
                Picker("离线语音识别语言", selection: $settings.voiceLocale) {
                    ForEach(AppSettings.voiceLocaleChoices, id: \.1) { title, code in
                        Text(title).tag(code)
                    }
                }
            } label: {
                HStack {
                    Text("语音输入与免提设置")
                        .font(.subheadline)
                    Spacer()
                    Text(settings.voiceHandsFree ? "免提开 · \(settings.voiceLocale)" : settings.voiceLocale)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var ttsQuickSummaryRow: some View {
        switch settings.ttsProvider {
        case .localZipVoice:
            let activeProf = zipVoiceManager.profile(for: settings.zipVoiceProfileID)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(zipVoiceManager.isInstalled
                         ? "音色：\(activeProf?.name ?? "请先添加样本")"
                         : "未安装 ZipVoice 离线克隆包 (~162 MB)")
                        .font(.caption.weight(.semibold))
                    Text("纯 CPU INT8 克隆 · ~300 MB 内存不抢显存")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("管理克隆音色") {
                    showingZipVoiceManager = true
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.borderedProminent)
                .tint(AetherTheme.hotPink)
            }

        case .localKokoro:
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kokoroManager.isInstalled ? "当前音色：#\(settings.kokoroSpeakerID)" : "未安装 Kokoro 语音包 (~176 MB)")
                        .font(.caption.weight(.semibold))
                    Text("103 种中英音色 · 完全离线")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if kokoroManager.isInstalled {
                    Button {
                        runKokoroPreview()
                    } label: {
                        if testingKokoroTTS { ProgressView().scaleEffect(0.8) } else { Text("试听") }
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.bordered)
                    .tint(AetherTheme.hotPink)
                    .disabled(testingKokoroTTS)
                } else {
                    Button("展开下载") { expandTTSDetail = true }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }

        case .onlineOpenAI:
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(draftTTSModel.isEmpty ? "尚未配置在线 TTS 模型" : "\(draftTTSModel) · \(draftTTSVoice.isEmpty ? "默认音色" : draftTTSVoice)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(settings.ttsProtocol.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    runOnlineTTSPreview()
                } label: {
                    if testingOnlineTTS { ProgressView().scaleEffect(0.8) } else { Text("试听") }
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.bordered)
                .tint(AetherTheme.hotPink)
                .disabled(testingOnlineTTS || draftTTSURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }

        case .offlineSystem:
            HStack {
                Text("零额外体积兜底方案（苹果系统自带语音）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("试听") {
                    voiceManager.previewSystemOfflineTTS(voiceID: settings.offlineVoiceIdentifier, rate: settings.voiceRate)
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var zipVoiceConfigControls: some View {
        if !zipVoiceManager.profiles.isEmpty {
            Picker("选择当前克隆音色", selection: $settings.zipVoiceProfileID) {
                ForEach(zipVoiceManager.profiles) { p in
                    Text(p.name).tag(p.id.uuidString)
                }
            }
        }

        VStack(alignment: .leading) {
            Text(String(format: "语速: %.2fx", settings.zipVoiceSpeed))
            Slider(value: $settings.zipVoiceSpeed, in: 0.75...1.35, step: 0.05)
        }

        Stepper("生成精细度 (步数): \(settings.zipVoiceNumSteps) 步（推荐 4）", value: $settings.zipVoiceNumSteps, in: 2...8)

        HStack(spacing: 10) {
            Button {
                showingZipVoiceManager = true
            } label: {
                Label("录制 / 导入样本", systemImage: "mic.badge.plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)

            if zipVoiceManager.isInstalled, let prof = zipVoiceManager.profile(for: settings.zipVoiceProfileID) {
                Button {
                    testingZipVoiceTTS = true
                    zipVoiceTestNote = "正在离线克隆合成试听..."
                    Task {
                        zipVoiceTestNote = await voiceManager.previewZipVoiceTTS(
                            profile: prof,
                            speed: settings.zipVoiceSpeed,
                            numSteps: settings.zipVoiceNumSteps
                        )
                        testingZipVoiceTTS = false
                    }
                } label: {
                    if testingZipVoiceTTS { ProgressView().scaleEffect(0.8) } else { Label("试听克隆音色", systemImage: "play.circle.fill").font(.caption.weight(.semibold)) }
                }
                .buttonStyle(.borderedProminent)
                .tint(AetherTheme.hotPink)
                .disabled(testingZipVoiceTTS)
            }
        }

        if zipVoiceManager.isLoadedInMemory {
            Button("释放 ZipVoice 语音内存 (~300 MB)") {
                zipVoiceManager.unloadEngine()
                zipVoiceTestNote = "已释放 ZipVoice 内存"
            }
            .font(.caption)
        }

        if !zipVoiceTestNote.isEmpty {
            Text(zipVoiceTestNote)
                .font(.caption2)
                .foregroundStyle(zipVoiceTestNote.hasPrefix("❌") ? .red : .secondary)
        }
    }

    @ViewBuilder
    private var kokoroConfigControls: some View {
        Toggle("下载使用国内镜像 (hf-mirror.com)", isOn: $settings.kokoroUseMirror)

        if kokoroManager.isDownloading {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: kokoroManager.downloadProgress)
                    .tint(AetherTheme.hotPink)
                HStack {
                    Text(kokoroManager.downloadStatus).font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消", role: .destructive) { kokoroManager.cancelDownload() }.font(.caption)
                }
            }
        } else if !kokoroManager.isInstalled {
            Button {
                kokoroManager.startDownload(useMirror: settings.kokoroUseMirror)
            } label: {
                Label("一键下载 Kokoro v1.1 语音包 (~176 MB)", systemImage: "icloud.and.arrow.down.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AetherTheme.hotPink)
            }
        } else {
            Picker("精选音色", selection: $settings.kokoroSpeakerID) {
                ForEach(KokoroSpeakerPreset.curated) { preset in
                    Text(preset.label).tag(preset.id)
                }
            }

            Stepper("音色编号微调: #\(settings.kokoroSpeakerID)", value: $settings.kokoroSpeakerID, in: 0...102)

            VStack(alignment: .leading) {
                Text(String(format: "Kokoro 语速: %.2fx", settings.kokoroSpeed))
                Slider(value: $settings.kokoroSpeed, in: 0.7...1.5, step: 0.05)
            }

            HStack {
                if kokoroManager.isLoadedInMemory {
                    Button("释放内存") {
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
            }
        }

        if !kokoroTestNote.isEmpty {
            Text(kokoroTestNote).font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var onlineTTSConfigControls: some View {
        Toggle("断网 / 失败自动回落离线引擎", isOn: $settings.ttsAutoFallbackOffline)

        Button {
            draftTTSURL = draftCloudURL
            draftTTSKey = draftCloudKey
            ttsStatusNote = "已复用云端端点与 Key，请点击保存"
        } label: {
            Label("一键填入云端端点与 Key", systemImage: "doc.on.clipboard")
                .font(.caption)
        }

        TextField("TTS 端点 (小米 MiMo / Gemini / OpenAI)", text: $draftTTSURL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)

        SecureField("TTS API Key", text: $draftTTSKey)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

        HStack(spacing: 10) {
            Button {
                fetchTTSModels()
            } label: {
                HStack(spacing: 4) {
                    if fetchingTTSModels { ProgressView().scaleEffect(0.75) }
                    Text("拉取模型")
                }
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(fetchingTTSModels || draftTTSURL.trimmingCharacters(in: .whitespaces).isEmpty || draftTTSKey.trimmingCharacters(in: .whitespaces).isEmpty)

            Button {
                fetchTTSVoices()
            } label: {
                HStack(spacing: 4) {
                    if fetchingTTSVoices { ProgressView().scaleEffect(0.75) }
                    Text("读取音色")
                }
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(fetchingTTSVoices || draftTTSURL.trimmingCharacters(in: .whitespaces).isEmpty || draftTTSKey.trimmingCharacters(in: .whitespaces).isEmpty)

            Spacer()

            Button("保存") {
                saveTTSConfig()
            }
            .font(.caption.weight(.bold))
            .buttonStyle(.borderedProminent)
            .tint(AetherTheme.electricViolet)
        }

        HStack {
            TextField("TTS 模型名", text: $draftTTSModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !ttsModels.isEmpty {
                Button("点选 ▾") { showingTTSModelPicker = true }.font(.caption)
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("音色名（voicedesign 可留空）", text: $draftTTSVoice)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !ttsVoices.isEmpty {
                    Button("点选 ▾") { showingTTSVoicePicker = true }.font(.caption)
                }
            }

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

        TextField("语气风格指令（可选 · 小米 / Gemini 支持）", text: $settings.ttsStyleInstruction)

        VStack(alignment: .leading) {
            Text(String(format: "在线语速: %.2fx", settings.ttsOnlineSpeed))
            Slider(value: $settings.ttsOnlineSpeed, in: 0.6...1.6, step: 0.05)
        }

        if !ttsStatusNote.isEmpty {
            Text(ttsStatusNote)
                .font(.caption2)
                .foregroundStyle(ttsStatusNote.hasPrefix("❌") ? .red : .secondary)
        }
    }

    @ViewBuilder
    private var systemOfflineTTSControls: some View {
        Picker("苹果系统音色", selection: $settings.offlineVoiceIdentifier) {
            Text("自动（优先优质版）").tag("")
            ForEach(offlineVoices) { v in
                Text(v.displayName).tag(v.id)
            }
        }

        VStack(alignment: .leading) {
            Text(String(format: "系统语速: %.2f", settings.voiceRate))
            Slider(value: $settings.voiceRate, in: 0.35...0.65, step: 0.02)
        }
    }

    // MARK: Actions & Helpers

    private func runKokoroPreview() {
        testingKokoroTTS = true
        kokoroTestNote = "正在合成试听..."
        let sid = settings.kokoroSpeakerID
        let spd = settings.kokoroSpeed
        Task {
            kokoroTestNote = await voiceManager.previewKokoroTTS(speakerID: sid, speed: spd)
            testingKokoroTTS = false
        }
    }

    private func runOnlineTTSPreview() {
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
            ttsStatusNote = await voiceManager.previewOnlineTTS(
                baseURL: url,
                apiKey: key,
                model: model,
                voice: voice,
                speed: spd,
                protocolMode: proto,
                styleInstruction: style
            )
            testingOnlineTTS = false
        }
    }

    private var prioritizedImageModels: [String] {
        let keywords = ["image", "dall", "flux", "kolors", "sdxl", "imagen", "midjourney", "recraft", "ideogram", "draw", "paint"]
        let matched = cloudModels.filter { m in keywords.contains(where: { m.lowercased().contains($0) }) }
        let rest = cloudModels.filter { !matched.contains($0) }
        return matched + rest
    }

    private var prioritizedTTSModels: [String] {
        let keywords = ["tts", "speech", "audio", "voice", "cosy", "fish", "kokoro", "whisper", "bark", "mimo"]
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
                    cloudStatusNote = "已拉取 \(list.count) 个模型"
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
                    ttsStatusNote = "接口未返回模型列表，请手动输入"
                } else {
                    ttsStatusNote = "已拉取 \(list.count) 个模型"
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
