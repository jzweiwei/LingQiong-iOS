import Foundation
import PocketQwen
import UIKit
import os

@MainActor
final class ChatViewModel: ObservableObject {
    @Published var conversations: [ConversationRecord] = []
    @Published var activeConversationID: UUID
    @Published var messages: [ChatBubble] = []

    @Published var inputText: String = ""
    @Published var pendingMediaFilename: String?
    @Published var pendingImagePreview: UIImage?

    @Published var isPreparing: Bool = false
    @Published var isGenerating: Bool = false
    @Published var isModelLoaded: Bool = false
    @Published var statusText: String = "就绪"
    @Published var lastStatsText: String = ""
    @Published var toastMessage: String?

    private var session: QwenSession?
    private var loadedSignature: String?
    private var generationTask: Task<Void, Never>?

    init() {
        let loaded = ConversationStore.loadAll()
        if let first = loaded.first {
            self.conversations = loaded
            self.activeConversationID = first.id
            self.messages = first.messages
        } else {
            let fresh = ConversationRecord()
            self.conversations = [fresh]
            self.activeConversationID = fresh.id
            self.messages = []
        }
    }

    // MARK: - Telemetry

    var availableMemoryGiB: Double {
        Double(os_proc_available_memory()) / (1024.0 * 1024.0 * 1024.0)
    }

    var thermalLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "凉爽"
        case .fair: return "微温"
        case .serious: return "较热"
        case .critical: return "过热"
        @unknown default: return "正常"
        }
    }

    // MARK: - Conversations

    func createNewConversation(voiceManager: VoiceManager? = nil) {
        stopGeneration(voiceManager: voiceManager)
        persistCurrentConversation()
        let fresh = ConversationRecord()
        conversations.insert(fresh, at: 0)
        activeConversationID = fresh.id
        messages = []
        lastStatsText = ""
        ConversationStore.saveAll(conversations)
    }

    func selectConversation(_ record: ConversationRecord, voiceManager: VoiceManager? = nil) {
        guard record.id != activeConversationID else { return }
        stopGeneration(voiceManager: voiceManager)
        persistCurrentConversation()
        activeConversationID = record.id
        messages = record.messages
        lastStatsText = record.messages.last(where: { $0.statsLine != nil })?.statsLine ?? ""
    }

    func deleteConversation(_ record: ConversationRecord, voiceManager: VoiceManager? = nil) {
        conversations.removeAll { $0.id == record.id }
        if conversations.isEmpty {
            let fresh = ConversationRecord()
            conversations = [fresh]
            activeConversationID = fresh.id
            messages = []
        } else if activeConversationID == record.id {
            stopGeneration(voiceManager: voiceManager)
            let next = conversations[0]
            activeConversationID = next.id
            messages = next.messages
        }
        ConversationStore.saveAll(conversations)
    }

    func clearCurrentConversation(voiceManager: VoiceManager? = nil) {
        stopGeneration(voiceManager: voiceManager)
        messages.removeAll()
        lastStatsText = ""
        persistCurrentConversation(resetTitle: true)
    }

    private func persistCurrentConversation(resetTitle: Bool = false) {
        guard let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) else { return }
        conversations[idx].messages = messages
        conversations[idx].updatedAt = Date()
        if resetTitle {
            conversations[idx].title = "新对话"
        } else if conversations[idx].title == "新对话",
                  let firstUser = messages.first(where: { $0.role == .user && !$0.text.isEmpty }) {
            let snippet = firstUser.text.trimmingCharacters(in: .whitespacesAndNewlines)
            conversations[idx].title = String(snippet.prefix(24))
        }
        conversations.sort { $0.updatedAt > $1.updatedAt }
        ConversationStore.saveAll(conversations)
    }

    // MARK: - Local Engine Lifecycle

    func ensureSession(modelManager: ModelManager) throws -> QwenSession {
        let files = try modelManager.makeModelFiles()
        let sig = (files.textShards.map(\.path) + [files.visionProjector?.path ?? ""]).joined(separator: "|")
        if let existing = session, loadedSignature == sig {
            return existing
        }
        let old = session
        if let old {
            Task { await old.release() }
        }
        let created = QwenSession(model: files)
        self.session = created
        self.loadedSignature = sig
        self.isModelLoaded = false
        return created
    }

    func prepareModel(modelManager: ModelManager, settings: AppSettings) {
        guard !isGenerating && !isPreparing else { return }
        guard modelManager.isReady else {
            statusText = "请先在「模型」页选择 GGUF 文件"
            return
        }

        isPreparing = true
        statusText = "正在加载本地模型..."
        let options = settings.makeQwenOptions()
        let sys = settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        generationTask = Task {
            do {
                let s = try ensureSession(modelManager: modelManager)
                let initial: [QwenMessage] = sys.isEmpty ? [] : [.system(sys)]
                let start = Date()
                try await s.prepare(initial, options: options)
                let elapsed = Date().timeIntervalSince(start)
                self.isModelLoaded = true
                self.statusText = String(format: "本地模型已就绪 (%.1fs)", elapsed)
            } catch is CancellationError {
                self.statusText = "已取消加载"
            } catch {
                self.isModelLoaded = false
                self.statusText = "加载失败: \(error.localizedDescription)"
            }
            self.isPreparing = false
        }
    }

    func releaseMemory(voiceManager: VoiceManager? = nil) {
        stopGeneration(voiceManager: voiceManager)
        let current = session
        session = nil
        loadedSignature = nil
        isModelLoaded = false
        statusText = "已释放模型内存"
        if let current {
            Task { await current.release() }
        }
    }

    // MARK: - Unified Send (Local Offline / Cloud OpenAI / Cloud Image Gen)

    func sendMessage(
        modelManager: ModelManager,
        settings: AppSettings,
        voiceManager: VoiceManager? = nil,
        fromVoiceInput: Bool = false
    ) {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!trimmed.isEmpty || pendingMediaFilename != nil), !isGenerating, !isPreparing else { return }

        // Shortcut: "/img <prompt>" directly triggers Cloud Image Generation
        if trimmed.lowercased().hasPrefix("/img ") {
            let prompt = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prompt.isEmpty {
                inputText = ""
                generateCloudImage(prompt: prompt, settings: settings)
                return
            }
        }

        if settings.backendMode == .cloud {
            sendCloudMessage(trimmed: trimmed, settings: settings, voiceManager: voiceManager, fromVoiceInput: fromVoiceInput)
        } else {
            sendLocalMessage(trimmed: trimmed, modelManager: modelManager, settings: settings, voiceManager: voiceManager, fromVoiceInput: fromVoiceInput)
        }
    }

    private func sendLocalMessage(
        trimmed: String,
        modelManager: ModelManager,
        settings: AppSettings,
        voiceManager: VoiceManager?,
        fromVoiceInput: Bool
    ) {
        guard modelManager.isReady else {
            messages.append(ChatBubble(role: .systemNote, text: "请先到「模型」页选择本地 GGUF 文件，或在顶部切换为「云端 API」模式。"))
            return
        }

        if pendingMediaFilename != nil && modelManager.visionProjector == nil {
            messages.append(ChatBubble(role: .systemNote, text: "已附加图片，但未关联本地视觉 mmproj GGUF。请先在「模型」页选择 mmproj，或移除图片后再发送。"))
            return
        }

        let mediaFile = pendingMediaFilename
        let imageURL = mediaFile.map { ConversationStore.mediaDirectory.appendingPathComponent($0) }
        inputText = ""
        pendingMediaFilename = nil
        pendingImagePreview = nil

        messages.append(ChatBubble(role: .user, text: trimmed, mediaFilename: mediaFile))
        let assistantBubble = ChatBubble(role: .assistant, text: "")
        messages.append(assistantBubble)
        let assistantID = assistantBubble.id
        persistCurrentConversation()

        let requestMessages = buildLocalQwenMessages(systemPrompt: settings.systemPrompt, currentImageURL: imageURL)
        let options = settings.makeQwenOptions()
        let shouldSpeak = settings.voiceSpeakReplies || fromVoiceInput

        if shouldSpeak, let voiceManager {
            voiceManager.beginAssistantSpeechStream(config: voiceManager.makeConfig(from: settings))
        } else {
            voiceManager?.stopSpeaking()
        }

        isGenerating = true
        statusText = isModelLoaded ? "本地推理中..." : "首次加载并推理..."

        generationTask = Task {
            do {
                let s = try ensureSession(modelManager: modelManager)
                let response = try await s.generate(requestMessages, options: options) { [weak self] chunk in
                    Task { @MainActor [weak self] in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[idx].text.append(chunk)
                        self.statusText = "本地生成中..."
                        if shouldSpeak {
                            voiceManager?.feedAssistantToken(chunk)
                        }
                    }
                }

                self.isModelLoaded = true
                let ttft = response.firstTokenSeconds.map { String(format: "TTFT %.2fs · ", $0) } ?? ""
                let stats = String(
                    format: "本地 · %@%.1f tok/s · 上下文 %d",
                    ttft,
                    response.decodeTokensPerSecond,
                    response.contextLength
                )
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    if self.messages[idx].text.isEmpty {
                        self.messages[idx].text = response.text
                        if shouldSpeak { voiceManager?.feedAssistantToken(response.text) }
                    }
                    self.messages[idx].statsLine = stats
                }
                self.lastStatsText = stats
                self.statusText = "就绪"
                self.persistCurrentConversation()
                if shouldSpeak { voiceManager?.finishAssistantSpeechStream() }
            } catch is CancellationError {
                voiceManager?.stopSpeaking()
                self.statusText = "已停止"
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }),
                   self.messages[idx].text.isEmpty {
                    self.messages[idx].text = "[已停止]"
                }
                self.persistCurrentConversation()
            } catch {
                voiceManager?.stopSpeaking()
                self.statusText = "本地推理出错"
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].text = "错误: \(error.localizedDescription)"
                }
                self.persistCurrentConversation()
            }
            self.isGenerating = false
        }
    }

    private func sendCloudMessage(
        trimmed: String,
        settings: AppSettings,
        voiceManager: VoiceManager?,
        fromVoiceInput: Bool
    ) {
        let mediaFile = pendingMediaFilename
        inputText = ""
        pendingMediaFilename = nil
        pendingImagePreview = nil

        messages.append(ChatBubble(role: .user, text: trimmed, mediaFilename: mediaFile))
        let assistantBubble = ChatBubble(role: .assistant, text: "")
        messages.append(assistantBubble)
        let assistantID = assistantBubble.id
        persistCurrentConversation()

        let cloudMessages = buildCloudMessages(systemPrompt: settings.systemPrompt)
        let baseURL = settings.cloudBaseURL
        let apiKey = settings.cloudAPIKey
        let model = settings.cloudChatModel
        let temp = settings.temperature
        let topP = settings.topP
        let maxTokens = settings.maxOutputTokens
        let shouldSpeak = settings.voiceSpeakReplies || fromVoiceInput

        if shouldSpeak, let voiceManager {
            voiceManager.beginAssistantSpeechStream(config: voiceManager.makeConfig(from: settings))
        } else {
            voiceManager?.stopSpeaking()
        }

        isGenerating = true
        statusText = "云端 \(model) 生成中..."
        let start = Date()

        generationTask = Task {
            do {
                let full = try await OpenAIClient.streamChat(
                    baseURL: baseURL,
                    apiKey: apiKey,
                    model: model,
                    messages: cloudMessages,
                    temperature: temp,
                    topP: topP,
                    maxTokens: maxTokens
                ) { [weak self] chunk in
                    Task { @MainActor [weak self] in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[idx].text.append(chunk)
                        if shouldSpeak {
                            voiceManager?.feedAssistantToken(chunk)
                        }
                    }
                }

                let elapsed = Date().timeIntervalSince(start)
                let stats = String(format: "云端 %@ · %.1fs", model, elapsed)
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    if self.messages[idx].text.isEmpty {
                        self.messages[idx].text = full
                        if shouldSpeak { voiceManager?.feedAssistantToken(full) }
                    }
                    self.messages[idx].statsLine = stats
                }
                self.lastStatsText = stats
                self.statusText = "就绪"
                self.persistCurrentConversation()
                if shouldSpeak { voiceManager?.finishAssistantSpeechStream() }
            } catch is CancellationError {
                voiceManager?.stopSpeaking()
                self.statusText = "已停止"
                self.persistCurrentConversation()
            } catch {
                voiceManager?.stopSpeaking()
                self.statusText = "云端请求失败"
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].text = "云端错误: \(error.localizedDescription)"
                }
                self.persistCurrentConversation()
            }
            self.isGenerating = false
        }
    }

    func generateCloudImage(prompt: String, settings: AppSettings) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating, !isPreparing else { return }

        messages.append(ChatBubble(role: .user, text: "🎨 生图：\(trimmed)"))
        let assistantBubble = ChatBubble(role: .assistant, text: "正在调用云端模型生图...")
        messages.append(assistantBubble)
        let assistantID = assistantBubble.id
        persistCurrentConversation()

        let baseURL = settings.cloudBaseURL
        let apiKey = settings.cloudAPIKey
        let model = settings.cloudImageModel
        let size = settings.cloudImageSize

        isGenerating = true
        statusText = "云端生图中 (\(model))..."
        let start = Date()

        generationTask = Task {
            do {
                let (imgData, revised) = try await OpenAIClient.generateImage(
                    baseURL: baseURL,
                    apiKey: apiKey,
                    model: model,
                    prompt: trimmed,
                    size: size
                )
                let ext = imgData.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "png" : "jpg"
                let filename = try ConversationStore.saveImageData(imgData, ext: ext)
                let elapsed = Date().timeIntervalSince(start)
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].mediaFilename = filename
                    self.messages[idx].text = revised ?? "已生成图片（点右下角按钮可保存到相册）"
                    self.messages[idx].statsLine = String(format: "生图 %@ · %@ · %.1fs", model, size, elapsed)
                }
                self.statusText = "生图完成"
                self.persistCurrentConversation()
            } catch is CancellationError {
                self.statusText = "已取消生图"
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].text = "[已取消生图]"
                }
                self.persistCurrentConversation()
            } catch {
                self.statusText = "生图失败"
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].text = "生图错误: \(error.localizedDescription)"
                }
                self.persistCurrentConversation()
            }
            self.isGenerating = false
        }
    }

    func stopGeneration(voiceManager: VoiceManager? = nil) {
        generationTask?.cancel()
        generationTask = nil
        voiceManager?.stopSpeaking()
    }

    // MARK: - Media Attachment

    func attachImage(_ image: UIImage) {
        guard let jpeg = image.jpegData(compressionQuality: 0.88) else { return }
        do {
            let filename = try ConversationStore.saveImageData(jpeg, ext: "jpg")
            self.pendingMediaFilename = filename
            self.pendingImagePreview = image
        } catch {
            self.statusText = "图片保存失败: \(error.localizedDescription)"
        }
    }

    func clearPendingImage() {
        pendingMediaFilename = nil
        pendingImagePreview = nil
    }

    func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.0))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }

    // MARK: - Prompt Builders

    private func buildLocalQwenMessages(systemPrompt: String, currentImageURL: URL?) -> [QwenMessage] {
        var result: [QwenMessage] = []
        let sys = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sys.isEmpty {
            result.append(.system(sys))
        }

        let history = messages.dropLast()
        let lastUserIdx = history.lastIndex(where: { $0.role == .user })

        for (idx, msg) in history.enumerated() {
            switch msg.role {
            case .user:
                let img = (idx == lastUserIdx) ? currentImageURL : nil
                result.append(.user(msg.text, image: img))
            case .assistant:
                if !msg.text.isEmpty {
                    result.append(.assistant(msg.text))
                }
            case .systemNote:
                continue
            }
        }
        return result
    }

    private func buildCloudMessages(systemPrompt: String) -> [CloudChatMessage] {
        var result: [CloudChatMessage] = []
        let sys = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sys.isEmpty {
            result.append(CloudChatMessage(role: "system", text: sys, imageBase64JPEG: nil))
        }

        let history = messages.dropLast()
        let lastUserIdx = history.lastIndex(where: { $0.role == .user })

        for (idx, msg) in history.enumerated() {
            switch msg.role {
            case .user:
                var b64: String?
                if idx == lastUserIdx, let url = msg.mediaURL, let data = try? Data(contentsOf: url) {
                    b64 = data.base64EncodedString()
                }
                result.append(CloudChatMessage(role: "user", text: msg.text, imageBase64JPEG: b64))
            case .assistant:
                if !msg.text.isEmpty {
                    result.append(CloudChatMessage(role: "assistant", text: msg.text, imageBase64JPEG: nil))
                }
            case .systemNote:
                continue
            }
        }
        return result
    }
}
