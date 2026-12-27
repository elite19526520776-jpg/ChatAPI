import SwiftUI
import LocalAuthentication

enum Panel: String, Identifiable {
    case models, settings, deer, projects, project, files, find, search, archive, voice, folder
    var id: String { rawValue }
}

@MainActor
final class ChatState: ObservableObject {
    @Published var library = Library()
    @Published var chat = ThreadItem()
    @Published var draft = ""
    @Published var files: [PayloadFile] = []
    @Published var panel: Panel?
    @Published var more = false
    @Published var sidebar = false
    @Published var menu = false
    @Published var temporary = false
    @Published var running = false
    @Published var problem: String?
    @Published var loadError: String?
    @Published var destination: UUID?
    var folder = ""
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
    private var queuedChange: (() -> Void)?
    var model: Profile? { library.active }
    var canSend: Bool { !draft.trimmed.isEmpty || !files.isEmpty }
    var hasChat: Bool { !chat.turns.isEmpty }
    var message: String { hasChat ? "发送消息" : "有问题，随便问" }
    var history: [ThreadItem] { library.history.filter { !$0.archived }.sorted { $0.updated > $1.updated } }
    var tint: ColorScheme? { library.appearance == 0 ? nil : (library.appearance == 1 ? .light : .dark) }

    init() { reload() }

    func reload() {
        do { library = try Disk.load(); loadError = nil }
        catch { loadError = "本机记录暂时无法读取，请解锁后重试。原数据已保留。\n" + error.localizedDescription }
    }

    func save() {
        guard loadError == nil else { return }
        do { try Disk.save(library) }
        catch { problem = "未保存本次变动。\n" + error.localizedDescription }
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

    func choose(_ profile: Profile) {
        library.selected = profile.id
        save()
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
            self.speech.stopAll()
            self.draft = ""
            self.files = []
            self.temporary = privateMode
            self.more = false
            self.lastSent = nil
            self.chat = item
            if let id = item.modelID, self.library.models.contains(where:{ $0.id == id }) {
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

    func start(deer: Bool = false, privateMode: Bool = false, project: String? = nil) {
        change(to:ThreadItem(project:project,deer:deer),privateMode:privateMode)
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
            self.chat.locked.toggle()
            self.record(touch:false)
            if self.chat.locked { self.reset(); self.notify("聊天已锁定") }
        }
    }

    func reset() {
        stop()
        speech.stopAll()
        more = false; menu = false; sidebar = false; panel = nil
        queuedChange = nil; confirmReplace = false
        draft = ""; files = []; temporary = false; chat = ThreadItem()
        confirmDelete = false; askTitle = false; confirmRoute = false
        newTitle = ""
        folder = ""
        lastSent = nil
        playback.clear()
        destination = nil
    }

    func deleteCurrent() {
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

    func send(again: Bool = false, approved: Bool = false) {
        guard !running, (again ? hasChat : canSend) else { return }
        speech.stopAll()
        guard let config = model else { show(.models); return }
        guard let endpoint = try? config.endpoint() else { show(.models); return }
        if !approved, let last = chat.route, last != endpoint.absoluteString {
            retry = again
            confirmRoute = true
            return
        }
        let key: String
        do { key = try KeyStore.apiKey(config.id) }
        catch { problem = error.localizedDescription; return }
        if again {
            lastSent = nil
            if chat.turns.last?.user == false { chat.turns.removeLast() }
            guard chat.turns.last?.user == true else { return }
        } else {
            if chat.turns.isEmpty {
                let line = draft.trimmed.split(separator:"\n").first.map(String.init) ?? files.first?.name ?? "新聊天"
                chat.title = String(line.prefix(24))
            }
            chat.turns.append(Turn(user:true,text:draft.trimmed,files:files))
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
        let persona = chat.deer ? library.persona : ""
        let index = chat.turns.count
        chat.turns.append(Turn(user:false,text:"",model:config.label))
        job = Task { [weak self] in
            do {
                let response = try await Client.answer(config,key:key,turns:context,persona:persona) { [weak self] packet in
                    guard let self, self.jobID == tag else { return }
                    self.playback.receive(packet)
                }
                guard let self, self.jobID == tag else { return }
                try await self.playback.settle()
                guard self.jobID == tag else { return }
                self.chat.turns[index] = self.playback.finish(self.chat.turns[index])
                self.chat.turns[index].text = response
                if self.panel == .voice { self.speech.read(response) }
            } catch {
                guard let self, self.jobID == tag else { return }
                self.chat.turns[index] = self.playback.finish(self.chat.turns[index])
                self.chat.turns[index].note = error.localizedDescription
            }
            guard let self, self.jobID == tag else { return }
            self.running = false
            self.playback.clear()
            self.jobID = nil
            self.job = nil
            self.record()
        }
    }

    func allowRoute() { send(again:retry, approved:true) }
}
