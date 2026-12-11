import Foundation
import SherpaOnnx

struct KokoroSpeakerPreset: Identifiable, Hashable {
    let id: Int
    let name: String
    let gender: String

    var label: String { "\(name) (#\(id) · \(gender))" }

    /// Curated voices in kokoro-int8-multi-lang-v1_1 (103 total: 0..2 EN, 3..49 ZH Female, 50..102 ZH Male)
    static let curated: [KokoroSpeakerPreset] = [
        KokoroSpeakerPreset(id: 3, name: "晓语 · 温柔自然", gender: "中文女声"),
        KokoroSpeakerPreset(id: 5, name: "清瑶 · 甜美清新", gender: "中文女声"),
        KokoroSpeakerPreset(id: 10, name: "知夏 · 知性播报", gender: "中文女声"),
        KokoroSpeakerPreset(id: 18, name: "林溪 · 舒缓伴侣", gender: "中文女声"),
        KokoroSpeakerPreset(id: 28, name: "星辰 · 活泼清亮", gender: "中文女声"),
        KokoroSpeakerPreset(id: 50, name: "云川 · 沉稳磁性", gender: "中文男声"),
        KokoroSpeakerPreset(id: 55, name: "陆鸣 · 青年自然", gender: "中文男声"),
        KokoroSpeakerPreset(id: 65, name: "景深 · 播音男声", gender: "中文男声"),
        KokoroSpeakerPreset(id: 0, name: "Maple · 美式女声", gender: "English"),
        KokoroSpeakerPreset(id: 2, name: "Vale · 英式女声", gender: "English"),
    ]
}

/// Manages downloading, loading, and synthesizing offline neural speech via Kokoro v1.1 (sherpa-onnx).
@MainActor
final class KokoroTTSManager: ObservableObject {
    @Published var isInstalled: Bool = false
    @Published var isDownloading: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var downloadStatus: String = ""
    @Published var isLoadedInMemory: Bool = false

    var onBeforeLoadEngine: (@MainActor () -> Void)?

    private var downloadTask: Task<Void, Never>?
    private let synthQueue = DispatchQueue(label: "lingqiong.kokoro.tts", qos: .userInitiated)
    private nonisolated(unsafe) var wrapper: SherpaOnnxOfflineTtsWrapper?

    static let repoID = "csukuangfj/kokoro-int8-multi-lang-v1_1"

    /// Only the 8 files needed by sherpa-onnx v2.0.4 (~176 MB total, no espeak-ng-data required).
    static let requiredFiles: [(name: String, expectedMB: Double)] = [
        ("model.int8.onnx", 114.2),
        ("voices.bin", 53.8),
        ("lexicon-us-en.txt", 6.0),
        ("lexicon-zh.txt", 2.1),
        ("tokens.txt", 0.01),
        ("date-zh.fst", 0.06),
        ("number-zh.fst", 0.06),
        ("phone-zh.fst", 0.09),
    ]

    static var modelDirectory: URL {
        let dir = ConversationStore.appSupportDirectory.appendingPathComponent("KokoroTTS_v1_1", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        refreshInstalledStatus()
    }

    func refreshInstalledStatus() {
        let fm = FileManager.default
        let dir = Self.modelDirectory
        let allExist = Self.requiredFiles.allSatisfy { item in
            let p = dir.appendingPathComponent(item.name).path
            guard fm.fileExists(atPath: p) else { return false }
            let sz = (try? fm.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0
            return sz > 0
        }
        self.isInstalled = allExist
        if allExist && downloadStatus.isEmpty {
            downloadStatus = "已安装 Kokoro v1.1 中文神经语音包 (~176 MB)"
        }
    }

    func startDownload(useMirror: Bool) {
        guard !isDownloading else { return }
        isDownloading = true
        downloadProgress = 0
        downloadStatus = "准备下载 Kokoro v1.1 中文语音包 (~176 MB)..."

        let host = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        let dir = Self.modelDirectory

        downloadTask = Task {
            do {
                let totalExpectedBytes = Self.requiredFiles.reduce(0.0) { $0 + $1.expectedMB } * 1_000_000.0
                var completedBaseBytes = 0.0

                for (idx, item) in Self.requiredFiles.enumerated() {
                    try Task.checkCancellation()
                    let dst = dir.appendingPathComponent(item.name)
                    if FileManager.default.fileExists(atPath: dst.path),
                       let attrs = try? FileManager.default.attributesOfItem(atPath: dst.path),
                       let sz = attrs[.size] as? Int64,
                       sz > 0,
                       Double(sz) >= item.expectedMB * 850_000.0 {
                        completedBaseBytes += Double(sz)
                        self.downloadProgress = min(completedBaseBytes / totalExpectedBytes, 0.99)
                        continue
                    }

                    self.downloadStatus = "正在下载 (\(idx + 1)/\(Self.requiredFiles.count)): \(item.name)"
                    guard let url = URL(string: "\(host)/\(Self.repoID)/resolve/main/\(item.name)") else {
                        throw URLError(.badURL)
                    }
                    let baseBytes = completedBaseBytes
                    try await Self.downloadSingleFile(url: url, to: dst) { written in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.downloadProgress = min((baseBytes + Double(written)) / totalExpectedBytes, 0.99)
                        }
                    }
                    let finalSz = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? Int64) ?? 0
                    completedBaseBytes += Double(finalSz)
                }

                self.downloadProgress = 1.0
                self.isDownloading = false
                self.refreshInstalledStatus()
                self.downloadStatus = "✅ Kokoro v1.1 中文神经语音包下载完成！"
            } catch is CancellationError {
                self.isDownloading = false
                self.downloadStatus = "已取消下载（已完成文件会保留，可续下）"
            } catch {
                self.isDownloading = false
                self.downloadStatus = "下载失败: \(error.localizedDescription)"
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
    }

    func deleteModel() {
        cancelDownload()
        unloadEngine()
        try? FileManager.default.removeItem(at: Self.modelDirectory)
        try? FileManager.default.createDirectory(at: Self.modelDirectory, withIntermediateDirectories: true)
        isInstalled = false
        downloadProgress = 0
        downloadStatus = "已删除 Kokoro 离线语音包"
    }

    func unloadEngine() {
        synthQueue.async { [weak self] in
            self?.wrapper = nil
            Task { @MainActor [weak self] in
                self?.isLoadedInMemory = false
            }
        }
    }

    /// Synthesizes text to an in-memory 16-bit PCM WAV Data buffer ready for AVAudioPlayer.
    func synthesizeWAV(text: String, speakerID: Int, speed: Float) async throws -> Data {
        guard isInstalled else {
            throw NSError(domain: "Kokoro", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先下载 Kokoro v1.1 离线语音包"])
        }
        if !isLoadedInMemory {
            onBeforeLoadEngine?()
        }
        let dir = Self.modelDirectory
        let clampedSid = min(max(speakerID, 0), 102)
        let clampedSpeed = min(max(speed, 0.5), 2.0)

        return try await withCheckedThrowingContinuation { continuation in
            synthQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                do {
                    let engine = try self.loadWrapperIfNeeded(dir: dir)
                    Task { @MainActor [weak self] in
                        self?.isLoadedInMemory = true
                    }
                    let audio = engine.generate(text: text, sid: clampedSid, speed: clampedSpeed)
                    let samples = audio.samples
                    let sampleRate = Int(audio.sampleRate)
                    guard !samples.isEmpty, sampleRate > 0 else {
                        throw NSError(domain: "Kokoro", code: 2, userInfo: [NSLocalizedDescriptionKey: "Kokoro 未生成有效音频"])
                    }
                    let wav = Self.encodeWAV(samples: samples, sampleRate: sampleRate)
                    continuation.resume(returning: wav)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    nonisolated private func loadWrapperIfNeeded(dir: URL) throws -> SherpaOnnxOfflineTtsWrapper {
        if let existing = wrapper {
            return existing
        }

        let modelPath = dir.appendingPathComponent("model.int8.onnx").path
        let voicesPath = dir.appendingPathComponent("voices.bin").path
        let tokensPath = dir.appendingPathComponent("tokens.txt").path
        let lexEn = dir.appendingPathComponent("lexicon-us-en.txt").path
        let lexZh = dir.appendingPathComponent("lexicon-zh.txt").path
        let lexicon = "\(lexEn),\(lexZh)"

        let fstNames = ["date-zh.fst", "number-zh.fst", "phone-zh.fst"]
        let ruleFsts = fstNames
            .map { dir.appendingPathComponent($0).path }
            .filter { FileManager.default.fileExists(atPath: $0) }
            .joined(separator: ",")

        let kokoro = sherpaOnnxOfflineTtsKokoroModelConfig(
            model: modelPath,
            voices: voicesPath,
            tokens: tokensPath,
            lexicon: lexicon
        )
        let modelCfg = sherpaOnnxOfflineTtsModelConfig(
            kokoro: kokoro,
            numThreads: 2,
            debug: 0,
            provider: "cpu"
        )
        var ttsCfg = sherpaOnnxOfflineTtsConfig(
            model: modelCfg,
            ruleFsts: ruleFsts,
            maxNumSentences: 1,
            silenceScale: 0.2
        )

        let created = SherpaOnnxOfflineTtsWrapper(config: &ttsCfg)
        guard created.tts != nil else {
            throw NSError(domain: "Kokoro", code: 3, userInfo: [NSLocalizedDescriptionKey: "Kokoro 引擎初始化失败，请检查语音包完整性"])
        }
        self.wrapper = created
        return created
    }

    nonisolated private static func downloadSingleFile(
        url: URL,
        to destination: URL,
        onBytes: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var req = URLRequest(url: url)
        req.timeoutInterval = 180
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "Kokoro", code: code, userInfo: [NSLocalizedDescriptionKey: "下载失败 (HTTP \(code))，可尝试切换镜像源"])
        }

        let tmp = destination.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: tmp)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(131_072)
        var totalWritten: Int64 = 0

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 131_072 {
                try handle.write(contentsOf: buffer)
                totalWritten += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                onBytes(totalWritten)
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            totalWritten += Int64(buffer.count)
            onBytes(totalWritten)
        }
        try handle.close()

        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: tmp, to: destination)
    }

    /// Wraps mono Float32 [-1, 1] PCM samples into standard 16-bit PCM WAV bytes.
    nonisolated private static func encodeWAV(samples: [Float], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample / 8))
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var wav = Data(capacity: 44 + Int(dataSize))
        wav.append(contentsOf: "RIFF".utf8)
        wav.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) }) // PCM
        wav.append(withUnsafeBytes(of: numChannels.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })
        wav.append(contentsOf: "data".utf8)
        wav.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })

        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            let pcm = Int16(clamped * 32767.0)
            wav.append(withUnsafeBytes(of: pcm.littleEndian) { Data($0) })
        }
        return wav
    }
}
