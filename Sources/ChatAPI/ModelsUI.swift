import SwiftUI

struct ModelsList: View {
    @EnvironmentObject var state: ChatState
    @State private var renaming: Profile?
    @State private var deleting: Profile?
    @State private var editing: UUID?
    @State private var error: String?
    var body: some View {
        List {
            if !state.library.models.isEmpty {
                Section("轻点切换，点铅笔改名") {
                    ForEach(state.library.models) { entry in
                        HStack(spacing:0) {
                            Button {
                                state.choose(entry)
                                state.panel = nil
                                state.notify("已切换到 " + entry.label)
                            } label: {
                                HStack(spacing:12) {
                                    Image(systemName:state.model?.id == entry.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(state.model?.id == entry.id ? Color.blue : .secondary)
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(entry.selectorName).lineLimit(1).truncationMode(.middle)
                                        if !entry.alias.trimmed.isEmpty {
                                            Text(entry.model).font(.caption).foregroundStyle(.secondary)
                                                .lineLimit(1).truncationMode(.middle)
                                        }
                                        Text(entry.host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength:0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { renaming = entry } label: {
                                Image(systemName:"pencil").frame(width:44,height:44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless).accessibilityLabel("自定义名称，" + entry.selectorName)
                            Button { editing = entry.id } label: {
                                Image(systemName:"slider.horizontal.3").foregroundStyle(.blue).frame(width:32,height:39)
                            }.buttonStyle(.borderless).frame(width:42).accessibilityLabel("编辑 " + entry.label)
                        }
                        .swipeActions {
                            Button("删除",role:.destructive) { deleting = entry }
                        }
                    }
                }
            }
            Section {
                NavigationLink { ModelEditor(profile:Profile(),fresh:true) } label: {
                    Label("添加模型",systemImage:"plus.circle.fill").foregroundStyle(.blue)
                }
            } footer: {
                Text("手机直连你指定的接口，API Key 存入本机钥匙串。请使用可信服务的 HTTPS 地址。")
            }
            if state.library.models.isEmpty {
                Section("选择服务商快速填写") {
                    ForEach(Profile.examples.indices.dropLast(),id:\.self) { index in
                        let item = Profile.examples[index]
                        NavigationLink {
                            ModelEditor(profile:Profile(root:item.1,model:item.2,style:item.3),fresh:true)
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Text(item.0)
                                Text(item.1).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("模型管理")
        .sheet(item:$renaming) { profile in
            ModelNameSheet(profile:profile,state:state)
        }
        .navigationDestination(item:$editing) { id in
            if let entry = state.library.models.first(where:{ $0.id == id }) {
                ModelEditor(profile:entry,fresh:false)
            }
        }
        .alert("删除模型配置和密钥？",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } })) {
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) {
                guard let entry = deleting else { return }
                do { try state.removeModel(entry) } catch { self.error = error.localizedDescription }
            }
        } message: { Text("保留历史对话。") }
    }
}

private struct ModelNameField: View {
    @Binding var name: String
    let focus: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            Text("自定义名称（可选）").font(.caption).foregroundStyle(.secondary)
            HStack(spacing:6) {
                TextField("例如：写作助手",text:$name)
                    .focused(focus).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("模型自定义名称")
                if !name.isEmpty {
                    Button { name = ""; focus.wrappedValue = true } label: {
                        Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless).accessibilityLabel("清空自定义名称")
                }
            }.frame(minHeight:44)
            Text("留空使用原名。改名不会更改请求使用的模型 ID。")
                .font(.footnote).foregroundStyle(.secondary)
        }.padding(.vertical,3)
    }
}

struct ModelNameSheet: View {
    let profile: Profile
    let state: ChatState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    @State private var name: String
    @State private var failure: String?

    init(profile: Profile,state: ChatState) {
        self.profile = profile
        self.state = state
        _name = State(initialValue:profile.alias)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ModelNameField(name:$name,focus:$focused)
                        .submitLabel(.done).onSubmit { save() }
                } footer: {
                    Text("模型 ID · " + profile.model).textSelection(.enabled)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle("自定义模型名称")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("保存") { save() } }
            }
            .onAppear { focused = true }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium,.large])
        .presentationDragIndicator(.visible)
    }

    private func save() {
        do {
            if name.trimmed != profile.alias {
                try state.renameModel(id:profile.id,to:name)
            }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

struct ModelEditor: View {
    @EnvironmentObject var state: ChatState
    @State var profile: Profile
    let fresh: Bool
    @State private var secret = ""
    @State private var loaded = false
    @State private var notice = ""
    @State private var ids: [String] = []
    @State private var working = false
    @State private var success = false
    @State private var task: Task<Void,Never>?
    @State private var filter = ""
    @State private var showModels = false
    @State private var allowTest = false
    @FocusState var focus: Bool

    var body: some View {
        Form {
            Section {
                Menu {
                    ForEach(Profile.examples.indices,id:\.self) { i in
                        let row = Profile.examples[i]
                        Button(row.0) {
                            profile.root = row.1
                            profile.model = row.2
                            profile.style = row.3
                            profile.effort = .standard
                            profile.webSearch = nil
                            profile.reasoningSummary = nil
                            profile.imageGeneration = nil
                            profile.fileGeneration = nil
                            profile.visualGuidance = nil
                            profile.useTemperature = false
                            secret = ""
                            notice = ""
                            ids = []
                        }
                    }
                } label: {
                    HStack {
                        Text("服务商预设").foregroundStyle(.primary)
                        Spacer()
                        Text(Profile.examples.first(where:{ $0.1 == profile.root.trimmed && ($0.2 != Profile.astra || profile.isAstra) })?.0 ?? "自定义")
                        Image(systemName:"chevron.up.chevron.down").font(.caption)
                    }
                }
                Picker("接口协议",selection:$profile.style) {
                    ForEach(APIStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                VStack(alignment:.leading,spacing:5) {
                    Text("接口地址 · Base URL").font(.caption).foregroundStyle(.secondary)
                    TextField("https://example.com/v1",text:$profile.root,axis:.vertical)
                        .textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled().focused($focus)
                }.padding(.vertical,3)
                SecureField("API Key（无鉴权可留空）",text:$secret)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus)
            } footer: {
                if let url = try? profile.endpoint() { Text("发送到 " + url.absoluteString).textSelection(.enabled) }
                else { Text("可填基础地址或完整接口路径。更改地址时会清空当前输入的密钥。") }
            }
            Section("模型") {
                ModelNameField(name:$profile.alias,focus:$focus)
                HStack {
                    TextField("模型 ID",text:$profile.model).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().focused($focus)
                    Button("拉取列表") { run(test:false) }.buttonStyle(.borderless).disabled(working || !loaded)
                }
                if !profile.isAstra && profile.style != .messages {
                    Button("在当前接口使用 GPT-6.3 Astra") {
                        profile.model = Profile.astra
                        profile.effort = .standard
                        profile.useTemperature = false
                        profile.visualGuidance = true
                    }.buttonStyle(.borderless)
                }
                Toggle("流式输出",isOn:$profile.stream)
                if profile.style == .responses {
                    Toggle("请求思考摘要",isOn:Binding(get:{ profile.reasoningSummary == true },set:{ profile.reasoningSummary = $0 }))
                    Toggle("服务商内置搜索",isOn:Binding(get:{ profile.webSearch == true },set:{ profile.webSearch = $0 }))
                    Text("仅适用于支持这些选项的 Responses 服务。开启后，「由模型决定」改用服务商的搜索工具，引擎由服务商选定，可能计费。关闭后使用 Google，失败时尝试 Bing。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("普通聊天推理强度",selection:$profile.effort) {
                    ForEach(Effort.allCases) { Text($0.title).tag($0) }
                }
                if !profile.effortGuidance.isEmpty {
                    Text("当前接口通过提示词引导此档位。").font(.caption).foregroundStyle(.secondary)
                }
                if profile.effort == .automatic {
                    Text("每轮额外请求一次当前模型选择思考深度，可能增加用量。实际时间由服务商决定。Agent 可单独设置。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if profile.style == .messages {
                    Stepper("最大输出 \(profile.maxTokens) tokens",value:$profile.maxTokens,in:256...16384,step:256)
                }
            }
            Section("图文回答") {
                Toggle("引导模型输出可视化内容",isOn:Binding(get:{ profile.visualEnabled },set:{ profile.visualGuidance = $0 }))
                Text("适合对比、趋势、公式和流程说明。会附加简短的格式提示，已有回答始终可以预览。")
                    .font(.caption).foregroundStyle(.secondary)
                if profile.style == .responses {
                    Toggle("允许模型生成文件",isOn:Binding(get:{ profile.fileGeneration == true },set:{ profile.fileGeneration = $0 }))
                    Text("使用服务商的代码解释器制作 PDF、表格、演示文稿等，并从当前接口取回文件。服务商需支持此工具，可能额外计费。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("服务商内置生图",isOn:Binding(get:{ profile.imageGeneration == true },set:{ profile.imageGeneration = $0 }))
                    Text("需要服务商支持 image_generation，调用可能额外计费。要使用独立接口，请前往「设置 → 生成接口」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                HStack {
                    Button("测试连接") { focus = false; allowTest = true }
                        .disabled(working || !loaded || profile.model.trimmed.isEmpty)
                    Spacer()
                    if working { ProgressView() }
                }
                if !notice.isEmpty {
                    Text(notice).font(.footnote).foregroundStyle(success ? Color.green : .red)
                }
            } footer: {
                Text("列表不可用时，直接填写服务商提供的模型 ID。实际推理能力由服务商决定。")
            }
            Section("高级设置") {
                Toggle("自定义温度",isOn:$profile.useTemperature)
                if profile.useTemperature {
                    HStack {
                        Slider(value:$profile.temperature,in:0...2,step:0.1)
                        Text(profile.temperature,format:.number.precision(.fractionLength(1))).monospacedDigit()
                    }
                }
                TextField("系统提示词（可选）",text:$profile.prompt,axis:.vertical).lineLimit(3...10).focused($focus)
            }
            Section {
                Button("保存并使用") { save() }.disabled(!loaded || working)
                if !fresh { Button("另存为新模型") { save(copy:true) }.disabled(!loaded || working) }
            }
        }.navigationTitle(fresh ? "添加模型" : "编辑模型")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("保存") { save() }.disabled(!loaded || working)
                }
            }
            .onAppear {
                if !loaded {
                    do { secret = try KeyStore.apiKey(profile.id); loaded = true }
                    catch { notice = error.localizedDescription }
                }
            }
            .onChange(of:profile.root) { old,new in
                if old.trimmed != new.trimmed && loaded {
                    secret = ""; ids = []; notice = ""
                }
            }
            .onChange(of:profile.style) { _,style in
                if style != .responses { profile.imageGeneration = nil; profile.fileGeneration = nil }
            }
            .onChange(of:profile) { _,_ in if !working && loaded { notice = "" } }
            .onChange(of:secret) { _,_ in if !working && loaded { notice = "" } }
            .onDisappear { task?.cancel() }
            .alert("向 \(profile.host) 发送测试消息？",isPresented:$allowTest) {
                Button("取消",role:.cancel) {}
                Button("测试") { run(test:true) }
            } message: { Text("仅发送「只回复 OK」，会使用服务商额度。") }
            .sheet(isPresented:$showModels) {
                NavigationStack {
                    List(ids.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) },id:\.self) { id in
                        Button { profile.model = id; showModels = false } label: {
                            Text(id).foregroundStyle(.primary)
                        }
                    }.navigationTitle("选择模型").navigationBarTitleDisplayMode(.inline)
                        .searchable(text:$filter,prompt:"搜索模型 ID")
                        .toolbar { Button("关闭") { showModels = false } }
                }
            }
    }

    private func save(copy: Bool = false) {
        do {
            var value = profile
            if copy { value.id = UUID() }
            value.alias = value.alias.trimmed
            value.model = value.model.trimmed
            value.root = value.root.trimmed
            _ = try value.endpoint()
            guard !value.model.isEmpty else { throw AppError("请填写模型 ID。") }
            guard secret.trimmed.rangeOfCharacter(from:.controlCharacters) == nil else { throw AppError("请检查密钥中的换行符。") }
            try state.store(value,key:secret)
            state.panel = nil
            state.notify("已启用 " + value.label)
        } catch { success = false; notice = error.localizedDescription }
    }

    private func run(test: Bool) {
        focus = false
        working = true
        notice = ""
        let snapshot = profile
        let key = secret
        task = Task {
            defer { working = false }
            do {
                if test {
                    var config = snapshot
                    config.prompt = ""
                    config.webSearch = false
                    config.imageGeneration = false
                    config.fileGeneration = false
                    _ = try await Client.answer(config,key:key,turns:[Turn(user:true,text:"只回复 OK")],persona:"",receiveFiles:false) { _ in }
                    guard !Task.isCancelled, profile == snapshot, key == secret else { return }
                    success = true; notice = "模型已返回文字，连接成功。"
                } else {
                    let names = try await Client.models(snapshot,key:key)
                    guard !Task.isCancelled, profile == snapshot, key == secret else { return }
                    ids = names; filter = ""; showModels = true
                }
            } catch {
                if !Task.isCancelled && profile == snapshot && key == secret {
                    success = false; notice = error.localizedDescription
                }
            }
        }
    }
}
