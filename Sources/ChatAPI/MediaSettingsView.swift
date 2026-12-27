import SwiftUI

struct MediaSettingsView: View {
    @EnvironmentObject private var state: ChatState
    private var settings: MediaSettings { state.library.media ?? MediaSettings() }

    var body: some View {
        Form {
            Section {
                ForEach(MediaKind.allCases) { kind in
                    let service = settings[kind]
                    NavigationLink {
                        MediaServiceEditor(kind:kind,service:service)
                    } label: {
                        HStack(spacing:12) {
                            Image(systemName:kind.symbol).font(.title3.weight(.medium))
                                .foregroundStyle(kind == .image ? Color.indigo : .teal)
                                .frame(width:34,height:34)
                                .background((kind == .image ? Color.indigo : .teal).opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                            VStack(alignment:.leading,spacing:3) {
                                Text(kind.title)
                                Text(service.model.isEmpty ? "配置独立接口和模型" : service.model)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(service.enabled ? "已开启" : "关闭").font(.subheadline)
                                .foregroundStyle(service.enabled ? Color.green : Color.secondary)
                        }.padding(.vertical,4)
                    }
                }
            } header: { Text("生成服务") } footer: {
                Text("两项均默认关闭。启用自定义生图后，普通对话优先使用这里的接口，暂停主模型自带的生图工具。")
            }
            Section {
                Picker("调用方式",selection:Binding(get:{ settings.routing },set:{ value in
                    var next = settings
                    next.routing = value
                    state.library.media = next
                    state.save()
                })) {
                    ForEach(MediaSettings.Routing.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.disabled(state.running)
            } header: { Text("由当前主模型决定") } footer: {
                Text("支持 Chat Completions、Responses 和 Messages 的工具调用。主模型不支持工具时选 JSON 兼容模式。开启后每轮文字聊天会额外请求一次主模型，可能计费。强制联网、纯附件、超过 16 KB 的消息和语音对话跳过判断。")
            }
            Section("使用方式") {
                Text("直接发送「画一张雨后的街景」或「生成一段海浪拍岸的视频」。确认提示词后，客户端才会请求对应的生成服务。")
                Text("每轮最多提交一项任务。文生图和文生视频仅发送提示词与配置参数。提交局部编辑时，服务商还会收到整张图片、编辑要求和选区蒙版。停止等待不会撤销服务商已经接收的任务。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("生成接口").navigationBarTitleDisplayMode(.inline)
    }
}

private struct MediaServiceEditor: View {
    let kind: MediaKind
    @State var service: MediaService
    @EnvironmentObject private var state: ChatState
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var loaded = false
    @State private var issue: String?
    @State private var cleared = false
    @State private var advanced = false

    init(kind: MediaKind,service: MediaService) {
        self.kind = kind
        _service = State(initialValue:service)
    }

    private var example: String { "https://example.com/v1/" + kind.path }
    private var failure: Binding<Bool> { Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } }) }

    var body: some View {
        Form {
            Section {
                Toggle("允许主模型调用" + kind.title,isOn:$service.enabled)
            } footer: { Text("接口独立配置，普通聊天与 Agent 共用。") }
            Section {
                field("完整生成地址",example,$service.endpoint)
                    .keyboardType(.URL)
                    .onChange(of:service.endpoint) { old,new in
                        if loaded && old.trimmed != new.trimmed && !key.isEmpty {
                            key = ""
                            cleared = true
                        }
                    }
                field("生成模型 ID","服务商提供的模型名称",$service.model)
                Picker("认证方式",selection:$service.auth) {
                    ForEach(MediaService.Auth.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                if service.auth != .none {
                    SecureField("生成服务 API Key",text:$key).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if cleared && key.isEmpty { Text("地址已更改，请重新填写密钥。").font(.caption).foregroundStyle(.orange) }
                }
                Picker("请求格式",selection:$service.format) {
                    ForEach(MediaService.Format.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
            } header: { Text("服务商") } footer: {
                Text("填写完整 HTTPS 路径。密钥存入本机钥匙串。选择「无需密钥」并保存会移除此项密钥。")
            }
            if kind == .image {
                Section {
                    field("局部编辑地址（可选）","https://example.com/v1/images/edits",
                          Binding(get:{ service.editEndpoint ?? "" },set:{ service.editEndpoint = $0 }))
                        .keyboardType(.URL)
                    field("编辑模型 ID（可选）","默认使用生图模型",
                          Binding(get:{ service.editModel ?? "" },set:{ service.editModel = $0 }))
                } header: { Text("圈选编辑") } footer: {
                    Text("生图路径以 /images/generations 结尾时自动推导 /images/edits。自定义地址须与生图接口同域、同端口，使用相同的密钥。编辑服务需支持 image 和 mask 表单上传。")
                }
            }
            Section {
                field("尺寸（可选）",kind == .image ? "1024x1024" : "1280x720",$service.size)
                if kind == .video { field("时长（秒，可选）","例如 4",$service.seconds).keyboardType(.numberPad) }
                DisclosureGroup("异步任务和附加参数",isExpanded:$advanced) {
                    field("查询地址","生成地址/{id}",$service.statusURL)
                    field("下载地址","生成地址/{id}/content",$service.contentURL)
                    Text("留空按上方规则拼接。自定义地址需包含 {id}，并与生成地址同域、同端口。").font(.footnote).foregroundStyle(.secondary)
                    field("附加 JSON 参数",#"{"quality":"high"}"#,$service.extra).font(.system(.body,design:.monospaced))
                    Text("不要在参数里填写密钥。尺寸和秒数会覆盖同名字段。").font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("生成参数") } footer: {
                Text("参数请以服务商文档为准。图片上限 10 MB，视频上限 20 MB。")
            }
            Section {
                Button("保存配置",action:store).disabled(!loaded || state.running)
                if state.running { Text("请在当前回复结束后保存。").font(.footnote) }
            }
        }
        .navigationTitle(kind.title + "接口").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar { ToolbarItem(placement:.confirmationAction) {
            Button("保存",action:store).disabled(!loaded || state.running)
        } }
        .onAppear {
            guard !loaded else { return }
            do {
                if let bytes = try KeyStore.get(kind.keyAccount) { key = String(decoding:bytes,as:UTF8.self) }
                loaded = true
            } catch { issue = error.localizedDescription }
        }
        .alert("请检查配置",isPresented:failure) { Button("好",role:.cancel) {} } message: { Text(issue ?? "") }
    }

    private func field(_ label: String,_ hint: String,_ value: Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(hint,text:value,axis:.vertical).lineLimit(1...7)
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel(label)
        }.padding(.vertical,4)
    }

    private func store() {
        guard loaded, !state.running else { return }
        do {
            service.endpoint = service.endpoint.trimmed
            service.model = service.model.trimmed
            let secret = service.auth == .none ? "" : key.trimmed
            guard secret.isEmpty || !service.endpoint.isEmpty else { throw AppError("请先填写生成地址。") }
            _ = try service.options()
            if kind == .image, service.editEndpoint?.trimmed.isEmpty == false {
                _ = try service.editingService()
            }
            if service.enabled {
                try service.validate(kind)
                _ = try service.request(kind:kind,key:secret,prompt:"check")
            } else if !service.endpoint.isEmpty { _ = try service.createURL() }
            var next = state.library
            var settings = next.media ?? MediaSettings()
            settings[kind] = service
            next.media = settings
            let previous = try KeyStore.get(kind.keyAccount)
            try KeyStore.put(kind.keyAccount,secret.isEmpty ? nil : Data(secret.utf8))
            do { try Disk.save(next) }
            catch { try KeyStore.put(kind.keyAccount,previous); throw error }
            state.library = next
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct MediaApprovalCard: View {
    @EnvironmentObject private var state: ChatState
    let proposal: MediaProposal
    @State private var prompt: String
    init(_ proposal: MediaProposal) {
        self.proposal = proposal
        _prompt = State(initialValue:proposal.prompt)
    }
    var body: some View {
        let target = state.library.media?[proposal.kind]
        VStack(alignment:.leading,spacing:12) {
            Label("确认" + proposal.kind.title,systemImage:proposal.kind.symbol).font(.headline)
            Text((target?.model ?? "") + " · " + (URL(string:target?.endpoint ?? "")?.host ?? ""))
                .font(.subheadline).foregroundStyle(.secondary)
            TextField("生成提示词",text:$prompt,axis:.vertical)
                .lineLimit(2...7).padding(12).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
                .accessibilityLabel("可编辑的生成提示词")
            if prompt.utf8.count > 16000 { Text("提示词过长，请缩短到 16 KB 以内。").font(.caption).foregroundStyle(.red) }
            if let service = target {
                let fields = [service.size,service.seconds.isEmpty ? "" : service.seconds + " 秒"].filter { !$0.isEmpty }
                if !fields.isEmpty { Text(fields.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary) }
            }
            Text("将向上方服务提交提示词和生成参数，可能计费。").font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("取消") { state.answerMedia(proposal.id,prompt:nil) }
                    .buttonStyle(.bordered)
                Spacer()
                Button("确认生成") { state.answerMedia(proposal.id,prompt:prompt.trimmed) }
                    .buttonStyle(.borderedProminent)
                    .disabled(prompt.trimmed.isEmpty || prompt.utf8.count > 16000)
            }.controlSize(.large)
        }.padding(16).background(.regularMaterial,in:RoundedRectangle(cornerRadius:22,style:.continuous))
    }
}
