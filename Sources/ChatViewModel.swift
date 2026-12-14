import Darwin
import Foundation
import PocketQwen
import UIKit
import os

@MainActor
final class ChatViewModel: ObservableObject {
    @Published var conversations: [ConversationRecord] = []
    @Published var activeConversationID: UUID
    @Published var messages: [ChatBubble] = []

    // Optional Roleplay / Tavern state bound to the active conversation (nil = standard AI chat)
    @Published var activeRoleplayCardID: UUID?
    @Published var activeStatusBarEnabled: Bool = false
    @Published var activeNovelLayout: Bool = false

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
            self.activeRoleplayCardID = first.roleplayCardID
            self.activeStatusBarEnabled = first.statusBarEnabled ?? false
            self.activeNovelLayout = first.novelLayout ?? false
        } else {
            let fresh = ConversationRecord()
            self.conversations = [fresh]
            self.activeConversationID = fresh.id
            self.messages = []
            self.activeRoleplayCardID = nil
            self.activeStatusBarEnabled = false
            self.activeNovelLayout = false
        }
    }

    // MARK: - Telemetry (Physical RAM / App Footprint / Available Headroom)

    var physicalMemoryGiB: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
    }

    var appFootprintGiB: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0 * 1024.0)
    }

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
        activeRoleplayCardID = nil
        activeStatusBarEnabled = false
        activeNovelLayout = false
        lastStatsText = ""
        ConversationStore.saveAll(conversations)
    }

    func startRoleplayConversation(
        card: RoleplayCharacterCard,
        tavernStore: TavernStore,
        voiceManager: VoiceManager? = nil
    ) {
        stopGeneration(voiceManager: voiceManager)
        persistCurrentConversation()

        var initialMessages: [ChatBubble] = []
        let opening = TavernPromptAssembler.expandMacros(
            card.firstMessage.trimmingCharacters(in: .whitespacesAndNewlines),
            charName: card.name,
            userName: tavernStore.userPersona.name
        )
        if !opening.isEmpty {
            initialMessages.append(ChatBubble(role: .assistant, text: opening, swipes: [opening], activeSwipeIndex: 0))
        }

        let fresh = ConversationRecord(
            title: "🎭 \(card.name)",
            messages: initialMessages,
            roleplayCardID: card.id,
            statusBarEnabled: card.statusBarEnabled,
            novelLayout: false
        )
        conversations.insert(fresh, at: 0)
        activeConversationID = fresh.id
        messages = initialMessages
        activeRoleplayCardID = card.id
        activeStatusBarEnabled = card.statusBarEnabled
        activeNovelLayout = false
        lastStatsText = ""
        ConversationStore.saveAll(conversations)
        showToast("已开启角色扮演：\(card.name)")
    }

    func exitRoleplayMode(voiceManager: VoiceManager? = nil) {
        createNewConversation(voiceManager: voiceManager)
        showToast("已回到标准 AI 对话模式")
    }

    func toggleActiveStatusBar() {
        activeStatusBarEnabled.toggle()
        persistCurrentConversation()
        showToast(activeStatusBarEnabled ? "已开启轻量状态栏（自动剥离历史防膨胀）" : "已关闭轻量状态栏")
    }

    func toggleActiveNovelLayout() {
        activeNovelLayout.toggle()
        persistCurrentConversation()
    }

    func selectConversation(_ record: ConversationRecord, voiceManager: VoiceManager? = nil) {
        guard record.id != activeConversationID else { return }
        stopGeneration(voiceManager: voiceManager)
        persistCurrentConversation()
        activeConversationID = record.id
        messages = record.messages
        activeRoleplayCardID = record.roleplayCardID
        activeStatusBarEnabled = record.statusBarEnabled ?? false
        activeNovelLayout = record.novelLayout ?? false
        lastStatsText = record.messages.last(where: { $0.statsLine != nil })?.statsLine ?? ""
    }

    func deleteConversation(_ record: ConversationRecord, voiceManager: VoiceManager? = nil) {
        conversations.removeAll { $0.id == record.id }
        if conversations.isEmpty {
            let fresh = ConversationRecord()
            conversations = [fresh]
            activeConversationID = fresh.id
            messages = []
            activeRoleplayCardID = nil
            activeStatusBarEnabled = false
            activeNovelLayout = false
        } else if activeConversationID == record.id {
            stopGeneration(voiceManager: voiceManager)
            let next = conversations[0]
            activeConversationID = next.id
            messages = next.messages
            activeRoleplayCardID = next.roleplayCardID
            activeStatusBarEnabled = next.statusBarEnabled ?? false
            activeNovelLayout = next.novelLayout ?? false
        }
        ConversationStore.saveAll(conversations)
    }

    func clearCurrentConversation(voiceManager: VoiceManager? = nil) {
        stopGeneration(voiceManager: voiceManager)
        messages.removeAll()
        lastStatsText = ""
        persistCurrentConversation(resetTitle: activeRoleplayCardID == nil)
    }

    private func persistCurrentConversation(resetTitle: Bool = false) {
        guard let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) else { return }
        conversations[idx].messages = messages
        conversations[idx].updatedAt = Date()
        conversations[idx].roleplayCardID = activeRoleplayCardID
        conversations[idx].statusBarEnabled = activeStatusBarEnabled
        conversations[idx].novelLayout = activeNovelLayout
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

    // MARK: - Message Actions (Edit / Swipe / Rewind / Speak)

    func editMessage(id: UUID, newText: String) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        messages[idx].text = trimmed
        if var swipes = messages[idx].swipes, !swipes.isEmpty {
            let cur = min(max(messages[idx].activeSwipeIndex ?? (swipes.count - 1), 0), swipes.count - 1)
            swipes[cur] = trimmed
            messages[idx].swipes = swipes
            messages[idx].activeSwipeIndex = cur
        }
        persistCurrentConversation()
        showToast("已修改楼层内容")
    }

    func switchSwipe(messageID: UUID, delta: Int) {
        guard !isGenerating,
              let idx = messages.firstIndex(where: { $0.id == messageID }),
              let swipes = messages[idx].swipes,
              swipes.count > 1 else { return }
        let current = messages[idx].activeSwipeIndex ?? (swipes.count - 1)
        let next = (current + delta + swipes.count) % swipes.count
        messages[idx].activeSwipeIndex = next
        messages[idx].text = swipes[next]
        persistCurrentConversation()
    }

    func rewindToMessage(id: UUID, voiceManager: VoiceManager? = nil) {
        stopGeneration(voiceManager: voiceManager)
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        if idx + 1 < messages.count {
            messages.removeSubrange((idx + 1)...)
            persistCurrentConversation()
            showToast("已回溯至该楼层")
        }
    }

    func speakMessage(
        _ bubble: ChatBubble,
        settings: AppSettings,
        tavernStore: TavernStore?,
        voiceManager: VoiceManager
    ) {
        let cfg = makeTTSConfig(settings: settings, tavernStore: tavernStore, voiceManager: voiceManager)
        voiceManager.speakFullText(bubble.text, config: cfg)
    }

    private func makeTTSConfig(
        settings: AppSettings,
        tavernStore: TavernStore?,
        voiceManager: VoiceManager
    ) -> TTSConfig {
        let card = tavernStore?.character(for: activeRoleplayCardID)
        return voiceManager.makeConfig(
            from: settings,
            onlineVoiceOverride: card?.preferredOnlineVoice
        )
    }

    private func effectiveSystemPrompt(
        settings: AppSettings,
        tavernStore: TavernStore?,
        historySlice: [ChatBubble]
    ) -> String {
        let card = tavernStore?.character(for: activeRoleplayCardID)
        return TavernPromptAssembler.buildSystemPrompt(
            baseSystemPrompt: settings.systemPrompt,
            character: card,
            persona: tavernStore?.userPersona ?? .defaultPersona,
            lorebook: tavernStore?.lorebook ?? [],
            recentMessages: historySlice,
            statusBarEnabled: activeStatusBarEnabled
        )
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
        tavernStore: TavernStore? = nil,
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
            sendCloudMessage(trimmed: trimmed, settings: settings, tavernStore: tavernStore, voiceManager: voiceManager, fromVoiceInput: fromVoiceInput)
        } else {
            sendLocalMessage(trimmed: trimmed, modelManager: modelManager, settings: settings, tavernStore: tavernStore, voiceManager: voiceManager, fromVoiceInput: fromVoiceInput)
        }
    }

    /// Regenerates an assistant message and stores all versions in `swipes` so the user can flip between them.
    func regenerateAssistantMessage(
        id: UUID,
        modelManager: ModelManager,
        settings: AppSettings,
        tavernStore: TavernStore? = nil,
        voiceManager: VoiceManager? = nil
    ) {
        guard !isGenerating, !isPreparing,
              let targetIdx = messages.firstIndex(where: { $0.id == id && $0.role == .assistant }) else { return }

        if settings.backendMode == .local && !modelManager.isReady {
            showToast("请先在「模型」页选择本地 GGUF 文件")
            return
        }

        // Preserve current version in swipes array
        var existingSwipes = messages[targetIdx].swipes ?? (messages[targetIdx].text.isEmpty ? [] : [messages[targetIdx].text])
        if existingSwipes.isEmpty && !messages[targetIdx].text.isEmpty {
            existingSwipes = [messages[targetIdx].text]
        }
        // Trim any messages strictly after targetIdx when regenerating an earlier turn
        if targetIdx + 1 < messages.count {
            messages.removeSubrange((targetIdx + 1)...)
        }
        existingSwipes.append("")
        let newSwipeIdx = existingSwipes.count - 1
        messages[targetIdx].swipes = existingSwipes
        messages[targetIdx].activeSwipeIndex = newSwipeIdx
        messages[targetIdx].text = ""
        messages[targetIdx].statsLine = nil
        persistCurrentConversation()

        let historySlice = Array(messages[..<targetIdx])
        streamIntoAssistantBubble(
            assistantID: id,
            swipeIndex: newSwipeIdx,
            appendToExisting: false,
            historySlice: historySlice,
            extraContinuationPrompt: nil,
            currentImageURL: nil,
            modelManager: modelManager,
            settings: settings,
            tavernStore: tavernStore,
            voiceManager: voiceManager,
            fromVoiceInput: false
        )
    }

    /// Continues generating seamlessly onto the last assistant bubble without creating a fake user turn.
    func continueLastAssistant(
        modelManager: ModelManager,
        settings: AppSettings,
        tavernStore: TavernStore? = nil,
        voiceManager: VoiceManager? = nil
    ) {
        guard !isGenerating, !isPreparing,
              let lastIdx = messages.indices.last,
              messages[lastIdx].role == .assistant else { return }

        if settings.backendMode == .local && !modelManager.isReady {
            showToast("请先在「模型」页选择本地 GGUF 文件")
            return
        }

        let targetID = messages[lastIdx].id
        let swipeIdx = messages[lastIdx].activeSwipeIndex
        let historySlice = messages
        streamIntoAssistantBubble(
            assistantID: targetID,
            swipeIndex: swipeIdx,
            appendToExisting: true,
            historySlice: historySlice,
            extraContinuationPrompt: "请紧接你上一条回复的末尾自然续写，不要重复已经写过的内容，直接续写正文。",
            currentImageURL: nil,
            modelManager: modelManager,
            settings: settings,
            tavernStore: tavernStore,
            voiceManager: voiceManager,
            fromVoiceInput: false
        )
    }

    private func sendLocalMessage(
        trimmed: String,
        modelManager: ModelManager,
        settings: AppSettings,
        tavernStore: TavernStore?,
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
        let assistantBubble = ChatBubble(role: .assistant, text: "", swipes: [""], activeSwipeIndex: 0)
        messages.append(assistantBubble)
        let assistantID = assistantBubble.id
        persistCurrentConversation()

        let historySlice = Array(messages.dropLast())
        streamIntoAssistantBubble(
            assistantID: assistantID,
            swipeIndex: 0,
            appendToExisting: false,
            historySlice: historySlice,
            extraContinuationPrompt: nil,
            currentImageURL: imageURL,
            modelManager: modelManager,
            settings: settings,
            tavernStore: tavernStore,
            voiceManager: voiceManager,
            fromVoiceInput: fromVoiceInput
        )
    }

    private func sendCloudMessage(
        trimmed: String,
        settings: AppSettings,
        tavernStore: TavernStore?,
        voiceManager: VoiceManager?,
        fromVoiceInput: Bool
    ) {
        let mediaFile = pendingMediaFilename
        inputText = ""
        pendingMediaFilename = nil
        pendingImagePreview = nil

        messages.append(ChatBubble(role: .user, text: trimmed, mediaFilename: mediaFile))
        let assistantBubble = ChatBubble(role: .assistant, text: "", swipes: [""], activeSwipeIndex: 0)
        messages.append(assistantBubble)
        let assistantID = assistantBubble.id
        persistCurrentConversation()

        let historySlice = Array(messages.dropLast())
        streamIntoAssistantBubble(
            assistantID: assistantID,
            swipeIndex: 0,
            appendToExisting: false,
            historySlice: historySlice,
            extraContinuationPrompt: nil,
            currentImageURL: nil,
            modelManager: nil,
            settings: settings,
            tavernStore: tavernStore,
            voiceManager: voiceManager,
            fromVoiceInput: fromVoiceInput
        )
    }

    private func streamIntoAssistantBubble(
        assistantID: UUID,
        swipeIndex: Int?,
        appendToExisting: Bool,
        historySlice: [ChatBubble],
        extraContinuationPrompt: String?,
        currentImageURL: URL?,
        modelManager: ModelManager?,
        settings: AppSettings,
        tavernStore: TavernStore?,
        voiceManager: VoiceManager?,
        fromVoiceInput: Bool
    ) {
        let sysPrompt = effectiveSystemPrompt(settings: settings, tavernStore: tavernStore, historySlice: historySlice)
        let shouldSpeak = settings.voiceSpeakReplies || fromVoiceInput

        if shouldSpeak, let voiceManager {
            voiceManager.beginAssistantSpeechStream(
                config: makeTTSConfig(settings: settings, tavernStore: tavernStore, voiceManager: voiceManager)
            )
        } else {
            voiceManager?.stopSpeaking()
        }

        isGenerating = true

        if settings.backendMode == .cloud {
            var cloudMessages = buildCloudMessages(systemPrompt: sysPrompt, history: historySlice)
            if let cont = extraContinuationPrompt {
                cloudMessages.append(CloudChatMessage(role: "user", text: cont, imageBase64JPEG: nil))
            }
            let baseURL = settings.cloudBaseURL
            let apiKey = settings.cloudAPIKey
            let model = settings.cloudChatModel
            let temp = settings.temperature
            let topP = settings.topP
            let maxTokens = settings.maxOutputTokens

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
                            self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
                            if shouldSpeak {
                                voiceManager?.feedAssistantToken(chunk)
                            }
                        }
                    }

                    let elapsed = Date().timeIntervalSince(start)
                    let stats = String(format: "云端 %@ · %.1fs", model, elapsed)
                    if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                        if !appendToExisting && self.messages[idx].text.isEmpty {
                            self.messages[idx].text = full
                            if shouldSpeak { voiceManager?.feedAssistantToken(full) }
                        }
                        self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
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
                        let errText = "云端错误: \(error.localizedDescription)"
                        if appendToExisting {
                            self.messages[idx].text.append("\n[\(errText)]")
                        } else {
                            self.messages[idx].text = errText
                        }
                        self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
                    }
                    self.persistCurrentConversation()
                }
                self.isGenerating = false
            }
            return
        }

        // Local Offline Qwen4
        guard let modelManager else {
            isGenerating = false
            return
        }

        var requestMessages = buildLocalQwenMessages(
            systemPrompt: sysPrompt,
            history: historySlice,
            currentImageURL: currentImageURL
        )
        if let cont = extraContinuationPrompt {
            requestMessages.append(.user(cont))
        }
        let options = settings.makeQwenOptions()
        statusText = isModelLoaded ? "本地推理中..." : "首次加载并推理..."

        generationTask = Task {
            do {
                let s = try ensureSession(modelManager: modelManager)
                let response = try await s.generate(requestMessages, options: options) { [weak self] chunk in
                    Task { @MainActor [weak self] in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[idx].text.append(chunk)
                        self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
                        self.statusText = "本地生成中..."
                        if shouldSpeak {
                            voiceManager?.feedAssistantToken(chunk)
                        }
                    }
                }

                self.isModelLoaded = true
                let ttft = response.firstTokenSeconds.map { String(format: "TTFT %.2fs · ", $0) } ?? ""
                let cacheTag = response.expertWindow > 0 ? "缓存 \(response.expertWindow)/层 · " : ""
                let stats = String(
                    format: "本地 · %@%.1f tok/s · %@上下文 %d",
                    ttft,
                    response.decodeTokensPerSecond,
                    cacheTag,
                    response.contextLength
                )
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    if !appendToExisting && self.messages[idx].text.isEmpty {
                        self.messages[idx].text = response.text
                        if shouldSpeak { voiceManager?.feedAssistantToken(response.text) }
                    }
                    self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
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
                    self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
                }
                self.persistCurrentConversation()
            } catch {
                voiceManager?.stopSpeaking()
                self.statusText = "本地推理出错"
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    let errText = "错误: \(error.localizedDescription)"
                    if appendToExisting {
                        self.messages[idx].text.append("\n[\(errText)]")
                    } else {
                        self.messages[idx].text = errText
                    }
                    self.syncActiveSwipe(at: idx, swipeIndex: swipeIndex)
                }
                self.persistCurrentConversation()
            }
            self.isGenerating = false
        }
    }

    private func syncActiveSwipe(at idx: Int, swipeIndex: Int?) {
        guard var swipes = messages[idx].swipes, !swipes.isEmpty else { return }
        let target = min(max(swipeIndex ?? (swipes.count - 1), 0), swipes.count - 1)
        swipes[target] = messages[idx].text
        messages[idx].swipes = swipes
        messages[idx].activeSwipeIndex = target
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

    // MARK: - Prompt Builders (with automatic old [STATUS] block stripping)

    private func buildLocalQwenMessages(
        systemPrompt: String,
        history: [ChatBubble],
        currentImageURL: URL?
    ) -> [QwenMessage] {
        var result: [QwenMessage] = []
        let sys = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sys.isEmpty {
            result.append(.system(sys))
        }

        let lastUserIdx = history.lastIndex(where: { $0.role == .user })
        let lastAssistantIdx = history.lastIndex(where: { $0.role == .assistant })

        for (idx, msg) in history.enumerated() {
            switch msg.role {
            case .user:
                let img = (idx == lastUserIdx) ? currentImageURL : nil
                result.append(.user(msg.text, image: img))
            case .assistant:
                let cleaned = (idx == lastAssistantIdx && activeStatusBarEnabled)
                    ? msg.text
                    : TavernStatusParser.stripStatusBlocks(from: msg.text)
                if !cleaned.isEmpty {
                    result.append(.assistant(cleaned))
                }
            case .systemNote:
                continue
            }
        }
        return result
    }

    private func buildCloudMessages(
        systemPrompt: String,
        history: [ChatBubble]
    ) -> [CloudChatMessage] {
        var result: [CloudChatMessage] = []
        let sys = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sys.isEmpty {
            result.append(CloudChatMessage(role: "system", text: sys, imageBase64JPEG: nil))
        }

        let lastUserIdx = history.lastIndex(where: { $0.role == .user })
        let lastAssistantIdx = history.lastIndex(where: { $0.role == .assistant })

        for (idx, msg) in history.enumerated() {
            switch msg.role {
            case .user:
                var b64: String?
                if idx == lastUserIdx, let url = msg.mediaURL, let data = try? Data(contentsOf: url) {
                    b64 = data.base64EncodedString()
                }
                result.append(CloudChatMessage(role: "user", text: msg.text, imageBase64JPEG: b64))
            case .assistant:
                let cleaned = (idx == lastAssistantIdx && activeStatusBarEnabled)
                    ? msg.text
                    : TavernStatusParser.stripStatusBlocks(from: msg.text)
                if !cleaned.isEmpty {
                    result.append(CloudChatMessage(role: "assistant", text: cleaned, imageBase64JPEG: nil))
                }
            case .systemNote:
                continue
            }
        }
        return result
    }
}
