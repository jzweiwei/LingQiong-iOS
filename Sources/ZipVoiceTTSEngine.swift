import AVFoundation
import CoreMedia
import Foundation
import SherpaOnnx
import Speech

// MARK: - Voice Clone Profile Model

struct ZipVoiceProfile: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    /// Filename stored inside ZipVoiceTTS/Voices/ (always normalized 24kHz mono WAV)
    var wavFilename: String
    var referenceText: String
    var durationSeconds: Double
    var isBuiltInSample: Bool

    init(
        id: UUID = UUID(),
        name: String,
        wavFilename: String,
        referenceText: String,
        durationSeconds: Double = 0,
        isBuiltInSample: Bool = false
    ) {
        self.id = id
        self.name = name
        self.wavFilename = wavFilename
        self.referenceText = referenceText
        self.durationSeconds = durationSeconds
        self.isBuiltInSample = isBuiltInSample
    }
}

// MARK: - ZipVoice Zero-Shot Offline Voice Cloning Engine (~162 MB download, ~300 MB CPU RAM)

@MainActor
final class ZipVoiceTTSManager: ObservableObject {
    @Published var isInstalled: Bool = false
    @Published var isDownloading: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var downloadStatus: String = ""
    @Published var isLoadedInMemory: Bool = false

    @Published var profiles: [ZipVoiceProfile] = []
    @Published var isRecordingSample: Bool = false
    @Published var recordingSeconds: Double = 0
    @Published var isTranscribingSample: Bool = false

    /// Called before loading ZipVoice weights so Kokoro can release RAM (never hold both in RAM at once).
    var onBeforeLoadEngine: (@MainActor () -> Void)?

    private var downloadTask: Task<Void, Never>?
    private let synthQueue = DispatchQueue(label: "lingqiong.zipvoice.tts", qos: .userInitiated)
    private nonisolated(unsafe) var wrapper: SherpaOnnxOfflineTtsWrapper?

    private var recorder: AVAudioRecorder?
    private var recordingTimer: Timer?
    private var pendingRecordingURL: URL?

    // Official sherpa-onnx GitHub Release URLs (~162 MB total)
    private static let archiveURL = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2"
    private static let vocoderURL = "https://github.com/k2-fsa/sherpa-onnx/releases/download/vocoder-models/vocos_24khz.onnx"
    private static let enLexiconURL = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/lexicon-en-us.txt"

    static var modelDirectory: URL {
        let dir = ConversationStore.appSupportDirectory.appendingPathComponent("ZipVoiceTTS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var voicesDirectory: URL {
        let dir = modelDirectory.appendingPathComponent("Voices", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var profilesStoreURL: URL {
        modelDirectory.appendingPathComponent("profiles.json")
    }

    private static let requiredModelFiles = [
        "encoder.int8.onnx",
        "decoder.int8.onnx",
        "tokens.txt",
        "lexicon.txt",
        "vocos_24khz.onnx",
        "lexicon-en-us.txt",
    ]

    init() {
        loadProfiles()
        refreshInstalledStatus()
    }

    func profileURL(for profile: ZipVoiceProfile) -> URL {
        Self.voicesDirectory.appendingPathComponent(profile.wavFilename)
    }

    func profile(for idString: String) -> ZipVoiceProfile? {
        if let uuid = UUID(uuidString: idString), let match = profiles.first(where: { $0.id == uuid }) {
            return match
        }
        return profiles.first
    }

    func refreshInstalledStatus() {
        let fm = FileManager.default
        let dir = Self.modelDirectory
        let allExist = Self.requiredModelFiles.allSatisfy { name in
            let path = dir.appendingPathComponent(name).path
            guard fm.fileExists(atPath: path) else { return false }
            let sz = (try? fm.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
            return sz > 0
        }
        self.isInstalled = allExist
        if allExist {
            ensureBuiltInSampleProfileIfNeeded()
            if downloadStatus.isEmpty {
                downloadStatus = "已安装 ZipVoice 离线克隆引擎 (~162 MB · CPU INT8 不抢显存)"
            }
        }
    }

    // MARK: - Download & Streaming BZ2+TAR Extraction

    func startDownload(useGitHubProxy: Bool) {
        guard !isDownloading else { return }
        isDownloading = true
        downloadProgress = 0
        downloadStatus = "准备下载 ZipVoice-Distill-INT8 离线克隆包 (~162 MB)..."

        let prefix = useGitHubProxy ? "https://gh-proxy.com/" : ""
        let dir = Self.modelDirectory
        let voicesDir = Self.voicesDirectory

        downloadTask = Task {
            do {
                let items: [(url: String, localName: String, expectedMB: Double, display: String)] = [
                    (prefix + Self.archiveURL, "zipvoice_model.tar.bz2", 104.1, "核心声学模型 (104 MB)"),
                    (prefix + Self.vocoderURL, "vocos_24khz.onnx", 51.6, "Vocos 24kHz 声码器 (52 MB)"),
                    (prefix + Self.enLexiconURL, "lexicon-en-us.txt", 6.0, "英文音素词典 (6 MB)"),
                ]

                let totalExpectedBytes = items.reduce(0.0) { $0 + $1.expectedMB } * 1_048_576.0
                var completedBaseBytes = 0.0

                for (idx, item) in items.enumerated() {
                    try Task.checkCancellation()
                    let dst = dir.appendingPathComponent(item.localName)

                    // Skip already extracted core model files if present
                    if item.localName == "zipvoice_model.tar.bz2" {
                        let coreReady = ["encoder.int8.onnx", "decoder.int8.onnx", "tokens.txt", "lexicon.txt"].allSatisfy {
                            let p = dir.appendingPathComponent($0).path
                            let sz = (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0
                            return sz > 0
                        }
                        if coreReady {
                            completedBaseBytes += item.expectedMB * 1_048_576.0
                            self.downloadProgress = min(completedBaseBytes / totalExpectedBytes * 0.90, 0.90)
                            continue
                        }
                    } else if FileManager.default.fileExists(atPath: dst.path),
                              let sz = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? Int64),
                              Double(sz) >= item.expectedMB * 850_000.0 {
                        completedBaseBytes += Double(sz)
                        self.downloadProgress = min(completedBaseBytes / totalExpectedBytes * 0.90, 0.90)
                        continue
                    }

                    guard let url = URL(string: item.url) else { throw URLError(.badURL) }
                    self.downloadStatus = "正在下载 (\(idx + 1)/\(items.count)): \(item.display)"
                    let baseBytes = completedBaseBytes

                    try await Self.downloadSingleFile(url: url, to: dst) { written in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let totalSoFar = baseBytes + Double(written)
                            self.downloadProgress = min((totalSoFar / totalExpectedBytes) * 0.90, 0.90)
                        }
                    }

                    let finalSz = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? Int64) ?? 0
                    completedBaseBytes += Double(finalSz)
                }

                // Extract .tar.bz2 if archive exists
                let bz2URL = dir.appendingPathComponent("zipvoice_model.tar.bz2")
                if FileManager.default.fileExists(atPath: bz2URL.path) {
                    self.downloadStatus = "正在解压模型包 (libbz2 流式解压)..."
                    self.downloadProgress = 0.93
                    try await Task.detached(priority: .userInitiated) {
                        try Self.extractZipVoiceArchive(bz2URL: bz2URL, modelDir: dir, voicesDir: voicesDir)
                    }.value
                    try? FileManager.default.removeItem(at: bz2URL)
                }

                self.downloadProgress = 1.0
                self.refreshInstalledStatus()
                if self.isInstalled {
                    self.downloadStatus = "✅ ZipVoice 离线克隆引擎已就绪！导入或录 3–10 秒音频即可克隆任意音色。"
                } else {
                    self.downloadStatus = "❌ 解压完成但缺少必要模型文件，请重试下载"
                }
            } catch is CancellationError {
                self.downloadStatus = "已取消下载"
            } catch {
                self.downloadStatus = "下载失败: \(error.localizedDescription)（可切换直连 / 镜像源重试）"
            }
            self.isDownloading = false
            self.downloadTask = nil
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
    }

    func unloadEngine() {
        synthQueue.sync {
            wrapper = nil
        }
        isLoadedInMemory = false
    }

    func deleteModel() {
        cancelDownload()
        unloadEngine()
        for name in Self.requiredModelFiles {
            try? FileManager.default.removeItem(at: Self.modelDirectory.appendingPathComponent(name))
        }
        try? FileManager.default.removeItem(at: Self.modelDirectory.appendingPathComponent("zipvoice_model.tar.bz2"))
        isInstalled = false
        downloadProgress = 0
        downloadStatus = "已删除 ZipVoice 模型文件（已保存的克隆音频样本已保留）"
    }

    // MARK: - Profile Management (Import Audio / Record Sample / Auto-Transcribe)

    private func loadProfiles() {
        if let data = try? Data(contentsOf: Self.profilesStoreURL),
           let decoded = try? JSONDecoder().decode([ZipVoiceProfile].self, from: data) {
            self.profiles = decoded.filter {
                FileManager.default.fileExists(atPath: Self.voicesDirectory.appendingPathComponent($0.wavFilename).path)
            }
        }
    }

    private func saveProfiles() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        try? data.write(to: Self.profilesStoreURL, options: .atomic)
    }

    private func ensureBuiltInSampleProfileIfNeeded() {
        let sampleName = "builtin_leijun.wav"
        let sampleURL = Self.voicesDirectory.appendingPathComponent(sampleName)
        guard FileManager.default.fileExists(atPath: sampleURL.path) else { return }
        if !profiles.contains(where: { $0.wavFilename == sampleName }) {
            let builtIn = ZipVoiceProfile(
                name: "示例参考声（开箱试听）",
                wavFilename: sampleName,
                referenceText: "那还是三十六年前，一九八七年，我呢考上了武汉大学的计算机系。",
                durationSeconds: 5.0,
                isBuiltInSample: true
            )
            profiles.append(builtIn)
            saveProfiles()
        }
    }

    func saveNormalizedWAVProfile(from tempWAVURL: URL, duration: Double, name: String, referenceText: String) throws -> ZipVoiceProfile {
        let filename = "voice_\(UUID().uuidString).wav"
        let destURL = Self.voicesDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: destURL)
        try FileManager.default.moveItem(at: tempWAVURL, to: destURL)

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = ZipVoiceProfile(
            name: cleanName.isEmpty ? "自定义克隆音色 \(profiles.count + 1)" : cleanName,
            wavFilename: filename,
            referenceText: referenceText.trimmingCharacters(in: .whitespacesAndNewlines),
            durationSeconds: duration,
            isBuiltInSample: false
        )
        profiles.insert(profile, at: 0)
        saveProfiles()
        return profile
    }

    func updateProfile(_ profile: ZipVoiceProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
            saveProfiles()
        }
    }

    func deleteProfile(_ profile: ZipVoiceProfile) {
        profiles.removeAll { $0.id == profile.id }
        try? FileManager.default.removeItem(at: profileURL(for: profile))
        saveProfiles()
    }

    /// Starts recording a 3-10 second voice clone sample via microphone.
    func startSampleRecording() async -> String? {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { return "请在系统设置中允许灵穹使用麦克风" }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)

            let tempURL = Self.voicesDirectory.appendingPathComponent("rec_tmp_\(UUID().uuidString).wav")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 24000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            let rec = try AVAudioRecorder(url: tempURL, settings: settings)
            rec.prepareToRecord()
            rec.record(forDuration: 12.0)

            self.recorder = rec
            self.pendingRecordingURL = tempURL
            self.isRecordingSample = true
            self.recordingSeconds = 0

            self.recordingTimer?.invalidate()
            self.recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let r = self.recorder else { return }
                    if r.isRecording {
                        self.recordingSeconds = r.currentTime
                    } else if self.isRecordingSample {
                        self.recordingTimer?.invalidate()
                        self.recordingTimer = nil
                        self.isRecordingSample = false
                    }
                }
            }
            return nil
        } catch {
            return "启动录音失败: \(error.localizedDescription)"
        }
    }

    /// Stops sample recording and returns the recorded 24kHz WAV URL + duration.
    func stopSampleRecording() -> (url: URL, duration: Double)? {
        recordingTimer?.invalidate()
        recordingTimer = nil
        let dur = recorder?.currentTime ?? recordingSeconds
        recorder?.stop()
        recorder = nil
        isRecordingSample = false
        guard let url = pendingRecordingURL, FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        pendingRecordingURL = nil
        return (url, max(dur, 0.5))
    }

    /// Uses on-device iOS Speech Recognition to auto-transcribe the reference clip so the user doesn't have to type it.
    func autoTranscribeSample(url: URL, localeIdentifier: String = "zh-CN") async -> String {
        isTranscribingSample = true
        defer { isTranscribingSample = false }

        let status = await Self.requestSpeechAuth()
        guard status == .authorized else { return "" }
        return await Self.recognizeFileOffline(url: url, localeIdentifier: localeIdentifier)
    }

    nonisolated private static func requestSpeechAuth() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
    }

    nonisolated private static func recognizeFileOffline(url: URL, localeIdentifier: String) async -> String {
        await withCheckedContinuation { cont in
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) ?? SFSpeechRecognizer(),
                  recognizer.isAvailable else {
                cont.resume(returning: "")
                return
            }
            let req = SFSpeechURLRecognitionRequest(url: url)
            if recognizer.supportsOnDeviceRecognition {
                req.requiresOnDeviceRecognition = true
            }
            req.shouldReportPartialResults = false
            var resumed = false
            _ = recognizer.recognitionTask(with: req) { result, error in
                guard !resumed else { return }
                if let result, result.isFinal {
                    resumed = true
                    cont.resume(returning: result.bestTranscription.formattedString)
                } else if error != nil {
                    resumed = true
                    cont.resume(returning: "")
                }
            }
        }
    }

    // MARK: - Offline Zero-Shot Synthesis (returns 24 kHz WAV Data)

    func synthesizeWAV(
        text: String,
        profile: ZipVoiceProfile,
        speed: Float = 1.0,
        numSteps: Int = 4
    ) async throws -> Data {
        guard isInstalled else {
            throw NSError(domain: "ZipVoice", code: -1, userInfo: [NSLocalizedDescriptionKey: "请先下载 ZipVoice 离线克隆模型包 (~162 MB)"])
        }
        let refText = profile.referenceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refText.isEmpty else {
            throw NSError(domain: "ZipVoice", code: -2, userInfo: [NSLocalizedDescriptionKey: "克隆音色缺少参考音频对应的文字内容，请先补充参考文本"])
        }
        let refURL = profileURL(for: profile)
        guard FileManager.default.fileExists(atPath: refURL.path) else {
            throw NSError(domain: "ZipVoice", code: -3, userInfo: [NSLocalizedDescriptionKey: "找不到参考音频文件: \(profile.wavFilename)"])
        }

        // Release Kokoro RAM before loading ZipVoice so they never occupy RAM together
        if !isLoadedInMemory {
            onBeforeLoadEngine?()
        }

        let dir = Self.modelDirectory
        let clampedSpeed = min(max(speed, 0.7), 1.4)
        let clampedSteps = min(max(numSteps, 2), 8)

        let wavData: Data = try await withCheckedThrowingContinuation { continuation in
            synthQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                do {
                    if self.wrapper == nil {
                        let zhLex = dir.appendingPathComponent("lexicon.txt").path
                        let enLex = dir.appendingPathComponent("lexicon-en-us.txt").path
                        let zipCfg = sherpaOnnxOfflineTtsZipvoiceModelConfig(
                            tokens: dir.appendingPathComponent("tokens.txt").path,
                            encoder: dir.appendingPathComponent("encoder.int8.onnx").path,
                            decoder: dir.appendingPathComponent("decoder.int8.onnx").path,
                            vocoder: dir.appendingPathComponent("vocos_24khz.onnx").path,
                            lexicon: "\(zhLex),\(enLex)"
                        )
                        // numThreads: 2 keeps CPU memory (~300 MB) and thermals gentle alongside 35B LLM
                        let modelCfg = sherpaOnnxOfflineTtsModelConfig(
                            numThreads: 2,
                            debug: 0,
                            provider: "cpu",
                            zipvoice: zipCfg
                        )
                        var ttsCfg = sherpaOnnxOfflineTtsConfig(
                            model: modelCfg,
                            maxNumSentences: 1,
                            silenceScale: 0.2
                        )
                        self.wrapper = SherpaOnnxOfflineTtsWrapper(config: &ttsCfg)
                        Task { @MainActor [weak self] in
                            self?.isLoadedInMemory = true
                        }
                    }

                    guard let engine = self.wrapper else {
                        throw NSError(domain: "ZipVoice", code: -4, userInfo: [NSLocalizedDescriptionKey: "ZipVoice 引擎初始化失败"])
                    }

                    let (refSamples, refRate) = try Self.readFloatSamples(fromWAV: refURL)
                    guard !refSamples.isEmpty else {
                        throw NSError(domain: "ZipVoice", code: -5, userInfo: [NSLocalizedDescriptionKey: "参考音频内容为空"])
                    }

                    var genConfig = SherpaOnnxGenerationConfigSwift()
                    genConfig.speed = clampedSpeed
                    genConfig.referenceAudio = refSamples
                    genConfig.referenceSampleRate = refRate
                    genConfig.referenceText = refText
                    genConfig.numSteps = clampedSteps
                    genConfig.extra = ["min_char_in_sentence": "10"]

                    let audio = engine.generateWithConfig(text: text, config: genConfig, callback: nil, arg: nil)
                    let samples = audio.samples
                    let sampleRate = Int(audio.sampleRate)
                    guard !samples.isEmpty, sampleRate > 0 else {
                        throw NSError(domain: "ZipVoice", code: -6, userInfo: [NSLocalizedDescriptionKey: "ZipVoice 合成返回空音频"])
                    }

                    let wav = Self.encodeWAV(samples: samples, sampleRate: sampleRate)
                    continuation.resume(returning: wav)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        return wavData
    }

    // MARK: - Universal Audio/Video -> 24kHz Mono PCM16 WAV Converter (AVAssetReader)

    /// Decodes any iOS-supported audio or video file (.wav, .m4a, .mp3, .aac, .caf, .flac, .mp4, .mov)
    /// into a clean 24 kHz mono 16-bit PCM WAV capped to `maxSeconds`.
    nonisolated static func convertTo24kMonoWAV(from sourceURL: URL, to destURL: URL, maxSeconds: Double = 12.0) async throws -> Double {
        // Copy into a local temp file first so iCloud / third-party File Providers work reliably
        let ext = sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension
        let localCopy = FileManager.default.temporaryDirectory.appendingPathComponent("zv_in_\(UUID().uuidString).\(ext)")
        try? FileManager.default.removeItem(at: localCopy)
        try FileManager.default.copyItem(at: sourceURL, to: localCopy)
        defer { try? FileManager.default.removeItem(at: localCopy) }

        let asset = AVURLAsset(url: localCopy)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = tracks.first else {
            throw NSError(domain: "ZipVoice", code: -10, userInfo: [NSLocalizedDescriptionKey: "所选文件不包含有效音轨"])
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 24000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw NSError(domain: "ZipVoice", code: -11, userInfo: [NSLocalizedDescriptionKey: "无法解码该音频格式"])
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "ZipVoice", code: -12, userInfo: [NSLocalizedDescriptionKey: "读取音频轨道失败"])
        }

        let maxBytes = Int(24000.0 * maxSeconds) * 2 // 16-bit mono = 2 bytes/sample
        var pcmBytes = Data()
        pcmBytes.reserveCapacity(min(maxBytes, 24000 * 6 * 2))

        while reader.status == .reading && pcmBytes.count < maxBytes {
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                var length = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                if CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == kCMBlockBufferNoErr,
                   let ptr = dataPointer,
                   length > 0 {
                    let take = min(length, maxBytes - pcmBytes.count)
                    pcmBytes.append(UnsafeBufferPointer(start: ptr, count: take))
                }
            }
            CMSampleBufferInvalidate(sampleBuffer)
        }

        if reader.status == .reading {
            reader.cancelReading()
        }

        guard !pcmBytes.isEmpty else {
            throw NSError(domain: "ZipVoice", code: -13, userInfo: [NSLocalizedDescriptionKey: "解码后的音频为空，请换一个清晰的语音文件"])
        }

        let wav = wrapPCM16AsWAV(pcmData: pcmBytes, sampleRate: 24000)
        try wav.write(to: destURL, options: .atomic)
        let sampleCount = pcmBytes.count / 2
        return Double(sampleCount) / 24000.0
    }

    nonisolated private static func wrapPCM16AsWAV(pcmData: Data, sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: 44 + pcmData.count)
        data.append(contentsOf: "RIFF".utf8)
        var cs = chunkSize.littleEndian
        data.append(Data(bytes: &cs, count: 4))
        data.append(contentsOf: "WAVEfmt ".utf8)
        var fmtSize = UInt32(16).littleEndian
        data.append(Data(bytes: &fmtSize, count: 4))
        var audioFormat = UInt16(1).littleEndian
        data.append(Data(bytes: &audioFormat, count: 2))
        var ch = numChannels.littleEndian
        data.append(Data(bytes: &ch, count: 2))
        var sr = UInt32(sampleRate).littleEndian
        data.append(Data(bytes: &sr, count: 4))
        var br = byteRate.littleEndian
        data.append(Data(bytes: &br, count: 4))
        var ba = blockAlign.littleEndian
        data.append(Data(bytes: &ba, count: 2))
        var bps = bitsPerSample.littleEndian
        data.append(Data(bytes: &bps, count: 2))
        data.append(contentsOf: "data".utf8)
        var ds = dataSize.littleEndian
        data.append(Data(bytes: &ds, count: 4))
        data.append(pcmData)
        return data
    }

    nonisolated private static func readFloatSamples(fromWAV url: URL) throws -> ([Float], Int) {
        let file = try AVAudioFile(forReading: url)
        let fmt = file.processingFormat
        let count = AVAudioFrameCount(file.length)
        guard count > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: count) else {
            return ([], Int(fmt.sampleRate))
        }
        try file.read(into: buf)
        guard let ch = buf.floatChannelData?[0] else {
            return ([], Int(fmt.sampleRate))
        }
        return (Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength))), Int(fmt.sampleRate))
    }

    nonisolated private static func encodeWAV(samples: [Float], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        var cs = chunkSize.littleEndian
        data.append(Data(bytes: &cs, count: 4))
        data.append(contentsOf: "WAVEfmt ".utf8)
        var fmtSize = UInt32(16).littleEndian
        data.append(Data(bytes: &fmtSize, count: 4))
        var audioFormat = UInt16(1).littleEndian
        data.append(Data(bytes: &audioFormat, count: 2))
        var ch = numChannels.littleEndian
        data.append(Data(bytes: &ch, count: 2))
        var sr = UInt32(sampleRate).littleEndian
        data.append(Data(bytes: &sr, count: 4))
        var br = byteRate.littleEndian
        data.append(Data(bytes: &br, count: 4))
        var ba = blockAlign.littleEndian
        data.append(Data(bytes: &ba, count: 2))
        var bps = bitsPerSample.littleEndian
        data.append(Data(bytes: &bps, count: 2))
        data.append(contentsOf: "data".utf8)
        var ds = dataSize.littleEndian
        data.append(Data(bytes: &ds, count: 4))

        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            var pcm = Int16(clamped * 32767.0).littleEndian
            data.append(Data(bytes: &pcm, count: 2))
        }
        return data
    }

    // MARK: - Streaming Download & POSIX TAR+BZ2 Extractor

    nonisolated private static func downloadSingleFile(
        url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var req = URLRequest(url: url)
        req.timeoutInterval = 180
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "ZipVoice", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载失败 (HTTP \(http.statusCode))"])
        }

        let tmp = destination.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: tmp)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let fh = try FileHandle(forWritingTo: tmp)
        defer { try? fh.close() }

        var written: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(131_072)
        var lastReport = Date()

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 65_536 {
                try fh.write(contentsOf: buffer)
                written += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                let now = Date()
                if now.timeIntervalSince(lastReport) >= 0.25 {
                    lastReport = now
                    onProgress(written)
                }
            }
        }
        if !buffer.isEmpty {
            try fh.write(contentsOf: buffer)
            written += Int64(buffer.count)
            onProgress(written)
        }
        try fh.close()
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tmp, to: destination)
    }

    /// Streams .tar.bz2 -> .tar via system libbz2, then extracts needed files from POSIX ustar TAR.
    nonisolated private static func extractZipVoiceArchive(bz2URL: URL, modelDir: URL, voicesDir: URL) throws {
        let tarURL = modelDir.appendingPathComponent("zipvoice_tmp.tar")
        try? FileManager.default.removeItem(at: tarURL)
        defer { try? FileManager.default.removeItem(at: tarURL) }

        let rc = pq_decompress_bz2_file(bz2URL.path, tarURL.path)
        guard rc == 0 else {
            throw NSError(domain: "ZipVoice", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "bzip2 解压失败 (code \(rc))"])
        }

        let fh = try FileHandle(forReadingFrom: tarURL)
        defer { try? fh.close() }

        let neededTopFiles: Set<String> = [
            "encoder.int8.onnx",
            "decoder.int8.onnx",
            "tokens.txt",
            "lexicon.txt",
        ]

        while true {
            guard let header = try fh.read(upToCount: 512), header.count == 512 else { break }
            // Two consecutive zero blocks mark end of archive
            if header.allSatisfy({ $0 == 0 }) { break }

            let rawName = String(data: header[0..<100], encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")) ?? ""
            let rawSize = String(data: header[124..<136], encoding: .ascii)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0 \t\n")) ?? "0"
            let fileSize = UInt64(rawSize, radix: 8) ?? 0
            let typeFlag = header[156]
            let isRegularFile = (typeFlag == 0 || typeFlag == UInt8(ascii: "0"))

            let baseName = (rawName as NSString).lastPathComponent
            let destURL: URL?
            if isRegularFile && neededTopFiles.contains(baseName) {
                destURL = modelDir.appendingPathComponent(baseName)
            } else if isRegularFile && baseName == "leijun-1.wav" {
                destURL = voicesDir.appendingPathComponent("builtin_leijun.wav")
            } else {
                destURL = nil
            }

            if let destURL, fileSize > 0 {
                try? FileManager.default.removeItem(at: destURL)
                FileManager.default.createFile(atPath: destURL.path, contents: nil)
                let outFH = try FileHandle(forWritingTo: destURL)
                var remaining = fileSize
                while remaining > 0 {
                    let chunk = Int(min(remaining, 131_072))
                    guard let buf = try fh.read(upToCount: chunk), !buf.isEmpty else { break }
                    try outFH.write(contentsOf: buf)
                    remaining -= UInt64(buf.count)
                }
                try outFH.close()
            } else if fileSize > 0 {
                let current = try fh.offset()
                try fh.seek(toOffset: current + fileSize)
            }

            // TAR data is padded to 512-byte boundary
            let remainder = fileSize % 512
            if remainder != 0 {
                let skip = 512 - remainder
                let current = try fh.offset()
                try fh.seek(toOffset: current + skip)
            }
        }
    }
}
