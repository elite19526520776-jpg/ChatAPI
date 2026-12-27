import SwiftUI

extension ChatState {
    @discardableResult
    func updateSettings(_ change: (inout Library) -> Void) -> Bool {
        guard loadError == nil else { return false }
        var next = library
        change(&next)
        do {
            try Disk.save(next)
            library = next
            return true
        } catch {
            problem = "更改未保存。\n" + error.localizedDescription
            return false
        }
    }

    func saveMemory(_ text: String, replacing item: SavedMemory? = nil) -> Bool {
        let value = text.trimmed
        guard !value.isEmpty, value.count <= 300 else {
            problem = "每条记忆请填写 1 到 300 个字。"
            return false
        }
        var list = library.memoryList
        if list.contains(where:{ $0.id != item?.id && $0.text == value }) {
            problem = "已保存过这条记忆，可在「更多 → 记忆」中管理。"
            return false
        }
        if let item {
            guard let i = list.firstIndex(where:{ $0.id == item.id }) else { return false }
            list[i].text = value
            list[i].updated = Date()
        } else {
            guard list.count < 32 else { problem = "最多保存 32 条记忆，请先删除不需要的内容。"; return false }
            list.insert(SavedMemory(text:value),at:0)
        }
        return updateSettings { $0.memories = list }
    }

    func prepareMemory(_ text: String) {
        guard canUsePreferences else { return }
        memoryDraft = text
        show(.addMemory)
    }

    // Handle explicit local commands before any search, model lookup, or history write.
    func handleMemoryCommand() -> Bool {
        let input = draft.trimmed
        let prefixes = ["请帮我记住","请记住","帮我记住","记住：","记住:", "记住 ", "/remember "]
        let natural = input.hasPrefix("记住我") ? "记住" : nil
        guard let prefix = prefixes.first(where:{ input.hasPrefix($0) }) ?? natural else { return false }
        guard canUsePreferences else {
            problem = "临时和锁定聊天不会写入记忆。请在普通聊天中保存。"
            return true
        }
        guard files.isEmpty else { problem = "记忆仅支持文字，请先移除附件。"; return true }
        let value = String(input.dropFirst(prefix.count).drop(while:{ $0.isWhitespace || "：:，,".contains($0) }))
        if saveMemory(value) {
            draft = ""
            if panel == .voice { panel = nil }
            notify(library.usesMemory ? "已记住 · 可在「更多」中管理" : "已保存，当前已暂停使用记忆")
        }
        return true
    }
}

struct PersonalizationScreen: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Personalization

    init(_ value: Personalization) { _draft = State(initialValue:value) }

    var body: some View {
        Form {
            Section {
                Toggle("启用个性化",isOn:$draft.enabled)
            } footer: {
                Text("启用后，普通聊天会把以下内容发送给当前选择的模型。临时和锁定聊天不使用这些设置。")
            }
            Section("关于你") {
                TextField("希望怎么称呼你",text:$draft.name)
                TextField("身份或职业",text:$draft.occupation)
                TextField("你的兴趣、背景和目标",text:$draft.about,axis:.vertical).lineLimit(2...6)
            }
            Section("回复偏好") {
                options("语言",$draft.language,["跟随提问","简体中文","繁體中文","英语","日语","韩语","法语","德语","西班牙语"])
                options("语气",$draft.tone,["自然","亲切","专业严谨","直接","轻松幽默","循循善诱"])
                options("篇幅",$draft.length,["自动","简短精炼","适中","详细说明"])
            }
            Section {
                TextField("例如，先说结论，再给我一个例子。",text:$draft.instructions,axis:.vertical)
                    .lineLimit(4...12)
            } header: { Text("自定义指令") } footer: {
                Text("不要填写密码或密钥。保存后从下一次提问生效。")
            }
            Button("还原为默认值") { draft = Personalization() }
        }
        .navigationTitle("个性化")
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("保存") {
                    guard draft.name.count <= 32,draft.occupation.count <= 100,
                          draft.about.count <= 800,draft.instructions.count <= 2000 else {
                        state.problem = "称呼最多 32 字，身份 100 字，背景 800 字，自定义指令 2000 字。"
                        return
                    }
                    if state.updateSettings({ $0.personalization = draft }) { dismiss() }
                }
            }
        }
    }

    private func options(_ label: String,_ value: Binding<String>,_ items: [String]) -> some View {
        Picker(label,selection:value) {
            ForEach(items,id:\.self) { Text($0).tag($0) }
        }
    }
}

struct MemoriesScreen: View {
    @EnvironmentObject private var state: ChatState
    @State private var clear = false

    var body: some View {
        let list = state.library.memoryList
        List {
            Section {
                Toggle("在聊天中使用记忆",isOn:Binding(get:{ state.library.usesMemory },set:{ value in
                    state.updateSettings { $0.memoryEnabled = value }
                }))
            } footer: {
                Text("仅保存你指定的内容，在本机加密存储。启用后，所有未暂停的条目会随普通聊天发给所选模型。临时和锁定聊天不会使用这些记忆。")
            }
            Section {
                NavigationLink { MemoryEditor() } label: {
                    Label("添加记忆",systemImage:"plus.circle")
                }.disabled(list.count >= 32)
                ForEach(list) { item in
                    NavigationLink { MemoryEditor(item:item) } label: {
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.text).lineLimit(4)
                            if !item.enabled { Label("已暂停",systemImage:"pause.circle").font(.caption).foregroundStyle(.secondary) }
                        }.padding(.vertical,3)
                    }
                    .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                        Button("删除",role:.destructive) { state.updateSettings { $0.memories?.removeAll { $0.id == item.id } } }
                        Button(item.enabled ? "暂停" : "启用") {
                            state.updateSettings { next in
                                if let i = next.memories?.firstIndex(where:{ $0.id == item.id }) {
                                    next.memories?[i].enabled.toggle()
                                }
                            }
                        }.tint(.indigo)
                    }
                }
            } header: { Text("已保存 \(list.count) / 32") } footer: {
                Text("在聊天中输入「记住：我喜欢先看示例」即可直接保存。也可长按自己的消息或点回答下的更多按钮。左滑条目可暂停或删除。")
            }
            if !list.isEmpty {
                Button("清空所有记忆",role:.destructive) { clear = true }
            }
        }
        .navigationTitle("记忆")
        .alert("清空所有记忆？",isPresented:$clear) {
            Button("取消",role:.cancel) {}
            Button("清空",role:.destructive) { state.updateSettings { $0.memories = [] } }
        } message: { Text("无法撤销。已有聊天记录中的内容不会删除。") }
    }
}

struct MemoryEditor: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    private let item: SavedMemory?

    init(item: SavedMemory? = nil,initial: String = "") {
        self.item = item
        _text = State(initialValue:item?.text ?? initial)
    }

    var body: some View {
        Form {
            Section {
                TextField("让模型记住什么？",text:$text,axis:.vertical).lineLimit(5...12)
            } footer: {
                VStack(alignment:.leading,spacing:6) {
                    Text("\(text.trimmed.count) / 300").foregroundStyle(text.trimmed.count > 300 ? Color.red : Color.secondary)
                    Text("请检查内容，避免保存敏感信息。使用记忆时，条目会随普通聊天发送给所选模型。")
                }
            }
        }
        .navigationTitle(item == nil ? "添加记忆" : "编辑记忆")
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("保存") {
                    if state.saveMemory(text,replacing:item) { dismiss() }
                }.disabled(text.trimmed.isEmpty || text.trimmed.count > 300)
            }
        }
    }
}
