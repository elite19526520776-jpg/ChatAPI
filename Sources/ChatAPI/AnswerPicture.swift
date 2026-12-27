import SwiftUI
import ImageIO

enum PictureSource: Hashable {
    case bytes(Data)
    case link(String)

    private static let limit = 10 * 1024 * 1024

    var remote: Bool {
        if case .link(let value) = self { return !value.hasPrefix("data:image/") }
        return false
    }

    var address: URL? {
        guard case .link(let value) = self, remote, value.utf8.count <= 4096,
              let url = URL(string:value),url.scheme?.lowercased() == "https",
              url.user == nil,url.password == nil,url.port == nil || url.port == 443,
              let host = url.host?.lowercased(),host.contains("."),
              host.last?.isLetter == true,!host.contains(":"),
              ![".local",".localhost",".internal",".home.arpa"].contains(where:host.hasSuffix)
        else { return nil }
        return url
    }

    func fetch() async throws -> Data {
        switch self {
        case .bytes(let bytes): return bytes
        case .link(let value):
            if !remote {
                guard value.utf8.count <= 12 * 1024 * 1024 + 128,
                      let separator = value.firstIndex(of:","),value[..<separator].hasSuffix(";base64"),
                      let bytes = Data(base64Encoded:String(value[value.index(after:separator)...]))
                else { throw AppError("图片数据不完整") }
                return bytes
            }
            guard let url = address else { throw AppError("此图片地址不支持预览") }
            var request = URLRequest(url:url,timeoutInterval:20)
            request.setValue("image/png,image/jpeg,image/webp,image/gif,image/heic",forHTTPHeaderField:"Accept")
            let (bytes,response) = try await Client.session.bytes(for:request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse,http.statusCode == 200,
                  response.mimeType?.hasPrefix("image/") == true else { throw AppError("图片链接不可用") }
            guard response.expectedContentLength <= Self.limit else { throw AppError("图片超过 10 MB") }
            var raw = Data()
            for try await byte in bytes {
                guard raw.count < Self.limit else { throw AppError("图片超过 10 MB") }
                raw.append(byte)
                if raw.count % 16384 == 0 { try Task.checkCancellation() }
            }
            return raw
        }
    }

    static func thumbnail(_ data: Data) async throws -> UIImage {
        try Task.checkCancellation()
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:3072,
            kCGImageSourceShouldCacheImmediately:true
        ]
        guard data.count <= Self.limit,
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let meta = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = meta[kCGImagePropertyPixelWidth] as? Int,
              let height = meta[kCGImagePropertyPixelHeight] as? Int,
              (1...32768).contains(width),(1...32768).contains(height),width * height <= 64_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
        else { throw AppError("图片过大或格式不支持") }
        return UIImage(cgImage:image)
    }
}

struct AnswerPicture: View {
    let source: PictureSource
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var appeared = false
    @State private var picture: UIImage?
    @State private var remoteData: Data?
    @State private var failure: String?
    @State private var attempt = 0
    @State private var expanded = false
    @State private var nearby = false
    @State private var aspect: CGFloat = 1.5
    @Environment(\.replyContentWidth) private var width
    @Environment(\.replyViewportHeight) private var viewport
    private var title: String { caption.isEmpty ? "图片" : caption }
    private var loading: Bool {
        (nearby || (source.remote && remoteData == nil)) && (!source.remote || attempt > 0) && failure == nil && picture == nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            if let picture {
                PreviewTrigger(isPicture:true,action:{ expanded = true }) {
                    Image(uiImage:picture).resizable().scaledToFit()
                        .frame(maxWidth:.infinity,maxHeight:520)
                        .clipShape(RoundedRectangle(cornerRadius:17))
                }
                .transition(.opacity)
                .accessibilityLabel(title + "，轻点放大")
                HStack {
                    Text(title).lineLimit(2)
                    Spacer()
                    Button { UIPasteboard.general.image = picture } label: {
                        Image(systemName:"doc.on.doc").frame(width:36,height:36)
                    }.accessibilityLabel("复制图片")
                    ShareLink(item:Image(uiImage:picture),preview:SharePreview(title,image:Image(uiImage:picture))) {
                        Image(systemName:"square.and.arrow.up").frame(width:36,height:36)
                    }.accessibilityLabel("分享图片")
                }.font(.subheadline).foregroundStyle(.secondary)
            } else if failure != nil || (source.remote && attempt == 0) {
                HStack(spacing:10) {
                    Image(systemName:"photo").font(.title3)
                    VStack(alignment:.leading,spacing:4) {
                        Text(failure ?? title).font(.subheadline).lineLimit(2)
                        if let host = source.address?.host {
                            Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        } else if source.remote {
                            Text("此地址不支持预览").font(.caption)
                        }
                    }
                    Spacer(minLength:0)
                    if !source.remote || source.address != nil {
                        PreviewTrigger(isPicture:true,action:{ failure = nil; attempt += 1 }) {
                            Text(failure == nil ? "加载" : "重试").foregroundStyle(.blue).frame(minWidth:44,minHeight:44)
                        }
                            .fixedSize().font(.subheadline.weight(.medium))
                    }
                    Button {
                        switch source {
                        case .link(let raw): UIPasteboard.general.string = raw
                        case .bytes(let data): UIPasteboard.general.string = data.base64EncodedString()
                        }
                    } label: { Image(systemName:"doc.on.doc").frame(width:34,height:40) }
                        .accessibilityLabel("复制图片来源")
                }.padding(12).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:17))
            } else {
                RoundedRectangle(cornerRadius:17).fill(.primary.opacity(0.04))
                    .frame(height:min(520,width / aspect)).overlay { if nearby { ProgressView() } }
                    .padding(.bottom,43)
            }
        }
        .onGeometryChange(for:Bool.self) { proxy in
            let rect = proxy.frame(in:.named("feed"))
            return rect.maxY >= -300 && rect.minY <= viewport + 300
        } action: { visible in
            nearby = visible
            if !visible && !expanded { picture = nil }
        }
        .preference(key:PreviewMeasurements.self,value:min(520,width / aspect))
        .task(id:loading) {
            guard loading else { return }
            do {
                let bytes: Data
                if let remoteData { bytes = remoteData }
                else { bytes = try await source.fetch() }
                try Task.checkCancellation()
                let image = try await PictureSource.thumbnail(bytes)
                try Task.checkCancellation()
                aspect = image.size.width / image.size.height
                if source.remote { remoteData = bytes }
                if nearby || expanded {
                    let fade = !appeared && !reduce
                    appeared = true
                    withAnimation(fade ? .easeOut(duration:0.35) : nil) { picture = image }
                }
            } catch {
                if !Task.isCancelled { failure = (error as? AppError)?.localizedDescription ?? "无法加载图片" }
            }
        }
        .fullScreenCover(isPresented:$expanded) {
            if let picture {
                ZStack(alignment:.topTrailing) {
                    Color.black.ignoresSafeArea()
                    ZoomPicture(image:picture).ignoresSafeArea()
                    Button { expanded = false } label: {
                        Image(systemName:"xmark").font(.headline).foregroundStyle(.white)
                            .frame(width:44,height:44).background(.black.opacity(0.58),in:Circle())
                    }.accessibilityLabel("关闭图片").padding()
                }
            }
        }
    }
}

private struct ZoomPicture: UIViewRepresentable {
    let image: UIImage
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 6
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = context.coordinator
        let view = context.coordinator.view
        view.image = image
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor),
            view.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor),
            view.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor),
            view.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor),
            view.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor),
            view.heightAnchor.constraint(equalTo:scroll.frameLayoutGuide.heightAnchor)
        ])
        return scroll
    }
    func updateUIView(_ scroll: UIScrollView,context: Context) {}
    final class Coordinator: NSObject,UIScrollViewDelegate {
        let view = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view }
    }
}
