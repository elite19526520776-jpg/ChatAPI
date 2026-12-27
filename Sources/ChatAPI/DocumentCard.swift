import SwiftUI
import QuickLookThumbnailing

extension ReplyFile {
    var symbol: String {
        switch ext {
        case "pdf": return "doc.richtext.fill"
        case "xls","xlsx","numbers","csv","tsv": return "tablecells.fill"
        case "ppt","pptx","key": return "rectangle.on.rectangle.angled"
        case "zip","rar","7z","tar","gz": return "doc.zipper"
        case "html","svg","json","js","swift","py","css","xml": return "chevron.left.forwardslash.chevron.right"
        case "mov","mp4": return "film.fill"
        case "wav","mp3","m4a": return "waveform"
        default: return Self.pictures.contains(ext) ? "photo.fill" : "doc.text.fill"
        }
    }
    var tint: Color {
        switch ext {
        case "pdf": return .red
        case "xls","xlsx","numbers","csv","tsv": return .green
        case "ppt","pptx","key": return .orange
        case "zip","rar","7z","tar","gz": return .purple
        default: return .blue
        }
    }
    var detail: String {
        let type = ext.isEmpty ? "文件" : ext.uppercased()
        if let data {
            return type + " · " + ByteCountFormatter.string(fromByteCount:Int64(data.count),countStyle:.file)
        }
        if let host = link?.host { return type + " · " + host }
        return type
    }
}

// A short-lived protected file for Quick Look and the system share sheet.
// Each operation owns its own directory so two equal filenames cannot collide.
final class PreviewCopy: Sendable {
    let url: URL
    private let directory: URL

    init(_ file: ReplyFile) throws {
        guard let bytes = file.data else { throw AppError("未收到文件内容。") }
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ChatAPI-" + UUID().uuidString,isDirectory:true)
        url = directory.appendingPathComponent(ReplyFile.safeName(file.name),isDirectory:false)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,
                                              attributes:[.protectionKey:FileProtectionType.complete])
        do { try bytes.write(to:url,options:[.atomic,.completeFileProtection]) }
        catch {
            try? FileManager.default.removeItem(at:directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at:directory) }

    static func prepare(_ file: ReplyFile) async throws -> PreviewCopy {
        try Task.checkCancellation()
        return try PreviewCopy(file)
    }

    static func thumbnail(_ file: ReplyFile) async throws -> UIImage {
        let copy = try await prepare(file)
        defer { withExtendedLifetime(copy) {} }
        let request = QLThumbnailGenerator.Request(fileAt:copy.url,size:CGSize(width:580,height:460),scale:1,
                                                   representationTypes:.thumbnail)
        let generator = QLThumbnailGenerator.shared
        let result = try await generator.generateBestRepresentation(for:request)
        try Task.checkCancellation()
        return result.uiImage
    }
}

struct DocumentCard: View {
    let file: ReplyFile
    var inList = false
    @EnvironmentObject private var state: ChatState
    @Environment(\.replyViewportHeight) private var viewport
    @State private var nearby = false
    @State private var selected: ReplyFile?
    @State private var thumbnail: UIImage?
    @State private var fetching = false
    @State private var problem: String?

    private var sample: String? {
        guard file.isText,let data = file.data else { return nil }
        let text = String(decoding:data.prefix(900),as:UTF8.self).trimmed
        return text.isEmpty ? nil : text
    }

    private var external: URL? {
        guard let link = file.link else { return nil }
        return PictureSource.link(link.absoluteString).address
    }

    private var canShowThumbnail: Bool {
        !inList && !file.isText && file.canAutoPreview
    }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            PreviewTrigger(isPicture:file.isPicture,action:{
                if file.data != nil { selected = file }
                else if external != nil { fetching = true; problem = nil }
            }) {
                VStack(alignment:.leading,spacing:11) {
                    if !inList,let sample {
                        Text(verbatim:sample).font(.system(.footnote,design:.monospaced))
                            .multilineTextAlignment(.leading).lineLimit(5).lineSpacing(3)
                            .frame(maxWidth:.infinity,alignment:.topLeading).padding(12)
                            .background(.background,in:RoundedRectangle(cornerRadius:12))
                            .accessibilityHidden(true)
                    } else if canShowThumbnail {
                        ZStack {
                            RoundedRectangle(cornerRadius:12).fill(.background)
                            if let thumbnail {
                                Image(uiImage:thumbnail).resizable().scaledToFit().padding(6)
                            } else {
                                Image(systemName:file.symbol).font(.largeTitle).foregroundStyle(file.tint.opacity(0.55))
                            }
                        }.frame(height:145).accessibilityHidden(true)
                    }
                    HStack(spacing:11) {
                        Image(systemName:file.symbol).font(.title3.weight(.semibold))
                            .foregroundStyle(file.tint).frame(width:42,height:46)
                            .background(file.tint.opacity(0.12),in:RoundedRectangle(cornerRadius:11))
                        VStack(alignment:.leading,spacing:4) {
                            Text(verbatim:file.name).font(.subheadline.weight(.semibold))
                                .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                            Text(verbatim:file.detail).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength:2)
                        if fetching { ProgressView() }
                        else if file.data != nil {
                            Image(systemName:"arrow.up.left.and.arrow.down.right").font(.subheadline).foregroundStyle(.secondary)
                        } else if external != nil {
                            Text(problem == nil ? "加载" : "重试").font(.subheadline.weight(.medium)).foregroundStyle(.blue)
                        }
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(fetching || (file.data == nil && external == nil))
            .accessibilityHint(file.data != nil ? "预览或保存文件" : "从链接加载文件")
            if let issue = problem ?? file.issue ?? (file.data == nil && external == nil ? "此文件地址不支持预览" : nil) {
                Text(issue).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if let url = file.link,file.data == nil {
                Button { UIPasteboard.general.url = url; state.notify("已复制链接") } label: {
                    Label("复制链接",systemImage:"link").font(.footnote)
                }.buttonStyle(.borderless)
            }
        }
        .padding(inList ? 0 : 12)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(.primary.opacity(inList ? 0 : 0.046),in:RoundedRectangle(cornerRadius:19))
        .onGeometryChange(for:Bool.self) { geo in
            let rect = geo.frame(in:.named("feed"))
            return rect.maxY >= -220 && rect.minY < viewport + 220
        } action: { visible in
            nearby = visible
            if !visible { thumbnail = nil }
        }
        .task(id:nearby && canShowThumbnail) {
            guard nearby && canShowThumbnail else { return }
            if let image = try? await PreviewCopy.thumbnail(file),!Task.isCancelled { thumbnail = image }
        }
        .task(id:fetching) {
            guard fetching,let url = external else { return }
            defer { fetching = false }
            do {
                let local = try await Client.download(URLRequest(url:url,timeoutInterval:30),file:file)
                try Task.checkCancellation()
                guard let i = state.chat.turns.firstIndex(where:{ $0.outputFiles?.contains(where:{ $0.id == file.id }) == true }),
                      let j = state.chat.turns[i].outputFiles?.firstIndex(where:{ $0.id == file.id }) else { return }
                let used = state.chat.turns[i].outputFiles?.reduce(0) { $0 + ($1.data?.count ?? 0) } ?? 0
                if used + (local.data?.count ?? 0) <= ReplyFile.totalLimit {
                    state.chat.turns[i].outputFiles?[j] = local
                    state.record(touch:false)
                } else { problem = "本轮文件超过 20 MB，当前文件仅预览，请另存。" }
                selected = local
            } catch {
                if !Task.isCancelled { problem = (error as? AppError)?.text ?? "下载失败，请稍后重试。" }
            }
        }
        .fullScreenCover(item:$selected) { item in DocumentViewer(file:item) }
    }
}
