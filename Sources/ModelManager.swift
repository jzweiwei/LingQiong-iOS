import Foundation
import PocketQwen

struct DiscoveredGGUF: Identifiable, Hashable {
    let id: String
    let url: URL
    let name: String
    let sizeBytes: Int64
    let isVisionProjector: Bool
    let isSecurityScoped: Bool

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

@MainActor
final class ModelManager: ObservableObject {
    @Published var textShards: [DiscoveredGGUF] = []
    @Published var visionProjector: DiscoveredGGUF?
    @Published var documentsFiles: [DiscoveredGGUF] = []
    @Published var statusNote: String = ""

    private var activeScopedURLs: [URL] = []
    private let defaults = UserDefaults.standard
    private let textBookmarksKey = "pq.textShardBookmarks"
    private let visionBookmarkKey = "pq.visionBookmark"

    var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var isReady: Bool {
        !textShards.isEmpty
    }

    var summaryTitle: String {
        guard let first = textShards.first else { return "未选择模型" }
        let base = first.name
            .replacingOccurrences(of: ".gguf", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-00001-of-00002", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-00001-of-00003", with: "", options: .caseInsensitive)
        return textShards.count > 1 ? "\(base) (\(textShards.count) 分片)" : base
    }

    var totalSelectedSize: String {
        let total = textShards.reduce(Int64(0)) { $0 + $1.sizeBytes } + (visionProjector?.sizeBytes ?? 0)
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    init() {
        restoreSavedBookmarks()
        scanDocuments(autoSelectIfEmpty: textShards.isEmpty)
    }

    deinit {
        for url in activeScopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }

    func makeModelFiles() throws -> QwenModelFiles {
        let urls = textShards.map(\.url)
        return try QwenModelFiles(textShards: urls, visionProjector: visionProjector?.url)
    }

    func scanDocuments(autoSelectIfEmpty: Bool = true) {
        let fm = FileManager.default
        let root = documentsURL
        var found: [DiscoveredGGUF] = []

        if let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "gguf" else { continue }
                let size = fileSize(of: fileURL)
                let name = fileURL.lastPathComponent
                let isVision = Self.looksLikeVisionProjector(name)
                found.append(DiscoveredGGUF(
                    id: fileURL.path,
                    url: fileURL,
                    name: name,
                    sizeBytes: size,
                    isVisionProjector: isVision,
                    isSecurityScoped: false
                ))
            }
        }

        found.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.documentsFiles = found

        if autoSelectIfEmpty && !found.isEmpty {
            applyDocumentsSelection()
        }
    }

    func applyDocumentsSelection() {
        let texts = documentsFiles.filter { !$0.isVisionProjector }
        let visions = documentsFiles.filter { $0.isVisionProjector }
        if !texts.isEmpty {
            releaseScopedAccess()
            textShards = texts
            visionProjector = visions.first
            clearSavedBookmarks()
            statusNote = "已从本地 Documents 加载 \(texts.count) 个文本分片" + (visionProjector != nil ? " + 视觉 mmproj" : "")
        } else {
            statusNote = "Documents 文件夹中未找到文本 GGUF 文件"
        }
    }

    func importTextShards(urls: [URL]) {
        let ggufs = urls
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        guard !ggufs.isEmpty else {
            statusNote = "请选择 .gguf 格式的模型文件"
            return
        }

        // Preserve existing vision URL if any
        let existingVision = visionProjector?.url
        releaseScopedAccess(keeping: existingVision)

        var items: [DiscoveredGGUF] = []
        var bookmarks: [Data] = []

        for url in ggufs {
            let scoped = url.startAccessingSecurityScopedResource()
            if scoped { activeScopedURLs.append(url) }
            if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                bookmarks.append(data)
            }
            items.append(DiscoveredGGUF(
                id: url.path,
                url: url,
                name: url.lastPathComponent,
                sizeBytes: fileSize(of: url),
                isVisionProjector: false,
                isSecurityScoped: scoped
            ))
        }

        self.textShards = items
        defaults.set(bookmarks, forKey: textBookmarksKey)
        statusNote = "已选择 \(items.count) 个文本分片（零拷贝直读）"
    }

    func importVisionProjector(url: URL) {
        guard url.pathExtension.lowercased() == "gguf" else {
            statusNote = "视觉投影器必须是 .gguf 文件（如 mmproj-*.gguf）"
            return
        }

        if let old = visionProjector, old.isSecurityScoped {
            old.url.stopAccessingSecurityScopedResource()
            activeScopedURLs.removeAll { $0 == old.url }
        }

        let scoped = url.startAccessingSecurityScopedResource()
        if scoped { activeScopedURLs.append(url) }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(data, forKey: visionBookmarkKey)
        }

        visionProjector = DiscoveredGGUF(
            id: url.path,
            url: url,
            name: url.lastPathComponent,
            sizeBytes: fileSize(of: url),
            isVisionProjector: true,
            isSecurityScoped: scoped
        )
        statusNote = "已关联视觉 mmproj: \(url.lastPathComponent)"
    }

    func removeTextShard(_ shard: DiscoveredGGUF) {
        if shard.isSecurityScoped {
            shard.url.stopAccessingSecurityScopedResource()
            activeScopedURLs.removeAll { $0 == shard.url }
        }
        textShards.removeAll { $0.id == shard.id }
        if textShards.isEmpty {
            defaults.removeObject(forKey: textBookmarksKey)
        } else {
            let bookmarks = textShards.compactMap { item -> Data? in
                guard item.isSecurityScoped else { return nil }
                return try? item.url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            if bookmarks.isEmpty {
                defaults.removeObject(forKey: textBookmarksKey)
            } else {
                defaults.set(bookmarks, forKey: textBookmarksKey)
            }
        }
        statusNote = "已移除分片: \(shard.name)"
    }

    func deleteDocumentFile(_ file: DiscoveredGGUF) {
        // Deselect if currently selected
        if textShards.contains(where: { $0.id == file.id }) {
            removeTextShard(file)
        }
        if visionProjector?.id == file.id {
            clearVisionProjector()
        }
        do {
            try FileManager.default.removeItem(at: file.url)
            documentsFiles.removeAll { $0.id == file.id }
            statusNote = "已从手机删除文件: \(file.name)"
        } catch {
            statusNote = "删除失败: \(error.localizedDescription)"
        }
    }

    func clearVisionProjector() {
        if let old = visionProjector, old.isSecurityScoped {
            old.url.stopAccessingSecurityScopedResource()
            activeScopedURLs.removeAll { $0 == old.url }
        }
        visionProjector = nil
        defaults.removeObject(forKey: visionBookmarkKey)
        statusNote = "已移除视觉 mmproj"
    }

    func clearAllSelection() {
        releaseScopedAccess()
        textShards = []
        visionProjector = nil
        clearSavedBookmarks()
        statusNote = "已清空当前模型选择"
    }

    private func restoreSavedBookmarks() {
        if let datas = defaults.array(forKey: textBookmarksKey) as? [Data] {
            var restored: [DiscoveredGGUF] = []
            for data in datas {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    if scoped { activeScopedURLs.append(url) }
                    if FileManager.default.fileExists(atPath: url.path) {
                        restored.append(DiscoveredGGUF(
                            id: url.path,
                            url: url,
                            name: url.lastPathComponent,
                            sizeBytes: fileSize(of: url),
                            isVisionProjector: false,
                            isSecurityScoped: scoped
                        ))
                    } else if scoped {
                        url.stopAccessingSecurityScopedResource()
                        activeScopedURLs.removeAll { $0 == url }
                    }
                }
            }
            if !restored.isEmpty {
                restored.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                textShards = restored
            }
        }

        if let data = defaults.data(forKey: visionBookmarkKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                let scoped = url.startAccessingSecurityScopedResource()
                if scoped { activeScopedURLs.append(url) }
                if FileManager.default.fileExists(atPath: url.path) {
                    visionProjector = DiscoveredGGUF(
                        id: url.path,
                        url: url,
                        name: url.lastPathComponent,
                        sizeBytes: fileSize(of: url),
                        isVisionProjector: true,
                        isSecurityScoped: scoped
                    )
                } else if scoped {
                    url.stopAccessingSecurityScopedResource()
                    activeScopedURLs.removeAll { $0 == url }
                }
            }
        }
    }

    private func releaseScopedAccess(keeping keepURL: URL? = nil) {
        var remaining: [URL] = []
        for url in activeScopedURLs {
            if let keepURL, url == keepURL {
                remaining.append(url)
            } else {
                url.stopAccessingSecurityScopedResource()
            }
        }
        activeScopedURLs = remaining
    }

    private func clearSavedBookmarks() {
        defaults.removeObject(forKey: textBookmarksKey)
        defaults.removeObject(forKey: visionBookmarkKey)
    }

    private func fileSize(of url: URL) -> Int64 {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(vals?.fileSize ?? 0)
    }

    private static func looksLikeVisionProjector(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("mmproj") || lower.contains("vision") || lower.contains("projector")
    }
}
