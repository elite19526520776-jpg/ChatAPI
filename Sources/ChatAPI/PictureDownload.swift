import SwiftUI
import Photos
import UniformTypeIdentifiers

private struct RasterDownload: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw AppError("无法读取图片。") }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:data)
    }
}

struct PictureDownload: View {
    let data: Data
    var named = false
    @State private var writing = false
    @State private var exporting = false
    @State private var message: String?
    @State private var fileType: UTType = .png
    @State private var filename = ""
    @State private var snapshot: Data?

    var body: some View {
        Menu {
            Button { savePhoto() } label: { Label("保存到相册",systemImage:"photo.on.rectangle") }
            Button {
                fileType = PictureRaster.type(data)
                filename = "ChatAPI-" + String(UUID().uuidString.prefix(8)) + "." + (fileType.preferredFilenameExtension ?? "img")
                snapshot = data
                exporting = true
            } label: { Label("存储到文件",systemImage:"folder") }
        } label: {
            if writing { ProgressView().frame(width:44,height:44) }
            else if named { Label("下载",systemImage:"arrow.down.to.line").frame(minHeight:44) }
            else { Image(systemName:"arrow.down.to.line").frame(width:44,height:44) }
        }
        .disabled(writing || exporting)
        .accessibilityLabel("下载图片")
        .fileExporter(isPresented:$exporting,document:snapshot.map(RasterDownload.init),
                      contentType:fileType,defaultFilename:filename) { result in
            snapshot = nil
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                message = "保存失败，请检查文件夹和可用空间。"
            }
        }
        .alert("下载图片",isPresented:Binding(get:{ message != nil },set:{ if !$0 { message = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(message ?? "") }
    }

    private func savePhoto() {
        let bytes = data
        writing = true
        Task { @MainActor in
            defer { writing = false }
            let permission = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard permission == .authorized || permission == .limited else {
                message = "未获得添加照片权限。可在系统设置中允许添加照片，或选择「存储到文件」。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with:.photo,data:bytes,options:nil)
                }
                message = "已保存到相册。"
            } catch { message = "保存到相册失败，请尝试存储到文件。" }
        }
    }
}
