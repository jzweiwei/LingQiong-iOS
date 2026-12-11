import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var settings = AppSettings()
    @StateObject private var modelManager = ModelManager()
    @StateObject private var chatVM = ChatViewModel()
    @StateObject private var voiceManager = VoiceManager()
    @StateObject private var hfDownloader = HFModelDownloader()

    var body: some View {
        TabView {
            ChatTabView(chatVM: chatVM, modelManager: modelManager, settings: settings, voiceManager: voiceManager)
                .tabItem {
                    Label("对话", systemImage: "sparkles")
                }

            ModelsTabView(modelManager: modelManager, chatVM: chatVM, settings: settings, hfDownloader: hfDownloader)
                .tabItem {
                    Label("模型", systemImage: "cpu.fill")
                }

            SettingsTabView(settings: settings, voiceManager: voiceManager)
                .tabItem {
                    Label("设置", systemImage: "slider.horizontal.3")
                }
        }
        .tint(AetherTheme.hotPink)
        .preferredColorScheme(settings.appearanceMode.colorScheme)
        .onAppear {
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

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var showingHistory = false
    @State private var showingImageGenSheet = false
    @State private var imageGenPrompt = ""

    private let quickPrompts = [
        "用三句话解释量子纠缠为什么神奇",
        "写一段简洁优雅的 Swift 防抖工具函数",
        "帮我规划一个周末两天一夜的松弛旅行计划",
    ]

    var body: some View {
        ZStack {
            AetherTheme.bg.ignoresSafeArea()
            AetherTheme.topAurora.ignoresSafeArea()

            VStack(spacing: 0) {
                topHeaderBar

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if chatVM.messages.isEmpty {
                                heroEmptyState
                            } else {
                                ForEach(chatVM.messages) { msg in
                                    AetherMessageRow(message: msg) { saveURL in
                                        Task {
                                            let note = await ConversationStore.saveImageToPhotos(saveURL)
                                            chatVM.showToast(note)
                                        }
                                    }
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

            HStack(spacing: 8) {
                Button {
                    showingImageGenSheet = true
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AetherTheme.lavender)
                        .frame(width: 36, height: 36)
                        .background(AetherTheme.surface, in: Circle())
                        .overlay(Circle().stroke(AetherTheme.border, lineWidth: 1))
                }

                Button {
                    if voiceManager.isSpeaking {
                        voiceManager.stopSpeaking()
                    } else {
                        settings.voiceSpeakReplies.toggle()
                        chatVM.showToast(settings.voiceSpeakReplies ? "已开启语音朗读" : "已关闭语音朗读")
                    }
                } label: {
                    Image(
                        systemName: voiceManager.isSpeaking
                            ? "speaker.wave.3.fill"
                            : (settings.voiceSpeakReplies ? "speaker.wave.2.fill" : "speaker.slash")
                    )
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(voiceManager.isSpeaking ? AetherTheme.hotPink : AetherTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(AetherTheme.surface, in: Circle())
                    .overlay(Circle().stroke(AetherTheme.border, lineWidth: 1))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var activeModelTitle: String {
        if settings.backendMode == .cloud {
            return settings.cloudChatModel.isEmpty ? "云端模型" : settings.cloudChatModel
        }
        return modelManager.isReady ? modelManager.summaryTitle : "灵穹"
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
                        ? "上下文 \(settings.contextRaw / 1024)K · 语音 \(settings.ttsProvider == .onlineOpenAI ? "在线兼容 TTS" : "离线音色")"
                        : "云端对话 \(settings.cloudChatModel) · 生图 \(settings.cloudImageModel)"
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

                Button {
                    showingImageGenSheet = true
                } label: {
                    Label("云端生图", systemImage: "wand.and.stars")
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
        let mem = String(format: "余 %.2f GiB · %@", chatVM.availableMemoryGiB, chatVM.thermalLabel)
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
    var onSaveImage: (URL) -> Void

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 36) }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 6) {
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
                            RichMessageContent(rawText: message.text, isUser: true)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(AetherTheme.userBubbleGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        } else if message.role == .assistant {
                            RichMessageContent(rawText: message.text, isUser: false)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(AetherTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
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
                    }
                }

                if let stats = message.statsLine {
                    Text(stats)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(AetherTheme.textMuted)
                }
            }

            if message.role != .user { Spacer(minLength: 24) }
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

    @State private var subTab = 0
    @State private var showingTextPicker = false
    @State private var showingVisionPicker = false
    @State private var pendingDeleteFile: DiscoveredGGUF?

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

    private var localModelsList: some View {
        List {
            Section("当前已选本地模型") {
                if modelManager.textShards.isEmpty {
                    Text("尚未选择文本 GGUF 分片")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(modelManager.textShards) { shard in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shard.name)
                                    .font(.subheadline.weight(.medium))
                                Text("\(shard.formattedSize) · \(shard.isSecurityScoped ? "文件 App 直读" : "App Documents")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除", role: .destructive) {
                                chatVM.releaseMemory()
                                modelManager.removeTextShard(shard)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                if let vision = modelManager.visionProjector {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("视觉 mmproj: \(vision.name)")
                                .font(.subheadline)
                            Text(vision.formattedSize)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("移除", role: .destructive) {
                            chatVM.releaseMemory()
                            modelManager.clearVisionProjector()
                        }
                        .buttonStyle(.borderless)
                    }
                } else {
                    Text("未关联视觉 mmproj（纯文本模式）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if modelManager.isReady {
                    HStack {
                        Text("总大小")
                        Spacer()
                        Text(modelManager.totalSelectedSize)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("导入 / 切换模型") {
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
                    Label("扫描 App 本地 Documents 目录", systemImage: "folder.badge.gearshape")
                }

                if modelManager.isReady {
                    Button("清空当前选择", role: .destructive) {
                        chatVM.releaseMemory()
                        modelManager.clearAllSelection()
                    }
                }
            }

            Section("本地引擎控制") {
                Button {
                    chatVM.prepareModel(modelManager: modelManager, settings: settings)
                } label: {
                    HStack {
                        Label("预加载本地模型", systemImage: "bolt.fill")
                        Spacer()
                        if chatVM.isPreparing {
                            ProgressView()
                        }
                    }
                }
                .disabled(!modelManager.isReady || chatVM.isPreparing || chatVM.isGenerating)

                Button(role: .destructive) {
                    chatVM.releaseMemory()
                } label: {
                    Label("释放模型内存", systemImage: "memorychip")
                }
                .disabled(!chatVM.isModelLoaded)

                if !modelManager.statusNote.isEmpty {
                    Text(modelManager.statusNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("本地 Documents 目录文件 (\(modelManager.documentsFiles.count))") {
                if modelManager.documentsFiles.isEmpty {
                    Text("可通过上方「Hugging Face 下载」直接多线程拉取，或通过 Finder 拷入 .gguf 文件后点击扫描。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(modelManager.documentsFiles) { file in
                        HStack {
                            Image(systemName: file.isVisionProjector ? "eye" : "doc.text")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading) {
                                Text(file.name).font(.footnote)
                                Text(file.formattedSize).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("删除", role: .destructive) {
                                pendingDeleteFile = file
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("删除", role: .destructive) {
                                pendingDeleteFile = file
                            }
                        }
                    }
                }
            }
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
