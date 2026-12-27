import SwiftUI

struct RegionEditor: View {
    let data: Data
    let thumbnail: UIImage
    let finished: (Data) -> Void
    @EnvironmentObject private var state: ChatState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool
    @State private var regions: [PictureRegion] = []
    @State private var path: [CGPoint] = []
    @State private var instruction = ""
    @State private var status = ""
    @State private var issue: String?
    @State private var active: Task<Void,Never>?
    @State private var asking = false
    @State private var local = false
    @State private var current = UUID()
    @State private var strokeSize: CGSize?
    private var drawingEnabled: Bool { !typing && active == nil }
    private var service: MediaService? {
        guard let s = state.library.media?.image, s.enabled else { return nil }
        return try? s.editingService()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing:12) {
                if active != nil {
                    Spacer()
                    ImageGenerationView(status:status).padding(.horizontal)
                    Spacer()
                    Button("停止等待",role:.cancel) { stop() }.buttonStyle(.bordered)
                    Text("已提交的任务可能继续运行。").font(.caption).foregroundStyle(.secondary)
                } else {
                    if !typing {
                        HStack {
                            Text(regions.isEmpty ? "在图片上圈出要修改的区域" : "已圈选 \(regions.count) 处")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Button { if !regions.isEmpty { regions.removeLast() } } label: {
                                Image(systemName:"arrow.uturn.backward").frame(width:40,height:40)
                            }.accessibilityLabel("撤销上一次圈画").disabled(regions.isEmpty)
                            Button("清空") { regions.removeAll() }.disabled(regions.isEmpty)
                        }.padding(.horizontal)
                    }
                    canvas
                    if !typing {
                        Picker("编辑方式",selection:$local) {
                            Text("AI 局部编辑").tag(false)
                            Text("本机马赛克").tag(true)
                        }.pickerStyle(.segmented).padding(.horizontal)
                    }
                    if !local {
                        TextField("例如，把圈里的红花换成白色郁金香",text:$instruction,axis:.vertical)
                            .focused($typing).lineLimit(1...4)
                            .padding(13).background(.quaternary,in:RoundedRectangle(cornerRadius:16))
                            .padding(.horizontal)
                        if !typing {
                            if let service {
                                Text(service.model + " · " + (URL(string:service.endpoint)?.host ?? ""))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            } else {
                                Text("请在「设置 → 生成接口 → 生图」启用生图并配置局部编辑地址。")
                                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                            }
                        }
                    }
                    HStack {
                        if typing { Button("收起键盘") { typing = false } }
                        Button {
                            typing = false
                            if local { start(nil) } else { asking = true }
                        } label: {
                            Text(local ? "应用马赛克" : "生成修改图").frame(maxWidth:.infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(regions.isEmpty || (!local && (instruction.trimmed.isEmpty || service == nil)))
                    }.padding(.horizontal)
                }
            }
            .padding(.bottom,10)
            .navigationTitle("圈选编辑").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { stop(); dismiss() } }
            }
        }
        .interactiveDismissDisabled(active != nil)
        .alert("提交局部编辑？",isPresented:$asking) {
            Button("取消",role:.cancel) {}
            Button("确认提交") { if let service { start(service) } }
        } message: {
            Text("将向 \(URL(string:service?.endpoint ?? "")?.host ?? "生成服务") 发送整张图片、选区蒙版和修改要求，可能计费。原图会保留。")
        }
        .alert("编辑图片",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(issue ?? "") }
        .onDisappear { stop() }
    }

    private var canvas: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / max(1,thumbnail.size.width),geo.size.height / max(1,thumbnail.size.height))
            let fitted = CGSize(width:max(1,thumbnail.size.width * scale),height:max(1,thumbnail.size.height * scale))
            ZStack {
                Image(uiImage:thumbnail).resizable().scaledToFit()
                Canvas { context,size in
                    var marks = regions
                    if !path.isEmpty { marks.append(PictureRegion(points:path)) }
                    for mark in marks {
                        let p = Path(mark.path(in:size))
                        context.fill(p,with:.color(.cyan.opacity(0.30)),style:FillStyle(eoFill:true))
                        context.stroke(p,with:.color(.black.opacity(0.5)),lineWidth:3.5)
                        context.stroke(p,with:.color(.white),style:StrokeStyle(lineWidth:2,lineJoin:.round,dash:[6,3]))
                    }
                }.allowsHitTesting(false)
            }
            .frame(width:fitted.width,height:fitted.height)
            .clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .onChanged { value in
                    guard drawingEnabled else { return }
                    if strokeSize == nil { strokeSize = fitted; path = [] }
                    guard strokeSize == fitted, path.count < 4096 else { return }
                    let next = CGPoint(x:min(1,max(0,value.location.x / fitted.width)),
                                       y:min(1,max(0,value.location.y / fitted.height)))
                    if let last = path.last, hypot((next.x-last.x)*fitted.width,(next.y-last.y)*fitted.height) < 1 { return }
                    path.append(next)
                }.onEnded { _ in
                    defer { path = []; strokeSize = nil }
                    let selection = PictureRegion(points:path)
                    guard drawingEnabled, strokeSize == fitted, selection.hasArea else { return }
                    if regions.count < 24 { regions.append(selection) }
                    else { issue = "每次最多圈选 24 处。" }
                })
            .onChange(of:typing) { _,_ in path = []; strokeSize = nil }
            .onChange(of:fitted) { _,_ in path = []; strokeSize = nil }
            .position(x:geo.size.width/2,y:geo.size.height/2)
            .accessibilityLabel("图片画布，拖动圈选，松手自动闭合")
        }
        .background(.black.opacity(0.06))
    }

    private func stop() {
        current = UUID()
        active?.cancel()
        active = nil
    }

    private func start(_ target: MediaService?) {
        guard active == nil, !regions.isEmpty else { return }
        let token = UUID()
        current = token
        status = "正在处理选区"
        let marks = regions
        let prompt = instruction.trimmed
        active = Task { @MainActor in
            defer { if current == token { active = nil } }
            do {
                var replacement: Data?
                if let target {
                    let secret = target.auth == .none ? nil : try KeyStore.get(MediaKind.image.keyAccount)
                    let key = secret.map { String(decoding:$0,as:UTF8.self) } ?? ""
                    let inputs = try await PictureRaster.inputs(data,regions:marks)
                    try Task.checkCancellation()
                    let req = try target.maskedRequest(key:key,input:inputs.0,mask:inputs.1,instruction:prompt)
                    let result = try await MediaClient.perform(.image,service:target,key:key,create:req) { label in
                        if current == token { status = label }
                    }
                    guard case .image(let bytes) = result else { throw AppError("没有收到编辑后的图片。") }
                    replacement = bytes
                }
                try Task.checkCancellation()
                status = "正在合成选区"
                let output = try await PictureRaster.merge(data,replacement:replacement,regions:marks)
                guard current == token, !Task.isCancelled else { return }
                finished(output)
                dismiss()
            } catch {
                if current == token && !Task.isCancelled {
                    issue = (error as? AppError)?.text ?? "处理图片失败，请检查局部编辑接口和网络。"
                }
            }
        }
    }
}
