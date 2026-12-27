import SwiftUI

struct Sheets: View {
    @EnvironmentObject var state: ChatState
    let panel: Panel
    var body: some View {
        NavigationStack {
            Group {
                switch panel {
                case .models: ModelsList()
                case .settings: Preferences()
                case .personalize: PersonalizationScreen(state.library.preferences)
                case .memories: MemoriesScreen()
                case .addMemory: MemoryEditor(initial:state.memoryDraft)
                case .web: WebSettings()
                case .deer: DeerSettings()
                case .projects: Projects(adding:false)
                case .project: Projects(adding:true)
                case .folder: FolderContents(folder:state.folder)
                case .files: Uploaded()
                case .search: FindScreen(local:false)
                case .find: FindScreen(local:true)
                case .archive: Archive()
                case .voice: VoiceRoom(speech:state.speech)
                }
            }.toolbar {
                ToolbarItem(placement:.topBarLeading) { Button("关闭") { state.panel = nil } }
            }
        }
        .alert("提示",isPresented:Binding(get:{ state.problem != nil },set:{ if !$0 { state.problem = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(state.problem ?? "") }
    }
}

struct MoreScreen: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let tracks = Array(repeating:GridItem(.flexible(),spacing:17),count:size.isAccessibilitySize ? 1 : 2)
        ScrollView {
            LazyVGrid(columns:tracks,spacing:18) {
                tile("模型管理","cpu.fill",.blue) { state.show(.models) }
                tile("项目","folder.fill",.cyan) { state.show(.projects) }
                tile("临时聊天","eyeglasses",.indigo) { state.start(privateMode:true) }
                tile("已归档","archivebox.fill",.orange) { state.show(.archive) }
                tile("语音对话","waveform.circle.fill",.teal) { state.more = false; state.show(.voice) }
                tile("小鹿人设","person.crop.circle.fill",.purple) { state.show(.deer) }
                tile("个性化","slider.horizontal.3",.pink) { state.show(.personalize) }
                tile("记忆","brain.head.profile",.indigo) { state.show(.memories) }
                tile("聊天文件","paperclip",.green) { state.show(.files) }
                tile("设置","gearshape.fill",.gray) { state.show(.settings) }
            }
            .padding(.horizontal,20).padding(.vertical,22)
        }
    }

    private func tile(_ title: String,_ symbol: String,_ tint: Color,action: @escaping () -> Void) -> some View {
        let reduceMotion = reduce
        return Button(action:action) {
            VStack(alignment:.leading,spacing:20) {
                Text(title).font(.headline)
                Spacer(minLength:5)
                Image(systemName:symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint.gradient)
                    .font(.system(size:26,weight:.semibold))
                    .accessibilityHidden(true)
            }
            .frame(maxWidth:.infinity,minHeight:82,alignment:.leading)
            .padding(19).contentShape(Rectangle())
        }
        .buttonStyle(.plain).frost(24,interactive:true)
        .scrollTransition(.interactive,axis:.vertical) { content,phase in
            content.opacity(reduceMotion || phase.isIdentity ? 1 : 0.78)
                .scaleEffect(reduceMotion || phase.isIdentity ? 1 : 0.965)
        }
    }
}

struct Preferences: View {
    @EnvironmentObject var state: ChatState
    var body: some View {
        Form {
            Section {
                NavigationLink { ModelsList() } label: {
                    Label("模型管理",systemImage:"cpu")
                }
                NavigationLink { DeerSettings() } label: { Label("小鹿的人设",systemImage:"person.crop.circle") }
                Picker("外观",selection:$state.library.appearance) {
                    Text("跟随系统").tag(0); Text("浅色").tag(1); Text("深色").tag(2)
                }.onChange(of:state.library.appearance) { _,_ in state.save() }
            }
            GlassSettings()
            Section("聊天") {
                NavigationLink { PersonalizationScreen(state.library.preferences) } label: {
                    Label("个性化",systemImage:"slider.horizontal.3")
                }
                NavigationLink { MemoriesScreen() } label: { Label("记忆",systemImage:"brain.head.profile") }
                NavigationLink { WebSettings() } label: { Label("联网搜索",systemImage:"globe") }
            }
            Section {
                Toggle("生成后直接预览文件",isOn:Binding(get:{ state.library.autoPreviewFiles != false },set:{
                    state.library.autoPreviewFiles = $0
                    state.save()
                }))
            } footer: {
                Text("收到文件后自动打开第一份可预览的文件。外部链接需要手动加载。")
            }
            Section {
                Toggle("模型自动命名对话",isOn:Binding(get:{ state.library.autoTitle != false },set:state.setAutomaticTitles))
            } footer: {
                Text("首轮回答完成后，用当前模型概括中文标题，例如「设计应用图标」。会额外发送一次首轮问答节选，可能计费。保留手动标题，跳过临时和锁定聊天。")
            }
            Section {
                NavigationLink { Archive() } label: { Label("已归档",systemImage:"archivebox") }
                NavigationLink { Projects(adding:false) } label: { Label("我的项目",systemImage:"folder") }
            } footer: {
                Text("普通聊天和附件加密保存在此设备。发送时，当前会话的上下文和附件会提交给所选接口。临时聊天不写入本机历史，服务商仍可能保留请求。")
            }
            Section("关于") {
                LabeledContent("ChatAPI",value:"1.5.0")
                Text("独立的第三方模型客户端。仅使用你自己填写的服务地址和 API Key。").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("设置")
    }
}

struct DeerSettings: View {
    @EnvironmentObject var state: ChatState
    @State private var prompt = ""
    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    VStack(spacing:12) {
                        DeerMark().frame(width:58,height:58).foregroundStyle(.blue)
                        Text("小鹿").font(.title2.bold())
                        Text(state.model?.label ?? "还没有选择模型").foregroundStyle(.secondary).font(.subheadline)
                    }.padding(.vertical,10)
                    Spacer()
                }
            }.listRowBackground(Color.clear)
            Section {
                TextEditor(text:$prompt).frame(minHeight:132)
            } header: { Text("角色提示词") } footer: {
                Text("开启小鹿聊天后，角色提示词会和当前模型的系统提示词一起发送。")
            }
            Section {
                Button("保存并开始聊天") {
                    state.library.persona = prompt
                    state.save()
                    state.start(deer:true)
                }
                Button("恢复默认人设") { prompt = Library().persona }
            }
        }.onAppear { prompt = state.library.persona }
    }
}

struct Projects: View {
    @EnvironmentObject var state: ChatState
    let adding: Bool
    @State private var name = ""
    @State private var remove: String?
    var body: some View {
        List {
            Section {
                HStack {
                    TextField("项目名称",text:$name)
                    Button("新建") {
                        let value = String(name.trimmed.prefix(40))
                        if !state.library.projects.contains(value) { state.library.projects.append(value) }
                        name = ""
                        if adding { assign(value) } else { state.save() }
                    }.disabled(name.trimmed.isEmpty)
                }
            }
            if adding && state.chat.project != nil { Button("移出当前项目") { assign(nil) } }
            ForEach(state.library.projects,id:\.self) { folder in
                if adding {
                    Button { assign(folder) } label: {
                        Label(folder,systemImage:state.chat.project == folder ? "checkmark" : "folder")
                    }
                } else {
                    NavigationLink { FolderContents(folder:folder) } label: { Label(folder,systemImage:"folder") }
                        .swipeActions {
                            Button("删除",role:.destructive) { remove = folder }
                        }
                }
            }
        }.navigationTitle(adding ? "添加到项目" : "项目")
            .alert("删除项目并保留聊天？",isPresented:Binding(get:{ remove != nil },set:{ if !$0 { remove = nil } })) {
                Button("取消",role:.cancel) {}
                Button("删除项目",role:.destructive) {
                    guard let remove else { return }
                    state.library.projects.removeAll { $0 == remove }
                    for i in state.library.history.indices where state.library.history[i].project == remove {
                        state.library.history[i].project = nil
                    }
                    if state.chat.project == remove { state.chat.project = nil }
                    state.save()
                }
            }
    }
    private func assign(_ value: String?) {
        state.chat.project = value; state.record(touch:false)
        state.panel = nil; state.notify(value == nil ? "已移出项目" : "已添加到项目")
    }
}

struct FolderContents: View {
    @EnvironmentObject var state: ChatState
    let folder: String
    var body: some View {
        List {
            Button { state.start(project:folder) } label: { Label("新建聊天",systemImage:"square.and.pencil") }
            ForEach(state.history.filter { $0.project == folder }) { item in
                Button(item.shownTitle) { state.open(item) }.foregroundStyle(.primary)
            }
        }.navigationTitle(folder)
    }
}

struct Archive: View {
    @EnvironmentObject var state: ChatState
    var body: some View {
        let history = state.library.history.filter(\.archived)
        List(history) { item in
            Button { state.open(item) } label: {
                Label(item.shownTitle,systemImage:item.locked ? "lock" : "archivebox")
            }.foregroundStyle(.primary)
        }.overlay {
            if history.isEmpty { ContentUnavailableView("暂无归档",systemImage:"archivebox") }
        }.navigationTitle("已归档")
    }
}

struct FindScreen: View {
    @EnvironmentObject var state: ChatState
    let local: Bool
    @State private var word = ""
    var body: some View {
        let turns = state.chat.turns.filter { (word.isEmpty || $0.sentText.localizedCaseInsensitiveContains(word)) && !$0.sentText.isEmpty }
        let results = state.library.history.filter { $0.matches(word) }
        List {
            if local {
                ForEach(turns) { turn in
                    Button {
                        state.panel = nil
                        state.destination = turn.id
                    } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(turn.user ? "我" : "助手").font(.caption).foregroundStyle(.secondary)
                            Text(turn.sentText).lineLimit(3)
                        }
                    }.foregroundStyle(.primary)
                }
            } else {
                ForEach(results) { item in
                    Button { state.open(item) } label: {
                        Label(item.shownTitle,systemImage:item.locked ? "lock" : (item.archived ? "archivebox" : "bubble.left"))
                    }.foregroundStyle(.primary)
                }
            }
        }.overlay {
            if local ? turns.isEmpty : results.isEmpty { ContentUnavailableView.search(text:word) }
        }.searchable(text:$word,placement:.navigationBarDrawer(displayMode:.always),prompt:"输入关键词")
            .navigationTitle(local ? "在聊天中查找" : "搜索聊天")
    }
}

struct Uploaded: View {
    @EnvironmentObject var state: ChatState
    var body: some View {
        let sent = state.chat.turns.flatMap(\.files)
        let received = state.chat.turns.flatMap { $0.outputFiles ?? [] }
        List {
            if !received.isEmpty {
                Section("模型返回") {
                    ForEach(received.reversed()) { file in DocumentCard(file:file,inList:true) }
                }
            }
            if !sent.isEmpty {
                Section("我上传的") {
                    ForEach(sent.reversed()) { file in DocumentCard(file:file.preview,inList:true) }
                }
            }
        }.overlay {
            if sent.isEmpty && received.isEmpty { ContentUnavailableView("这段聊天还没有文件",systemImage:"folder") }
        }.navigationTitle("聊天文件")
    }
}

struct VoiceRoom: View {
    @EnvironmentObject var state: ChatState
    @ObservedObject var speech: SpeechBox
    var body: some View {
        VStack(spacing:20) {
            Spacer()
            Image(systemName:"waveform").font(.system(size:60,weight:.medium))
                .symbolEffect(.variableColor.iterative,isActive:speech.speaking || speech.recording)
                .foregroundStyle(.blue).frame(height:90)
            if state.running {
                VoicePlayback(playback:state.playback)
            } else {
                Text(speech.recording ? "正在听…" : speech.speaking ? "正在朗读" : "语音对话")
                    .font(.title2.weight(.medium))
            }
            if !state.running, let last = state.chat.turns.last, !last.user {
                ScrollView { Text(last.note ?? last.text).frame(maxWidth:.infinity,alignment:.leading).lineSpacing(5) }
                    .frame(maxHeight:180)
            }
            Spacer()
            if state.searchMode != .off {
                Label(state.searchMode == .automatic ? "联网搜索 · 由模型决定" : "每次搜索 · Google 优先",systemImage:"globe")
                    .font(.footnote).foregroundStyle(.blue)
            }
            TextField("点按话筒，说完后确认发送",text:$state.draft,axis:.vertical).lineLimit(1...5)
                .disabled(speech.recording).padding().frost(22)
            HStack(spacing:24) {
                RoundAction(name:speech.recording || speech.speaking ? "stop.fill" : "mic.fill",label:"听写或停止",size:23) {
                    if speech.speaking || speech.recording { speech.stopAll() }
                    else {
                        let original = state.draft
                        speech.toggle { state.draft = original + $0 }
                    }
                }.padding(6).frost(30)
                Button(state.running ? "停止生成" : state.model == nil ? "配置模型" : "发送") {
                    speech.stopAll()
                    if state.running { state.stop() }
                    else if state.model == nil && !state.canSend { state.show(.models) }
                    else if let route = state.chat.route, route != (try? state.model?.endpoint().absoluteString) {
                        state.panel = nil
                        state.send()
                    } else { state.send() }
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .disabled(!state.running && state.model != nil && !state.canSend)
            }
            Text("系统识别优先在设备上进行，部分设备会使用 Apple 的语音服务。").font(.caption).foregroundStyle(.secondary)
        }.padding(24).onDisappear { speech.stopAll() }
    }
}
