import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var settings = AppSettings()
    @StateObject private var modelManager = ModelManager()
    @StateObject private var chatVM = ChatViewModel()
    @StateObject private var voiceManager = VoiceManager()
    @StateObject private var hfDownloader = HFModelDownloader()
    @StateObject private var kokoroManager = KokoroTTSManager()
    @StateObject private var zipVoiceManager = ZipVoiceTTSManager()
    @StateObject private var tavernStore = TavernStore()

    var body: some View {
        TabView {
            ChatTabView(
                chatVM: chatVM,
                modelManager: modelManager,
                settings: settings,
                voiceManager: voiceManager,
                kokoroManager: kokoroManager,
                zipVoiceManager: zipVoiceManager,
                tavernStore: tavernStore
            )
                .tabItem {
                    Label("对话", systemImage: "sparkles")
                }

            ModelsTabView(
                modelManager: modelManager,
                chatVM: chatVM,
                settings: settings,
                hfDownloader: hfDownloader,
                kokoroManager: kokoroManager,
                zipVoiceManager: zipVoiceManager,
                voiceManager: voiceManager
            )
                .tabItem {
                    Label("模型", systemImage: "cpu.fill")
                }
                .badge(hfDownloader.tabBadgeText)

            SettingsTabView(
                settings: settings,
                voiceManager: voiceManager,
                kokoroManager: kokoroManager,
                zipVoiceManager: zipVoiceManager,
                tavernStore: tavernStore
            )
                .tabItem {
                    Label("设置", systemImage: "slider.horizontal.3")
                }
        }
        .tint(AetherTheme.hotPink)
        .preferredColorScheme(settings.appearanceMode.colorScheme)
        .onAppear {
            voiceManager.kokoroManager = kokoroManager
            voiceManager.zipVoiceManager = zipVoiceManager
            // Mutual RAM release: never keep both ZipVoice and Kokoro loaded alongside 35B LLM
            zipVoiceManager.onBeforeLoadEngine = { [weak kokoroManager] in
                kokoroManager?.unloadEngine()
            }
            kokoroManager.onBeforeLoadEngine = { [weak zipVoiceManager] in
                zipVoiceManager?.unloadEngine()
            }
            hfDownloader.onFileFinished = {
                modelManager.scanDocuments(autoSelectIfEmpty: false)
            }
        }
    }
}

// MARK: - Chat Tab (Adaptive Light & Dark Neon Aesthetic)

private struct ChatTabView: View {
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var voiceManager: VoiceManager
    @ObservedObject var kokoroManager: KokoroTTSManager
    @ObservedObject var zipVoiceManager: ZipVoiceTTSManager
    @ObservedObject var tavernStore: TavernStore

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var showingHistory = false
    @State private var showingImageGenSheet = false
    @State private var showingTavernWorkshop = false
    @State private var showingZipVoiceSheet = false
    @State private var editingMessage: ChatBubble?
    @State private var imageGenPrompt = ""

    private var activeCharacter: RoleplayCharacterCard? {
        tavernStore.character(for: chatVM.activeRoleplayCardID)
    }

    private let quickPrompts = [
        "用三句话解释量子纠缠为什么神奇",
        "写一段简洁优雅的 Swift 防抖工具函数",
        "帮我规划一个周末两天一夜的松弛旅行计划",
    ]

    var body: some View {
        ZStack {
            AetherTheme.bg.ignoresSafeArea()

            // Optional character background wallpaper (only when inside an active Roleplay chat)
            if let bgURL = activeCharacter?.backgroundURL,
               let bgImage = UIImage(contentsOfFile: bgURL.path) {
                Image(uiImage: bgImage)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .opacity(0.24)
                    .overlay(AetherTheme.bg.opacity(0.58).ignoresSafeArea())
            } else {
                AetherTheme.topAurora.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                topHeaderBar

                if let card = activeCharacter {
                    roleplayContextRibbon(card: card)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if chatVM.messages.isEmpty {
                                heroEmptyState
                            } else {
                                let lastID = chatVM.messages.last?.id
                                ForEach(chatVM.messages) { msg in
                                    AetherMessageRow(
                                        message: msg,
                                        isLatestMessage: msg.id == lastID,
                                        isGenerating: chatVM.isGenerating,
                                        character: activeCharacter,
                                        novelLayout: chatVM.activeNovelLayout,
                                        onSaveImage: { saveURL in
                                            Task {
                                                let note = await ConversationStore.saveImageToPhotos(saveURL)
                                                chatVM.showToast(note)
                                            }
                                        },
                                        onSpeak: {
                                            chatVM.speakMessage(
                                                msg,
                                                settings: settings,
                                                tavernStore: tavernStore,
                                                voiceManager: voiceManager
                                            )
                                        },
                                        onEdit: {
                                            editingMessage = msg
                                        },
                                        onRegenerate: {
                                            chatVM.regenerateAssistantMessage(
                                                id: msg.id,
                                                modelManager: modelManager,
                                                settings: settings,
                                                tavernStore: tavernStore,
                                                voiceManager: voiceManager
                                            )
                                        },
                                        onContinue: {
                                            chatVM.continueLastAssistant(
                                                modelManager: modelManager,
                                                settings: settings,
                                                tavernStore: tavernStore,
                                                voiceManager: voiceManager
                                            )
                                        },
                                        onSwipe: { delta in
                                            chatVM.switchSwipe(messageID: msg.id, delta: delta)
                                        },
                                        onRewind: {
                                            chatVM.rewindToMessage(id: msg.id, voiceManager: voiceManager)
                                        }
                                    )
                                    .id(msg.id)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: chatVM.messages.last?.text) { _, _ in
                        if let lastID = chatVM.messages.last?.id {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }

                telemetryStrip
                composerArea
            }

            if let toast = chatVM.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AetherTheme.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AetherTheme.surfaceRaised, in: Capsule())
                        .overlay(Capsule().stroke(AetherTheme.border, lineWidth: 1))
                        .padding(.bottom, 100)
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $showingHistory) {
            HistorySheetView(chatVM: chatVM, voiceManager: voiceManager)
                .preferredColorScheme(settings.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showingCamera) {
            CameraPickerView { image in
                chatVM.attachImage(image)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingImageGenSheet) {
            ImageGenSheetView(
                prompt: $imageGenPrompt,
                modelName: settings.cloudImageModel,
                size: settings.cloudImageSize
            ) { submitted in
                showingImageGenSheet = false
                chatVM.generateCloudImage(prompt: submitted, settings: settings)
                imageGenPrompt = ""
            }
            .presentationDetents([.medium])
            .preferredColorScheme(settings.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showingTavernWorkshop) {
            TavernWorkshopView(
                tavernStore: tavernStore,
                settings: settings,
                chatVM: chatVM,
                voiceManager: voiceManager
            )
            .preferredColorScheme(settings.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showingZipVoiceSheet) {
            ZipVoiceCloneManagerSheet(
                zipVoiceManager: zipVoiceManager,
                settings: settings,
                voiceManager: voiceManager
            )
            .preferredColorScheme(settings.appearanceMode.colorScheme)
        }
        .sheet(item: $editingMessage) { target in
            MessageEditorSheet(initialText: target.text) { updated in
                chatVM.editMessage(id: target.id, newText: updated)
            }
            .presentationDetents([.medium, .large])
            .preferredColorScheme(settings.appearanceMode.colorScheme)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data) {
                    chatVM.attachImage(uiImage)
                }
                selectedPhotoItem = nil
            }
        }
        .onAppear {
            voiceManager.onTranscriptFinalized = { spokenText in
                chatVM.inputText = spokenText
                chatVM.sendMessage(
                    modelManager: modelManager,
                    settings: settings,
                    tavernStore: tavernStore,
                    voiceManager: voiceManager,
                    fromVoiceInput: true
                )
            }
            voiceManager.onFinishedSpeakingAll = {
                if settings.voiceHandsFree && !chatVM.isGenerating {
                    let ready = settings.backendMode == .cloud || modelManager.isReady
                    if ready {
                        voiceManager.startListening(
                            localeIdentifier: settings.voiceLocale,
                            autoSendOnSilence: true
                        )
                    }
                }
            }
        }
    }

    // MARK: Top Bar

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Button {
                showingHistory = true
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AetherTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(AetherTheme.surface, in: Circle())
                    .overlay(Circle().stroke(AetherTheme.border, lineWidth: 1))
            }

            Spacer()

            Menu {
                Picker("运行模式", selection: $settings.backendModeRaw) {
                    Text("本地离线 (Qwen4 GGUF)").tag(ChatBackendMode.local.rawValue)
                    Text("云端 API (\(settings.cloudChatModel))").tag(ChatBackendMode.cloud.rawValue)
                }
                Picker("主题配色", selection: $settings.appearanceModeRaw) {
                    ForEach(AppAppearanceMode.allCases) { m in
                        Text(m.label).tag(m.rawValue)
                    }
                }
                Divider()
                Button {
                    showingTavernWorkshop = true
                } label: {
                    Label("角色与酒馆模式", systemImage: "theatermasks")
                }
                Button {
                    showingImageGenSheet = true
                } label: {
                    Label("云端 AI 生图", systemImage: "wand.and.stars")
                }
                Button {
                    chatVM.createNewConversation(voiceManager: voiceManager)
                } label: {
                    Label("新建对话", systemImage: "square.and.pencil")
                }
                Button(role: .destructive) {
                    chatVM.releaseMemory(voiceManager: voiceManager)
                } label: {
                    Label("释放本地模型内存", systemImage: "memorychip")
                }
            } label: {
                VStack(spacing: 2) {
                    HStack(spacing: 5) {
                        Text(activeModelTitle)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AetherTheme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AetherTheme.lavender)
                    }
                    Text(settings.backendMode == .local ? "✦ 离线端侧运行 · 灵穹" : "☁ 云端兼容 API · 灵穹")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(settings.backendMode == .local ? AetherTheme.lavender : AetherTheme.cyanGlow)
                }
            }

            Spacer()

            // Clean single TTS Engine Indicator & One-Tap Switcher Pill on top-right
            Menu {
                if voiceManager.isSpeaking {
                    Button(role: .destructive) {
                        voiceManager.stopSpeaking()
                    } label: {
                        Label("立即停止朗读", systemImage: "speaker.slash.fill")
                    }
                    Divider()
                }

                Button {
                    settings.voiceSpeakReplies = true
                    settings.ttsProvider = .localZipVoice
                    if zipVoiceManager.isInstalled {
                        let name = zipVoiceManager.profile(for: settings.zipVoiceProfileID)?.name ?? "默认样本"
                        chatVM.showToast("已切换：ZipVoice 离线克隆 (\(name))")
                    } else {
                        showingZipVoiceSheet = true
                    }
                } label: {
                    Label(
                        zipVoiceManager.isInstalled ? "ZipVoice 离线克隆" : "ZipVoice 离线克隆（待下载）",
                        systemImage: (settings.voiceSpeakReplies && settings.ttsProvider == .localZipVoice) ? "checkmark.circle.fill" : "person.wave.2"
                    )
                }

                Button {
                    settings.voiceSpeakReplies = true
                    settings.ttsProvider = .localKokoro
                    chatVM.showToast(kokoroManager.isInstalled
                                     ? "已切换：离线神经 Kokoro (#\(settings.kokoroSpeakerID))"
                                     : "已选 Kokoro（请到「模型」页下载 176 MB 语音包）")
                } label: {
                    Label(
                        kokoroManager.isInstalled ? "离线神经 Kokoro" : "离线神经 Kokoro（待下载）",
                        systemImage: (settings.voiceSpeakReplies && settings.ttsProvider == .localKokoro) ? "checkmark.circle.fill" : "waveform.circle"
                    )
                }

                Button {
                    settings.voiceSpeakReplies = true
                    settings.ttsProvider = .onlineOpenAI
                    chatVM.showToast("已切换：在线兼容 TTS (\(settings.ttsVoiceName.isEmpty ? "默认" : settings.ttsVoiceName))")
                } label: {
                    Label(
                        "在线兼容 TTS",
                        systemImage: (settings.voiceSpeakReplies && settings.ttsProvider == .onlineOpenAI) ? "checkmark.circle.fill" : "cloud"
                    )
                }

                Button {
                    settings.voiceSpeakReplies = true
                    settings.ttsProvider = .offlineSystem
                    chatVM.showToast("已切换：苹果系统离线语音")
                } label: {
                    Label(
                        "苹果系统离线语音",
                        systemImage: (settings.voiceSpeakReplies && settings.ttsProvider == .offlineSystem) ? "checkmark.circle.fill" : "iphone"
                    )
                }

                Divider()

                Button {
                    showingZipVoiceSheet = true
                } label: {
                    Label("管理克隆音色样本...", systemImage: "mic.badge.plus")
                }

                Button {
                    voiceManager.stopSpeaking()
                    settings.voiceSpeakReplies = false
                    chatVM.showToast("已静音（关闭自动朗读）")
                } label: {
                    Label(
                        "静音（关闭朗读）",
                        systemImage: !settings.voiceSpeakReplies ? "checkmark.circle.fill" : "speaker.slash"
                    )
                }
            } label: {
                HStack(spacing: 4) {
                    Image(
                        systemName: !settings.voiceSpeakReplies
                            ? "speaker.slash"
                            : (voiceManager.isSpeaking ? "speaker.wave.3.fill" : "speaker.wave.2.fill")
                    )
                    .font(.system(size: 11, weight: .bold))
                    Text(currentTTSPillTitle)
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundStyle(
                    !settings.voiceSpeakReplies
                        ? AetherTheme.textMuted
                        : (voiceManager.isSpeaking || settings.ttsProvider == .localZipVoice || settings.ttsProvider == .localKokoro ? AetherTheme.hotPink : AetherTheme.cyanGlow)
                )
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(AetherTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(AetherTheme.border, lineWidth: 1))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var currentTTSPillTitle: String {
        guard settings.voiceSpeakReplies else { return "静音" }
        return settings.ttsProvider.shortBadge
    }

    private var activeModelTitle: String {
        if let card = activeCharacter {
            return card.name
        }
        if settings.backendMode == .cloud {
            return settings.cloudChatModel.isEmpty ? "云端模型" : settings.cloudChatModel
        }
        return modelManager.isReady ? modelManager.summaryTitle : "灵穹"
    }

    // Compact, unobtrusive ribbon shown ONLY when user explicitly enters an optional Roleplay chat
    private func roleplayContextRibbon(card: RoleplayCharacterCard) -> some View {
        HStack(spacing: 8) {
            if let url = card.avatarURL, let uiImage = UIImage(contentsOfFile: url.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 22, height: 22)
                    .clipShape(Circle())
            } else {
                Image(systemName: "theatermasks.fill")
                    .font(.caption)
                    .foregroundStyle(AetherTheme.hotPink)
            }

            Text("角色扮演 · \(card.name)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AetherTheme.textPrimary)
                .lineLimit(1)

            Spacer()

            Button {
                chatVM.toggleActiveStatusBar()
            } label: {
                Text(chatVM.activeStatusBarEnabled ? "状态栏:开" : "状态栏:关")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(chatVM.activeStatusBarEnabled ? .white : AetherTheme.lavender)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        chatVM.activeStatusBarEnabled
                            ? AnyShapeStyle(AetherTheme.hotPink)
                            : AnyShapeStyle(AetherTheme.surfaceRaised),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)

            Button {
                chatVM.toggleActiveNovelLayout()
            } label: {
                Text(chatVM.activeNovelLayout ? "小说排版" : "气泡排版")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AetherTheme.lavender)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AetherTheme.surfaceRaised, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                showingTavernWorkshop = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AetherTheme.lavender)
                    .padding(5)
                    .background(AetherTheme.surfaceRaised, in: Circle())
            }
            .buttonStyle(.plain)

            Button {
                chatVM.exitRoleplayMode(voiceManager: voiceManager)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AetherTheme.textMuted)
                    .padding(5)
                    .background(AetherTheme.surfaceRaised, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(AetherTheme.barBg)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AetherTheme.border.opacity(0.5)).frame(height: 0.5)
        }
    }

    // MARK: Hero Empty State

    private var heroEmptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(AetherTheme.accentGradient.opacity(0.25))
                    .frame(width: 96, height: 96)
                    .blur(radius: 14)

                Circle()
                    .fill(AetherTheme.surface)
                    .frame(width: 78, height: 78)
                    .overlay(
                        Circle()
                            .stroke(settings.backendMode == .local ? AetherTheme.accentGradient : AetherTheme.cloudGradient, lineWidth: 2)
                    )
                    .overlay {
                        Image(systemName: settings.backendMode == .local ? "sparkles" : "cloud.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(settings.backendMode == .local ? AetherTheme.accentGradient : AetherTheme.cloudGradient)
                    }
            }
            .padding(.top, 24)

            VStack(spacing: 8) {
                Text(activeModelTitle)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AetherTheme.textPrimary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 6) {
                    Image(systemName: settings.backendMode == .local ? "iphone.gen3" : "cloud.fill")
                        .font(.caption2)
                        .foregroundStyle(settings.backendMode == .local ? AetherTheme.hotPink : AetherTheme.cyanGlow)
                    Text(settings.backendMode == .local ? "灵穹 · 100% 本地离线端侧运行" : "灵穹 · OpenAI 兼容云端 API")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AetherTheme.lavender)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(AetherTheme.surfaceRaised, in: Capsule())
                .overlay(Capsule().stroke(AetherTheme.border, lineWidth: 1))

                Text(
                    settings.backendMode == .local
                        ? "上下文 \(settings.contextRaw / 1024)K · 语音 \(settings.voiceSpeakReplies ? settings.ttsProvider.label : "静音")"
                        : "云端对话 \(settings.cloudChatModel) · 语音 \(settings.voiceSpeakReplies ? settings.ttsProvider.shortBadge : "静音")"
                )
                .font(.caption2)
                .foregroundStyle(AetherTheme.textMuted)
            }

            HStack(spacing: 10) {
                Button {
                    withAnimation {
                        settings.backendMode = settings.backendMode == .local ? .cloud : .local
                    }
                } label: {
                    Text(settings.backendMode == .local ? "切换至云端 API" : "切换至本地离线")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            settings.backendMode == .local ? AetherTheme.accentGradient : AetherTheme.cloudGradient,
                            in: Capsule()
                        )
                }

                Menu {
                    Button {
                        showingTavernWorkshop = true
                    } label: {
                        Label("角色与酒馆模式", systemImage: "theatermasks")
                    }
                    Button {
                        showingImageGenSheet = true
                    } label: {
                        Label("云端 AI 生图", systemImage: "wand.and.stars")
                    }
                    Button {
                        showingZipVoiceSheet = true
                    } label: {
                        Label("离线克隆音色 (ZipVoice)", systemImage: "person.wave.2")
                    }
                } label: {
                    Label("扩展功能 ▾", systemImage: "square.grid.2x2")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AetherTheme.lavender)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AetherTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(AetherTheme.border, lineWidth: 1))
                }
            }
            .padding(.bottom, 6)

            VStack(spacing: 10) {
                ForEach(quickPrompts, id: \.self) { prompt in
                    Button {
                        chatVM.inputText = prompt
                        chatVM.sendMessage(
                            modelManager: modelManager,
                            settings: settings,
                            tavernStore: tavernStore,
                            voiceManager: voiceManager,
                            fromVoiceInput: false
                        )
                    } label: {
                        HStack {
                            Text(prompt)
                                .font(.subheadline)
                                .foregroundStyle(AetherTheme.textSoft)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AetherTheme.hotPink)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(AetherTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(AetherTheme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Telemetry Strip

    private var telemetryStrip: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 7, height: 7)
            Text(telemetryLine)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(AetherTheme.textMuted)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(AetherTheme.barBg)
        .overlay(alignment: .top) {
            Rectangle().fill(AetherTheme.border.opacity(0.55)).frame(height: 0.5)
        }
    }

    private var statusDotColor: Color {
        if chatVM.isGenerating || chatVM.isPreparing { return AetherTheme.hotPink }
        if settings.backendMode == .cloud { return AetherTheme.cyanGlow }
        return chatVM.isModelLoaded ? .green : .orange
    }

    private var telemetryLine: String {
        let ttsTag = settings.voiceSpeakReplies ? settings.ttsProvider.shortBadge : "静音"
        let mem = String(format: "语音:%@ · 余 %.2f GiB · %@", ttsTag, chatVM.availableMemoryGiB, chatVM.thermalLabel)
        if !chatVM.lastStatsText.isEmpty && !chatVM.isGenerating {
            return "\(chatVM.lastStatsText) · \(mem)"
        }
        return "\(chatVM.statusText) · \(mem)"
    }

    // MARK: Composer Area (Pixel-aligned 36x36 action buttons)

    private var composerArea: some View {
        VStack(spacing: 8) {
            if voiceManager.isListening || voiceManager.voiceError != nil {
                HStack(spacing: 8) {
                    if voiceManager.isListening {
                        Image(systemName: "waveform")
                            .foregroundStyle(AetherTheme.hotPink)
                        Text(voiceManager.liveTranscript.isEmpty ? "正在离线聆听，说完停顿自动发送..." : voiceManager.liveTranscript)
                            .font(.caption)
                            .foregroundStyle(AetherTheme.textPrimary)
                            .lineLimit(2)
                    } else if let err = voiceManager.voiceError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(AetherTheme.textMuted)
                            .lineLimit(2)
                    }
                    Spacer()
                    if voiceManager.isListening {
                        Button("取消") {
                            voiceManager.stopListening(commit: false)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AetherTheme.lavender)
                    } else {
                        Button {
                            voiceManager.voiceError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(AetherTheme.textMuted)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
            }

            if let preview = chatVM.pendingImagePreview {
                HStack(spacing: 10) {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("已附加图片（\(settings.backendMode == .local ? "本地视觉 mmproj" : "云端多模态")）")
                        .font(.caption)
                        .foregroundStyle(AetherTheme.textMuted)
                    Spacer()
                    Button {
                        chatVM.clearPendingImage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AetherTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
            }

            HStack(alignment: .bottom, spacing: 8) {
                // Perfectly aligned Camera + Gallery circular 36x36 pair
                HStack(alignment: .center, spacing: 6) {
                    Button {
                        showingCamera = true
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AetherTheme.lavender)
                            .frame(width: 36, height: 36)
                            .background(AetherTheme.surface, in: Circle())
                            .overlay(Circle().stroke(AetherTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(chatVM.isGenerating || voiceManager.isListening)

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Image(systemName: "photo.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AetherTheme.lavender)
                            .frame(width: 36, height: 36)
                            .background(AetherTheme.surface, in: Circle())
                            .overlay(Circle().stroke(AetherTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(chatVM.isGenerating || voiceManager.isListening)
                }

                TextField("输入消息、/img 生图...", text: $chatVM.inputText, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .foregroundStyle(AetherTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 36)
                    .background(AetherTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(AetherTheme.border, lineWidth: 1)
                    )

                HStack(alignment: .center, spacing: 6) {
                    Button {
                        if chatVM.isGenerating {
                            chatVM.stopGeneration(voiceManager: voiceManager)
                        }
                        voiceManager.startListening(
                            localeIdentifier: settings.voiceLocale,
                            autoSendOnSilence: true
                        )
                    } label: {
                        Image(systemName: voiceManager.isListening ? "stop.fill" : "waveform")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(
                                voiceManager.isListening
                                    ? AnyShapeStyle(Color.red)
                                    : AnyShapeStyle(AetherTheme.accentGradient),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(chatVM.isPreparing)

                    if chatVM.isGenerating || chatVM.isPreparing {
                        Button {
                            chatVM.stopGeneration(voiceManager: voiceManager)
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.red.opacity(0.9), in: Circle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            voiceManager.stopListening(commit: false)
                            chatVM.sendMessage(
                                modelManager: modelManager,
                                settings: settings,
                                tavernStore: tavernStore,
                                voiceManager: voiceManager,
                                fromVoiceInput: false
                            )
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(
                                    settings.backendMode == .local ? AetherTheme.accentGradient : AetherTheme.cloudGradient,
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(
                            chatVM.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                && chatVM.pendingMediaFilename == nil
                        )
                        .opacity(
                            chatVM.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                && chatVM.pendingMediaFilename == nil ? 0.45 : 1.0
                        )
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(AetherTheme.barBg)
    }
}

// MARK: - Message Bubble Row

private struct AetherMessageRow: View {
    let message: ChatBubble
    let isLatestMessage: Bool
    let isGenerating: Bool
    let character: RoleplayCharacterCard?
    let novelLayout: Bool

    var onSaveImage: (URL) -> Void
    var onSpeak: () -> Void
    var onEdit: () -> Void
    var onRegenerate: () -> Void
    var onContinue: () -> Void
    var onSwipe: (Int) -> Void
    var onRewind: () -> Void

    private var isRoleplay: Bool { character != nil }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.role == .user && !novelLayout {
                Spacer(minLength: 36)
            }

            if message.role == .assistant, let card = character, !novelLayout {
                assistantAvatar(card)
            }

            VStack(alignment: (message.role == .user && !novelLayout) ? .trailing : .leading, spacing: 6) {
                if message.role == .assistant, let card = character {
                    Text(card.name)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AetherTheme.lavender)
                        .padding(.leading, 4)
                }

                if let mediaURL = message.mediaURL,
                   let uiImage = UIImage(contentsOfFile: mediaURL.path) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 250, maxHeight: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(AetherTheme.border, lineWidth: 1)
                            )

                        if message.role == .assistant {
                            Button {
                                onSaveImage(mediaURL)
                            } label: {
                                Label("保存", systemImage: "square.and.arrow.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.black.opacity(0.65), in: Capsule())
                            }
                            .padding(8)
                        }
                    }
                }

                if !message.text.isEmpty {
                    Group {
                        if message.role == .user {
                            RichMessageContent(rawText: message.text, isUser: true, roleplayTypography: false)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(maxWidth: novelLayout ? .infinity : nil, alignment: .leading)
                                .background(AetherTheme.userBubbleGradient, in: RoundedRectangle(cornerRadius: novelLayout ? 14 : 18, style: .continuous))
                        } else if message.role == .assistant {
                            RichMessageContent(rawText: message.text, isUser: false, roleplayTypography: isRoleplay)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .frame(maxWidth: novelLayout ? .infinity : nil, alignment: .leading)
                                .background(
                                    AetherTheme.surface.opacity(novelLayout ? 0.90 : 1.0),
                                    in: RoundedRectangle(cornerRadius: novelLayout ? 14 : 18, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: novelLayout ? 14 : 18, style: .continuous)
                                        .stroke(AetherTheme.border, lineWidth: 0.9)
                                )
                        } else {
                            Text(message.text)
                                .font(.caption)
                                .foregroundStyle(AetherTheme.lavender)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(AetherTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = message.text
                        } label: {
                            Label("复制全文", systemImage: "doc.on.doc")
                        }
                        if message.role == .assistant {
                            Button {
                                onSpeak()
                            } label: {
                                Label("朗读此条", systemImage: "speaker.wave.2")
                            }
                            if !isGenerating {
                                Button {
                                    onRegenerate()
                                } label: {
                                    Label("重生成此条 (Swipe)", systemImage: "arrow.clockwise")
                                }
                                if isLatestMessage {
                                    Button {
                                        onContinue()
                                    } label: {
                                        Label("继续续写", systemImage: "text.append")
                                    }
                                }
                            }
                        }
                        if message.role != .systemNote && !isGenerating {
                            Button {
                                onEdit()
                            } label: {
                                Label("编辑楼层内容", systemImage: "pencil")
                            }
                            if !isLatestMessage {
                                Button(role: .destructive) {
                                    onRewind()
                                } label: {
                                    Label("回溯至此楼层（删除后续）", systemImage: "clock.arrow.circlepath")
                                }
                            }
                        }
                    }
                }

                // Compact action bar & swipe switcher on latest assistant bubble (only when idle)
                if message.role == .assistant && !message.text.isEmpty && !isGenerating {
                    if isLatestMessage || message.swipeCount > 1 {
                        HStack(spacing: 10) {
                            if message.swipeCount > 1 {
                                HStack(spacing: 5) {
                                    Button { onSwipe(-1) } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    Text("\(message.currentSwipeNumber)/\(message.swipeCount)")
                                        .font(.system(size: 10, design: .monospaced))
                                    Button { onSwipe(1) } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                }
                                .foregroundStyle(AetherTheme.lavender)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(AetherTheme.surfaceRaised, in: Capsule())
                                .buttonStyle(.plain)
                            }

                            if isLatestMessage {
                                Button(action: onRegenerate) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(AetherTheme.textMuted)
                                .buttonStyle(.plain)

                                Button(action: onContinue) {
                                    Image(systemName: "text.append")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(AetherTheme.textMuted)
                                .buttonStyle(.plain)

                                Button(action: onSpeak) {
                                    Image(systemName: "speaker.wave.2")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(AetherTheme.textMuted)
                                .buttonStyle(.plain)

                                Button(action: onEdit) {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(AetherTheme.textMuted)
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.leading, 4)
                    }
                }

                if let stats = message.statsLine {
                    Text(stats)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(AetherTheme.textMuted)
                }
            }

            if message.role != .user && !novelLayout {
                Spacer(minLength: 20)
            }
        }
    }

    @ViewBuilder
    private func assistantAvatar(_ card: RoleplayCharacterCard) -> some View {
        if let url = card.avatarURL, let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 30, height: 30)
                .clipShape(Circle())
                .overlay(Circle().stroke(AetherTheme.border, lineWidth: 0.8))
        } else {
            ZStack {
                Circle().fill(AetherTheme.accentGradient.opacity(0.24))
                Text(String(card.name.prefix(1)))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AetherTheme.hotPink)
            }
            .frame(width: 30, height: 30)
        }
    }
}

// MARK: - History Sheet & Image Gen Sheet

private struct HistorySheetView: View {
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var voiceManager: VoiceManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(chatVM.conversations) { conv in
                    Button {
                        chatVM.selectConversation(conv, voiceManager: voiceManager)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(conv.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AetherTheme.textPrimary)
                                    .lineLimit(1)
                                Text("\(conv.messages.count) 条消息 · \(conv.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2)
                                    .foregroundStyle(AetherTheme.textMuted)
                            }
                            Spacer()
                            if conv.id == chatVM.activeConversationID {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AetherTheme.hotPink)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            chatVM.deleteConversation(conv, voiceManager: voiceManager)
                        }
                    }
                }
            }
            .navigationTitle("历史会话")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        chatVM.createNewConversation(voiceManager: voiceManager)
                        dismiss()
                    } label: {
                        Label("新建", systemImage: "plus")
                    }
                }
            }
        }
    }
}

private struct ImageGenSheetView: View {
    @Binding var prompt: String
    let modelName: String
    let size: String
    var onSubmit: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("调用云端兼容 `/images/generations` 接口")
                    .font(.caption)
                    .foregroundStyle(AetherTheme.textMuted)

                HStack {
                    Label(modelName.isEmpty ? "未设置生图模型" : modelName, systemImage: "cpu")
                    Spacer()
                    Text(size)
                }
                .font(.caption.monospaced())
                .foregroundStyle(AetherTheme.lavender)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AetherTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))

                TextEditor(text: $prompt)
                    .frame(minHeight: 110)
                    .padding(8)
                    .background(AetherTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(AetherTheme.border, lineWidth: 1))

                Button {
                    onSubmit(prompt)
                } label: {
                    Text("开始生成图片")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AetherTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()
            }
            .padding()
            .navigationTitle("云端 AI 生图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Models Tab (Local Manager + Multithreaded Hugging Face Downloader)

private struct ModelsTabView: View {
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var hfDownloader: HFModelDownloader
    @ObservedObject var kokoroManager: KokoroTTSManager
    @ObservedObject var zipVoiceManager: ZipVoiceTTSManager
    @ObservedObject var voiceManager: VoiceManager

    @State private var subTab = 0
    @State private var showingTextPicker = false
    @State private var showingVisionPicker = false
    @State private var showingZipVoiceSheet = false
    @State private var pendingDeleteFile: DiscoveredGGUF?

    // Progressive disclosure folding states to keep first screen clean
    @State private var expandImportAndFiles = false
    @State private var expandOfflineVoicePacks = false

    private var offlineVoicePackBadge: String {
        var tags: [String] = []
        if zipVoiceManager.isInstalled { tags.append("ZipVoice ✓") }
        if kokoroManager.isInstalled { tags.append("Kokoro ✓") }
        return tags.isEmpty ? "未安装" : tags.joined(separator: " · ")
    }

    private var ggufType: UTType {
        UTType(filenameExtension: "gguf") ?? .data
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("模型来源", selection: $subTab) {
                    Text("本地模型管理").tag(0)
                    Text("Hugging Face 下载").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if let active = hfDownloader.activeDownloadTask {
                    pinnedDownloadProgressBanner(active)
                }

                if subTab == 0 {
                    localModelsList
                } else {
                    HFDownloaderSectionView(downloader: hfDownloader, modelManager: modelManager)
                }
            }
            .navigationTitle("模型")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func pinnedDownloadProgressBanner(_ task: HFDownloadTaskState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AetherTheme.hotPink)
                Text(task.file.localFileName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AetherTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.1f%%", task.progress * 100))
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(AetherTheme.hotPink)
                Button {
                    hfDownloader.pauseTask(id: task.id)
                } label: {
                    Text("暂停")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AetherTheme.lavender)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(AetherTheme.surfaceRaised, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            ProgressView(value: task.progress)
                .tint(AetherTheme.hotPink)

            HStack {
                Text(task.formattedProgress)
                Spacer()
                if task.phase == .downloading {
                    Text("\(task.formattedSpeed) \(task.formattedETA)")
                        .foregroundStyle(AetherTheme.hotPink)
                } else {
                    Text("排队准备中...")
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(AetherTheme.textMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AetherTheme.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AetherTheme.border.opacity(0.6)).frame(height: 0.6)
        }
    }

    private var localModelsList: some View {
        List {
            // 1. Compact Active Local Model + Engine Control
            Section("当前本地大模型") {
                if modelManager.textShards.isEmpty {
                    Text("尚未选择本地 GGUF 模型，可展开下方「导入与文件管理」或切至「Hugging Face 下载」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(modelManager.textShards) { shard in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shard.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text("\(shard.formattedSize) · \(shard.isSecurityScoped ? "文件 App 直读" : "App Documents")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除", role: .destructive) {
                                chatVM.releaseMemory()
                                modelManager.removeTextShard(shard)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }

                if let vision = modelManager.visionProjector {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("视觉 mmproj: \(vision.name)")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(vision.formattedSize)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("移除", role: .destructive) {
                            chatVM.releaseMemory()
                            modelManager.clearVisionProjector()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        chatVM.prepareModel(modelManager: modelManager, settings: settings)
                    } label: {
                        HStack(spacing: 5) {
                            if chatVM.isPreparing { ProgressView().scaleEffect(0.75) }
                            Label("预加载模型", systemImage: "bolt.fill")
                        }
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.electricViolet)
                    .disabled(!modelManager.isReady || chatVM.isPreparing || chatVM.isGenerating)

                    Button(role: .destructive) {
                        chatVM.releaseMemory()
                    } label: {
                        Label("释放内存", systemImage: "memorychip")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!chatVM.isModelLoaded)
                }

                if !modelManager.statusNote.isEmpty {
                    Text(modelManager.statusNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // 2. Folded Import & Local Documents File Manager
            Section {
                DisclosureGroup(isExpanded: $expandImportAndFiles) {
                    Button {
                        showingTextPicker = true
                    } label: {
                        Label("从「文件」选择文本 GGUF（支持多选分片）", systemImage: "doc.badge.plus")
                    }

                    Button {
                        showingVisionPicker = true
                    } label: {
                        Label("从「文件」选择视觉 mmproj GGUF（可选）", systemImage: "eye.circle")
                    }

                    Button {
                        modelManager.scanDocuments(autoSelectIfEmpty: false)
                        modelManager.applyDocumentsSelection()
                    } label: {
                        Label("扫描并应用 Documents 目录", systemImage: "folder.badge.gearshape")
                    }

                    if modelManager.isReady {
                        Button("清空当前选择", role: .destructive) {
                            chatVM.releaseMemory()
                            modelManager.clearAllSelection()
                        }
                    }

                    if !modelManager.documentsFiles.isEmpty {
                        ForEach(modelManager.documentsFiles) { file in
                            HStack {
                                Image(systemName: file.isVisionProjector ? "eye" : "doc.text")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading) {
                                    Text(file.name).font(.caption).lineLimit(1)
                                    Text(file.formattedSize).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("删除", role: .destructive) {
                                    pendingDeleteFile = file
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                            }
                        }
                    }
                } label: {
                    HStack {
                        Label("导入与本地文件管理", systemImage: "folder")
                        Spacer()
                        Text("\(modelManager.documentsFiles.count) 个文件")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // 3. Folded Offline Neural TTS Voice Packs (ZipVoice Cloning + Kokoro)
            Section {
                DisclosureGroup(isExpanded: $expandOfflineVoicePacks) {
                    // ZipVoice Zero-Shot Voice Cloning (~162 MB, ~300 MB CPU RAM)
                    HStack(spacing: 10) {
                        Image(systemName: zipVoiceManager.isInstalled ? "person.wave.2.fill" : "person.wave.2")
                            .foregroundStyle(zipVoiceManager.isInstalled ? .green : AetherTheme.hotPink)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ZipVoice 离线零样本克隆 (~162 MB)")
                                .font(.subheadline.weight(.semibold))
                            Text(zipVoiceManager.isInstalled
                                 ? "已就绪 · \(zipVoiceManager.profiles.count) 个克隆音色 · CPU INT8 不抢显存"
                                 : "3–10秒任意音频离线克隆，仅占 ~300 MB 内存")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(zipVoiceManager.isInstalled ? "管理" : "下载") {
                            showingZipVoiceSheet = true
                        }
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderedProminent)
                        .tint(AetherTheme.hotPink)
                    }

                    // Kokoro v1.1 (~176 MB)
                    HStack(spacing: 10) {
                        Image(systemName: kokoroManager.isInstalled ? "waveform.badge.checkmark" : "waveform.badge.plus")
                            .foregroundStyle(kokoroManager.isInstalled ? .green : AetherTheme.lavender)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Kokoro v1.1 离线语音 (~176 MB)")
                                .font(.subheadline.weight(.semibold))
                            Text(kokoroManager.isInstalled ? "已安装 · 103 种预设中英音色" : "轻量多音色离线包（无需参考样本）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if kokoroManager.isDownloading {
                            Text("\(Int(kokoroManager.downloadProgress * 100))%")
                                .font(.caption.monospaced().weight(.bold))
                                .foregroundStyle(AetherTheme.hotPink)
                        } else if !kokoroManager.isInstalled {
                            Button("下载") {
                                kokoroManager.startDownload(useMirror: settings.kokoroUseMirror)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                        } else {
                            Button("删除", role: .destructive) {
                                kokoroManager.deleteModel()
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                    }

                    if kokoroManager.isDownloading {
                        ProgressView(value: kokoroManager.downloadProgress)
                            .tint(AetherTheme.hotPink)
                    }
                } label: {
                    HStack {
                        Label("离线语音引擎包", systemImage: "waveform")
                        Spacer()
                        Text(offlineVoicePackBadge)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onAppear {
            if !modelManager.isReady {
                expandImportAndFiles = true
            }
        }
        .sheet(isPresented: $showingZipVoiceSheet) {
            ZipVoiceCloneManagerSheet(
                zipVoiceManager: zipVoiceManager,
                settings: settings,
                voiceManager: voiceManager
            )
            .preferredColorScheme(settings.appearanceMode.colorScheme)
        }
        .alert(
            "确认永久删除模型文件？",
            isPresented: Binding(
                get: { pendingDeleteFile != nil },
                set: { if !$0 { pendingDeleteFile = nil } }
            ),
            presenting: pendingDeleteFile
        ) { file in
            Button("永久删除 (\(file.formattedSize))", role: .destructive) {
                chatVM.releaseMemory()
                modelManager.deleteDocumentFile(file)
                pendingDeleteFile = nil
            }
            Button("取消", role: .cancel) {
                pendingDeleteFile = nil
            }
        } message: { file in
            Text("将从手机存储中删除 \(file.name)，删除后无法恢复。")
        }
        .fileImporter(
            isPresented: $showingTextPicker,
            allowedContentTypes: [ggufType, .item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                chatVM.releaseMemory()
                modelManager.importTextShards(urls: urls)
            }
        }
        .fileImporter(
            isPresented: $showingVisionPicker,
            allowedContentTypes: [ggufType, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                chatVM.releaseMemory()
                modelManager.importVisionProjector(url: first)
            }
        }
    }
}
