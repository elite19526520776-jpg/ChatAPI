import SwiftUI
import QuickLook
import UniformTypeIdentifiers

private struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    var bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw AppError("无法读取文件") }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:bytes)
    }
}

struct DocumentViewer: View {
    let file: ReplyFile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo:.body) private var size: CGFloat = 17
    @State private var copy: PreviewCopy?
    @State private var issue: String?
    @State private var exporting = false
    @State private var raw = false
    @State private var text: String?
    @State private var prepared = false
    @State private var rasterPreview: UIImage?
    @State private var rasterFailed = false

    private var type: UTType { UTType(filenameExtension:file.ext) ?? .data }
    private var canRenderText: Bool { (file.data?.count ?? 0) <= 320_000 }
    private var markdown: Bool { ["md","markdown"].contains(file.ext) }
    private var visual: VisualSpec.Kind? {
        switch file.ext {
        case "htm","html": return .html
        case "svg": return .svg
        case "mermaid","mmd": return .mermaid
        default: return nil
        }
    }

    @ViewBuilder var body: some View {
        if ReplyFile.pictures.contains(file.ext), let data = file.data, !rasterFailed {
            if let rasterPreview { PictureViewer(original:data,preview:rasterPreview) }
            else {
                ProgressView("正在打开图片").task {
                    do {
                        let image = try await PictureRaster.thumbnailForEditing(data)
                        if !Task.isCancelled { rasterPreview = image }
                    } catch { if !Task.isCancelled { rasterFailed = true } }
                }
            }
        } else { documentBody }
    }

    private var documentBody: some View {
        NavigationStack {
            Group {
                if !prepared { ProgressView("正在打开文件") }
                else if let text,canRenderText,!raw,markdown {
                    GeometryReader { frame in
                        ScrollView {
                            RichReply(source:text)
                                .environment(\.replyContentWidth,max(0,frame.size.width-36))
                                .environment(\.replyViewportHeight,frame.size.height)
                                .padding(18)
                        }.coordinateSpace(name:"feed")
                    }
                } else if let text,canRenderText,!raw,let visual {
                    GeometryReader { frame in
                        LocalVisual(spec:VisualSpec(kind:visual,source:text),width:frame.size.width,
                                    dark:scheme == .dark,size:size,fullscreen:true) { result in
                            if result == nil { raw = true }
                        }
                        .id("\(frame.size.width)-\(size)-\(scheme == .dark)")
                    }
                } else if let text,raw || !["csv","tsv"].contains(file.ext) || copy == nil {
                    TextDocument(text:text)
                } else if let copy,QLPreviewController.canPreview(copy.url as NSURL) {
                    QuickDocument(url:copy.url)
                } else if let text { TextDocument(text:text) }
                else {
                    ContentUnavailableView("此格式暂不支持预览",systemImage:file.symbol,
                                           description:Text("仍可点右上角保存文件，或分享到支持的应用。"))
                }
            }
            .navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement:.topBarTrailing) {
                    if text != nil && ((canRenderText && (markdown || visual != nil)) || ["csv","tsv"].contains(file.ext)) {
                        Button(raw ? "预览" : "原文") { raw.toggle() }
                    }
                    if let copy {
                        ShareLink(item:copy.url) { Image(systemName:"square.and.arrow.up") }.accessibilityLabel("分享文件")
                    }
                    Button { exporting = true } label: {
                        Image(systemName:"arrow.down.to.line")
                    }.disabled(file.data == nil).accessibilityLabel("存储到文件")
                }
            }
        }
        .task {
            do {
                let preparedCopy = try await PreviewCopy.prepare(file)
                try Task.checkCancellation()
                copy = preparedCopy
            } catch {
                guard !Task.isCancelled else { return }
                issue = "无法创建预览副本，仍可直接另存文件。"
            }
            if file.isText,let data = file.data {
                text = await Task.detached { String(data:data,encoding:.utf8) }.value
                if !canRenderText && !["csv","tsv"].contains(file.ext) { raw = true }
            }
            if !Task.isCancelled { prepared = true }
        }
        .fileExporter(isPresented:$exporting,document:file.data.map(ExportDocument.init),
                      contentType:type,defaultFilename:file.name) { result in
            if case .failure(let error) = result,(error as NSError).code != NSUserCancelledError {
                issue = error.localizedDescription
            }
        }
        .alert("文件提示",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(issue ?? "") }
    }
}

private struct TextDocument: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.adjustsFontForContentSizeCategory = true
        view.font = UIFontMetrics.default.scaledFont(for:.monospacedSystemFont(ofSize:15,weight:.regular))
        view.textContainerInset = UIEdgeInsets(top:16,left:12,bottom:24,right:12)
        view.text = text
        return view
    }
    func updateUIView(_ view: UITextView,context: Context) {}
}

private struct QuickDocument: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Source { Source(url:url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let viewer = QLPreviewController()
        viewer.dataSource = context.coordinator
        viewer.delegate = context.coordinator
        return viewer
    }
    func updateUIViewController(_ controller: QLPreviewController,context: Context) {}
    final class Source: NSObject,QLPreviewControllerDataSource,QLPreviewControllerDelegate {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController,previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
        func previewController(_ controller: QLPreviewController,shouldOpen url: URL,for item: QLPreviewItem) -> Bool { false }
    }
}
