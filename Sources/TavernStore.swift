import Foundation
import UIKit

// MARK: - Data Models (Optional Roleplay / Tavern Feature Module)

struct RoleplayCharacterCard: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var tagline: String
    var description: String
    var personality: String
    var scenario: String
    var firstMessage: String
    var authorNote: String
    var avatarFilename: String?
    var backgroundFilename: String?
    var preferredOnlineVoice: String
    var preferredKokoroSpeakerID: Int?
    var preferredZipVoiceProfileID: String?
    var statusBarEnabled: Bool
    var statusFields: [String]
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        tagline: String = "",
        description: String = "",
        personality: String = "",
        scenario: String = "",
        firstMessage: String = "",
        authorNote: String = "",
        avatarFilename: String? = nil,
        backgroundFilename: String? = nil,
        preferredOnlineVoice: String = "",
        preferredKokoroSpeakerID: Int? = nil,
        preferredZipVoiceProfileID: String? = nil,
        statusBarEnabled: Bool = false,
        statusFields: [String] = ["时间", "地点", "心情", "好感"],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.description = description
        self.personality = personality
        self.scenario = scenario
        self.firstMessage = firstMessage
        self.authorNote = authorNote
        self.avatarFilename = avatarFilename
        self.backgroundFilename = backgroundFilename
        self.preferredOnlineVoice = preferredOnlineVoice
        self.preferredKokoroSpeakerID = preferredKokoroSpeakerID
        self.preferredZipVoiceProfileID = preferredZipVoiceProfileID
        self.statusBarEnabled = statusBarEnabled
        self.statusFields = statusFields
        self.createdAt = createdAt
    }

    var avatarURL: URL? {
        guard let avatarFilename, !avatarFilename.isEmpty else { return nil }
        return ConversationStore.mediaDirectory.appendingPathComponent(avatarFilename)
    }

    var backgroundURL: URL? {
        guard let backgroundFilename, !backgroundFilename.isEmpty else { return nil }
        return ConversationStore.mediaDirectory.appendingPathComponent(backgroundFilename)
    }
}

struct CustomPromptPreset: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var systemPrompt: String
    var postHistoryNote: String
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        title: String,
        systemPrompt: String,
        postHistoryNote: String = "",
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemPrompt = systemPrompt
        self.postHistoryNote = postHistoryNote
        self.isBuiltIn = isBuiltIn
    }
}

struct LorebookEntry: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var keywords: [String]
    var content: String
    var enabled: Bool
    /// nil means global across all roleplay chats; non-nil binds to a specific character card.
    var characterID: UUID?

    init(
        id: UUID = UUID(),
        title: String,
        keywords: [String],
        content: String,
        enabled: Bool = true,
        characterID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.content = content
        self.enabled = enabled
        self.characterID = characterID
    }
}

struct UserPersona: Codable, Hashable, Sendable {
    var name: String
    var description: String

    static let defaultPersona = UserPersona(name: "旅人", description: "")
}

// MARK: - Lightweight Status Bar Parser & History Stripper

struct StatusFieldItem: Identifiable, Hashable, Sendable {
    let id: String
    let key: String
    let value: String
    /// Optional 0.0...1.0 bar fill if value looks like "68", "68/100", or "68%".
    let progress: Double?
}

enum TavernStatusParser {
    /// Extracts `[STATUS] k=v | k2=v2 [/STATUS]` (or `[状态|k=v|...]`) from assistant output.
    static func parse(from raw: String) -> (cleanText: String, items: [StatusFieldItem], isIncomplete: Bool) {
        // 1. Standard [STATUS]...[/STATUS]
        if let start = raw.range(of: "[STATUS]", options: .caseInsensitive) {
            let before = String(raw[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let afterStart = raw[start.upperBound...]
            if let end = afterStart.range(of: "[/STATUS]", options: .caseInsensitive) {
                let block = String(afterStart[..<end.lowerBound])
                let after = String(afterStart[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                let combined = [before, after].filter { !$0.isEmpty }.joined(separator: "\n\n")
                return (combined, parsePairs(block), false)
            } else {
                // Streaming unclosed block: hide raw tag from prose and preview partial items
                let block = String(afterStart)
                return (before, parsePairs(block), true)
            }
        }

        // 2. Fallback compact single-line [状态|...]
        if let range = raw.range(of: #"\[状态\|[^\]]+\]"#, options: .regularExpression) {
            let matched = String(raw[range])
            let inner = matched
                .dropFirst(4) // drop "[状态|"
                .dropLast(1)  // drop "]"
            var cleaned = raw
            cleaned.removeSubrange(range)
            return (cleaned.trimmingCharacters(in: .whitespacesAndNewlines), parsePairs(String(inner)), false)
        }

        return (raw, [], false)
    }

    /// Strips status blocks from older assistant turns before sending context to LLM so tokens never accumulate.
    static func stripStatusBlocks(from text: String) -> String {
        var out = text
        while let start = out.range(of: "[STATUS]", options: .caseInsensitive) {
            if let end = out.range(of: "[/STATUS]", options: .caseInsensitive, range: start.upperBound..<out.endIndex) {
                out.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                out.removeSubrange(start.lowerBound..<out.endIndex)
                break
            }
        }
        out = out.replacingOccurrences(of: #"\[状态\|[^\]]+\]"#, with: "", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parsePairs(_ block: String) -> [StatusFieldItem] {
        let normalized = block
            .replacingOccurrences(of: "\n", with: "|")
            .replacingOccurrences(of: "｜", with: "|")
            .replacingOccurrences(of: "：", with: ":")
        let segments = normalized
            .components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var items: [StatusFieldItem] = []
        for (idx, seg) in segments.enumerated() {
            let key: String
            let value: String
            if let eq = seg.firstIndex(of: "=") {
                key = String(seg[..<eq]).trimmingCharacters(in: .whitespaces)
                value = String(seg[seg.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            } else if let colon = seg.firstIndex(of: ":") {
                key = String(seg[..<colon]).trimmingCharacters(in: .whitespaces)
                value = String(seg[seg.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            } else {
                continue
            }
            guard !key.isEmpty, !value.isEmpty else { continue }
            items.append(StatusFieldItem(
                id: "\(idx)_\(key)",
                key: key,
                value: value,
                progress: detectProgress(key: key, value: value)
            ))
        }
        return items
    }

    private static func detectProgress(key: String, value: String) -> Double? {
        let v = value.trimmingCharacters(in: .whitespaces)
        // Pattern: "68/100"
        if let slash = v.firstIndex(of: "/") {
            let lhs = String(v[..<slash]).filter { $0.isNumber || $0 == "." }
            let rhs = String(v[v.index(after: slash)...]).filter { $0.isNumber || $0 == "." }
            if let a = Double(lhs), let b = Double(rhs), b > 0 {
                return min(max(a / b, 0), 1)
            }
        }
        // Pattern: "68%"
        if v.hasSuffix("%") {
            let numStr = String(v.dropLast()).filter { $0.isNumber || $0 == "." }
            if let a = Double(numStr) {
                return min(max(a / 100.0, 0), 1)
            }
        }
        // Pure number for affinity / HP / energy keys
        let barKeys = ["好感", "亲密", "信任", "生命", "体力", "理智", "hp", "mp", "san", "affection", "trust", "energy"]
        if barKeys.contains(where: { key.lowercased().contains($0) }) {
            let numStr = v.filter { $0.isNumber || $0 == "." }
            if let a = Double(numStr), a >= 0, a <= 100 {
                return a / 100.0
            }
        }
        return nil
    }
}

// MARK: - SillyTavern V1 / V2 / V3 PNG & JSON Character Card Importer

enum TavernImportError: LocalizedError {
    case unreadableFile
    case unsupportedFormat
    case missingCardMetadata

    var errorDescription: String? {
        switch self {
        case .unreadableFile: return "无法读取所选文件"
        case .unsupportedFormat: return "仅支持 SillyTavern 角色卡 PNG 或 JSON 文件"
        case .missingCardMetadata: return "该 PNG 图片未嵌入 SillyTavern 角色卡元数据（chara / ccv3）"
        }
    }
}

struct TavernImportedBundle {
    let card: RoleplayCharacterCard
    let lorebookEntries: [LorebookEntry]
}

enum SillyTavernCardImporter {
    static func importFile(from url: URL) throws -> TavernImportedBundle {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw TavernImportError.unreadableFile
        }

        // Check PNG magic header: 89 50 4E 47 0D 0A 1A 0A
        let pngSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        if data.count >= 8 && Array(data.prefix(8)) == pngSig {
            let jsonData = try extractCharaJSONFromPNG(data)
            let avatarFile = try? ConversationStore.saveImageData(data, ext: "png")
            return try decodeCardJSON(jsonData, avatarFilename: avatarFile)
        }

        // Try direct JSON
        if let bundle = try? decodeCardJSON(data, avatarFilename: nil) {
            return bundle
        }

        throw TavernImportError.unsupportedFormat
    }

    private static func extractCharaJSONFromPNG(_ data: Data) throws -> Data {
        var offset = 8
        var charaB64: String?
        var ccv3B64: String?

        while offset + 12 <= data.count {
            let length = Int(readUInt32BE(data, at: offset))
            let typeStart = offset + 4
            let typeEnd = offset + 8
            guard let chunkType = String(data: data[typeStart..<typeEnd], encoding: .ascii) else { break }

            let payloadStart = offset + 8
            let payloadEnd = payloadStart + length
            guard payloadEnd <= data.count else { break }

            if chunkType == "tEXt" {
                let chunk = data[payloadStart..<payloadEnd]
                if let nulIdx = chunk.firstIndex(of: 0) {
                    let keyword = String(data: chunk[payloadStart..<nulIdx], encoding: .isoLatin1)?.lowercased() ?? ""
                    let valueStart = chunk.index(after: nulIdx)
                    let value = String(data: chunk[valueStart..<payloadEnd], encoding: .isoLatin1) ?? ""
                    if keyword == "ccv3" {
                        ccv3B64 = value
                    } else if keyword == "chara" {
                        charaB64 = value
                    }
                }
            } else if chunkType == "IEND" {
                break
            }

            offset = payloadEnd + 4 // skip 4-byte CRC
        }

        guard let encoded = ccv3B64 ?? charaB64,
              let decoded = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              !decoded.isEmpty else {
            throw TavernImportError.missingCardMetadata
        }
        return decoded
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        return b0 | b1 | b2 | b3
    }

    private static func decodeCardJSON(_ data: Data, avatarFilename: String?) throws -> TavernImportedBundle {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TavernImportError.unsupportedFormat
        }

        // V2/V3 nests fields inside "data"; V1 puts them at top-level
        let payload = (root["data"] as? [String: Any]) ?? root

        let name = (payload["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { throw TavernImportError.missingCardMetadata }

        let description = (payload["description"] as? String) ?? ""
        let personality = (payload["personality"] as? String) ?? ""
        let scenario = (payload["scenario"] as? String) ?? ""
        let firstMes = (payload["first_mes"] as? String) ?? (payload["firstMessage"] as? String) ?? ""
        let postHistory = (payload["post_history_instructions"] as? String) ?? ""
        let sysPrompt = (payload["system_prompt"] as? String) ?? ""
        let creatorNotes = (payload["creator_notes"] as? String) ?? ""

        let authorNote = [sysPrompt, postHistory]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let tagline = creatorNotes
            .components(separatedBy: .newlines)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "从 SillyTavern 角色卡导入"

        let cardID = UUID()
        let card = RoleplayCharacterCard(
            id: cardID,
            name: name,
            tagline: String(tagline.prefix(40)),
            description: description,
            personality: personality,
            scenario: scenario,
            firstMessage: firstMes,
            authorNote: authorNote,
            avatarFilename: avatarFilename
        )

        // Optional embedded character_book (V2/V3 lorebook)
        var loreEntries: [LorebookEntry] = []
        if let book = payload["character_book"] as? [String: Any],
           let entries = book["entries"] as? [[String: Any]] {
            for (idx, item) in entries.enumerated() {
                let enabled = (item["enabled"] as? Bool) ?? true
                let content = (item["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let keys = (item["keys"] as? [String]) ?? []
                guard !content.isEmpty, !keys.isEmpty else { continue }
                let title = (item["name"] as? String)
                    ?? (item["comment"] as? String)
                    ?? "\(name) 世界书 #\(idx + 1)"
                loreEntries.append(LorebookEntry(
                    title: title,
                    keywords: keys,
                    content: content,
                    enabled: enabled,
                    characterID: cardID
                ))
            }
        }

        return TavernImportedBundle(card: card, lorebookEntries: loreEntries)
    }
}

// MARK: - Prompt Assembler (Macros + Lorebook Trigger + Optional Lightweight Status Bar)

enum TavernPromptAssembler {
    static func expandMacros(_ text: String, charName: String, userName: String) -> String {
        guard !text.isEmpty else { return text }
        let user = userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "你" : userName
        return text
            .replacingOccurrences(of: "{{char}}", with: charName, options: .caseInsensitive)
            .replacingOccurrences(of: "{{user}}", with: user, options: .caseInsensitive)
    }

    static func buildSystemPrompt(
        baseSystemPrompt: String,
        character: RoleplayCharacterCard?,
        persona: UserPersona,
        lorebook: [LorebookEntry],
        recentMessages: [ChatBubble],
        statusBarEnabled: Bool
    ) -> String {
        guard let card = character else {
            return baseSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let userName = persona.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "旅人" : persona.name
        func macro(_ s: String) -> String {
            expandMacros(s, charName: card.name, userName: userName)
        }

        var parts: [String] = []
        let base = baseSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty {
            parts.append(macro(base))
        }

        var cardLines: [String] = ["你正在扮演角色「\(card.name)」。请保持自然流畅的中文叙事与角色一致的口吻，不要跳出角色。"]
        if !card.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cardLines.append("【角色设定】\n\(macro(card.description))")
        }
        if !card.personality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cardLines.append("【性格特征】\n\(macro(card.personality))")
        }
        if !card.scenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cardLines.append("【当前场景】\n\(macro(card.scenario))")
        }
        parts.append(cardLines.joined(separator: "\n\n"))

        let userDesc = persona.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !userDesc.isEmpty {
            parts.append("【对话对象（\(userName)）】\n\(macro(userDesc))")
        } else {
            parts.append("【对话对象称呼】\(userName)")
        }

        // Keyword-triggered Lorebook (scans last 3 non-empty messages; 0 tokens when untriggered)
        let recentCorpus = recentMessages
            .filter { $0.role == .user || $0.role == .assistant }
            .suffix(3)
            .map(\.text)
            .joined(separator: "\n")
            .lowercased()

        if !recentCorpus.isEmpty {
            let triggered = lorebook.filter { entry in
                guard entry.enabled else { return false }
                if let boundID = entry.characterID, boundID != card.id { return false }
                return entry.keywords.contains { kw in
                    let trimmed = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !trimmed.isEmpty && recentCorpus.contains(trimmed)
                }
            }
            if !triggered.isEmpty {
                let loreText = triggered.prefix(4).map { entry in
                    "- \(entry.title)：\(macro(entry.content))"
                }.joined(separator: "\n")
                parts.append("【触发的世界设定】\n\(loreText)")
            }
        }

        let note = card.authorNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            parts.append("【补充指令】\n\(macro(note))")
        }

        // Optional lightweight native status bar (~40 tokens, history-stripped automatically)
        if statusBarEnabled {
            let fields = card.statusFields.isEmpty ? ["时间", "地点", "心情", "好感"] : card.statusFields
            let template = fields.map { "\($0)=..." }.joined(separator: " | ")
            parts.append("""
            【轻量状态栏格式】
            在每次正文回复的最末尾，另起一行附上极简状态标签（不要写 HTML/CSS）：
            [STATUS] \(template) [/STATUS]
            """)
        }

        return parts.joined(separator: "\n\n")
    }
}

// MARK: - Persistent Store

private struct TavernPersistBlob: Codable {
    var characters: [RoleplayCharacterCard]
    var presets: [CustomPromptPreset]
    var lorebook: [LorebookEntry]
    var userPersona: UserPersona
}

@MainActor
final class TavernStore: ObservableObject {
    @Published var characters: [RoleplayCharacterCard] = []
    @Published var presets: [CustomPromptPreset] = []
    @Published var lorebook: [LorebookEntry] = []
    @Published var userPersona: UserPersona = .defaultPersona

    private static var storeURL: URL {
        ConversationStore.appSupportDirectory.appendingPathComponent("tavern_data.json")
    }

    init() {
        load()
    }

    func character(for id: UUID?) -> RoleplayCharacterCard? {
        guard let id else { return nil }
        return characters.first { $0.id == id }
    }

    // MARK: Character CRUD

    func upsertCharacter(_ card: RoleplayCharacterCard) {
        if let idx = characters.firstIndex(where: { $0.id == card.id }) {
            characters[idx] = card
        } else {
            characters.insert(card, at: 0)
        }
        save()
    }

    func deleteCharacter(_ card: RoleplayCharacterCard) {
        characters.removeAll { $0.id == card.id }
        lorebook.removeAll { $0.characterID == card.id }
        save()
    }

    func importSillyTavernCard(from url: URL) throws -> RoleplayCharacterCard {
        let bundle = try SillyTavernCardImporter.importFile(from: url)
        characters.insert(bundle.card, at: 0)
        if !bundle.lorebookEntries.isEmpty {
            lorebook.insert(contentsOf: bundle.lorebookEntries, at: 0)
        }
        save()
        return bundle.card
    }

    // MARK: Preset CRUD

    func upsertPreset(_ preset: CustomPromptPreset) {
        if let idx = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[idx] = preset
        } else {
            presets.append(preset)
        }
        save()
    }

    func deletePreset(_ preset: CustomPromptPreset) {
        presets.removeAll { $0.id == preset.id }
        save()
    }

    // MARK: Lorebook CRUD

    func upsertLorebookEntry(_ entry: LorebookEntry) {
        if let idx = lorebook.firstIndex(where: { $0.id == entry.id }) {
            lorebook[idx] = entry
        } else {
            lorebook.insert(entry, at: 0)
        }
        save()
    }

    func deleteLorebookEntry(_ entry: LorebookEntry) {
        lorebook.removeAll { $0.id == entry.id }
        save()
    }

    func updatePersona(_ persona: UserPersona) {
        self.userPersona = persona
        save()
    }

    // MARK: Persistence

    private func load() {
        if let data = try? Data(contentsOf: Self.storeURL),
           let blob = try? JSONDecoder().decode(TavernPersistBlob.self, from: data) {
            self.characters = blob.characters
            self.presets = blob.presets
            self.lorebook = blob.lorebook
            self.userPersona = blob.userPersona
            return
        }

        // First launch defaults: keep light & tasteful
        self.presets = Self.defaultPresets
        self.characters = Self.starterCharacters
        self.lorebook = []
        self.userPersona = .defaultPersona
        save()
    }

    func save() {
        let blob = TavernPersistBlob(
            characters: characters,
            presets: presets,
            lorebook: lorebook,
            userPersona: userPersona
        )
        guard let data = try? JSONEncoder().encode(blob) else { return }
        try? data.write(to: Self.storeURL, options: .atomic)
    }

    private static var defaultPresets: [CustomPromptPreset] {
        [
            CustomPromptPreset(
                title: "自由无限制",
                systemPrompt: "",
                isBuiltIn: true
            ),
            CustomPromptPreset(
                title: "自然语音伴侣",
                systemPrompt: "你正在与用户进行轻松自然的日常对话。回答简洁口语化、有温度，避免大段列表和生硬 Markdown 符号。",
                isBuiltIn: true
            ),
            CustomPromptPreset(
                title: "沉浸式小说扮演",
                systemPrompt: "使用细腻有画面感的中文叙事，动作与神态描写用 *星号* 包裹，人物对话用「中文引号」包裹，节奏自然、不抢用户台词。",
                isBuiltIn: true
            ),
            CustomPromptPreset(
                title: "编程与技术顾问",
                systemPrompt: "你是一位资深系统架构师，给出清晰、可直接运行的高质量代码与简洁解释。",
                isBuiltIn: true
            ),
        ]
    }

    private static var starterCharacters: [RoleplayCharacterCard] {
        [
            RoleplayCharacterCard(
                name: "林清浅",
                tagline: "深夜书屋掌柜 · 温暖慢节奏聊天",
                description: "{{char}}在老城巷尾经营一家只在雨夜和深夜亮灯的旧书屋，爱泡桂花乌龙，博闻强记又带点慵懒幽默，擅长倾听旅途故事。",
                personality: "温柔从容、观察敏锐、偶尔带点俏皮吐槽",
                scenario: "航班延误后的深夜，{{user}}推开挂着铜铃的木门走进书屋避雨，柜台后的暖黄台灯正好亮着。",
                firstMessage: "*铜铃轻响，柜台后的少女从书页间抬起眼，顺手把刚温好的茶杯往前推了半寸。*\n\n「外头风不小吧？先坐下歇口气，今天想聊点轻松的，还是听我给你讲段书里的怪事？」",
                authorNote: "动作与环境描写放在 *星号* 中，对话放在「」中，篇幅适中，自然留白给用户接话。",
                statusBarEnabled: false,
                statusFields: ["时间", "地点", "心情", "好感"]
            ),
            RoleplayCharacterCard(
                name: "零号 · 旅途搭档",
                tagline: "机智毒舌的飞行伴侣 · 随聊解闷",
                description: "{{char}}是一位见多识广、幽默毒舌但关键时刻极其靠谱的随行AI旅伴，陪{{user}}在万米高空的离线航班上打发时间、聊八卦、玩文字冒险或科普冷知识。",
                personality: "风趣机智、接梗快、轻松不油腻",
                scenario: "万米高空飞行模式，机舱灯光调暗，只有窗外云海和手里的离线终端亮着。",
                firstMessage: "「飞行模式已就位，地面信号彻底清零——现在这片云层归我们俩管。说吧，这趟航程想闲聊解闷、开一局脑洞文字冒险，还是随便抛个冷门话题？」",
                authorNote: "口语化自然聊天，轻松有梗，不要长篇大论说教。",
                statusBarEnabled: false,
                statusFields: ["航程", "氛围", "心情"]
            ),
        ]
    }
}
