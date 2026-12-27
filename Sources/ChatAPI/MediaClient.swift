import Foundation
import ImageIO
import AVFoundation

enum GeneratedMedia {
    case image(Data)
    case video(ReplyFile)
}

enum MediaClient {
    private static let mb = 1024 * 1024

    // No redirects, cookies or credential storage. Status and content requests
    // use only user-configured same-origin templates. Returned links are public.
    private static func fetch(_ request: URLRequest, limit: Int, routing: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        let (bytes,response) = try await Client.session.bytes(for:request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw AppError("服务没有返回 HTTP 响应。") }
        guard (200...299).contains(http.statusCode) else {
            if routing {
                throw AppError("主模型的工具请求失败（HTTP \(http.statusCode)）。可切换为 JSON 兼容模式。")
            }
            switch http.statusCode {
            case 401,403: throw AppError("生成接口鉴权失败，请检查密钥、认证方式和模型权限。")
            case 404: throw AppError("生成地址或任务不存在，请检查完整接口路径与任务模板。")
            case 429: throw AppError("生成服务限流或额度不足，请稍后再试。")
            default: throw AppError("生成服务返回 HTTP \(http.statusCode)，请检查协议、模型和生成参数。")
            }
        }
        let oversize = AppError("生成服务返回的数据超过本机限制。请降低分辨率或缩短视频。")
        guard response.expectedContentLength <= Int64(limit) else { throw oversize }
        var data = Data()
        data.reserveCapacity(response.expectedContentLength > 0 ? Int(response.expectedContentLength) : 4096)
        for try await byte in bytes {
            guard data.count < limit else { throw oversize }
            data.append(byte)
            if data.count % 16384 == 0 { try Task.checkCancellation() }
        }
        try Task.checkCancellation()
        return data
    }

    static func route(_ profile: Profile,key: String,settings: MediaSettings,turns: [Turn]) async throws -> MediaProposal? {
        let req = try MediaRouter.request(profile:profile,key:key,settings:settings,turns:turns)
        let data = try await fetch(req,limit:512 * 1024,routing:true)
        return try MediaRouter.parse(data,style:profile.style,settings:settings)
    }

    static func generate(_ kind: MediaKind,service: MediaService,key: String,prompt: String,
                         progress: @escaping @MainActor (String) -> Void) async throws -> GeneratedMedia {
        guard service.enabled else { throw AppError("生成接口已关闭。") }
        let create = try service.request(kind:kind,key:key,prompt:prompt)
        return try await perform(kind,service:service,key:key,create:create,progress:progress)
    }

    static func perform(_ kind: MediaKind,service: MediaService,key: String,create: URLRequest,
                        progress: @escaping @MainActor (String) -> Void) async throws -> GeneratedMedia {
        let label = kind == .image ? "图片" : "视频"
        let limit = (kind == .image ? 10 : 20) * mb
        await progress("正在生成" + label)
        var result = try MediaResponse.parse(try await fetch(create,limit:32 * mb),kind:kind)
        let deadline = ContinuousClock.now.advanced(by:.seconds(900))
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw AppError("等待生成超时，请在服务商后台查看任务，避免重复提交。") }
            switch result {
            case .waiting(let id,let pct):
                await progress("正在生成" + label + (pct.map { " · \($0)%" } ?? " · 等待服务商"))
                try await Task.sleep(for:.seconds(4))
                let status = try service.request(kind:kind,key:key,job:id)
                result = try MediaResponse.parse(try await fetch(status,limit:32 * mb),kind:kind,job:id)
            case .ready(let id):
                await progress("正在取回" + label)
                let download = try service.request(kind:kind,key:key,job:id,content:true)
                let reply = try MediaResponse.parse(try await fetch(download,limit:32 * mb),kind:kind)
                switch reply {
                case .link, .bytes: result = reply
                default: throw AppError("任务已完成，但下载地址没有返回文件。请检查内容地址模板。")
                }
            case .link(let url):
                guard let safe = PictureSource.link(url.absoluteString).address else { throw AppError("服务商返回的文件链接不可用。") }
                await progress("正在下载" + label)
                var download = URLRequest(url:safe,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:120)
                download.httpShouldHandleCookies = false
                result = .bytes(try await fetch(download,limit:limit))
            case .bytes(let data):
                guard !data.isEmpty && data.count <= limit else { throw AppError(label + "文件为空或超过 \(limit / mb) MB。") }
                if kind == .image {
                    guard let source = CGImageSourceCreateWithData(data as CFData,nil),
                          let meta = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                          let w = meta[kCGImagePropertyPixelWidth] as? Int, let h = meta[kCGImagePropertyPixelHeight] as? Int,
                          (1...8192).contains(w), (1...8192).contains(h), w * h <= 40_000_000,
                          CGImageSourceGetStatus(source) == .statusComplete else { throw AppError("图片损坏、尺寸过大或格式不受支持。") }
                    return .image(data)
                }
                guard data.count >= 16, data[4..<8] == Data("ftyp".utf8) else { throw AppError("视频接口没有返回 MP4 或 MOV 文件。") }
                let ext = data[8..<12] == Data("qt  ".utf8) ? "mov" : "mp4"
                let file = ReplyFile(name:"生成视频-" + String(UUID().uuidString.prefix(8)) + "." + ext,data:data)
                let copy = try await PreviewCopy.prepare(file)
                defer { withExtendedLifetime(copy) {} }
                let asset = AVURLAsset(url:copy.url)
                let tracks = try await asset.loadTracks(withMediaType:.video)
                guard !tracks.isEmpty else { throw AppError("视频文件中缺少可播放的视频轨道。") }
                try Task.checkCancellation()
                return .video(file)
            }
        }
    }
}
