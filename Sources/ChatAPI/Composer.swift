import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct Composer: View {
    @EnvironmentObject var state: ChatState
    var focus: FocusState<Bool>.Binding
    @ObservedObject var speech: SpeechBox
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var document = false
    @State private var photos = false
    @State private var image: PhotosPickerItem?
    @State private var importing = false
    private var expanded: Bool { focus.wrappedValue || state.canSend || speech.recording || importing }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            if !state.files.isEmpty || importing {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        ForEach(state.files) { file in
                            FileBadge(item:file) { state.files.removeAll { $0.id == file.id } }
                        }
                        if importing { ProgressView().padding() }
                    }.padding(.horizontal,12)
                }.padding(.top,10)
            }
            // Keep the same native input mounted as the keyboard appears.
            TextField(state.message,text:$state.draft,axis:.vertical)
                .focused(focus).lineLimit(1...6).font(.system(size:17))
                .onGeometryChange(for:CGRect.self) { $0.frame(in:.global) } action: { frame in
                    if expanded && !frame.isEmpty { state.composerFrame = frame }
                }
                .padding(.horizontal,16).padding(.top,16).padding(.bottom,10)
                .disabled(speech.recording)
                .frame(height:expanded ? nil : 0).clipped()
                .opacity(expanded ? 1 : 0).accessibilityHidden(!expanded)
            HStack(spacing:0) {
                Menu {
                    Button { photos = true } label: { Label("选择照片",systemImage:"photo") }
                    Button { document = true } label: { Label("添加文本文件",systemImage:"doc") }
                    Button { state.show(.models) } label: { Label("模型管理",systemImage:"cpu") }
                    if !state.hasChat {
                        Button { state.temporary.toggle() } label: {
                            Label(state.temporary ? "退出临时聊天" : "临时聊天",systemImage:"eyeglasses")
                        }
                    }
                } label: {
                    Image(systemName:"plus").font(.system(size:21,weight:.medium))
                        .frame(width:45,height:45).contentShape(Rectangle())
                }.foregroundStyle(.primary).accessibilityLabel("添加附件和管理模型")
                if expanded {
                    modelControl
                    Spacer(minLength:0)
                    if focus.wrappedValue && !state.canSend && !speech.recording {
                        RoundAction(name:"keyboard.chevron.compact.down",label:"收起键盘",size:16) { focus.wrappedValue = false }
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        focus.wrappedValue = true
                    } label: {
                        Text(state.message).foregroundStyle(.secondary.opacity(0.8))
                            .font(.system(size:17)).frame(maxWidth:.infinity,minHeight:45,alignment:state.running ? .leading : .center)
                            .padding(.leading,state.running ? 4 : 0)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("输入消息")
                }
                if speech.recording {
                    RoundAction(name:"stop.circle.fill",label:"结束听写",size:29) { speech.stopRecording() }
                        .foregroundStyle(.red)
                } else if !state.canSend || state.running {
                    RoundAction(name:"mic",label:"语音输入",size:21) {
                        focus.wrappedValue = false
                        let original = state.draft
                        speech.toggle { state.draft = original + $0 }
                    }
                }
                if state.running || (state.canSend && !speech.recording) {
                    Button {
                        if state.running { state.stop() }
                        else { focus.wrappedValue = false; state.send() }
                    } label: {
                        Image(systemName:state.running ? "stop.fill" : "arrow.up")
                            .font(.system(size:state.running ? 13 : 18,weight:.bold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(.white).frame(width:32,height:32)
                            .background(LinearGradient(colors:[Color(red:0.05,green:0.75,blue:1),.blue],
                                                       startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                            .frame(width:45,height:45).contentShape(Circle())
                    }
                    .buttonStyle(.plain).disabled(importing && !state.running)
                    .accessibilityLabel(state.running ? "停止生成" : "发送")
                    .transition(reduce ? .opacity : .scale(scale:0.65).combined(with:.opacity))
                }
            }.padding(.horizontal,1).padding(.bottom,expanded ? 1 : 0)
        }
        .frost(expanded ? 23 : 25)
        .padding(.horizontal,expanded ? 12 : 20)
        .padding(.bottom,focus.wrappedValue ? 11 : 0)
        .animation(reduce ? nil : .snappy(duration:0.26),value:expanded)
        .animation(reduce ? nil : .snappy(duration:0.21),value:state.running)
        .animation(reduce ? nil : .snappy(duration:0.18),value:state.canSend)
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
        .fileImporter(isPresented:$document,allowedContentTypes:[.text,.plainText,.json,.sourceCode,.commaSeparatedText,.xml,.data]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom:url)
                defer { try? file.close() }
                let data = try file.read(upToCount:262145) ?? Data()
                guard data.count <= 262144, let text = String(data:data,encoding:.utf8), !text.isEmpty, !text.contains("\0")
                else { throw AppError("请使用不超过 256 KB 的非空 UTF-8 文本，例如 TXT、Markdown 或代码文件。") }
                state.append(PayloadFile(name:url.lastPathComponent,text:text))
            } catch { state.problem = error.localizedDescription }
        }
    }

    @ViewBuilder private var modelControl: some View {
        if let model = state.model {
            Menu {
                Section("切换模型") {
                    ForEach(state.library.models) { option in
                        Button { state.choose(option) } label: {
                            Label(option.label,systemImage:model.id == option.id ? "checkmark" : "cpu")
                        }
                    }
                }
                if model.style != .messages {
                    Section("推理强度") {
                        ForEach(Effort.allCases) { value in
                            Button {
                                var updated = model
                                updated.effort = value
                                if let i = state.library.models.firstIndex(where:{ $0.id == updated.id }) {
                                    state.library.models[i] = updated; state.save()
                                }
                            } label: { Label(value.title,systemImage:model.effort == value ? "checkmark" : "gauge.medium") }
                        }
                    }
                }
                Button { state.show(.models) } label: { Label("模型管理",systemImage:"slider.horizontal.3") }
            } label: {
                HStack(spacing:4) {
                    Text(model.label).fontWeight(.medium).lineLimit(1)
                    if model.effort != .standard && model.style != .messages {
                        Text(model.effort.title).foregroundStyle(.secondary)
                    }
                }.font(.system(size:15)).frame(height:44).padding(.leading,9)
            }.foregroundStyle(.primary).disabled(state.running)
        } else {
            Button("配置模型") { state.show(.models) }.font(.system(size:15,weight:.medium)).padding(.leading,10)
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
    var body: some View {
        HStack(spacing:8) {
            if let data = item.jpeg,let image = UIImage(data:data) {
                Image(uiImage:image).resizable().scaledToFill().frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:9))
            } else {
                Image(systemName:"doc.text").font(.title3).foregroundStyle(.blue)
                Text(item.name).font(.callout).lineLimit(1).truncationMode(.middle).frame(maxWidth:170,alignment:.leading)
            }
            if let remove {
                Button(action:remove) { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("移除附件")
            }
        }.padding(7).background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
    }
}
