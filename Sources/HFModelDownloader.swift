import Foundation
import UIKit

struct HFRepoPreset: Identifiable, Hashable {
    let id: String
    let repo: String
    let subtitle: String

    static let curated: [HFRepoPreset] = [
        HFRepoPreset(id: "nokeep", repo: "nokeepai/Qwen4-35B-A3B-Unbound-GGUF", subtitle: "口碑极佳 · IQ4_XS 32GB 日常聊天自然无腔调"),
        HFRepoPreset(id: "atomic", repo: "AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF", subtitle: "热门去审查 · IQ2_XS / IQ3_S / IQ4_XS"),
        HFRepoPreset(id: "dealign", repo: "dealignai/Qwen4-35B-A3B-UNCENSORED-GGUF", subtitle: "DealignAI 去审查 · Q4_K_M 综合质量高"),
        HFRepoPreset(id: "openunc", repo: "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF", subtitle: "去审查版 · 保留完整视觉与 MTP"),
        HFRepoPreset(id: "sc117", repo: "SC117/Qwen4-35B-A3B-abliterated-UD-GGUF", subtitle: "UD 动态量化去审查"),
        HFRepoPreset(id: "unsloth", repo: "unsloth/Qwen4-35B-A3B-GGUF", subtitle: "Unsloth 原版 UD 量化"),
    ]
}

struct HFRemoteFile: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let repo: String
    let rfilename: String
    let sizeBytes: Int64

    var localFileName: String {
        (rfilename as NSString).lastPathComponent
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var isVision: Bool {
        let lower = localFileName.lowercased()
        return lower.contains("mmproj") || lower.contains("vision")
    }
}

struct HFDownloadGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let files: [HFRemoteFile]
    let isVision: Bool

    var totalBytes: Int64 {
        files.reduce(0) { $0 + $1.sizeBytes }
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }
}

struct HFDownloadTaskState: Identifiable, Hashable {
    enum Phase: String, Hashable {
        case queued = "排队中"
        case downloading = "下载中"
        case paused = "已暂停"
        case completed = "已完成"
        case failed = "失败"
    }

    let id: String
    let file: HFRemoteFile
    var phase: Phase
    var downloadedBytes: Int64
    var totalBytes: Int64
    var speedBytesPerSec: Double
    var errorMessage: String?

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(downloadedBytes) / Double(totalBytes), 0), 1)
    }

    var formattedProgress: String {
        let done = ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(done) / \(total)"
    }

    var formattedSpeed: String {
        guard speedBytesPerSec > 1024 else { return "0 KB/s" }
        let mb = speedBytesPerSec / (1024 * 1024)
        if mb >= 1 {
            return String(format: "%.1f MB/s", mb)
        }
        return String(format: "%.0f KB/s", speedBytesPerSec / 1024)
    }

    var formattedETA: String {
        guard speedBytesPerSec > 1024, totalBytes > downloadedBytes else { return "" }
        let secs = Int(Double(totalBytes - downloadedBytes) / speedBytesPerSec)
        if secs < 60 { return "剩 \(secs)秒" }
        let mins = secs / 60
        if mins < 60 { return "剩 \(mins)分\(secs % 60)秒" }
        return "剩 \(mins / 60)时\(mins % 60)分"
    }
}

private struct PersistedChunkState: Codable, Sendable {
    let repo: String
    let rfilename: String
    let totalBytes: Int64
    let chunkSize: Int64
    var completedChunks: [Int]
}

private actor ChunkCoordinator {
    let totalBytes: Int64
    let chunkSize: Int64
    let totalChunks: Int
    private var completed: Set<Int>
    private var nextChunkIndex: Int = 0
    private var inflightBytes: [Int: Int64] = [:]
    private let stateURL: URL
    private let repo: String
    private let rfilename: String

    init(repo: String, rfilename: String, totalBytes: Int64, chunkSize: Int64, completed: Set<Int>, stateURL: URL) {
        self.repo = repo
        self.rfilename = rfilename
        self.totalBytes = totalBytes
        self.chunkSize = chunkSize
        self.totalChunks = Int((totalBytes + chunkSize - 1) / chunkSize)
        self.completed = completed
        self.stateURL = stateURL
    }

    func nextChunk() -> (index: Int, start: Int64, end: Int64)? {
        while nextChunkIndex < totalChunks {
            let idx = nextChunkIndex
            nextChunkIndex += 1
            if completed.contains(idx) { continue }
            let start = Int64(idx) * chunkSize
            let end = min(start + chunkSize - 1, totalBytes - 1)
            inflightBytes[idx] = 0
            return (idx, start, end)
        }
        return nil
    }

    func updateInflight(index: Int, written: Int64) -> Int64 {
        inflightBytes[index] = written
        return currentDownloadedBytes()
    }

    func markCompleted(index: Int) -> Int64 {
        inflightBytes.removeValue(forKey: index)
        completed.insert(index)
        saveState()
        return currentDownloadedBytes()
    }

    func clearInflight(index: Int) {
        inflightBytes.removeValue(forKey: index)
    }

    func isAllDone() -> Bool {
        completed.count == totalChunks
    }

    func currentDownloadedBytes() -> Int64 {
        var total: Int64 = 0
        for idx in completed {
            let start = Int64(idx) * chunkSize
            let end = min(start + chunkSize - 1, totalBytes - 1)
            total += (end - start + 1)
        }
        for (_, v) in inflightBytes {
            total += v
        }
        return min(total, totalBytes)
    }

    private func saveState() {
        let obj = PersistedChunkState(
            repo: repo,
            rfilename: rfilename,
            totalBytes: totalBytes,
            chunkSize: chunkSize,
            completedChunks: Array(completed).sorted()
        )
        if let data = try? JSONEncoder().encode(obj) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}

@MainActor
final class HFModelDownloader: ObservableObject {
    @Published var repoInput: String = "nokeepai/Qwen4-35B-A3B-Unbound-GGUF"
    @Published var useMirror: Bool {
        didSet { UserDefaults.standard.set(useMirror, forKey: "pq.hfUseMirror") }
    }
    @Published var hfToken: String = ""
    @Published var threadCount: Int = 4

    @Published var isFetchingRepo: Bool = false
    @Published var fetchError: String?
    @Published var fetchNotice: String?
    @Published var groups: [HFDownloadGroup] = []
    @Published var tasks: [HFDownloadTaskState] = []

    var onFileFinished: (() -> Void)?

    private var activeTaskID: String?
    private var activeSwiftTask: Task<Void, Never>?

    var activeDownloadTask: HFDownloadTaskState? {
        tasks.first { $0.phase == .downloading } ?? tasks.first { $0.phase == .queued }
    }

    var tabBadgeText: String? {
        guard let active = activeDownloadTask else { return nil }
        if active.phase == .downloading {
            return "\(Int((active.progress * 100).rounded()))%"
        }
        return "队列"
    }

    func taskState(for file: HFRemoteFile) -> HFDownloadTaskState? {
        tasks.first { $0.id == file.id }
    }

    func groupProgressInfo(for group: HFDownloadGroup) -> (activePhase: HFDownloadTaskState.Phase, downloaded: Int64, total: Int64, speed: Double)? {
        let matched = group.files.compactMap { taskState(for: $0) }
        guard !matched.isEmpty else { return nil }
        let phase: HFDownloadTaskState.Phase
        if matched.contains(where: { $0.phase == .downloading }) {
            phase = .downloading
        } else if matched.contains(where: { $0.phase == .queued }) {
            phase = .queued
        } else if matched.contains(where: { $0.phase == .failed }) {
            phase = .failed
        } else if matched.contains(where: { $0.phase == .paused }) {
            phase = .paused
        } else {
            phase = .completed
        }
        let downloaded = matched.reduce(Int64(0)) { $0 + $1.downloadedBytes }
        let total = max(group.totalBytes, matched.reduce(Int64(0)) { $0 + $1.totalBytes })
        let speed = matched.first(where: { $0.phase == .downloading })?.speedBytesPerSec ?? 0
        return (phase, downloaded, total, speed)
    }

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var stagingDir: URL {
        let dir = documentsURL.appendingPathComponent(".hf_downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var hostBaseURL: String {
        useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
    }

    var freeDiskSpaceString: String {
        let vals = try? documentsURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let bytes = vals?.volumeAvailableCapacityForImportantUsage ?? 0
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    init() {
        if let saved = UserDefaults.standard.object(forKey: "pq.hfUseMirror") as? Bool {
            self.useMirror = saved
        } else {
            // Default to domestic mirror so mainland China 5G/Wi-Fi works without TLS reset
            self.useMirror = true
        }
        restorePendingPartialTasks()
    }

    func localFinalURL(for file: HFRemoteFile) -> URL {
        documentsURL.appendingPathComponent(file.localFileName)
    }

    func partFileURL(for file: HFRemoteFile) -> URL {
        stagingDir.appendingPathComponent(file.localFileName + ".part")
    }

    func stateFileURL(for file: HFRemoteFile) -> URL {
        stagingDir.appendingPathComponent(file.localFileName + ".state.json")
    }

    func isAlreadyDownloaded(_ file: HFRemoteFile) -> Bool {
        let url = localFinalURL(for: file)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if file.sizeBytes > 0 {
            let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return sz == file.sizeBytes
        }
        return true
    }

    func hasPartialResume(_ file: HFRemoteFile) -> Bool {
        FileManager.default.fileExists(atPath: stateFileURL(for: file).path)
            && FileManager.default.fileExists(atPath: partFileURL(for: file).path)
    }

    // MARK: - Fetch Repo GGUF Files (with Automatic Mirror Fallback on TLS/Network Error)

    nonisolated private static func isNetworkOrTLSError(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        let codes: Set<Int> = [
            NSURLErrorSecureConnectionFailed,
            NSURLErrorServerCertificateUntrusted,
            NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorTimedOut,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorNotConnectedToInternet,
        ]
        return codes.contains(ns.code)
    }

    nonisolated private static func fetchRepoFiles(
        host: String,
        cleanedRepo: String,
        token: String
    ) async throws -> [HFRemoteFile] {
        guard let url = URL(string: "\(host)/api/models/\(cleanedRepo)?blobs=true") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 18
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(
                domain: "HF",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "拉取仓库失败 (HTTP \(http.statusCode))，请检查仓库名或切换镜像源"]
            )
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let siblings = obj["siblings"] as? [[String: Any]] else {
            throw NSError(domain: "HF", code: -1, userInfo: [NSLocalizedDescriptionKey: "未能解析仓库文件列表"])
        }

        var files: [HFRemoteFile] = []
        for item in siblings {
            guard let rfilename = item["rfilename"] as? String,
                  rfilename.lowercased().hasSuffix(".gguf") else { continue }
            var sz: Int64 = 0
            if let direct = item["size"] as? NSNumber {
                sz = direct.int64Value
            } else if let lfs = item["lfs"] as? [String: Any], let lfsSize = lfs["size"] as? NSNumber {
                sz = lfsSize.int64Value
            }
            files.append(HFRemoteFile(
                id: "\(cleanedRepo)::\(rfilename)",
                repo: cleanedRepo,
                rfilename: rfilename,
                sizeBytes: sz
            ))
        }
        files.sort { $0.localFileName.localizedStandardCompare($1.localFileName) == .orderedAscending }
        return files
    }

    func fetchRepo() {
        let cleanedRepo = repoInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://huggingface.co/", with: "")
            .replacingOccurrences(of: "https://hf-mirror.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        guard cleanedRepo.contains("/") else {
            fetchError = "请输入标准仓库名，例如 nokeepai/Qwen4-35B-A3B-Unbound-GGUF"
            return
        }

        isFetchingRepo = true
        fetchError = nil
        fetchNotice = nil
        let primaryUseMirror = useMirror
        let primaryHost = primaryUseMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        let fallbackHost = primaryUseMirror ? "https://huggingface.co" : "https://hf-mirror.com"
        let token = hfToken.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let files: [HFRemoteFile]
                var usedFallback = false
                do {
                    files = try await Self.fetchRepoFiles(host: primaryHost, cleanedRepo: cleanedRepo, token: token)
                } catch {
                    if Self.isNetworkOrTLSError(error) {
                        files = try await Self.fetchRepoFiles(host: fallbackHost, cleanedRepo: cleanedRepo, token: token)
                        usedFallback = true
                    } else {
                        throw error
                    }
                }

                if usedFallback {
                    self.useMirror = !primaryUseMirror
                }
                self.groups = Self.groupShards(files)
                if self.groups.isEmpty {
                    self.fetchError = "该仓库下未找到 .gguf 模型文件"
                } else {
                    let hostTag = self.useMirror ? "国内镜像 hf-mirror.com" : "官方源 huggingface.co"
                    self.fetchNotice = usedFallback
                        ? "已自动切换至 \(hostTag)，共加载 \(self.groups.count) 组量化版本（向下滑动点「下载」）"
                        : "已从 \(hostTag) 加载 \(self.groups.count) 组量化版本"
                }
            } catch {
                if Self.isNetworkOrTLSError(error) {
                    self.fetchError = "TLS / 网络连接失败：国内 5G/Wi-Fi 请开启「使用国内镜像 (hf-mirror.com)」；若已开启代理可尝试切换镜像开关后重试。（原始错误：\(error.localizedDescription)）"
                } else {
                    self.fetchError = error.localizedDescription
                }
            }
            self.isFetchingRepo = false
        }
    }

    private static func groupShards(_ files: [HFRemoteFile]) -> [HFDownloadGroup] {
        var map: [String: [HFRemoteFile]] = [:]
        var order: [String] = []
        let shardRegex = try? NSRegularExpression(pattern: #"-(\d{5})-of-(\d{5})\.gguf$"#, options: .caseInsensitive)

        for f in files {
            let name = f.localFileName
            let key: String
            if let regex = shardRegex {
                let ns = name as NSString
                let range = NSRange(location: 0, length: ns.length)
                let stripped = regex.stringByReplacingMatches(in: name, range: range, withTemplate: "")
                key = stripped == name ? name.replacingOccurrences(of: ".gguf", with: "", options: .caseInsensitive) : stripped
            } else {
                key = name
            }
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(f)
        }

        return order.compactMap { key in
            guard let list = map[key] else { return nil }
            let sorted = list.sorted { $0.localFileName.localizedStandardCompare($1.localFileName) == .orderedAscending }
            let isVision = sorted.allSatisfy(\.isVision)
            return HFDownloadGroup(id: key, title: key, files: sorted, isVision: isVision)
        }
    }

    // MARK: - Queue Control

    func enqueue(group: HFDownloadGroup) {
        for file in group.files {
            enqueue(file: file)
        }
        fetchNotice = "已加入下载队列：\(group.title)（\(group.files.count) 个文件，顶部可实时查看进度）"
        pumpNextDownload()
    }

    func enqueue(file: HFRemoteFile) {
        if isAlreadyDownloaded(file) { return }
        if let idx = tasks.firstIndex(where: { $0.id == file.id }) {
            if tasks[idx].phase == .paused || tasks[idx].phase == .failed {
                tasks[idx].phase = .queued
                tasks[idx].errorMessage = nil
            }
        } else {
            let initialDone = savedDownloadedBytes(for: file)
            tasks.append(HFDownloadTaskState(
                id: file.id,
                file: file,
                phase: .queued,
                downloadedBytes: initialDone,
                totalBytes: file.sizeBytes,
                speedBytesPerSec: 0,
                errorMessage: nil
            ))
        }
        pumpNextDownload()
    }

    func pauseTask(id: String) {
        if activeTaskID == id {
            activeSwiftTask?.cancel()
            activeSwiftTask = nil
            activeTaskID = nil
            updateIdleTimer()
        }
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].phase = .paused
            tasks[idx].speedBytesPerSec = 0
        }
    }

    func resumeTask(id: String) {
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].phase = .queued
            tasks[idx].errorMessage = nil
        }
        pumpNextDownload()
    }

    func cancelAndDeleteTask(id: String) {
        pauseTask(id: id)
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            let file = tasks[idx].file
            try? FileManager.default.removeItem(at: partFileURL(for: file))
            try? FileManager.default.removeItem(at: stateFileURL(for: file))
            tasks.remove(at: idx)
        }
        pumpNextDownload()
    }

    private func restorePendingPartialTasks() {
        let items = (try? FileManager.default.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)) ?? []
        for url in items where url.lastPathComponent.hasSuffix(".state.json") {
            guard let data = try? Data(contentsOf: url),
                  let state = try? JSONDecoder().decode(PersistedChunkState.self, from: data) else { continue }
            let file = HFRemoteFile(
                id: "\(state.repo)::\(state.rfilename)",
                repo: state.repo,
                rfilename: state.rfilename,
                sizeBytes: state.totalBytes
            )
            guard !isAlreadyDownloaded(file) else {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: partFileURL(for: file))
                continue
            }
            let done = savedDownloadedBytes(for: file)
            tasks.append(HFDownloadTaskState(
                id: file.id,
                file: file,
                phase: .paused,
                downloadedBytes: done,
                totalBytes: state.totalBytes,
                speedBytesPerSec: 0,
                errorMessage: nil
            ))
        }
    }

    private func savedDownloadedBytes(for file: HFRemoteFile) -> Int64 {
        guard let data = try? Data(contentsOf: stateFileURL(for: file)),
              let st = try? JSONDecoder().decode(PersistedChunkState.self, from: data) else {
            return 0
        }
        var total: Int64 = 0
        for idx in st.completedChunks {
            let start = Int64(idx) * st.chunkSize
            let end = min(start + st.chunkSize - 1, st.totalBytes - 1)
            total += max(0, end - start + 1)
        }
        return min(total, st.totalBytes)
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (activeTaskID != nil)
    }

    private func pumpNextDownload() {
        guard activeTaskID == nil else { return }
        guard let nextIdx = tasks.firstIndex(where: { $0.phase == .queued }) else {
            updateIdleTimer()
            return
        }

        let taskID = tasks[nextIdx].id
        let file = tasks[nextIdx].file
        tasks[nextIdx].phase = .downloading
        tasks[nextIdx].errorMessage = nil
        activeTaskID = taskID
        updateIdleTimer()

        let primaryHost = hostBaseURL
        let fallbackHost = useMirror ? "https://huggingface.co" : "https://hf-mirror.com"
        let token = hfToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let workers = min(max(threadCount, 1), 8)
        let partURL = partFileURL(for: file)
        let stateURL = stateFileURL(for: file)
        let finalURL = localFinalURL(for: file)

        activeSwiftTask = Task { [weak self] in
            do {
                let progressBlock: @Sendable (Int64, Int64, Double) -> Void = { [weak self] downloaded, total, speed in
                    Task { @MainActor [weak self] in
                        guard let self, let idx = self.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                        self.tasks[idx].downloadedBytes = downloaded
                        self.tasks[idx].totalBytes = total
                        self.tasks[idx].speedBytesPerSec = speed
                    }
                }
                do {
                    try await Self.runMultithreadedDownload(
                        file: file,
                        host: primaryHost,
                        token: token,
                        workers: workers,
                        partURL: partURL,
                        stateURL: stateURL,
                        finalURL: finalURL,
                        onProgress: progressBlock
                    )
                } catch {
                    if Self.isNetworkOrTLSError(error) {
                        try await Self.runMultithreadedDownload(
                            file: file,
                            host: fallbackHost,
                            token: token,
                            workers: workers,
                            partURL: partURL,
                            stateURL: stateURL,
                            finalURL: finalURL,
                            onProgress: progressBlock
                        )
                    } else {
                        throw error
                    }
                }

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if let idx = self.tasks.firstIndex(where: { $0.id == taskID }) {
                        self.tasks[idx].phase = .completed
                        self.tasks[idx].downloadedBytes = self.tasks[idx].totalBytes
                        self.tasks[idx].speedBytesPerSec = 0
                    }
                    self.activeTaskID = nil
                    self.activeSwiftTask = nil
                    self.onFileFinished?()
                    self.pumpNextDownload()
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if let idx = self.tasks.firstIndex(where: { $0.id == taskID }), self.tasks[idx].phase == .downloading {
                        self.tasks[idx].phase = .paused
                        self.tasks[idx].speedBytesPerSec = 0
                    }
                    self.activeTaskID = nil
                    self.activeSwiftTask = nil
                    self.updateIdleTimer()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if let idx = self.tasks.firstIndex(where: { $0.id == taskID }) {
                        self.tasks[idx].phase = .failed
                        self.tasks[idx].speedBytesPerSec = 0
                        self.tasks[idx].errorMessage = error.localizedDescription
                    }
                    self.activeTaskID = nil
                    self.activeSwiftTask = nil
                    self.pumpNextDownload()
                }
            }
        }
    }

    // MARK: - Core Multithreaded Range Download Implementation

    nonisolated private static func buildDownloadURL(host: String, repo: String, rfilename: String) throws -> URL {
        let encodedPath = rfilename
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        guard let url = URL(string: "\(host)/\(repo)/resolve/main/\(encodedPath)") else {
            throw URLError(.badURL)
        }
        return url
    }

    nonisolated private static func runMultithreadedDownload(
        file: HFRemoteFile,
        host: String,
        token: String,
        workers: Int,
        partURL: URL,
        stateURL: URL,
        finalURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64, Double) -> Void
    ) async throws {
        let resolveURL = try buildDownloadURL(host: host, repo: file.repo, rfilename: file.rfilename)

        // Probe file size and Range support using a 1-byte Range request
        var probeReq = URLRequest(url: resolveURL)
        probeReq.httpMethod = "GET"
        probeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        probeReq.timeoutInterval = 30
        if !token.isEmpty {
            probeReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (_, probeResp) = try await URLSession.shared.data(for: probeReq)
        guard let http = probeResp as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "HF", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载探测失败 (HTTP \(http.statusCode))"])
        }

        var totalBytes = file.sizeBytes
        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let slash = cr.lastIndex(of: "/"),
           let parsed = Int64(cr[cr.index(after: slash)...]) {
            totalBytes = parsed
        } else if totalBytes <= 0 && http.expectedContentLength > 0 {
            totalBytes = http.expectedContentLength
        }
        guard totalBytes > 0 else {
            throw NSError(domain: "HF", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法获取文件大小"])
        }

        let supportsRange = (http.statusCode == 206)
        let chunkSize: Int64 = 16 * 1024 * 1024 // 16 MB per chunk

        // Load or initialize persisted resume state
        var completedChunks = Set<Int>()
        if let stateData = try? Data(contentsOf: stateURL),
           let saved = try? JSONDecoder().decode(PersistedChunkState.self, from: stateData),
           saved.totalBytes == totalBytes,
           saved.chunkSize == chunkSize,
           FileManager.default.fileExists(atPath: partURL.path) {
            completedChunks = Set(saved.completedChunks)
        } else {
            // Fresh preallocation
            try? FileManager.default.removeItem(at: partURL)
            try? FileManager.default.removeItem(at: stateURL)
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
            let fh = try FileHandle(forWritingTo: partURL)
            try fh.truncate(atOffset: UInt64(totalBytes))
            try fh.close()
        }

        let coordinator = ChunkCoordinator(
            repo: file.repo,
            rfilename: file.rfilename,
            totalBytes: totalBytes,
            chunkSize: supportsRange ? chunkSize : totalBytes,
            completed: completedChunks,
            stateURL: stateURL
        )

        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = 45
        sessionConfig.timeoutIntervalForResource = 60 * 60 * 6
        sessionConfig.httpMaximumConnectionsPerHost = max(workers, 4)
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        let initialDone = await coordinator.currentDownloadedBytes()
        onProgress(initialDone, totalBytes, 0)

        let finalTotalBytes = totalBytes
        let speedBox = SpeedTracker(initialBytes: initialDone)
        let effectiveWorkers = supportsRange ? min(workers, max(1, coordinator.totalChunks)) : 1

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<effectiveWorkers {
                group.addTask {
                    let handle = try FileHandle(forWritingTo: partURL)
                    defer { try? handle.close() }

                    while let chunk = await coordinator.nextChunk() {
                        try Task.checkCancellation()
                        var attempt = 0
                        while true {
                            do {
                                try await Self.downloadOneChunk(
                                    session: session,
                                    url: resolveURL,
                                    token: token,
                                    useRange: supportsRange,
                                    start: chunk.start,
                                    end: chunk.end,
                                    handle: handle
                                ) { writtenInChunk in
                                    Task {
                                        let nowDone = await coordinator.updateInflight(index: chunk.index, written: writtenInChunk)
                                        if let report = await speedBox.sample(currentBytes: nowDone) {
                                            onProgress(nowDone, finalTotalBytes, report)
                                        }
                                    }
                                }
                                let nowDone = await coordinator.markCompleted(index: chunk.index)
                                let spd = await speedBox.latestSpeed(currentBytes: nowDone)
                                onProgress(nowDone, finalTotalBytes, spd)
                                break
                            } catch is CancellationError {
                                await coordinator.clearInflight(index: chunk.index)
                                throw CancellationError()
                            } catch {
                                attempt += 1
                                await coordinator.clearInflight(index: chunk.index)
                                if attempt >= 3 {
                                    throw error
                                }
                                try await Task.sleep(for: .seconds(Double(attempt) * 1.5))
                            }
                        }
                    }
                }
            }
            try await group.waitForAll()
        }

        guard await coordinator.isAllDone() else {
            throw NSError(domain: "HF", code: -2, userInfo: [NSLocalizedDescriptionKey: "部分分片未完成，请点击继续下载"])
        }

        // Move completed file atomically into Documents/
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try FileManager.default.removeItem(at: finalURL)
        }
        try FileManager.default.moveItem(at: partURL, to: finalURL)
        try? FileManager.default.removeItem(at: stateURL)
    }

    nonisolated private static func downloadOneChunk(
        session: URLSession,
        url: URL,
        token: String,
        useRange: Bool,
        start: Int64,
        end: Int64,
        handle: FileHandle,
        onChunkProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if useRange {
            req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        }
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if useRange && http.statusCode != 206 {
            throw NSError(domain: "HF", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "分片请求返回 HTTP \(http.statusCode)"])
        }
        if !useRange && !(200...299).contains(http.statusCode) {
            throw NSError(domain: "HF", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载返回 HTTP \(http.statusCode)"])
        }

        let expectedLen = end - start + 1
        var writeOffset = UInt64(start)
        var writtenTotal: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(262_144)

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 262_144 {
                try handle.seek(toOffset: writeOffset)
                try handle.write(contentsOf: buffer)
                writeOffset += UInt64(buffer.count)
                writtenTotal += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                onChunkProgress(writtenTotal)
            }
        }

        if !buffer.isEmpty {
            try handle.seek(toOffset: writeOffset)
            try handle.write(contentsOf: buffer)
            writtenTotal += Int64(buffer.count)
            onChunkProgress(writtenTotal)
        }

        if writtenTotal != expectedLen {
            throw NSError(
                domain: "HF",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "分片长度校验失败 (\(writtenTotal)/\(expectedLen))"]
            )
        }
    }
}

private actor SpeedTracker {
    private var lastReportTime = Date()
    private var lastReportBytes: Int64
    private var emaSpeed: Double = 0

    init(initialBytes: Int64) {
        self.lastReportBytes = initialBytes
    }

    func sample(currentBytes: Int64) -> Double? {
        let now = Date()
        let dt = now.timeIntervalSince(lastReportTime)
        guard dt >= 0.35 else { return nil }
        let delta = max(0, currentBytes - lastReportBytes)
        let instant = Double(delta) / dt
        emaSpeed = emaSpeed == 0 ? instant : (emaSpeed * 0.65 + instant * 0.35)
        lastReportTime = now
        lastReportBytes = currentBytes
        return emaSpeed
    }

    func latestSpeed(currentBytes: Int64) -> Double {
        if let s = sample(currentBytes: currentBytes) { return s }
        return emaSpeed
    }
}
