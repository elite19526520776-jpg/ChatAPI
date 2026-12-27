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

    func saveMemory(_ text: String, replacing item: SavedMemory? = nil, inChat: Bool = false) -> Bool {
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
            let memory = SavedMemory(text:value)
            list.insert(memory,at:0)
            if inChat {
                guard canUsePreferences else { return false }
                var thread = chat
                if thread.turns.isEmpty { thread.title = "对话记忆" }
                thread.turns.append(Turn(user:false,text:"",memoryID:memory.id,memoryDate:memory.updated))
                thread.updated = Date()
                let saved = updateSettings { next in
                    next.memories = list
                    next.history.removeAll { $0.id == thread.id }
                    next.history.insert(thread,at:0)
                }
                if saved { chat = thread }
                return saved
            }
        }
        return updateSettings { $0.memories = list }
    }

    func prepareMemory(_ text: String) {
        guard canUsePreferences else { return }
        memoryDraft = text
        show(.addMemory)
    }

    // Only an explicit user action can create a memory. Neither model output nor
    // web snippets are interpreted as commands, even when the user regenerates.
    func handleMemoryCommand() -> Bool {
        let input = draft.trimmed
        let command = writingMemory ? MemoryCommand(value:input) : MemoryCommand.parse(input)
        guard let command else { return false }
        guard canUsePreferences else {
            problem = "临时和锁定聊天不会写入记忆。请在普通聊天中保存。"
            return true
        }
        guard files.isEmpty else { problem = "记忆仅支持文字，请先移除附件。"; return true }
        guard saveMemory(command.value,inChat:true) else { return true }
        draft = command.followUp
        writingMemory = false
        if panel == .voice && draft.isEmpty { panel = nil }
        if !draft.isEmpty { notify(library.usesMemory ? "已写入记忆" : "已保存，记忆使用已暂停") }
        return draft.isEmpty
    }

    func undoMemory(_ id: UUID,created: Date?) {
        guard canUsePreferences,
              let memory = library.memoryList.first(where:{ $0.id == id }),
              memory.updated == created else { return }
        if updateSettings({ $0.memories?.removeAll { $0.id == id } }) {
            notify("已撤销这条记忆")
        }
    }
}

struct MemoryCommand {
    let value: String
    var followUp = ""

    static func parse(_ input: String) -> Self? {
        let prefixes = ["请帮我记住","请你记住","请记住","帮我记住","记住：","记住:","记住 ",
                        "记一下：","记一下:","把这条写入记忆：","写入记忆：","写入记忆:","/remember "]
        if input == "/remember" || input == "记住" { return Self(value:"") }
        let lead = ["请帮我把","帮我把","请把","把","请将","将"]
        let endings = ["写入记忆","存入记忆","保存到记忆","加入记忆","添加到记忆","记下来"]
        let phrase = input.trimmingCharacters(in:CharacterSet(charactersIn:"。.!！ "))
        if let start = lead.first(where:phrase.hasPrefix),let end = endings.first(where:phrase.hasSuffix) {
            let value = String(phrase.dropFirst(start.count).dropLast(end.count)).trimmed
            return Self(value:value)
        }
        let natural = ["记住我","记住以后","记住下次"].contains(where:input.hasPrefix) ? "记住" : nil
        if let prefix = prefixes.first(where:input.hasPrefix) ?? natural {
            let content = String(input.dropFirst(prefix.count).drop(while:{ $0.isWhitespace || "：:，,".contains($0) }))
            if prefix == "/remember " { return Self(value:content) }
            // Keep a combined request such as “请记住我叫小明，然后帮我写个简介”
            // from silently swallowing the actual task.
            if let split = content.range(of:#"[，,。；;！!\n]\s*(?:然后帮|然后请|然后给|然后查|接着帮|另外请|顺便帮|顺便查|顺便问|顺便给|再帮我|再请你|请帮我|现在请|/web )"#,
                                         options:.regularExpression) {
                let value = String(content[..<split.lowerBound]).trimmed
                let question = String(content[content.index(after:split.lowerBound)...]).trimmed
                if !value.isEmpty && !question.isEmpty { return Self(value:value,followUp:question) }
            }
            return Self(value:content)
        }
        let line = phrase
        let suffixes = ["请记住","帮我记住","请你记住","记住这一点","请记住这一点","请保存到记忆","请写入记忆"]
        for suffix in suffixes where line.hasSuffix(suffix) {
            let before = String(line.dropLast(suffix.count)).trimmed
            guard let separator = before.last, "。，,；;！!".contains(separator) else { continue }
            let value = String(before.dropLast()).trimmed
            if !value.isEmpty { return Self(value:value) }
        }
        return nil
    }
}

struct MemoryReceipt: View {
    @EnvironmentObject private var state: ChatState
    let id: UUID
    let created: Date?

    var body: some View {
        let item = state.library.memoryList.first { $0.id == id }
        if !state.canUsePreferences {
            Label("记忆已隐藏",systemImage:"lock").font(.footnote).foregroundStyle(.secondary)
        } else if let item {
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    Label("已写入记忆",systemImage:"brain.head.profile").font(.subheadline.weight(.medium))
                        .foregroundStyle(.indigo)
                    Spacer(minLength:4)
                    if item.updated == created {
                        Button("撤销") { state.undoMemory(id,created:created) }.disabled(state.running)
                    }
                    Button("管理") { state.show(.memories) }
                }
                Text(item.text).font(.body).lineLimit(5).textSelection(.enabled)
                Text(state.library.usesMemory && item.enabled ? "普通聊天会把这条记忆发给所选模型" : "已暂停在聊天中使用")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless).font(.footnote)
            .padding(15).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.indigo.opacity(0.065),in:RoundedRectangle(cornerRadius:20,style:.continuous))
        } else {
            Label("记忆已移除",systemImage:"checkmark.circle").font(.footnote).foregroundStyle(.secondary)
        }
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
                Text("在输入栏点「＋ → 写入记忆」，或直接说「记住：我喜欢先看示例」。聊天里会出现可撤销的记忆卡片。也可以长按消息或点回答下的更多按钮。左滑条目可暂停或删除。")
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
