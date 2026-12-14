import Foundation
import PocketQwen

enum ChatBackendMode: String, CaseIterable, Identifiable {
    case local = "local"
    case cloud = "cloud"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .local: return "本地离线"
        case .cloud: return "云端 API"
        }
    }
}

enum VoiceTTSProvider: String, CaseIterable, Identifiable {
    case offlineSystem = "offline"
    case onlineOpenAI = "online"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .offlineSystem: return "苹果系统离线"
        case .onlineOpenAI: return "在线兼容 TTS"
        }
    }

    var shortBadge: String {
        switch self {
        case .offlineSystem: return "系统语音"
        case .onlineOpenAI: return "在线语音"
        }
    }
}

enum OnlineTTSProtocol: String, CaseIterable, Identifiable {
    case auto = "auto"
    case standardSpeech = "speech"
    case chatAudio = "chat_audio"
    case geminiTTS = "gemini_tts"
    case fishAudio = "fish_audio"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "自动识别 (推荐)"
        case .standardSpeech: return "标准 /audio/speech"
        case .chatAudio: return "小米 MiMo / Chat Audio"
        case .geminiTTS: return "Google Gemini TTS"
        case .fishAudio: return "Fish Audio (/v1/tts)"
        }
    }
}

struct PromptPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let prompt: String

    static let builtIn: [PromptPreset] = [
        PromptPreset(id: "free", title: "自由无限制", prompt: ""),
        PromptPreset(id: "voice", title: "自然语音伴侣", prompt: "你正在与用户进行轻松自然的语音对话。回答简洁口语化、有温度，避免输出大段 Markdown 符号。"),
        PromptPreset(id: "coder", title: "编程架构师", prompt: "你是一位资深全栈与系统架构师，给出清晰、可直接运行的高质量代码与简洁解释。"),
        PromptPreset(id: "writer", title: "小说与创意写作", prompt: "你是一位文笔细腻的小说家，擅长沉浸式场景描写与人物对话，直接输出正文。"),
    ]
}

@MainActor
final class AppSettings: ObservableObject {
    // Appearance
    @Published var appearanceModeRaw: String {
        didSet { defaults.set(appearanceModeRaw, forKey: "pq.appearanceMode") }
    }
    var appearanceMode: AppAppearanceMode {
        get { AppAppearanceMode(rawValue: appearanceModeRaw) ?? .dark }
        set { appearanceModeRaw = newValue.rawValue }
    }

    // Backend mode
    @Published var backendModeRaw: String {
        didSet { defaults.set(backendModeRaw, forKey: "pq.backendMode") }
    }
    var backendMode: ChatBackendMode {
        get { ChatBackendMode(rawValue: backendModeRaw) ?? .local }
        set { backendModeRaw = newValue.rawValue }
    }

    // Local LLM params
    @Published var systemPrompt: String {
        didSet { defaults.set(systemPrompt, forKey: "pq.systemPrompt") }
    }
    @Published var contextRaw: Int {
        didSet { defaults.set(contextRaw, forKey: "pq.contextRaw") }
    }
    @Published var maxOutputTokens: Int {
        didSet { defaults.set(maxOutputTokens, forKey: "pq.maxOutputTokens") }
    }
    @Published var reasoningEffortRaw: String {
        didSet {
            defaults.set(reasoningEffortRaw, forKey: "pq.reasoningEffort")
            defaults.set(reasoningEffortRaw != QwenReasoningEffort.off.rawValue, forKey: "pq.thinking")
        }
    }
    var reasoningEffort: QwenReasoningEffort {
        get { QwenReasoningEffort(rawValue: reasoningEffortRaw) ?? .off }
        set { reasoningEffortRaw = newValue.rawValue }
    }
    @Published var expertCacheWindow: Int {
        didSet { defaults.set(expertCacheWindow, forKey: "pq.expertCacheWindow") }
    }
    @Published var q8KVCache: Bool {
        didSet { defaults.set(q8KVCache, forKey: "pq.q8KVCache") }
    }
    @Published var prefillBatchSize: Int {
        didSet { defaults.set(prefillBatchSize, forKey: "pq.prefillBatchSize") }
    }
    @Published var ssdIoThreads: Int {
        didSet { defaults.set(ssdIoThreads, forKey: "pq.ssdIoThreads") }
    }
    @Published var smartNoCache: Bool {
        didSet { defaults.set(smartNoCache, forKey: "pq.smartNoCache") }
    }
    @Published var lookaheadPrefetch: Bool {
        didSet { defaults.set(lookaheadPrefetch, forKey: "pq.lookaheadPrefetch") }
    }
    @Published var temperature: Double {
        didSet { defaults.set(temperature, forKey: "pq.temperature") }
    }
    @Published var topP: Double {
        didSet { defaults.set(topP, forKey: "pq.topP") }
    }
    @Published var topK: Int {
        didSet { defaults.set(topK, forKey: "pq.topK") }
    }
    @Published var minP: Double {
        didSet { defaults.set(minP, forKey: "pq.minP") }
    }
    @Published var repeatPenalty: Double {
        didSet { defaults.set(repeatPenalty, forKey: "pq.repeatPenalty") }
    }
    @Published var imageSizeRaw: Int {
        didSet { defaults.set(imageSizeRaw, forKey: "pq.imageSizeRaw") }
    }

    // Voice & TTS params
    @Published var voiceSpeakReplies: Bool {
        didSet { defaults.set(voiceSpeakReplies, forKey: "pq.voiceSpeakReplies") }
    }
    @Published var voiceHandsFree: Bool {
        didSet { defaults.set(voiceHandsFree, forKey: "pq.voiceHandsFree") }
    }
    @Published var voiceLocale: String {
        didSet { defaults.set(voiceLocale, forKey: "pq.voiceLocale") }
    }
    @Published var voiceRate: Float {
        didSet { defaults.set(voiceRate, forKey: "pq.voiceRate") }
    }
    @Published var offlineVoiceIdentifier: String {
        didSet { defaults.set(offlineVoiceIdentifier, forKey: "pq.offlineVoiceIdentifier") }
    }
    @Published var ttsProviderRaw: String {
        didSet { defaults.set(ttsProviderRaw, forKey: "pq.ttsProvider") }
    }
    var ttsProvider: VoiceTTSProvider {
        get { VoiceTTSProvider(rawValue: ttsProviderRaw) ?? .offlineSystem }
        set { ttsProviderRaw = newValue.rawValue }
    }
    @Published var ttsAutoFallbackOffline: Bool {
        didSet { defaults.set(ttsAutoFallbackOffline, forKey: "pq.ttsAutoFallbackOffline") }
    }
    @Published var ttsUseSeparateEndpoint: Bool {
        didSet { defaults.set(ttsUseSeparateEndpoint, forKey: "pq.ttsUseSeparateEndpoint") }
    }
    @Published var ttsBaseURL: String {
        didSet { defaults.set(ttsBaseURL, forKey: "pq.ttsBaseURL") }
    }
    @Published var ttsAPIKey: String {
        didSet { defaults.set(ttsAPIKey, forKey: "pq.ttsAPIKey") }
    }
    @Published var ttsModel: String {
        didSet { defaults.set(ttsModel, forKey: "pq.ttsModel") }
    }
    @Published var ttsVoiceName: String {
        didSet { defaults.set(ttsVoiceName, forKey: "pq.ttsVoiceName") }
    }
    @Published var ttsOnlineSpeed: Double {
        didSet { defaults.set(ttsOnlineSpeed, forKey: "pq.ttsOnlineSpeed") }
    }
    @Published var ttsProtocolRaw: String {
        didSet { defaults.set(ttsProtocolRaw, forKey: "pq.ttsProtocol") }
    }
    var ttsProtocol: OnlineTTSProtocol {
        get { OnlineTTSProtocol(rawValue: ttsProtocolRaw) ?? .auto }
        set { ttsProtocolRaw = newValue.rawValue }
    }
    @Published var ttsStyleInstruction: String {
        didSet { defaults.set(ttsStyleInstruction, forKey: "pq.ttsStyleInstruction") }
    }
    @Published var savedTTSVoices: [String] {
        didSet { defaults.set(savedTTSVoices, forKey: "pq.savedTTSVoices") }
    }

    // Cloud OpenAI-compatible API params
    @Published var cloudBaseURL: String {
        didSet { defaults.set(cloudBaseURL, forKey: "pq.cloudBaseURL") }
    }
    @Published var cloudAPIKey: String {
        didSet { defaults.set(cloudAPIKey, forKey: "pq.cloudAPIKey") }
    }
    @Published var cloudChatModel: String {
        didSet { defaults.set(cloudChatModel, forKey: "pq.cloudChatModel") }
    }
    @Published var cloudImageModel: String {
        didSet { defaults.set(cloudImageModel, forKey: "pq.cloudImageModel") }
    }
    @Published var cloudImageSize: String {
        didSet { defaults.set(cloudImageSize, forKey: "pq.cloudImageSize") }
    }

    private let defaults = UserDefaults.standard

    static let contextChoices: [(String, QwenContext)] = [
        ("2K (2048)", .tokens2048),
        ("4K (4096)", .tokens4K),
        ("8K (8192)", .tokens8K),
        ("16K (16384)", .tokens16K),
        ("32K (32768)", .tokens32K),
        ("64K (65536)", .tokens64K),
        ("128K (实验 8-bit KV)", .tokens128K),
    ]

    static let expertCacheChoices: [(String, Int)] = [
        ("自动均衡 (推荐 · 按内存安全封顶)", 0),
        ("省内存稳妥 (24 专家/层)", 24),
        ("均衡加速 (48 专家/层)", 48),
        ("极速模式 (72 专家/层 · 12GB)", 72),
        ("满血实验 (96 专家/层 · 仅轻量量化)", 96),
    ]

    static let prefillBatchChoices: [(String, Int)] = [
        ("128 (省内存)", 128),
        ("256 (推荐提速)", 256),
        ("512 (长文本极速)", 512),
    ]

    static let ssdIoThreadChoices: [(String, Int)] = [
        ("4 线程 (默认)", 4),
        ("6 线程 (推荐)", 6),
        ("8 线程 (高并发)", 8),
    ]

    static let imageSizeChoices: [(String, QwenImageSize)] = [
        ("256 px (最快)", .px256),
        ("384 px (默认)", .px384),
        ("512 px (清晰)", .px512),
        ("768 px (高精细)", .px768),
    ]

    static let voiceLocaleChoices: [(String, String)] = [
        ("中文 (普通话)", "zh-CN"),
        ("English (US)", "en-US"),
        ("日本語", "ja-JP"),
    ]

    static let cloudImageSizeChoices = ["1024x1024", "1024x1536", "1536x1024", "1792x1024", "1024x1792"]

    func rememberTTSVoice(_ voice: String) {
        let v = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        var list = savedTTSVoices.filter { $0 != v }
        list.insert(v, at: 0)
        if list.count > 16 { list = Array(list.prefix(16)) }
        savedTTSVoices = list
    }

    func removeSavedTTSVoice(_ voice: String) {
        savedTTSVoices.removeAll { $0 == voice }
    }

    var effectiveTTSBaseURL: String {
        let own = ttsBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? cloudBaseURL : own
    }

    var effectiveTTSAPIKey: String {
        let own = ttsAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? cloudAPIKey : own
    }

    init() {
        let d = UserDefaults.standard
        self.appearanceModeRaw = d.string(forKey: "pq.appearanceMode") ?? AppAppearanceMode.dark.rawValue
        self.backendModeRaw = d.string(forKey: "pq.backendMode") ?? ChatBackendMode.local.rawValue
        self.systemPrompt = d.string(forKey: "pq.systemPrompt") ?? ""
        self.contextRaw = d.object(forKey: "pq.contextRaw") as? Int ?? QwenContext.tokens8K.rawValue
        self.maxOutputTokens = d.object(forKey: "pq.maxOutputTokens") as? Int ?? 1024
        if let savedEffort = d.string(forKey: "pq.reasoningEffort"),
           QwenReasoningEffort(rawValue: savedEffort) != nil {
            self.reasoningEffortRaw = savedEffort
        } else {
            let legacyThinking = d.object(forKey: "pq.thinking") as? Bool ?? false
            self.reasoningEffortRaw = legacyThinking ? QwenReasoningEffort.low.rawValue : QwenReasoningEffort.off.rawValue
        }
        self.expertCacheWindow = d.object(forKey: "pq.expertCacheWindow") as? Int ?? 0
        self.q8KVCache = d.object(forKey: "pq.q8KVCache") as? Bool ?? true
        self.prefillBatchSize = d.object(forKey: "pq.prefillBatchSize") as? Int ?? 256
        self.ssdIoThreads = d.object(forKey: "pq.ssdIoThreads") as? Int ?? 6
        self.smartNoCache = d.object(forKey: "pq.smartNoCache") as? Bool ?? true
        self.lookaheadPrefetch = d.object(forKey: "pq.lookaheadPrefetch") as? Bool ?? false
        self.temperature = d.object(forKey: "pq.temperature") as? Double ?? 0.7
        self.topP = d.object(forKey: "pq.topP") as? Double ?? 0.9
        self.topK = d.object(forKey: "pq.topK") as? Int ?? 40
        self.minP = d.object(forKey: "pq.minP") as? Double ?? 0.05
        self.repeatPenalty = d.object(forKey: "pq.repeatPenalty") as? Double ?? 1.05
        self.imageSizeRaw = d.object(forKey: "pq.imageSizeRaw") as? Int ?? QwenImageSize.px384.rawValue

        self.voiceSpeakReplies = d.object(forKey: "pq.voiceSpeakReplies") as? Bool ?? true
        self.voiceHandsFree = d.object(forKey: "pq.voiceHandsFree") as? Bool ?? false
        self.voiceLocale = d.string(forKey: "pq.voiceLocale") ?? "zh-CN"
        self.voiceRate = d.object(forKey: "pq.voiceRate") as? Float ?? 0.52
        self.offlineVoiceIdentifier = d.string(forKey: "pq.offlineVoiceIdentifier") ?? ""
        let savedProvider = d.string(forKey: "pq.ttsProvider") ?? VoiceTTSProvider.offlineSystem.rawValue
        self.ttsProviderRaw = (VoiceTTSProvider(rawValue: savedProvider) ?? .offlineSystem).rawValue
        self.ttsAutoFallbackOffline = d.object(forKey: "pq.ttsAutoFallbackOffline") as? Bool ?? true
        self.ttsUseSeparateEndpoint = d.object(forKey: "pq.ttsUseSeparateEndpoint") as? Bool ?? false
        self.ttsBaseURL = d.string(forKey: "pq.ttsBaseURL") ?? ""
        self.ttsAPIKey = d.string(forKey: "pq.ttsAPIKey") ?? ""
        self.ttsModel = d.string(forKey: "pq.ttsModel") ?? ""
        self.ttsVoiceName = d.string(forKey: "pq.ttsVoiceName") ?? ""
        self.ttsOnlineSpeed = d.object(forKey: "pq.ttsOnlineSpeed") as? Double ?? 1.0
        self.ttsProtocolRaw = d.string(forKey: "pq.ttsProtocol") ?? OnlineTTSProtocol.auto.rawValue
        self.ttsStyleInstruction = d.string(forKey: "pq.ttsStyleInstruction") ?? ""
        self.savedTTSVoices = d.stringArray(forKey: "pq.savedTTSVoices") ?? []

        self.cloudBaseURL = d.string(forKey: "pq.cloudBaseURL") ?? "https://api.openai.com/v1"
        self.cloudAPIKey = d.string(forKey: "pq.cloudAPIKey") ?? ""
        self.cloudChatModel = d.string(forKey: "pq.cloudChatModel") ?? "gpt-4o"
        self.cloudImageModel = d.string(forKey: "pq.cloudImageModel") ?? "gpt-image-1"
        self.cloudImageSize = d.string(forKey: "pq.cloudImageSize") ?? "1024x1024"
    }

    func makeQwenOptions() -> QwenOptions {
        QwenOptions(
            context: QwenContext(rawValue: contextRaw) ?? .tokens8K,
            maxOutputTokens: min(max(maxOutputTokens, 16), 2048),
            imageSize: QwenImageSize(rawValue: imageSizeRaw) ?? .px384,
            thinking: reasoningEffort != .off,
            reasoningEffort: reasoningEffort,
            expertCacheWindow: expertCacheWindow,
            q8KVCache: q8KVCache,
            prefillBatchSize: prefillBatchSize,
            ssdIoThreads: ssdIoThreads,
            smartNoCache: smartNoCache,
            lookaheadPrefetch: lookaheadPrefetch,
            temperature: temperature,
            topP: topP,
            topK: topK,
            minP: minP,
            repeatPenalty: repeatPenalty,
            repeatWindow: 128
        )
    }

    func resetDefaults() {
        systemPrompt = ""
        contextRaw = QwenContext.tokens8K.rawValue
        maxOutputTokens = 1024
        reasoningEffortRaw = QwenReasoningEffort.off.rawValue
        expertCacheWindow = 0
        q8KVCache = true
        prefillBatchSize = 256
        ssdIoThreads = 6
        smartNoCache = true
        lookaheadPrefetch = false
        temperature = 0.7
        topP = 0.9
        topK = 40
        minP = 0.05
        repeatPenalty = 1.05
        imageSizeRaw = QwenImageSize.px384.rawValue
        voiceSpeakReplies = true
        voiceHandsFree = false
        voiceLocale = "zh-CN"
        voiceRate = 0.52
        offlineVoiceIdentifier = ""
        ttsProviderRaw = VoiceTTSProvider.offlineSystem.rawValue
        ttsAutoFallbackOffline = true
    }
}
