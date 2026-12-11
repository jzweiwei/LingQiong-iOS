import AVFoundation
import Foundation
import NaturalLanguage
import Speech

struct OfflineVoiceOption: Identifiable, Hashable {
    let id: String
    let name: String
    let language: String
    let qualityLabel: String

    var displayName: String {
        qualityLabel.isEmpty ? "\(name) (\(language))" : "\(name) · \(qualityLabel) (\(language))"
    }
}

struct TTSConfig: Sendable {
    let provider: VoiceTTSProvider
    let offlineVoiceIdentifier: String
    let offlineRate: Float
    let kokoroSpeakerID: Int
    let kokoroSpeed: Float
    let zipVoiceProfileID: String
    let zipVoiceSpeed: Float
    let zipVoiceNumSteps: Int
    let autoFallbackOffline: Bool
    let onlineBaseURL: String
    let onlineAPIKey: String
    let onlineModel: String
    let onlineVoice: String
    let onlineSpeed: Double
    let onlineProtocol: OnlineTTSProtocol
    let onlineStyleInstruction: String
}

/// On-device offline speech recognition + 3-engine streaming TTS (Kokoro Neural / Online Compatible / System Offline).
@MainActor
final class VoiceManager: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var isSpeaking = false
    @Published var liveTranscript = ""
    @Published var voiceError: String?
    @Published var activeTTSBadge: String = ""

    weak var kokoroManager: KokoroTTSManager?
    weak var zipVoiceManager: ZipVoiceTTSManager?

    var onTranscriptFinalized: ((String) -> Void)?
    var onFinishedSpeakingAll: (() -> Void)?

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?

    private var sentenceBuffer = ""
    private var insideThinkBlock = false
    private var insideStatusBlock = false
    private var pendingSystemUtterances = 0
    private var streamFinished = true
    private var activeConfig = TTSConfig(
        provider: .offlineSystem,
        offlineVoiceIdentifier: "",
        offlineRate: 0.52,
        kokoroSpeakerID: 3,
        kokoroSpeed: 1.05,
        zipVoiceProfileID: "",
        zipVoiceSpeed: 1.0,
        zipVoiceNumSteps: 4,
        autoFallbackOffline: true,
        onlineBaseURL: "",
        onlineAPIKey: "",
        onlineModel: "",
        onlineVoice: "",
        onlineSpeed: 1.0,
        onlineProtocol: .auto,
        onlineStyleInstruction: ""
    )
    private var fellBackThisTurn = false
    private var speechGenerationID = 0

    // Ordered FIFO audio queue shared by Online TTS (MP3) and Kokoro Neural TTS (WAV).
    private final class AudioSlot {
        let sentence: String
        var audioData: Data?
        var failed = false
        var ready = false
        var task: Task<Void, Never>?

        init(sentence: String) {
            self.sentence = sentence
        }
    }

    private var audioQueue: [AudioSlot] = []
    private var playingAudioSlot = false

    private var silenceTimer: Timer?
    private var didHearSpeech = false
    private var autoSendOnSilence = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - Voice Discovery & Dedicated Per-Engine Previews

    static func availableOfflineVoices() -> [OfflineVoiceOption] {
        let priorityLangs = ["zh", "en", "ja"]
        let all = AVSpeechSynthesisVoice.speechVoices().filter { v in
            priorityLangs.contains(where: { v.language.lowercased().hasPrefix($0) })
        }

        let mapped: [(Int, Int, OfflineVoiceOption)] = all.map { v in
            let langRank: Int
            let lower = v.language.lowercased()
            if lower.hasPrefix("zh-cn") { langRank = 0 }
            else if lower.hasPrefix("zh") { langRank = 1 }
            else if lower.hasPrefix("en") { langRank = 2 }
            else { langRank = 3 }

            let qualRank: Int
            let qualLabel: String
            switch v.quality {
            case .premium:
                qualRank = 0
                qualLabel = "优质"
            case .enhanced:
                qualRank = 1
                qualLabel = "增强"
            default:
                qualRank = 2
                qualLabel = ""
            }
            return (langRank, qualRank, OfflineVoiceOption(
                id: v.identifier,
                name: v.name,
                language: v.language,
                qualityLabel: qualLabel
            ))
        }

        return mapped
            .sorted { lhs, rhs in
                if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return lhs.2.name.localizedStandardCompare(rhs.2.name) == .orderedAscending
            }
            .map(\.2)
    }

    func makeConfig(
        from settings: AppSettings,
        onlineVoiceOverride: String? = nil,
        kokoroSpeakerOverride: Int? = nil,
        zipVoiceProfileOverride: String? = nil
    ) -> TTSConfig {
        let overrideVoice = onlineVoiceOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let overrideZip = zipVoiceProfileOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return TTSConfig(
            provider: settings.ttsProvider,
            offlineVoiceIdentifier: settings.offlineVoiceIdentifier,
            offlineRate: settings.voiceRate,
            kokoroSpeakerID: kokoroSpeakerOverride ?? settings.kokoroSpeakerID,
            kokoroSpeed: settings.kokoroSpeed,
            zipVoiceProfileID: overrideZip.isEmpty ? settings.zipVoiceProfileID : overrideZip,
            zipVoiceSpeed: settings.zipVoiceSpeed,
            zipVoiceNumSteps: settings.zipVoiceNumSteps,
            autoFallbackOffline: settings.ttsAutoFallbackOffline,
            onlineBaseURL: settings.effectiveTTSBaseURL,
            onlineAPIKey: settings.effectiveTTSAPIKey,
            onlineModel: settings.ttsModel,
            onlineVoice: overrideVoice.isEmpty ? settings.ttsVoiceName : overrideVoice,
            onlineSpeed: settings.ttsOnlineSpeed,
            onlineProtocol: settings.ttsProtocol,
            onlineStyleInstruction: settings.ttsStyleInstruction
        )
    }

    func speakFullText(_ text: String, config: TTSConfig) {
        beginAssistantSpeechStream(config: config)
        feedAssistantToken(text)
        finishAssistantSpeechStream()
    }

    /// Strict direct online TTS preview (never silently falls back, returns exact success/error note).
    func previewOnlineTTS(
        baseURL: String,
        apiKey: String,
        model: String,
        voice: String,
        speed: Double,
        protocolMode: OnlineTTSProtocol,
        styleInstruction: String
    ) async -> String {
        stopSpeaking()
        configurePlaybackSession()
        let sample = "你好，这是灵穹的在线兼容语音试听测试。"
        do {
            let data = try await OpenAIClient.synthesizeSpeech(
                baseURL: baseURL,
                apiKey: apiKey,
                model: model,
                voice: voice,
                input: sample,
                speed: speed,
                protocolMode: protocolMode,
                styleInstruction: styleInstruction
            )
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.prepareToPlay()
            self.audioPlayer = player
            self.playingAudioSlot = true
            self.isSpeaking = true
            self.activeTTSBadge = "在线试听"
            player.play()
            return "✅ 在线 TTS 试听播放中（音色: \(voice.isEmpty ? "默认" : voice)）"
        } catch {
            return "❌ 在线试听失败: \(error.localizedDescription)"
        }
    }

    /// Direct offline Kokoro v1.1 neural TTS preview.
    func previewKokoroTTS(speakerID: Int, speed: Float) async -> String {
        stopSpeaking()
        guard let kokoro = kokoroManager, kokoro.isInstalled else {
            return "❌ 请先点击上方下载 Kokoro v1.1 中文语音包 (~176 MB)"
        }
        configurePlaybackSession()
        let sample = speakerID <= 2
            ? "Hello! This is LingQiong speaking completely offline with Kokoro."
            : "你好，我是灵穹离线神经语音，飞行模式下也能像真人一样陪你聊天。"
        do {
            let start = Date()
            let wav = try await kokoro.synthesizeWAV(text: sample, speakerID: speakerID, speed: speed)
            let elapsed = Date().timeIntervalSince(start)
            let player = try AVAudioPlayer(data: wav)
            player.delegate = self
            player.prepareToPlay()
            self.audioPlayer = player
            self.playingAudioSlot = true
            self.isSpeaking = true
            self.activeTTSBadge = "Kokoro #\(speakerID)"
            player.play()
            return String(format: "✅ Kokoro 音色 #%d 试听中（离线合成 %.2fs）", speakerID, elapsed)
        } catch {
            return "❌ Kokoro 试听失败: \(error.localizedDescription)"
        }
    }

    /// Direct offline ZipVoice zero-shot cloning preview.
    func previewZipVoiceTTS(profile: ZipVoiceProfile, speed: Float, numSteps: Int) async -> String {
        stopSpeaking()
        guard let zip = zipVoiceManager, zip.isInstalled else {
            return "❌ 请先下载 ZipVoice 离线克隆模型包 (~162 MB)"
        }
        configurePlaybackSession()
        let sample = "你好，这是灵穹的离线音色克隆试听。飞行模式下也能用你喜欢的声音陪你聊天。"
        do {
            let start = Date()
            let wav = try await zip.synthesizeWAV(text: sample, profile: profile, speed: speed, numSteps: numSteps)
            let elapsed = Date().timeIntervalSince(start)
            let player = try AVAudioPlayer(data: wav)
            player.delegate = self
            player.prepareToPlay()
            self.audioPlayer = player
            self.playingAudioSlot = true
            self.isSpeaking = true
            self.activeTTSBadge = "克隆: \(profile.name)"
            player.play()
            return String(format: "✅ 克隆音色「%@」试听中（CPU 离线合成 %.2fs）", profile.name, elapsed)
        } catch {
            return "❌ ZipVoice 克隆试听失败: \(error.localizedDescription)"
        }
    }

    /// Direct Apple system offline TTS preview.
    func previewSystemOfflineTTS(voiceID: String, rate: Float) {
        let cfg = TTSConfig(
            provider: .offlineSystem,
            offlineVoiceIdentifier: voiceID,
            offlineRate: rate,
            kokoroSpeakerID: 3,
            kokoroSpeed: 1.0,
            zipVoiceProfileID: "",
            zipVoiceSpeed: 1.0,
            zipVoiceNumSteps: 4,
            autoFallbackOffline: true,
            onlineBaseURL: "",
            onlineAPIKey: "",
            onlineModel: "",
            onlineVoice: "",
            onlineSpeed: 1.0,
            onlineProtocol: .auto,
            onlineStyleInstruction: ""
        )
        beginAssistantSpeechStream(config: cfg)
        feedAssistantToken("你好，这是苹果系统自带离线语音试听。")
        finishAssistantSpeechStream()
    }

    // MARK: - Nonisolated Objective-C Bridges (Swift 6 safe)

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    nonisolated private static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }
    }

    nonisolated private static func createRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onEvent: @escaping @Sendable (String?, Bool, Error?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            onEvent(text, isFinal, error)
        }
    }

    // MARK: - Permissions

    func requestPermissions() async -> Bool {
        let speechStatus = await Self.requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            voiceError = "请在系统「设置」中允许灵穹使用语音识别"
            return false
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            voiceError = "请在系统「设置」中允许灵穹使用麦克风"
            return false
        }
        return true
    }

    // MARK: - On-Device Speech Recognition (STT)

    func startListening(localeIdentifier: String, autoSendOnSilence: Bool) {
        stopSpeaking()
        if isListening {
            stopListening(commit: true)
            return
        }

        voiceError = nil
        self.autoSendOnSilence = autoSendOnSilence
        self.didHearSpeech = false
        self.liveTranscript = ""

        Task {
            guard await requestPermissions() else { return }
            beginRecognitionSession(localeIdentifier: localeIdentifier)
        }
    }

    private func beginRecognitionSession(localeIdentifier: String) {
        cleanupRecognition()

        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
            ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            voiceError = "当前设备语音识别不可用"
            return
        }
        self.speechRecognizer = recognizer

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothHFP, .duckOthers]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            voiceError = "音频会话启动失败: \(error.localizedDescription)"
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            voiceError = "麦克风音频格式初始化失败，请重试"
            cleanupRecognition()
            return
        }
        Self.installAudioTap(on: inputNode, format: format, request: request)

        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            voiceError = "麦克风启动失败: \(error.localizedDescription)"
            cleanupRecognition()
            return
        }

        isListening = true

        recognitionTask = Self.createRecognitionTask(recognizer: recognizer, request: request) { [weak self] text, isFinal, error in
            Task { @MainActor [weak self] in
                guard let self, self.isListening else { return }
                if let text, !text.isEmpty {
                    self.liveTranscript = text
                    self.didHearSpeech = true
                    if self.autoSendOnSilence {
                        self.resetSilenceTimer()
                    }
                }
                if isFinal {
                    self.stopListening(commit: true)
                    return
                }
                if let error {
                    let nsErr = error as NSError
                    if self.isListening && nsErr.code != 216 && nsErr.code != 203 {
                        self.voiceError = error.localizedDescription
                    }
                    self.stopListening(commit: self.didHearSpeech)
                }
            }
        }
    }

    func stopListening(commit: Bool) {
        silenceTimer?.invalidate()
        silenceTimer = nil

        let wasListening = isListening
        let captured = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        isListening = false
        cleanupRecognition()

        if wasListening && commit && !captured.isEmpty {
            liveTranscript = ""
            onTranscriptFinalized?(captured)
        }
    }

    private func cleanupRecognition() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isListening, self.didHearSpeech else { return }
                self.stopListening(commit: true)
            }
        }
    }

    // MARK: - Streaming 3-Engine TTS

    func beginAssistantSpeechStream(config: TTSConfig) {
        stopSpeaking()
        speechGenerationID += 1
        activeConfig = config
        fellBackThisTurn = false
        sentenceBuffer = ""
        insideThinkBlock = false
        insideStatusBlock = false
        pendingSystemUtterances = 0
        streamFinished = false

        switch config.provider {
        case .localZipVoice:
            if zipVoiceManager?.isInstalled == true,
               let prof = zipVoiceManager?.profile(for: config.zipVoiceProfileID) {
                activeTTSBadge = "克隆: \(prof.name)"
            } else {
                activeTTSBadge = "系统离线 (未装 ZipVoice)"
            }
        case .localKokoro:
            if kokoroManager?.isInstalled == true {
                activeTTSBadge = "Kokoro 离线"
            } else {
                activeTTSBadge = "系统离线 (未装 Kokoro)"
            }
        case .onlineOpenAI:
            activeTTSBadge = config.onlineAPIKey.trimmingCharacters(in: .whitespaces).isEmpty ? "离线回落" : "在线 TTS"
        case .offlineSystem:
            activeTTSBadge = "系统离线"
        }

        configurePlaybackSession()
    }

    func feedAssistantToken(_ chunk: String) {
        sentenceBuffer.append(chunk)
        extractAndSpeakReadySentences(flushAll: false)
    }

    func finishAssistantSpeechStream() {
        streamFinished = true
        extractAndSpeakReadySentences(flushAll: true)
        checkIfAllFinished()
    }

    func stopSpeaking() {
        speechGenerationID += 1
        sentenceBuffer = ""
        insideThinkBlock = false
        insideStatusBlock = false
        pendingSystemUtterances = 0
        streamFinished = true
        playingAudioSlot = false
        for slot in audioQueue {
            slot.task?.cancel()
        }
        audioQueue.removeAll()
        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    private func configurePlaybackSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true)
        } catch {
            // Non-fatal
        }
    }

    private func extractAndSpeakReadySentences(flushAll: Bool) {
        while true {
            if insideStatusBlock {
                if let endRange = sentenceBuffer.range(of: "[/STATUS]", options: .caseInsensitive) {
                    sentenceBuffer.removeSubrange(sentenceBuffer.startIndex..<endRange.upperBound)
                    insideStatusBlock = false
                } else {
                    if sentenceBuffer.count > 16 {
                        sentenceBuffer = String(sentenceBuffer.suffix(16))
                    }
                    return
                }
            } else if insideThinkBlock {
                if let endRange = sentenceBuffer.range(of: "</think>") {
                    sentenceBuffer.removeSubrange(sentenceBuffer.startIndex..<endRange.upperBound)
                    insideThinkBlock = false
                } else {
                    if sentenceBuffer.count > 12 {
                        sentenceBuffer = String(sentenceBuffer.suffix(12))
                    }
                    return
                }
            } else if let statusStart = sentenceBuffer.range(of: "[STATUS]", options: .caseInsensitive) {
                let before = String(sentenceBuffer[..<statusStart.lowerBound])
                if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    enqueueSpeak(before)
                }
                sentenceBuffer.removeSubrange(sentenceBuffer.startIndex..<statusStart.upperBound)
                insideStatusBlock = true
            } else if let startRange = sentenceBuffer.range(of: "<think>") {
                let before = String(sentenceBuffer[..<startRange.lowerBound])
                if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    enqueueSpeak(before)
                }
                sentenceBuffer.removeSubrange(sentenceBuffer.startIndex..<startRange.upperBound)
                insideThinkBlock = true
            } else {
                break
            }
        }

        let terminators: Set<Character> = ["。", "！", "？", "!", "?", "\n", "；", ";"]
        var scanIdx = sentenceBuffer.startIndex
        while scanIdx < sentenceBuffer.endIndex {
            let ch = sentenceBuffer[scanIdx]
            let nextIdx = sentenceBuffer.index(after: scanIdx)
            if terminators.contains(ch) {
                let candidate = String(sentenceBuffer[..<nextIdx])
                if candidate.count >= 4 || ch == "\n" {
                    sentenceBuffer.removeSubrange(sentenceBuffer.startIndex..<nextIdx)
                    enqueueSpeak(candidate)
                    scanIdx = sentenceBuffer.startIndex
                    continue
                }
            }
            scanIdx = nextIdx
        }

        if flushAll {
            let tail = sentenceBuffer
            sentenceBuffer = ""
            if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                enqueueSpeak(tail)
            }
        }
    }

    private func enqueueSpeak(_ rawText: String) {
        let cleaned = sanitizeForSpeech(rawText)
        guard !cleaned.isEmpty else { return }

        switch activeConfig.provider {
        case .localZipVoice:
            if zipVoiceManager?.isInstalled == true,
               let profile = zipVoiceManager?.profile(for: activeConfig.zipVoiceProfileID),
               !profile.referenceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                enqueueZipVoiceTTS(cleaned, profile: profile)
            } else if kokoroManager?.isInstalled == true {
                enqueueKokoroTTS(cleaned)
            } else {
                enqueueSystemOfflineTTS(cleaned)
            }

        case .localKokoro:
            if kokoroManager?.isInstalled == true {
                enqueueKokoroTTS(cleaned)
            } else {
                enqueueSystemOfflineTTS(cleaned)
            }

        case .onlineOpenAI:
            let hasKey = !activeConfig.onlineAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !fellBackThisTurn && hasKey {
                enqueueOnlineTTS(cleaned)
            } else if activeConfig.autoFallbackOffline {
                enqueueOfflineFallback(cleaned)
            }

        case .offlineSystem:
            enqueueSystemOfflineTTS(cleaned)
        }
    }

    private func enqueueOfflineFallback(_ cleaned: String) {
        if zipVoiceManager?.isInstalled == true,
           let prof = zipVoiceManager?.profile(for: activeConfig.zipVoiceProfileID),
           !prof.referenceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeTTSBadge = "ZipVoice (离线回落)"
            enqueueZipVoiceTTS(cleaned, profile: prof)
        } else if kokoroManager?.isInstalled == true {
            activeTTSBadge = "Kokoro (离线回落)"
            enqueueKokoroTTS(cleaned)
        } else {
            activeTTSBadge = "系统离线 (回落)"
            enqueueSystemOfflineTTS(cleaned)
        }
    }

    private func enqueueZipVoiceTTS(_ text: String, profile: ZipVoiceProfile) {
        guard let zip = zipVoiceManager else {
            enqueueSystemOfflineTTS(text)
            return
        }
        let genID = speechGenerationID
        let spd = activeConfig.zipVoiceSpeed
        let steps = activeConfig.zipVoiceNumSteps
        let slot = AudioSlot(sentence: text)
        audioQueue.append(slot)
        isSpeaking = true

        slot.task = Task { [weak self] in
            do {
                let wav = try await zip.synthesizeWAV(text: text, profile: profile, speed: spd, numSteps: steps)
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.audioData = wav
                    slot.ready = true
                    self.pumpAudioQueue()
                }
            } catch {
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.failed = true
                    slot.ready = true
                    self.voiceError = "ZipVoice 克隆合成出错: \(error.localizedDescription)"
                    self.pumpAudioQueue()
                }
            }
        }
    }

    private func enqueueKokoroTTS(_ text: String) {
        guard let kokoro = kokoroManager else {
            enqueueSystemOfflineTTS(text)
            return
        }
        let genID = speechGenerationID
        let sid = activeConfig.kokoroSpeakerID
        let spd = activeConfig.kokoroSpeed
        let slot = AudioSlot(sentence: text)
        audioQueue.append(slot)
        isSpeaking = true

        slot.task = Task { [weak self] in
            do {
                let wav = try await kokoro.synthesizeWAV(text: text, speakerID: sid, speed: spd)
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.audioData = wav
                    slot.ready = true
                    self.pumpAudioQueue()
                }
            } catch {
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.failed = true
                    slot.ready = true
                    self.voiceError = "Kokoro 合成出错: \(error.localizedDescription)"
                    self.pumpAudioQueue()
                }
            }
        }
    }

    private func enqueueOnlineTTS(_ text: String) {
        let genID = speechGenerationID
        let cfg = activeConfig
        let slot = AudioSlot(sentence: text)
        audioQueue.append(slot)
        isSpeaking = true

        slot.task = Task { [weak self] in
            do {
                let data = try await OpenAIClient.synthesizeSpeech(
                    baseURL: cfg.onlineBaseURL,
                    apiKey: cfg.onlineAPIKey,
                    model: cfg.onlineModel,
                    voice: cfg.onlineVoice,
                    input: text,
                    speed: cfg.onlineSpeed,
                    protocolMode: cfg.onlineProtocol,
                    styleInstruction: cfg.onlineStyleInstruction
                )
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.audioData = data
                    slot.ready = true
                    self.pumpAudioQueue()
                }
            } catch {
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.failed = true
                    slot.ready = true
                    let fallbackTarget = (self.kokoroManager?.isInstalled == true) ? "Kokoro 离线神经音色" : "系统离线音色"
                    self.voiceError = "在线 TTS 失败，\(cfg.autoFallbackOffline ? "已自动回落到 \(fallbackTarget)" : error.localizedDescription)"
                    if cfg.autoFallbackOffline {
                        self.fellBackThisTurn = true
                    }
                    self.pumpAudioQueue()
                }
            }
        }
    }

    private func pumpAudioQueue() {
        guard !playingAudioSlot else { return }
        guard let head = audioQueue.first, head.ready else {
            checkIfAllFinished()
            return
        }
        audioQueue.removeFirst()

        if let data = head.audioData {
            do {
                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                player.prepareToPlay()
                self.audioPlayer = player
                self.playingAudioSlot = true
                self.isSpeaking = true
                player.play()
                return
            } catch {
                // Fall through to fallback
            }
        }

        if activeConfig.provider == .onlineOpenAI && activeConfig.autoFallbackOffline {
            enqueueOfflineFallback(head.sentence)
        } else if activeConfig.provider == .localZipVoice || activeConfig.provider == .localKokoro {
            enqueueSystemOfflineTTS(head.sentence)
        }
        pumpAudioQueue()
    }

    private func enqueueSystemOfflineTTS(_ cleaned: String) {
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.rate = min(max(activeConfig.offlineRate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.voice = pickOfflineSystemVoice(for: cleaned)
        pendingSystemUtterances += 1
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    private func checkIfAllFinished() {
        if streamFinished
            && audioQueue.isEmpty
            && !playingAudioSlot
            && pendingSystemUtterances == 0
            && !synthesizer.isSpeaking {
            isSpeaking = false
            onFinishedSpeakingAll?()
        }
    }

    private func sanitizeForSpeech(_ text: String) -> String {
        var s = text
        for token in ["```", "**", "__", "##", "###", "`", "* ", "- "] {
            s = s.replacingOccurrences(of: token, with: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pickOfflineSystemVoice(for text: String) -> AVSpeechSynthesisVoice? {
        if !activeConfig.offlineVoiceIdentifier.isEmpty,
           let chosen = AVSpeechSynthesisVoice(identifier: activeConfig.offlineVoiceIdentifier) {
            return chosen
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let langCode: String
        switch recognizer.dominantLanguage {
        case .simplifiedChinese, .traditionalChinese:
            langCode = "zh-CN"
        case .japanese:
            langCode = "ja-JP"
        case .english:
            langCode = "en-US"
        default:
            let hasCJK = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            langCode = hasCJK ? "zh-CN" : "en-US"
        }

        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(String(langCode.prefix(2))) }
        if let premium = voices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = voices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return AVSpeechSynthesisVoice(language: langCode)
    }
}

extension VoiceManager: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingSystemUtterances = max(0, self.pendingSystemUtterances - 1)
            self.checkIfAllFinished()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingSystemUtterances = 0
            self.checkIfAllFinished()
        }
    }
}

extension VoiceManager: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.playingAudioSlot = false
            self.audioPlayer = nil
            self.pumpAudioQueue()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.playingAudioSlot = false
            self.audioPlayer = nil
            self.pumpAudioQueue()
        }
    }
}
