import SwiftUI
import LocalAuthentication

enum Panel: String, Identifiable {
    case models, settings, skills, projects, project, files, find, search, archive, voice, folder, personalize, memories, web, addMemory
    var id: String { rawValue }
}

@MainActor
final class ChatState: ObservableObject {
    @Published var library = Library()
    @Published var chat = ThreadItem()
    @Published var draft = ""
    @Published var files: [PayloadFile] = []
    @Published var panel: Panel?
    @Published var automaticPreview: ReplyFile?
    @Published var more = false
    @Published var sidebar = false
    // Do not present a file over an in-progress gesture. No per-frame publication.
    var trackingHistory = false
    var takingPhoto = false
    @Published var menu = false
    @Published var temporary = false
    @Published var running = false
    @Published var problem: String?
    @Published var loadError: String?
    @Published var destination: UUID?
    var folder = ""
    var memoryDraft = ""
    @Published var writingMemory = false
    @Published var searchMode: SearchMode = .automatic
    var usesProviderSearch: Bool { model?.style == .responses && model?.webSearch == true }
    var canUsePreferences: Bool { !temporary && !chat.locked }
    @Published var titleJobs: [UUID:Task<Void,Never>] = [:]
    @Published var confirmRoute = false
    @Published var confirmDelete = false
    @Published var confirmReplace = false
    @Published var askTitle = false
    @Published var newTitle = ""
    @Published var toast = ""
    @Published var authenticating = false
    let speech = SpeechBox()
    let playback = StreamPlayback()
    private(set) var lastSent: UUID?
    var composerFrame = CGRect.zero
    private var sendOrigin = CGRect.zero

    func takeSendOrigin(for id: UUID) -> CGRect? {
        guard running, lastSent == id, !sendOrigin.isEmpty else { return nil }
        defer { sendOrigin = .zero }
        return sendOrigin
    }
    private var job: Task<Void,Never>?
    private var jobID: UUID?
    private var toastJob: Task<Void,Never>?
    private var retry = false
    private var retryWithoutWeb = false
    private var queuedChange: (() -> Void)?
    var model: Profile? { library.active }
    var canSend: Bool { !draft.trimmed.isEmpty || !files.isEmpty }
    var hasChat: Bool { !chat.turns.isEmpty }
    var inAgent: Bool { chat.agent != nil }
    var message: String {
        if writingMemory { return "写下希望记住的内容" }
        return hasChat ? "发送消息" : "有问题，随便问"
    }
    var history: [ThreadItem] { library.history.filter { !$0.archived }.sorted { $0.updated > $1.updated } }
    var tint: ColorScheme? { library.appearance == 0 ? nil : (library.appearance == 1 ? .light : .dark) }

    init() { reload() }

    func reload() {
        do { library = try Disk.load(); searchMode = library.preferredSearch; loadError = nil }
        catch { loadError = "本机记录暂时无法读取，请解锁后重试。原数据已保留。\n" + error.localizedDescription }
    }

    func save() {
        guard loadError == nil else { return }
        Disk.saveLater(library) { [weak self] error in
            self?.problem = "一次本机保存失败。\n" + error
        }
    }

    func record(touch: Bool = true) {
        guard !temporary, hasChat else { return }
        if touch { chat.updated = Date() }
        library.history.removeAll { $0.id == chat.id }
        library.history.insert(chat,at:0)
        save()
    }

    func show(_ panel: Panel) {
        menu = false
        sidebar = false
        self.panel = panel
    }

    func notify(_ text: String) {
        toastJob?.cancel()
        toast = text
        toastJob = Task {
            try? await Task.sleep(nanoseconds:1_450_000_000)
            if !Task.isCancelled { toast = "" }
        }
    }

    // A nil selection follows Library.active's first-profile default.
    func choose(_ profile: Profile?) {
        if let profile, !library.models.contains(where:{ $0.id == profile.id }) { return }
        guard library.selected != profile?.id else { return }
        library.selected = profile?.id
        save()
    }

    func effort(for profile: Profile) -> Effort {
        chat.agent?.effort ?? profile.effort
    }

    func setEffort(_ value: Effort, for id: UUID) {
        guard !running, let profile = model, profile.id == id,
              effort(for:profile) != value else { return }
        if var mode = chat.agent {
            mode.effort = value
            setAgent(mode)
        } else if let index = library.models.firstIndex(where:{ $0.id == id }) {
            library.models[index].effort = value
            save()
        }
    }

    // Rename the current record by ID, without activating it or rewriting its API key.
    func renameModel(id: UUID, to name: String) throws {
        var next = library
        try next.renameModel(id:id,to:name)
        try Disk.save(next)
        library = next
    }

    func store(_ profile: Profile, key: String) throws {
        var next = library
        if let i = next.models.firstIndex(where:{ $0.id == profile.id }) { next.models[i] = profile }
        else { next.models.append(profile) }
        next.selected = profile.id
        let old = try KeyStore.get(profile.id.uuidString)
        try KeyStore.put(profile.id.uuidString,key.trimmed.isEmpty ? nil : Data(key.trimmed.utf8))
        do { try Disk.save(next); library = next }
        catch {
            try KeyStore.put(profile.id.uuidString,old)
            throw error
        }
    }

    func removeModel(_ profile: Profile) throws {
        var next = library
        next.models.removeAll { $0.id == profile.id }
        if next.selected == profile.id { next.selected = next.models.first?.id }
        try Disk.save(next)
        library = next
        try KeyStore.put(profile.id.uuidString,nil)
    }

    func change(to item: ThreadItem, privateMode: Bool = false) {
        menu = false
        sidebar = false
        panel = nil
        let perform = { [weak self] in
            guard let self else { return }
            self.stop()
            self.automaticPreview = nil
            self.speech.stopAll()
            self.draft = ""
            self.files = []
            self.memoryDraft = ""
            self.writingMemory = false
            self.temporary = privateMode
            self.searchMode = privateMode || item.locked ? .off : self.library.preferredSearch
            self.more = false
            self.lastSent = nil
            self.destination = nil
            self.chat = self.library.history.first(where:{ $0.id == item.id }) ?? item
            if let id = item.modelID, id != self.model?.id, self.library.models.contains(where:{ $0.id == id }) {
                self.library.selected = id
            }
        }
        if running || canSend || (temporary && hasChat) {
            queuedChange = perform
            confirmReplace = true
        } else { perform() }
    }

    func applyChange() { queuedChange?(); queuedChange = nil }
    func cancelChange() { queuedChange = nil }

    func start(privateMode: Bool = false, project: String? = nil) {
        change(to:ThreadItem(project:project),privateMode:privateMode)
    }

    // Mode changes preserve the thread, unsent draft, attachments, and privacy mode.
    func setAgent(_ mode: AgentMode?) {
        guard !running else { notify("请等待本轮完成，或先停止生成"); return }
        menu = false
        sidebar = false
        more = false
        panel = nil
        if chat.agent != mode {
            chat.agent = mode
            record(touch:false)
        }
    }

    func openAgent() {
        if inAgent && !more { show(.skills) }
        else {
            setAgent(chat.agent ?? AgentMode())
        }
    }

    func authorize(_ action: @escaping @MainActor () -> Void) {
        guard !authenticating else { return }
        authenticating = true
        Task {
            defer { authenticating = false }
            let context = LAContext()
            do {
                if try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"验证身份以访问这段聊天") {
                    action()
                }
            } catch { problem = "验证未完成，请使用已设置设备密码的 iPhone 重试。" }
        }
    }

    func open(_ item: ThreadItem) {
        if item.id == chat.id { more = false; sidebar = false; panel = nil; return }
        if item.locked {
            authorize { [weak self] in
                guard let self, let current = self.library.history.first(where:{ $0.id == item.id }) else { return }
                self.change(to:current)
            }
        } else { change(to:item) }
    }

    func toggleLock() {
        menu = false
        let id = chat.id
        authorize { [weak self] in
            guard let self, self.chat.id == id else { return }
            self.cancelTitle(id)
            self.chat.needsTitle = false
            self.chat.locked.toggle()
            self.record(touch:false)
            if self.chat.locked { self.reset(); self.notify("聊天已锁定") }
        }
    }

    func reset() {
        stop()
        automaticPreview = nil
        speech.stopAll()
        more = false; menu = false; sidebar = false; panel = nil
        queuedChange = nil; confirmReplace = false
        draft = ""; files = []; temporary = false; chat = ThreadItem()
        confirmDelete = false; askTitle = false; confirmRoute = false
        newTitle = ""
        folder = ""
        lastSent = nil
        memoryDraft = ""
        writingMemory = false
        searchMode = library.preferredSearch
        playback.clear()
        destination = nil
    }

    // Keep the confirmed identity across reordering and device authentication.
    func deleteFromHistory(id: UUID) {
        guard let item = library.history.first(where:{ $0.id == id }) else { return }
        if item.locked {
            authorize { [weak self] in
                self?.removeConfirmedConversation(id:id,authenticated:true)
            }
        } else {
            removeConfirmedConversation(id:id,authenticated:false)
        }
    }

    private func removeConfirmedConversation(id: UUID,authenticated: Bool) {
        guard let item = library.history.first(where:{ $0.id == id }),
              authenticated || !item.locked else { return }
        if chat.id == id {
            let keepSidebar = sidebar
            deleteCurrent()
            sidebar = keepSidebar
        } else {
            cancelTitle(id)
            library.history.removeAll { $0.id == id }
            save()
        }
    }

    func deleteCurrent() {
        cancelTitle(chat.id)
        stop()
        library.history.removeAll { $0.id == chat.id }
        save()
        reset()
    }

    func archive() {
        stop()
        chat.archived.toggle()
        record(touch:false)
        if chat.archived { reset(); notify("已移至归档") }
        else { menu = false; notify("已恢复到侧栏") }
    }

    func append(_ attachment: PayloadFile) {
        guard files.count < 4 else { problem = "每条消息最多附加 4 个文件。"; return }
        files.append(attachment)
    }

    func stop() {
        jobID = nil
        job?.cancel()
        job = nil
        if running, let index = chat.turns.indices.last, !chat.turns[index].user {
            chat.turns[index] = playback.finish(chat.turns[index])
            chat.turns[index].note = "已停止生成"
            record()
        }
        running = false
        playback.clear()
    }

    func send(again: Bool = false, approved: Bool = false, withoutWeb: Bool = false) {
        guard !running, (again ? hasChat : canSend) else { return }
        speech.stopAll()
        if !again && handleMemoryCommand() { return }
        let raw = draft.trimmed
        let once = !again && (raw == "/web" || raw.hasPrefix("/web "))
        let question = again ? (chat.turns.last(where:\.user)?.text ?? "") :
            (once ? String(raw.dropFirst(4)).trimmed : raw)
        let previous = again ? chat.turns.last : nil
        if previous?.memoryID != nil { return }
        let mode: SearchMode
        if withoutWeb || previous?.skippedSearch == true { mode = .off }
        else if once || previous?.searchFailed == true { mode = .always }
        else { mode = searchMode }

        if mode == .always && question.isEmpty {
            problem = "请输入搜索词，或在「＋ → 联网搜索」选择「由模型决定」后直接发送附件。"
            return
        }
        guard var config = model else { show(.models); return }
        let provider = mode == .automatic && usesProviderSearch && !question.isEmpty
        config.webSearch = provider
        guard let endpoint = try? config.endpoint() else { show(.models); return }
        if !approved, let last = chat.route, last != endpoint.absoluteString {
            retry = again
            retryWithoutWeb = withoutWeb
            confirmRoute = true
            return
        }
        let key: String
        do { key = try KeyStore.apiKey(config.id) }
        catch { problem = error.localizedDescription; return }
        if again {
            if chat.turns.last?.user == false { chat.turns.removeLast() }
            guard chat.turns.last?.user == true else { return }
            lastSent = chat.turns.last?.id
            sendOrigin = .zero
        } else {
            if !chat.turns.contains(where:\.user) && chat.needsTitle == nil {
                let line = question.split(separator:"\n").first.map(String.init) ?? files.first?.name ?? "新聊天"
                chat.title = String(line.prefix(24))
                chat.needsTitle = canUsePreferences && library.autoTitle != false
            }
            chat.turns.append(Turn(user:true,text:question,files:files))
            lastSent = chat.turns.last?.id
            sendOrigin = panel == .voice ? .zero : composerFrame
            files = []; draft = ""
        }
        let context = chat.turns
        chat.modelID = config.id
        chat.route = endpoint.absoluteString
        chat.archived = false
        record()
        let tag = UUID()
        jobID = tag
        playback.begin(smooth:config.stream)
        running = true
        let preferences = library.instructions(for:chat,temporary:temporary)
        let request = AgentRequest(mode:chat.agent,model:config,turns:context)
        if let request, request.needsDecision {
            playback.plan(request.chooseSkills ? "正在选择技能" : "正在评估任务难度")
        }
        let index = chat.turns.count
        chat.turns.append(Turn(user:false,text:"",model:config.label,searchedWeb:false,
                               skippedSearch:withoutWeb || previous?.skippedSearch == true))
        let requestedModel = config
        job = Task { [weak self] in
            guard let self,self.jobID == tag else { return }
            do {
                var execution = requestedModel
                var instructions = [preferences,execution.visualPrompt]
                if let request {
                    let run = try await Client.decide(request,key:key)
                    guard self.jobID == tag else { return }
                    self.chat.turns[index].agentRun = run
                    self.playback.begin(smooth:execution.stream)
                    // Manual levels without a native parameter use Wire's text guidance.
                    execution.effort = (run.usedParameter || !run.automaticDepth) ? run.depth : .standard
                    instructions.append(run.instructions(profile:execution))
                }
                let wantsFiles = self.chat.turns[index].agentRun?.skillIDs.isEmpty == false
                instructions.append(execution.filePrompt(for:question,includeFormat:wantsFiles))
                let persona = instructions.filter { !$0.isEmpty }.joined(separator:"\n\n")
                let response = try await self.generate(mode:mode,config:execution,key:key,
                                                       context:context,persona:persona,question:question,
                                                       tag:tag,index:index)
                guard self.jobID == tag else { return }
                try await self.playback.settle()
                guard self.jobID == tag else { return }
                self.chat.turns[index] = self.playback.finish(self.chat.turns[index])
                self.chat.turns[index].text = response
                if self.panel == .voice { self.speech.read(response) }
                self.scheduleTitle(config:requestedModel,key:key)
                if self.library.autoPreviewFiles != false, self.panel == nil, !self.menu, !self.sidebar, !self.trackingHistory, !self.takingPhoto,
                   !self.more, !self.confirmReplace, self.draft.isEmpty, self.files.isEmpty,
                   UIApplication.shared.applicationState == .active {
                    self.automaticPreview = self.chat.turns[index].outputFiles?.first(where:{ $0.canAutoPreview })
                }
            } catch {
                guard self.jobID == tag else { return }
                self.chat.turns[index] = self.playback.finish(self.chat.turns[index])
                self.chat.turns[index].note = error.localizedDescription
            }
            guard self.jobID == tag else { return }
            self.running = false
            self.playback.clear()
            self.jobID = nil
            self.job = nil
            self.record()
        }
    }

    private func generate(mode: SearchMode,config: Profile,key: String,context: [Turn],
                          persona: String,question: String,tag: UUID,index: Int) async throws -> String {
        let receive: @MainActor (Wire.Part) -> Void = { [weak self] packet in
            guard let self,self.jobID == tag else { return }
            self.playback.receive(packet)
        }
        let extended = chat.turns[index].agentRun != nil
        if mode != .always {
            let decide = mode == .automatic && config.webSearch != true && !question.isEmpty
            do {
                return try await Client.answer(config,key:key,turns:context,persona:persona,
                                               decideSearch:decide,extended:extended,update:receive)
            } catch is SearchDecision.Requested {
                // No answer text has been published. Discard the decision pass's
                // timing and any provider-supplied summary before starting search.
                guard jobID == tag else { throw CancellationError() }
                try Task.checkCancellation()
                playback.begin(smooth:config.stream)
            }
        }
        guard jobID == tag else { throw CancellationError() }
        try Task.checkCancellation()
        chat.turns[index].searchedWeb = true
        let results: SearchResults
        do {
            results = try await SearchResults.find(question) { [weak self] engine in
                guard let self,self.jobID == tag else { return }
                self.chat.turns[index].searchEngine = engine.rawValue
                self.playback.startSearch(engine)
            }
        } catch {
            if jobID == tag { chat.turns[index].searchFailed = true }
            throw error
        }
        guard jobID == tag else { throw CancellationError() }
        try Task.checkCancellation()
        var turns = context
        turns[turns.count-1].text += try results.context()
        playback.endSearch(results.links)
        // The second call cannot trigger another search.
        return try await Client.answer(config,key:key,turns:turns,
                                       persona:persona + "\n\n" + SearchResults.instructions,extended:extended,update:receive)
    }

    func allowRoute() { send(again:retry,approved:true,withoutWeb:retryWithoutWeb) }
}
