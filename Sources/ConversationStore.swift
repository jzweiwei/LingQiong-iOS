import Foundation
import Photos
import UIKit

struct ChatBubble: Identifiable, Codable {
    enum Role: String, Codable {
        case user
        case assistant
        case systemNote
    }

    let id: UUID
    let role: Role
    var text: String
    /// Relative filename inside AetherMedia directory (persists across app launches)
    var mediaFilename: String?
    var statsLine: String?
    /// Optional multi-version swipes for Regenerate (backward-compatible)
    var swipes: [String]?
    var activeSwipeIndex: Int?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        mediaFilename: String? = nil,
        statsLine: String? = nil,
        swipes: [String]? = nil,
        activeSwipeIndex: Int? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.mediaFilename = mediaFilename
        self.statsLine = statsLine
        self.swipes = swipes
        self.activeSwipeIndex = activeSwipeIndex
    }

    var swipeCount: Int {
        max(swipes?.count ?? 1, 1)
    }

    var currentSwipeNumber: Int {
        let count = swipeCount
        let idx = activeSwipeIndex ?? (count - 1)
        return min(max(idx, 0), count - 1) + 1
    }

    var mediaURL: URL? {
        guard let mediaFilename, !mediaFilename.isEmpty else { return nil }
        return ConversationStore.mediaDirectory.appendingPathComponent(mediaFilename)
    }
}

struct ConversationRecord: Identifiable, Codable {
    let id: UUID
    var title: String
    var updatedAt: Date
    var messages: [ChatBubble]
    /// Optional binding to a Roleplay Character Card (nil = standard clean AI assistant chat)
    var roleplayCardID: UUID?
    /// Optional per-conversation lightweight status bar override
    var statusBarEnabled: Bool?
    /// Optional per-conversation novel reading layout toggle (zero-token client typography)
    var novelLayout: Bool?

    init(
        id: UUID = UUID(),
        title: String = "新对话",
        updatedAt: Date = Date(),
        messages: [ChatBubble] = [],
        roleplayCardID: UUID? = nil,
        statusBarEnabled: Bool? = nil,
        novelLayout: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.messages = messages
        self.roleplayCardID = roleplayCardID
        self.statusBarEnabled = statusBarEnabled
        self.novelLayout = novelLayout
    }
}

enum ConversationStore {
    static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("AetherData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var mediaDirectory: URL {
        let dir = appSupportDirectory.appendingPathComponent("Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var storeURL: URL {
        appSupportDirectory.appendingPathComponent("conversations.json")
    }

    static func loadAll() -> [ConversationRecord] {
        guard let data = try? Data(contentsOf: storeURL),
              let records = try? JSONDecoder().decode([ConversationRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func saveAll(_ records: [ConversationRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    static func saveImageData(_ data: Data, ext: String = "jpg") throws -> String {
        let filename = "img_\(UUID().uuidString).\(ext)"
        let url = mediaDirectory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return filename
    }

    static func saveImageToPhotos(_ url: URL) async -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "请在系统「设置」中允许灵穹保存图片到相册"
        }
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
            return "读取图片失败"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            return "已保存到系统相册"
        } catch {
            return "保存失败: \(error.localizedDescription)"
        }
    }
}
