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
    let autoFallbackOffline: Bool
    let onlineBaseURL: String
    let onlineAPIKey: String
    let onlineModel: String
    let onlineVoice: String
    let onlineSpeed: Double
}

/// On-device offline speech recognition + hybrid online/offline streaming TTS.
@MainActor
final class VoiceManager: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var isSpeaking = false
    @Published var liveTranscript = ""
    @Published var voiceError: String?
    @Published var activeTTSBadge: String = ""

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
    private var pendingUtterances = 0
    private var streamFinished = true
    private var activeConfig = TTSConfig(
        provider: .offlineSystem,
        offlineVoiceIdentifier: "",
        offlineRate: 0.52,
        autoFallbackOffline: true,
        onlineBaseURL: "",
        onlineAPIKey: "",
        onlineModel: "gpt-4o-mini-tts",
        onlineVoice: "nova",
        onlineSpeed: 1.0
    )
    private var fellBackToOfflineThisTurn = false
    private var speechGenerationID = 0

    // Ordered queue for online TTS sentences so synthesis runs concurrently while playback stays strictly in order.
    private final class OnlineSlot {
        let sentence: String
        var audioData: Data?
        var failed = false
        var ready = false
        var task: Task<Void, Never>?

        init(sentence: String) {
            self.sentence = sentence
        }
    }

    private var onlineQueue: [OnlineSlot] = []
    private var playingOnlineSlot = false

    private var silenceTimer: Timer?
    private var didHearSpeech = false
    private var autoSendOnSilence = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - Voice Discovery & Preview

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

    func previewVoice(settings: AppSettings) {
        let sample = settings.voiceLocale.hasPrefix("en")
            ? "Hello! I am Aether, running on your iPhone."
            : "你好，我是灵穹，很高兴为你服务。"
        let cfg = makeConfig(from: settings)
        beginAssistantSpeechStream(config: cfg)
        feedAssistantToken(sample)
        finishAssistantSpeechStream()
    }

    func makeConfig(from settings: AppSettings) -> TTSConfig {
        TTSConfig(
            provider: settings.ttsProvider,
            offlineVoiceIdentifier: settings.offlineVoiceIdentifier,
            offlineRate: settings.voiceRate,
            autoFallbackOffline: settings.ttsAutoFallbackOffline,
            onlineBaseURL: settings.effectiveTTSBaseURL,
            onlineAPIKey: settings.effectiveTTSAPIKey,
            onlineModel: settings.ttsModel,
            onlineVoice: settings.ttsVoiceName,
            onlineSpeed: settings.ttsOnlineSpeed
        )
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

    // MARK: - Streaming Hybrid TTS

    func beginAssistantSpeechStream(config: TTSConfig) {
        stopSpeaking()
        speechGenerationID += 1
        activeConfig = config
        fellBackToOfflineThisTurn = false
        sentenceBuffer = ""
        insideThinkBlock = false
        pendingUtterances = 0
        streamFinished = false
        activeTTSBadge = config.provider == .onlineOpenAI && !config.onlineAPIKey.isEmpty ? "在线 TTS" : "离线音色"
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
        pendingUtterances = 0
        streamFinished = true
        playingOnlineSlot = false
        for slot in onlineQueue {
            slot.task?.cancel()
        }
        onlineQueue.removeAll()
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
            if insideThinkBlock {
                if let endRange = sentenceBuffer.range(of: "</think>") {
                    sentenceBuffer.removeSubrange(sentenceBuffer.startIndex..<endRange.upperBound)
                    insideThinkBlock = false
                } else {
                    if sentenceBuffer.count > 12 {
                        sentenceBuffer = String(sentenceBuffer.suffix(12))
                    }
                    return
                }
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

        let useOnline = activeConfig.provider == .onlineOpenAI
            && !fellBackToOfflineThisTurn
            && !activeConfig.onlineAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if useOnline {
            enqueueOnlineTTS(cleaned)
        } else {
            enqueueOfflineTTS(cleaned)
        }
    }

    private func enqueueOnlineTTS(_ text: String) {
        let genID = speechGenerationID
        let cfg = activeConfig
        let slot = OnlineSlot(sentence: text)
        onlineQueue.append(slot)
        isSpeaking = true

        slot.task = Task { [weak self] in
            do {
                let data = try await OpenAIClient.synthesizeSpeech(
                    baseURL: cfg.onlineBaseURL,
                    apiKey: cfg.onlineAPIKey,
                    model: cfg.onlineModel,
                    voice: cfg.onlineVoice,
                    input: text,
                    speed: cfg.onlineSpeed
                )
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.audioData = data
                    slot.ready = true
                    self.pumpOnlineQueue()
                }
            } catch {
                await MainActor.run {
                    guard let self, self.speechGenerationID == genID else { return }
                    slot.failed = true
                    slot.ready = true
                    self.voiceError = "在线 TTS 不可用，\(cfg.autoFallbackOffline ? "已自动切回离线音色" : error.localizedDescription)"
                    if cfg.autoFallbackOffline {
                        self.fellBackToOfflineThisTurn = true
                        self.activeTTSBadge = "离线音色 (已回落)"
                    }
                    self.pumpOnlineQueue()
                }
            }
        }
    }

    private func pumpOnlineQueue() {
        guard !playingOnlineSlot else { return }
        guard let head = onlineQueue.first, head.ready else {
            checkIfAllFinished()
            return
        }
        onlineQueue.removeFirst()

        if let data = head.audioData {
            do {
                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                player.prepareToPlay()
                self.audioPlayer = player
                self.playingOnlineSlot = true
                self.isSpeaking = true
                player.play()
                return
            } catch {
                // Fall through to offline fallback if enabled
            }
        }

        if activeConfig.autoFallbackOffline {
            enqueueOfflineTTS(head.sentence)
        }
        pumpOnlineQueue()
    }

    private func enqueueOfflineTTS(_ cleaned: String) {
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.rate = min(max(activeConfig.offlineRate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.voice = pickOfflineVoice(for: cleaned)
        pendingUtterances += 1
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    private func checkIfAllFinished() {
        if streamFinished
            && onlineQueue.isEmpty
            && !playingOnlineSlot
            && pendingUtterances == 0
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

    private func pickOfflineVoice(for text: String) -> AVSpeechSynthesisVoice? {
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
            self.pendingUtterances = max(0, self.pendingUtterances - 1)
            self.checkIfAllFinished()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingUtterances = 0
            self.checkIfAllFinished()
        }
    }
}

extension VoiceManager: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.playingOnlineSlot = false
            self.audioPlayer = nil
            self.pumpOnlineQueue()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.playingOnlineSlot = false
            self.audioPlayer = nil
            self.pumpOnlineQueue()
        }
    }
}
