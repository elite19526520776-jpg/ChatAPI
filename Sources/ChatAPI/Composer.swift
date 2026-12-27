import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

struct Composer: View {
    @EnvironmentObject var state: ChatState
    var focus: FocusState<Bool>.Binding
    @ObservedObject var speech: SpeechBox
    let showEffort: () -> Void
    let showModels: () -> Void
    let obscured: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var cameraOpen = false
    @State private var cameraThread: UUID?
    @State private var captured: Result<UIImage,AppError>?
    @State private var resumeInput = false
    @State private var document = false
    @State private var photos = false
    @State private var image: PhotosPickerItem?
    @State private var importing = false
    @GestureState private var swipe = InputSwipe.pending
    private var expanded: Bool { focus.wrappedValue || state.writingMemory || state.canSend || speech.recording || importing }

    // Narrow widths get a second controls row so model and skill names never
    // compete with the send button. The editable field keeps its identity.
    @State private var availableWidth: CGFloat = 360
    private var stacked: Bool {
        state.inAgent && !state.writingMemory && (availableWidth < 342 || typeSize.isAccessibilitySize)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            if !state.files.isEmpty || importing {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:8) {
                        ForEach(state.files) { file in
                            FileBadge(item:file) { state.files.removeAll { $0.id == file.id } }
                        }
                        if importing { ProgressView().padding() }
                    }.padding(.horizontal,12)
                }.padding(.top,12)
            }
            if state.writingMemory {
                Button { state.writingMemory = false } label: {
                    Label("写入记忆 · 本次保存不发给模型",systemImage:"brain.head.profile")
                    Image(systemName:"xmark.circle.fill")
                }
                .font(.footnote.weight(.medium)).buttonStyle(.plain).foregroundStyle(.indigo)
                .padding(.horizontal,12).frame(minHeight:34).background(Color.indigo.opacity(0.1),in:Capsule())
                .padding(.leading,12).padding(.top,10).accessibilityHint("轻点退出记忆输入")
            }
            // Keep the same native input mounted as the keyboard appears.
            TextField(state.message,text:$state.draft,axis:.vertical)
                .focused(focus).lineLimit(1...6)
                .textFieldStyle(.plain).font(.body).tint(.blue)
                .accessibilityLabel(state.message)
                .onGeometryChange(for:CGRect.self) { $0.frame(in:.global) } action: { frame in
                    if expanded && !frame.isEmpty { state.composerFrame = frame }
                }
                .padding(.horizontal,17)
                .padding(.top,state.files.isEmpty && !state.writingMemory && !importing ? 15 : 10)
                .padding(.bottom,7)
                .disabled(speech.recording)
                .frame(height:expanded ? nil : 0).clipped()
                .opacity(expanded ? 1 : 0).accessibilityHidden(!expanded)
            if stacked, let mode = state.chat.agent {
                HStack(spacing:6) {
                    if expanded { modelControl }
                    Spacer(minLength:0)
                    SkillChoice(mode:mode).layoutPriority(1)
                }
                .padding(.horizontal,12)
            }
            HStack(spacing:0) {
                Menu {
                    if !state.writingMemory {
                        Button(action:takePhoto) { Label("拍照",systemImage:"camera") }
                            .disabled(importing || speech.recording || cameraThread != nil)
                        Button { photos = true } label: { Label("选择照片",systemImage:"photo") }
                        Button { document = true } label: { Label("添加文件",systemImage:"doc") }
                    }
                    Button { state.show(.models) } label: { Label("模型管理",systemImage:"cpu") }
                    if !state.writingMemory {
                        Button { state.show(.media) } label: { Label("生成接口",systemImage:"photo.on.rectangle.angled") }
                    }
                    if !state.writingMemory {
                        Menu {
                            Picker("当前聊天的联网方式",selection:$state.searchMode) {
                                ForEach(SearchMode.allCases) { item in
                                    Label(item.title,systemImage:item.symbol).tag(item)
                                }
                            }
                            Section {
                                Text(state.usesProviderSearch && state.searchMode == .automatic
                                    ? "当前模型使用服务商内置搜索" : "优先 Google，失败时使用 Bing")
                                Button { state.show(.web) } label: { Label("联网搜索设置",systemImage:"gearshape") }
                            }
                        } label: {
                            Label("联网搜索 · " + state.searchMode.title,systemImage:"globe")
                        }
                    }
                    if state.canUsePreferences {
                        Button {
                            state.writingMemory = true
                            focus.wrappedValue = true
                        } label: { Label("写入记忆",systemImage:"plus.circle") }
                            .disabled(state.running || state.writingMemory || !state.files.isEmpty || importing)
                        Button { state.show(.memories) } label: { Label("管理记忆",systemImage:"brain.head.profile") }
                    }
                    if !state.hasChat && !state.writingMemory {
                        Button { state.temporary.toggle() } label: {
                            Label(state.temporary ? "退出临时聊天" : "临时聊天",systemImage:"eyeglasses")
                        }
                    }
                } label: {
                    ComposerGlyph(kind:.add)
                }.buttonStyle(.plain).foregroundStyle(.primary).accessibilityLabel("拍照、添加附件、联网搜索和管理模型")
                if expanded {
                    if state.writingMemory {
                        Text("\(state.draft.trimmed.count) / 300").font(.caption.monospacedDigit())
                            .foregroundStyle(state.draft.trimmed.count > 300 ? Color.red : Color.secondary)
                    } else {
                        if !stacked { modelControl.lineLimit(1).layoutPriority(-1) }
                    }
                    Spacer(minLength:0)
                } else {
                    Button { focus.wrappedValue = true } label: {
                        ViewThatFits(in:.horizontal) {
                            Text(state.message).fixedSize(horizontal:true,vertical:false)
                            Text("发消息").fixedSize(horizontal:true,vertical:false)
                            Text("消息").minimumScaleFactor(0.8)
                        }
                        .lineLimit(1).foregroundStyle(.secondary)
                        .font(.body)
                        .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                        .padding(.leading,7)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("输入消息")
                        .accessibilityHint("轻点或向上滑动打开键盘")
                }
                if let mode = state.chat.agent,!state.writingMemory,!stacked {
                    SkillChoice(mode:mode).frame(maxWidth:122).fixedSize(horizontal:true,vertical:false)
                        .padding(.leading,3).layoutPriority(1)
                }
                if speech.recording {
                    Button { speech.stopRecording() } label: { ComposerGlyph(kind:.recording) }
                        .buttonStyle(ComposerPress()).accessibilityLabel("结束听写")
                } else if !state.running && !state.canSend {
                    Button {
                        focus.wrappedValue = false
                        let original = state.draft
                        speech.toggle { state.draft = original + $0 }
                    } label: { ComposerGlyph(kind:.voice) }
                    .buttonStyle(ComposerPress()).accessibilityLabel("语音输入")
                }
                if state.running || (state.canSend && !speech.recording) {
                    Button {
                        if state.running { state.stop() }
                        else { focus.wrappedValue = false; state.send() }
                    } label: {
                        ComposerGlyph(kind:state.running ? .stop : (state.writingMemory ? .save : .send))
                    }
                    .buttonStyle(ComposerPress()).disabled(importing && !state.running)
                    .accessibilityLabel(state.running ? "停止生成" : (state.writingMemory ? "保存到记忆" : "发送"))
                    .transition(reduce ? .opacity : .scale(scale:0.65).combined(with:.opacity))
                }
            }
            .padding(.horizontal,7)
            .padding(.top,expanded || stacked ? 0 : 6)
            .padding(.bottom,6)
        }
        .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width in
            if width > 0 { availableWidth = width }
        }
        .contentShape(RoundedRectangle(cornerRadius:28,style:.continuous))
        .simultaneousGesture(keyboardGesture)
        .onChange(of:swipe) { _,step in setKeyboard(step) }
        .modifier(ComposerSurface(expanded:expanded,focused:focus.wrappedValue,
                                   generating:state.running,
                                   visible:!obscured && !state.sidebar && !state.menu && state.panel == nil &&
                                           !cameraOpen && !document && !photos && state.automaticPreview == nil))
        .padding(.bottom,focus.wrappedValue ? 10 : 0)
        .animation(reduce ? nil : .snappy(duration:0.26),value:expanded)
        .animation(reduce ? nil : .snappy(duration:0.21),value:state.running)
        .animation(reduce ? nil : .snappy(duration:0.18),value:state.canSend)
        .animation(reduce ? nil : .smooth(duration:0.2),value:state.writingMemory)
        .fullScreenCover(isPresented:$cameraOpen,onDismiss:finishCamera) {
            DraftCamera { photo in
                captured = photo
                cameraOpen = false
            }.ignoresSafeArea()
        }
        .onChange(of:state.chat.id) { _,_ in
            if cameraThread != nil {
                cameraOpen = false
                clearCamera()
            }
        }
        .photosPicker(isPresented:$photos,selection:$image,matching:.images)
        .onChange(of:image) { _, value in
            guard let value else { return }
            let id = state.chat.id
            importing = true
            Task {
                defer { importing = false; image = nil }
                do {
                    guard let bytes = try await value.loadTransferable(type:Data.self) else {
                        throw AppError("照片读取失败。")
                    }
                    let file = try await Task.detached { try Self.photo(bytes) }.value
                    if state.chat.id == id { state.append(file) }
                } catch { state.problem = error.localizedDescription }
            }
        }
        .fileImporter(isPresented:$document,allowedContentTypes:[.data]) { result in
            guard case .success(let url) = result else {
                if case .failure(let error) = result,(error as NSError).code != NSUserCancelledError {
                    state.problem = error.localizedDescription
                }
                return
            }
            let id = state.chat.id
            importing = true
            Task {
                defer { importing = false }
                do {
                    let file = try await Task.detached { try Self.readFile(url) }.value
                    if state.chat.id == id { state.append(file) }
                } catch { if state.chat.id == id { state.problem = error.localizedDescription } }
            }
        }
    }

    private func takePhoto() {
        guard !state.takingPhoto, !state.writingMemory, !importing, !speech.recording else { return }
        guard state.files.count < 4 else { state.problem = "每条消息最多附加 4 个文件。"; return }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            state.problem = "设备的相机不可用，请选择已有照片。"
            return
        }
        let thread = state.chat.id
        cameraThread = thread
        state.takingPhoto = true
        resumeInput = focus.wrappedValue
        Task { @MainActor in
            let status = AVCaptureDevice.authorizationStatus(for:.video)
            let allowed = status == .notDetermined ? await AVCaptureDevice.requestAccess(for:.video) : status == .authorized
            guard cameraThread == thread else { return }
            guard allowed else {
                clearCamera()
                state.problem = "无法使用相机，请在系统设置中允许 ChatAPI 使用相机。"
                return
            }
            guard thread == state.chat.id, !state.writingMemory, !state.sidebar, !state.trackingHistory,
                  state.panel == nil, state.automaticPreview == nil, !speech.recording,
                  !state.more, UIApplication.shared.applicationState != .background else {
                clearCamera()
                return
            }
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                clearCamera()
                state.problem = "相机暂时不可用，请稍后再试。"
                return
            }
            focus.wrappedValue = false
            cameraOpen = true
        }
    }

    private func clearCamera() {
        cameraThread = nil
        state.takingPhoto = false
        resumeInput = false
        captured = nil
    }

    private func finishCamera() {
        guard let thread = cameraThread else { return }
        let result = captured
        let restore = resumeInput
        captured = nil
        guard state.chat.id == thread, !state.writingMemory else { clearCamera(); return }
        if restore && !state.more && !state.sidebar && state.panel == nil { focus.wrappedValue = true }
        guard let result else { clearCamera(); return }
        importing = true
        Task { @MainActor in
            defer {
                importing = false
                if cameraThread == thread { clearCamera() }
            }
            do {
                let photo = try result.get()
                let file = try await Task.detached(priority:.userInitiated) {
                    try DraftCamera.attachment(photo)
                }.value
                guard cameraThread == thread, state.chat.id == thread, !state.writingMemory else { return }
                state.append(file)
            } catch {
                if cameraThread == thread, state.chat.id == thread { state.problem = error.localizedDescription }
            }
        }
    }

    // Global deltas stay stable as the bar moves with the keyboard. Decide once
    // per touch, leaving short taps, horizontal attachment drags and menus alone.
    private enum InputSwipe {
        case pending, vertical, ignored, show, hide

        mutating func update(_ delta: CGSize) {
            if self == .pending {
                self = abs(delta.height) > abs(delta.width) * 1.25 ? .vertical : .ignored
            }
            guard self == .vertical else { return }
            if delta.height >= 18 { self = .hide }
            else if delta.height <= -18 { self = .show }
        }
    }

    private func setKeyboard(_ step: InputSwipe) {
        guard !speech.recording else { return }
        if step == .hide && focus.wrappedValue { focus.wrappedValue = false }
        if step == .show && !focus.wrappedValue { focus.wrappedValue = true }
    }

    private var keyboardGesture: some Gesture {
        DragGesture(minimumDistance:7,coordinateSpace:.global)
            .updating($swipe) { value,step,transaction in
                transaction.animation = nil
                step.update(value.translation)
            }
            .onEnded { value in
                // A quick flick may cross the threshold only on the final event.
                var final = swipe
                final.update(value.translation)
                setKeyboard(final)
            }
    }

    nonisolated private static func readFile(_ url: URL) throws -> PayloadFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = ReplyFile.safeName(url.lastPathComponent)
        let ext = (name as NSString).pathExtension.lowercased()
        let isPhoto = ReplyFile.pictures.contains(ext)
        let isDocument = ReplyFile.office[ext] != nil
        let limit = isPhoto || isDocument ? ReplyFile.byteLimit : 262144
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        var data = Data()
        while let part = try file.read(upToCount:65536),!part.isEmpty {
            guard data.count + part.count <= limit else {
                throw AppError(limit == 262144 ? "请使用 256 KB 以内的文本，或 12 MB 以内的 PDF、Office 文档和图片。" : "单个文件请控制在 12 MB 以内。")
            }
            data.append(part)
        }
        guard !data.isEmpty else { throw AppError("无法添加空文件。") }
        if isPhoto {
            var photo = try Self.photo(data)
            photo.name = (name as NSString).deletingPathExtension + ".jpg"
            return photo
        }
        if isDocument { return PayloadFile(name:name,document:data) }
        guard let text = String(data:data,encoding:.utf8),!text.contains("\0") else {
            throw AppError("支持 PDF、Word、Excel、PowerPoint、图片和 UTF-8 文本。")
        }
        return PayloadFile(name:name,text:text)
    }

    @ViewBuilder private var modelControl: some View {
        if let model = state.model {
            let effort = state.effort(for:model)
            Button(action:showEffort) {
                HStack(spacing:5) {
                    Text(model.selectorShortName)
                        .font(.system(size:14,weight:.semibold))
                        .truncationMode(.middle).minimumScaleFactor(0.82)
                    Text(effort.title)
                        .font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                        .minimumScaleFactor(0.82).layoutPriority(1)
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .lineLimit(1)
                .padding(.horizontal,10).frame(height:32)
                .background(.primary.opacity(0.055),in:Capsule())
                .frame(minWidth:44,minHeight:44,alignment:.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(ComposerPress()).foregroundStyle(.primary)
            .disabled(state.running || speech.recording || importing)
            .accessibilityLabel("模型和思考强度")
            .accessibilityValue(model.selectorName + "，" + effort.title)
            .accessibilityHint("轻点调整思考强度，再点模型名称切换模型")
            .accessibilityAction(named:"选择模型",showModels)
        } else {
            Button { state.show(.models) } label: {
                Text("配置模型").font(.system(size:14,weight:.medium))
                    .lineLimit(1).minimumScaleFactor(0.84)
                    .padding(.horizontal,10).frame(height:32)
                    .background(.primary.opacity(0.055),in:Capsule())
                    .frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(ComposerPress())
            .disabled(state.running || speech.recording || importing)
        }
    }

    nonisolated static func photo(_ data: Data) throws -> PayloadFile {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { throw AppError("无法读取照片。") }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:1536
        ]
        guard let raster = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              let bytes = UIImage(cgImage:raster).jpegData(compressionQuality:0.78), bytes.count < 3_145_728 else {
            throw AppError("照片过大或格式不支持。")
        }
        return PayloadFile(name:"照片.jpg",jpeg:bytes)
    }
}

struct FileBadge: View {
    let item: PayloadFile
    var remove: (() -> Void)?
    @State private var selected: ReplyFile?
    var body: some View {
        HStack(spacing:8) {
            PreviewTrigger(isPicture:item.jpeg != nil || item.preview.isPicture,
                           action:{ selected = item.preview }) {
                HStack(spacing:8) {
                    if let data = item.jpeg,let image = UIImage(data:data) {
                        Image(uiImage:image).resizable().scaledToFill().frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:9))
                    } else {
                        Image(systemName:"doc.text").font(.title3).foregroundStyle(.blue)
                        VStack(alignment:.leading,spacing:3) {
                            Text(item.name).font(.callout).lineLimit(1).truncationMode(.middle)
                            Text("轻点预览").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:170,alignment:.leading)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("预览 " + item.name)
            if let remove {
                Button(action:remove) { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("移除附件")
            }
        }.padding(7).background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
            .fullScreenCover(item:$selected) { file in DocumentViewer(file:file) }
    }
}
