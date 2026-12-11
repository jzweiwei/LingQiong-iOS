import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Optional Roleplay / Tavern Workshop Sheet

struct TavernWorkshopView: View {
    @ObservedObject var tavernStore: TavernStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var voiceManager: VoiceManager
    @Environment(\.dismiss) private var dismiss

    enum WorkshopTab: String, CaseIterable, Identifiable {
        case characters = "角色卡"
        case presets = "提示词预设"
        case lorebook = "世界书"

        var id: String { rawValue }
    }

    @State private var selectedTab: WorkshopTab = .characters
    @State private var showingImporter = false
    @State private var importAlertMessage: String?

    @State private var editingCharacter: RoleplayCharacterCard?
    @State private var isCreatingCharacter = false

    @State private var editingPreset: CustomPromptPreset?
    @State private var isCreatingPreset = false

    @State private var editingLoreEntry: LorebookEntry?
    @State private var isCreatingLoreEntry = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("模块", selection: $selectedTab) {
                    ForEach(WorkshopTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                switch selectedTab {
                case .characters:
                    charactersSection
                case .presets:
                    presetsAndPersonaSection
                case .lorebook:
                    lorebookSection
                }
            }
            .navigationTitle("角色与酒馆模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    switch selectedTab {
                    case .characters:
                        Menu {
                            Button {
                                isCreatingCharacter = true
                            } label: {
                                Label("新建角色卡", systemImage: "person.badge.plus")
                            }
                            Button {
                                showingImporter = true
                            } label: {
                                Label("导入 SillyTavern PNG / JSON 卡", systemImage: "square.and.arrow.down")
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(AetherTheme.hotPink)
                        }
                    case .presets:
                        Button {
                            isCreatingPreset = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(AetherTheme.hotPink)
                        }
                    case .lorebook:
                        Button {
                            isCreatingLoreEntry = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(AetherTheme.hotPink)
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.png, .json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        let card = try tavernStore.importSillyTavernCard(from: url)
                        importAlertMessage = "已成功导入角色卡「\(card.name)」！"
                    } catch {
                        importAlertMessage = "导入失败：\(error.localizedDescription)"
                    }
                case .failure(let error):
                    importAlertMessage = "选择文件失败：\(error.localizedDescription)"
                }
            }
            .alert("角色卡导入", isPresented: Binding(
                get: { importAlertMessage != nil },
                set: { if !$0 { importAlertMessage = nil } }
            )) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(importAlertMessage ?? "")
            }
            .sheet(isPresented: $isCreatingCharacter) {
                CharacterEditorSheet(card: nil, savedOnlineVoices: settings.savedTTSVoices) { saved in
                    tavernStore.upsertCharacter(saved)
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(item: $editingCharacter) { card in
                CharacterEditorSheet(card: card, savedOnlineVoices: settings.savedTTSVoices) { saved in
                    tavernStore.upsertCharacter(saved)
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $isCreatingPreset) {
                PresetEditorSheet(preset: nil) { saved in
                    tavernStore.upsertPreset(saved)
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(item: $editingPreset) { preset in
                PresetEditorSheet(preset: preset) { saved in
                    tavernStore.upsertPreset(saved)
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $isCreatingLoreEntry) {
                LorebookEditorSheet(entry: nil, characters: tavernStore.characters) { saved in
                    tavernStore.upsertLorebookEntry(saved)
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
            .sheet(item: $editingLoreEntry) { entry in
                LorebookEditorSheet(entry: entry, characters: tavernStore.characters) { saved in
                    tavernStore.upsertLorebookEntry(saved)
                }
                .preferredColorScheme(settings.appearanceMode.colorScheme)
            }
        }
    }

    // MARK: Characters Tab

    private var charactersSection: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("导入酒馆 PNG/JSON 卡", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.electricViolet)

                    Button {
                        isCreatingCharacter = true
                    } label: {
                        Label("新建角色卡", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(AetherTheme.hotPink)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } footer: {
                Text("仅当你点击「开始扮演」时才在当前对话启用酒馆模式；普通新建对话仍保持干净的 AI 助手体验。")
            }

            if chatVM.activeRoleplayCardID != nil {
                Section {
                    Button(role: .destructive) {
                        chatVM.exitRoleplayMode(voiceManager: voiceManager)
                        dismiss()
                    } label: {
                        Label("退出当前扮演，回到标准 AI 对话", systemImage: "arrow.uturn.backward.circle")
                    }
                }
            }

            Section("角色卡列表 (\(tavernStore.characters.count))") {
                if tavernStore.characters.isEmpty {
                    Text("还没有角色卡，点击上方新建或导入 SillyTavern PNG/JSON 角色卡。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tavernStore.characters) { card in
                        HStack(spacing: 12) {
                            characterAvatarThumb(card)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(card.name)
                                        .font(.subheadline.weight(.bold))
                                    if card.statusBarEnabled {
                                        Text("状态栏")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(AetherTheme.hotPink)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(AetherTheme.hotPink.opacity(0.15), in: Capsule())
                                    }
                                    if !card.preferredOnlineVoice.isEmpty || card.preferredKokoroSpeakerID != nil {
                                        Image(systemName: "waveform")
                                            .font(.caption2)
                                            .foregroundStyle(AetherTheme.cyanGlow)
                                    }
                                }
                                if !card.tagline.isEmpty {
                                    Text(card.tagline)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else if !card.description.isEmpty {
                                    Text(card.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer()

                            Button("开聊") {
                                chatVM.startRoleplayConversation(
                                    card: card,
                                    tavernStore: tavernStore,
                                    voiceManager: voiceManager
                                )
                                dismiss()
                            }
                            .font(.caption.weight(.bold))
                            .buttonStyle(.borderedProminent)
                            .tint(AetherTheme.hotPink)
                        }
                        .padding(.vertical, 3)
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                tavernStore.deleteCharacter(card)
                            }
                            Button("编辑") {
                                editingCharacter = card
                            }
                            .tint(.blue)
                        }
                        .contextMenu {
                            Button {
                                chatVM.startRoleplayConversation(
                                    card: card,
                                    tavernStore: tavernStore,
                                    voiceManager: voiceManager
                                )
                                dismiss()
                            } label: {
                                Label("开始扮演", systemImage: "bubble.left.and.sparkles")
                            }
                            Button {
                                editingCharacter = card
                            } label: {
                                Label("编辑角色卡", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                tavernStore.deleteCharacter(card)
                            } label: {
                                Label("删除角色卡", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func characterAvatarThumb(_ card: RoleplayCharacterCard) -> some View {
        if let url = card.avatarURL, let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AetherTheme.accentGradient.opacity(0.22))
                Text(String(card.name.prefix(1)))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AetherTheme.hotPink)
            }
            .frame(width: 46, height: 46)
        }
    }

    // MARK: Presets & User Persona Tab

    private var presetsAndPersonaSection: some View {
        List {
            Section {
                TextField("我的称呼（替换 {{user}}）", text: Binding(
                    get: { tavernStore.userPersona.name },
                    set: {
                        var p = tavernStore.userPersona
                        p.name = $0
                        tavernStore.updatePersona(p)
                    }
                ))
                TextField("我的简要设定（可选，仅角色扮演时生效）", text: Binding(
                    get: { tavernStore.userPersona.description },
                    set: {
                        var p = tavernStore.userPersona
                        p.description = $0
                        tavernStore.updatePersona(p)
                    }
                ), axis: .vertical)
                .lineLimit(2...4)
            } header: {
                Text("我的人设 (User Persona)")
            }

            Section {
                ForEach(tavernStore.presets) { preset in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(preset.title)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("应用到系统提示词") {
                                settings.systemPrompt = preset.systemPrompt
                                chatVM.showToast("已应用预设：\(preset.title)")
                                dismiss()
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(AetherTheme.lavender)
                        }
                        if !preset.systemPrompt.isEmpty {
                            Text(preset.systemPrompt)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text("（空系统提示词 · 完全自由输出）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            tavernStore.deletePreset(preset)
                        }
                        Button("编辑") {
                            editingPreset = preset
                        }
                        .tint(.blue)
                    }
                }
            } header: {
                Text("自定义提示词 / 文风预设库（全局与扮演均可用）")
            }
        }
    }

    // MARK: Lorebook Tab

    private var lorebookSection: some View {
        List {
            Section {
                if tavernStore.lorebook.isEmpty {
                    Text("暂无世界书词条。点击右上角 + 添加，或导入自带 character_book 的 SillyTavern 角色卡自动载入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tavernStore.lorebook) { entry in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(entry.title)
                                        .font(.subheadline.weight(.semibold))
                                    if let charID = entry.characterID,
                                       let char = tavernStore.character(for: charID) {
                                        Text(char.name)
                                            .font(.caption2)
                                            .foregroundStyle(AetherTheme.lavender)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(AetherTheme.surfaceRaised, in: Capsule())
                                    } else {
                                        Text("全局")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text("关键词：\(entry.keywords.joined(separator: "、"))")
                                    .font(.caption2)
                                    .foregroundStyle(AetherTheme.hotPink)
                                Text(entry.content)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { entry.enabled },
                                set: { newVal in
                                    var updated = entry
                                    updated.enabled = newVal
                                    tavernStore.upsertLorebookEntry(updated)
                                }
                            ))
                            .labelsHidden()
                        }
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                tavernStore.deleteLorebookEntry(entry)
                            }
                            Button("编辑") {
                                editingLoreEntry = entry
                            }
                            .tint(.blue)
                        }
                    }
                }
            } header: {
                Text("轻量关键词世界书 (Lorebook)")
            } footer: {
                Text("仅当最近 3 轮对话命中关键词时才动态注入系统提示词，平时 0 Token 占用。")
            }
        }
    }
}

// MARK: - Character Card Editor

private struct CharacterEditorSheet: View {
    let existingCard: RoleplayCharacterCard?
    let savedOnlineVoices: [String]
    var onSave: (RoleplayCharacterCard) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var tagline: String
    @State private var description: String
    @State private var personality: String
    @State private var scenario: String
    @State private var firstMessage: String
    @State private var authorNote: String
    @State private var avatarFilename: String?
    @State private var backgroundFilename: String?
    @State private var preferredOnlineVoice: String
    @State private var useCustomKokoroSpeaker: Bool
    @State private var preferredKokoroSpeakerID: Int
    @State private var statusBarEnabled: Bool
    @State private var statusFieldsText: String

    @State private var avatarPickerItem: PhotosPickerItem?
    @State private var bgPickerItem: PhotosPickerItem?

    init(card: RoleplayCharacterCard?, savedOnlineVoices: [String], onSave: @escaping (RoleplayCharacterCard) -> Void) {
        self.existingCard = card
        self.savedOnlineVoices = savedOnlineVoices
        self.onSave = onSave
        _name = State(initialValue: card?.name ?? "")
        _tagline = State(initialValue: card?.tagline ?? "")
        _description = State(initialValue: card?.description ?? "")
        _personality = State(initialValue: card?.personality ?? "")
        _scenario = State(initialValue: card?.scenario ?? "")
        _firstMessage = State(initialValue: card?.firstMessage ?? "")
        _authorNote = State(initialValue: card?.authorNote ?? "")
        _avatarFilename = State(initialValue: card?.avatarFilename)
        _backgroundFilename = State(initialValue: card?.backgroundFilename)
        _preferredOnlineVoice = State(initialValue: card?.preferredOnlineVoice ?? "")
        _useCustomKokoroSpeaker = State(initialValue: card?.preferredKokoroSpeakerID != nil)
        _preferredKokoroSpeakerID = State(initialValue: card?.preferredKokoroSpeakerID ?? 3)
        _statusBarEnabled = State(initialValue: card?.statusBarEnabled ?? false)
        _statusFieldsText = State(initialValue: (card?.statusFields ?? ["时间", "地点", "心情", "好感"]).joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基础信息与视觉（0 Token 美化）") {
                    TextField("角色名称 *", text: $name)
                    TextField("一句话简介（可选）", text: $tagline)

                    HStack(spacing: 14) {
                        PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                            Label(avatarFilename == nil ? "选择头像" : "更换头像", systemImage: "person.crop.circle")
                                .font(.caption.weight(.semibold))
                        }
                        if avatarFilename != nil {
                            Button("清除", role: .destructive) { avatarFilename = nil }
                                .font(.caption)
                        }
                        Spacer()
                        PhotosPicker(selection: $bgPickerItem, matching: .images) {
                            Label(backgroundFilename == nil ? "聊天背景图" : "更换背景图", systemImage: "photo.artframe")
                                .font(.caption.weight(.semibold))
                        }
                        if backgroundFilename != nil {
                            Button("清除", role: .destructive) { backgroundFilename = nil }
                                .font(.caption)
                        }
                    }
                }

                Section("角色设定（支持 {{char}} 与 {{user}} 占位符）") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("人物背景 / 人设").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $description).frame(minHeight: 80)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("性格与说话方式").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $personality).frame(minHeight: 54)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("当前场景 / 世界观").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $scenario).frame(minHeight: 54)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("开场白（新建扮演对话时自动发出）").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $firstMessage).frame(minHeight: 72)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("作者注释 / 文风微调（可选）").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $authorNote).frame(minHeight: 50)
                    }
                }

                Section {
                    Toggle("启用轻量原生状态栏（约 30-50 Token）", isOn: $statusBarEnabled)
                    if statusBarEnabled {
                        TextField("状态字段（逗号分隔）", text: $statusFieldsText)
                    }
                } header: {
                    Text("轻量状态栏（可选）")
                } footer: {
                    Text("关闭时 0 额外开销；开启后自动用原生卡片渲染 [STATUS] 并自动剥离历史旧状态，不占上下文。")
                }

                Section("专属绑定音色（可选，留空则跟随全局设置）") {
                    TextField("专属在线 TTS 音色名（如 茉莉 / Kore）", text: $preferredOnlineVoice)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !savedOnlineVoices.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(savedOnlineVoices, id: \.self) { v in
                                    Button(v) { preferredOnlineVoice = v }
                                        .font(.caption2)
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    Toggle("绑定专属离线 Kokoro 音色 ID", isOn: $useCustomKokoroSpeaker)
                    if useCustomKokoroSpeaker {
                        Stepper("Kokoro 音色 #\(preferredKokoroSpeakerID)", value: $preferredKokoroSpeakerID, in: 0...102)
                    }
                }
            }
            .navigationTitle(existingCard == nil ? "新建角色卡" : "编辑角色卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let fields = statusFieldsText
                            .replacingOccurrences(of: "，", with: ",")
                            .components(separatedBy: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        let card = RoleplayCharacterCard(
                            id: existingCard?.id ?? UUID(),
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            tagline: tagline.trimmingCharacters(in: .whitespacesAndNewlines),
                            description: description,
                            personality: personality,
                            scenario: scenario,
                            firstMessage: firstMessage,
                            authorNote: authorNote,
                            avatarFilename: avatarFilename,
                            backgroundFilename: backgroundFilename,
                            preferredOnlineVoice: preferredOnlineVoice.trimmingCharacters(in: .whitespacesAndNewlines),
                            preferredKokoroSpeakerID: useCustomKokoroSpeaker ? preferredKokoroSpeakerID : nil,
                            statusBarEnabled: statusBarEnabled,
                            statusFields: fields.isEmpty ? ["时间", "地点", "心情", "好感"] : fields,
                            createdAt: existingCard?.createdAt ?? Date()
                        )
                        onSave(card)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .fontWeight(.bold)
                }
            }
            .onChange(of: avatarPickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data),
                       let jpeg = img.jpegData(compressionQuality: 0.85),
                       let file = try? ConversationStore.saveImageData(jpeg, ext: "jpg") {
                        avatarFilename = file
                    }
                    avatarPickerItem = nil
                }
            }
            .onChange(of: bgPickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data),
                       let jpeg = img.jpegData(compressionQuality: 0.82),
                       let file = try? ConversationStore.saveImageData(jpeg, ext: "jpg") {
                        backgroundFilename = file
                    }
                    bgPickerItem = nil
                }
            }
        }
    }
}

// MARK: - Preset Editor Sheet

private struct PresetEditorSheet: View {
    let existing: CustomPromptPreset?
    var onSave: (CustomPromptPreset) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var systemPrompt: String

    init(preset: CustomPromptPreset?, onSave: @escaping (CustomPromptPreset) -> Void) {
        self.existing = preset
        self.onSave = onSave
        _title = State(initialValue: preset?.title ?? "")
        _systemPrompt = State(initialValue: preset?.systemPrompt ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("预设名称") {
                    TextField("如：古风长文 / 日常毒舌 / 自由聊天", text: $title)
                }
                Section("系统提示词内容") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 160)
                }
            }
            .navigationTitle(existing == nil ? "新建提示词预设" : "编辑提示词预设")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let preset = CustomPromptPreset(
                            id: existing?.id ?? UUID(),
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            systemPrompt: systemPrompt,
                            isBuiltIn: existing?.isBuiltIn ?? false
                        )
                        onSave(preset)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .fontWeight(.bold)
                }
            }
        }
    }
}

// MARK: - Lorebook Entry Editor Sheet

private struct LorebookEditorSheet: View {
    let existing: LorebookEntry?
    let characters: [RoleplayCharacterCard]
    var onSave: (LorebookEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var keywordsText: String
    @State private var content: String
    @State private var boundCharacterID: UUID?

    init(entry: LorebookEntry?, characters: [RoleplayCharacterCard], onSave: @escaping (LorebookEntry) -> Void) {
        self.existing = entry
        self.characters = characters
        self.onSave = onSave
        _title = State(initialValue: entry?.title ?? "")
        _keywordsText = State(initialValue: (entry?.keywords ?? []).joined(separator: ", "))
        _content = State(initialValue: entry?.content ?? "")
        _boundCharacterID = State(initialValue: entry?.characterID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("词条信息") {
                    TextField("词条标题（如：旧书屋的地下室）", text: $title)
                    TextField("触发关键词（用逗号分隔）", text: $keywordsText)
                    Picker("生效范围", selection: $boundCharacterID) {
                        Text("全部角色（全局）").tag(UUID?.none)
                        ForEach(characters) { c in
                            Text("仅「\(c.name)」").tag(Optional(c.id))
                        }
                    }
                }
                Section("设定内容（命中关键词时注入上下文）") {
                    TextEditor(text: $content)
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle(existing == nil ? "新建世界书词条" : "编辑世界书词条")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let keys = keywordsText
                            .replacingOccurrences(of: "，", with: ",")
                            .components(separatedBy: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        let item = LorebookEntry(
                            id: existing?.id ?? UUID(),
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            keywords: keys,
                            content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                            enabled: existing?.enabled ?? true,
                            characterID: boundCharacterID
                        )
                        onSave(item)
                        dismiss()
                    }
                    .disabled(
                        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || keywordsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .fontWeight(.bold)
                }
            }
        }
    }
}

// MARK: - Message In-Place Editor Sheet

struct MessageEditorSheet: View {
    let initialText: String
    var onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String

    init(initialText: String, onSave: @escaping (String) -> Void) {
        self.initialText = initialText
        self.onSave = onSave
        _draft = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $draft)
                    .padding(12)
            }
            .navigationTitle("编辑楼层内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(draft)
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
