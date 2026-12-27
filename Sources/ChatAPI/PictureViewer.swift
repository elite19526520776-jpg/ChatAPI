import SwiftUI

struct PictureViewer: View {
    let original: Data
    let preview: UIImage
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var state: ChatState
    @State private var edited: Data?
    @State private var editedImage: UIImage?
    @State private var showingOriginal = false
    @State private var editing = false
    @State private var attaching = false
    @State private var failure: String?
    @State private var revision = UUID()
    @State private var confirmClose = false

    private var hasUnsavedEdit: Bool { edited != nil }
    private var shown: Data { showingOriginal ? original : (edited ?? original) }
    private var image: UIImage { showingOriginal ? preview : (editedImage ?? preview) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZoomPicture(image:image).id(revision)
            VStack {
                HStack {
                    Button {
                        if hasUnsavedEdit { confirmClose = true } else { dismiss() }
                    } label: {
                        Image(systemName:"xmark").frame(width:44,height:44).background(.black.opacity(0.6),in:Circle())
                    }.accessibilityLabel("关闭图片")
                    Spacer()
                    if edited != nil {
                        Button(showingOriginal ? "查看修改图" : "对比原图") {
                            showingOriginal.toggle()
                            revision = UUID()
                        }.padding(.horizontal,14).frame(height:44).background(.black.opacity(0.65),in:Capsule())
                    }
                }
                Spacer()
                HStack {
                    PictureDownload(data:shown,named:true)
                    Spacer()
                    Button { editing = true } label: {
                        Label("圈选编辑",systemImage:"lasso").frame(minHeight:44)
                    }.disabled(showingOriginal && edited != nil)
                    Spacer()
                    Button { attach() } label: {
                        Image(systemName:"plus.bubble").frame(width:44,height:44)
                    }.disabled(showingOriginal && edited != nil).accessibilityLabel("添加到输入框")
                }
                .disabled(attaching)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal,18).padding(.vertical,5)
                .background(.ultraThinMaterial,in:Capsule())
            }.padding(.horizontal,16).padding(.vertical,6).foregroundStyle(.white)
        }
        .interactiveDismissDisabled(hasUnsavedEdit || attaching)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented:$editing) {
            RegionEditor(data:shown,thumbnail:image) { result in
                if let updated = UIImage(data:result) {
                    edited = result
                    editedImage = updated
                    showingOriginal = false
                    revision = UUID()
                } else { failure = "无法显示编辑结果。" }
            }
        }
        .alert("关闭修改图？",isPresented:$confirmClose) {
            Button("继续查看",role:.cancel) {}
            Button("关闭",role:.destructive) { dismiss() }
        } message: { Text("修改图不会覆盖原图。需要保留时，请先下载或添加到输入框。") }
        .alert("图片",isPresented:Binding(get:{ failure != nil },set:{ if !$0 { failure = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func attach() {
        guard state.files.count < 4 else { failure = "每条消息最多附加 4 个文件。"; return }
        let bytes = shown
        let chatID = state.chat.id
        attaching = true
        Task { @MainActor in
            defer { attaching = false }
            do {
                let jpeg = try await PictureRaster.uploadCopy(bytes)
                guard state.chat.id == chatID, state.files.count < 4 else {
                    failure = "当前对话或附件列表已变化，请重新选择图片。"
                    return
                }
                state.append(PayloadFile(name:"图片-" + String(UUID().uuidString.prefix(6)) + ".jpg",jpeg:jpeg))
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
