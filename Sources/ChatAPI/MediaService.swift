import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MediaKind: String, Codable, CaseIterable, Identifiable {
    case image, video
    var id: String { rawValue }
    var title: String { self == .image ? "生图" : "生视频" }
    var tool: String { self == .image ? "generate_image" : "generate_video" }
    var symbol: String { self == .image ? "photo" : "video" }
    var path: String { self == .image ? "images/generations" : "videos" }
    var keyAccount: String { "media.service." + rawValue }
}

struct MediaService: Codable, Equatable {
    enum Auth: String, Codable, CaseIterable {
        case bearer = "Bearer", apiKey = "X-API-Key", none = "无需密钥"
    }
    enum Format: String, Codable, CaseIterable {
        case json = "JSON", form = "multipart/form-data"
    }
    var editEndpoint: String?
    var editModel: String?
    var enabled = false
    var endpoint = ""
    var model = ""
    var auth: Auth = .bearer
    var format: Format = .json
    var size = ""
    var seconds = ""
    var statusURL = ""
    var contentURL = ""
    var extra = ""
    static func start(_ kind: MediaKind) -> Self {
        var s = Self()
        if kind == .video { s.format = .form }
        return s
    }

    static func https(_ raw: String) throws -> URL {
        guard !raw.contains("\\"), !raw.contains("{"), !raw.contains("}"),
              !raw.contains(where: { $0.isWhitespace }),
              let c = URLComponents(string:raw), c.scheme?.lowercased() == "https",
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil,
              c.fragment == nil, let url = c.url else {
            throw AppError("请使用不含账号、密码或片段的完整 HTTPS 地址。")
        }
        return url
    }

    func createURL() throws -> URL {
        let url = try Self.https(endpoint.trimmed)
        guard url.query == nil else { throw AppError("生成接口地址不能包含查询参数，请在密钥栏填写凭据。") }
        return url
    }

    func jobURL(_ id: String,content: Bool) throws -> URL {
        guard id.utf8.count <= 256, !id.isEmpty, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
            $0 == 95 || $0 == 45 || $0 == 46
        }), id != ".", id != ".." else { throw AppError("生成任务编号格式不受支持。") }
        let base = try createURL()
        let template = (content ? contentURL : statusURL).trimmed
        if template.isEmpty {
            let url = base.appendingPathComponent(id)
            return content ? url.appendingPathComponent("content") : url
        }
        guard template.contains("{id}") else { throw AppError("任务地址需要包含 {id}。") }
        let url = try Self.https(template.replacingOccurrences(of:"{id}",with:id))
        guard url.host?.lowercased() == base.host?.lowercased(), (url.port ?? 443) == (base.port ?? 443) else {
            throw AppError("任务地址必须与生成接口使用相同的主机和端口。")
        }
        return url
    }

    func options() throws -> [String:Any] {
        if extra.trimmed.isEmpty { return [:] }
        guard extra.utf8.count <= 8192,
              let object = try? JSONSerialization.jsonObject(with:Data(extra.utf8)) as? [String:Any] else {
            throw AppError("附加参数应为 8 KB 以内的 JSON 对象。")
        }
        for (name,value) in object {
            let field = name.lowercased()
            guard !["model","prompt","authorization","api_key","key","token","apikey","secret","password"].contains(field),
                  name.utf8.count <= 80, name.range(of:"^[a-zA-Z0-9_.-]+$",options:.regularExpression) != nil,
                  name.rangeOfCharacter(from:.controlCharacters) == nil else {
                throw AppError("附加参数的字段名无效，不能包含密钥或覆盖 model 和 prompt。")
            }
            if format == .form && !(value is String || value is NSNumber) {
                throw AppError("表单附加参数仅支持字符串、数字或布尔值。")
            }
        }
        return object
    }

    func validate(_ kind: MediaKind) throws {
        _ = try createURL()
        guard !model.trimmed.isEmpty else { throw AppError("请填写生成模型 ID。") }
        if kind == .video && !seconds.trimmed.isEmpty {
            guard let n = Int(seconds.trimmed), n > 0 else { throw AppError("视频时长应为正整数秒。") }
        }
        _ = try jobURL("example",content:false)
        _ = try jobURL("example",content:true)
        _ = try options()
    }

    func request(kind: MediaKind,key: String,prompt: String? = nil,
                 job: String? = nil,content: Bool = false) throws -> URLRequest {
        let url = try job.map { try jobURL($0,content:content) } ?? createURL()
        var r = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:job == nil ? 240 : 105)
        r.httpShouldHandleCookies = false
        if auth != .none {
            guard !key.trimmed.isEmpty, key.rangeOfCharacter(from:.controlCharacters) == nil else {
                throw AppError("请在「生成接口」中检查" + kind.title + "密钥。")
            }
            if auth == .bearer { r.setValue("Bearer " + key.trimmed,forHTTPHeaderField:"Authorization") }
            else { r.setValue(key.trimmed,forHTTPHeaderField:"X-API-Key") }
        }
        if let prompt {
            try validate(kind)
            guard !prompt.trimmed.isEmpty, prompt.utf8.count <= 16000 else { throw AppError("生成提示词为空或超过 16 KB。") }
            var fields = try options()
            fields["model"] = model.trimmed
            fields["prompt"] = prompt
            if !size.trimmed.isEmpty { fields["size"] = size.trimmed }
            if kind == .video && !seconds.trimmed.isEmpty { fields["seconds"] = seconds.trimmed }
            r.httpMethod = "POST"
            if format == .json {
                r.setValue("application/json",forHTTPHeaderField:"Content-Type")
                r.httpBody = try JSONSerialization.data(withJSONObject:fields)
            } else {
                let boundary = "ChatAPI-" + UUID().uuidString
                r.setValue("multipart/form-data; boundary=" + boundary,forHTTPHeaderField:"Content-Type")
                var parts = ""
                for name in fields.keys.sorted() {
                    guard let field = fields[name] else { continue }
                    let value: String
                    if let text = field as? String { value = text }
                    else { value = String(decoding:try JSONSerialization.data(withJSONObject:field,options:.fragmentsAllowed),as:UTF8.self) }
                    parts += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
                }
                r.httpBody = Data((parts + "--\(boundary)--\r\n").utf8)
            }
        }
        return r
    }
}

struct MediaSettings: Codable, Equatable {
    enum Routing: String, Codable, CaseIterable {
        case functions = "工具调用", json = "JSON 兼容模式"
    }
    var routing: Routing = .functions
    var image = MediaService.start(.image)
    var video = MediaService.start(.video)
    subscript(kind: MediaKind) -> MediaService {
        get { kind == .image ? image : video }
        set { if kind == .image { image = newValue } else { video = newValue } }
    }
    var enabled: [MediaKind] { MediaKind.allCases.filter { self[$0].enabled } }
}

struct MediaProposal: Identifiable {
    let id = UUID()
    let kind: MediaKind
    let prompt: String
}

enum MediaResponse {
    case bytes(Data), link(URL), waiting(String,Int?), ready(String)

    static func parse(_ data: Data,kind: MediaKind,job: String? = nil) throws -> Self {
        typealias Map = [String:Any]
        guard let root = try? JSONSerialization.jsonObject(with:data) as? Map else {
            if data.starts(with:[0xff,0xd8]) || data.starts(with:[0x89,0x50,0x4e,0x47]) ||
                data.starts(with:Data("RIFF".utf8)) || data.starts(with:Data("GIF8".utf8)) ||
                data.dropFirst(4).starts(with:Data("ftyp".utf8)) { return .bytes(data) }
            throw AppError("生成接口未返回可识别的 JSON 或媒体文件。")
        }
        var rows = [root]
        var index = 0
        while index < rows.count && index < 12 {
            let row = rows[index]
            index += 1
            for key in ["data","result","output","images","videos","video","image","content"] {
                if let item = row[key] as? Map { rows.append(item) }
                else if let array = row[key] as? [Map], let item = array.first { rows.append(item) }
            }
        }
        func value(_ names: [String]) -> String? {
            for name in names {
                for obj in rows {
                    if let raw = obj[name] as? String, !raw.trimmed.isEmpty { return raw.trimmed }
                }
            }
            return nil
        }
        let status = value(["status","state"])?.lowercased() ?? ""
        if root["error"] is Map || root["error"] is String || root["success"] as? Bool == false ||
            ["failed","failure","error","canceled","cancelled","expired","rejected","blocked"].contains(status) {
            throw AppError("服务商未能完成" + kind.title + "任务，请检查模型权限、参数和额度。")
        }
        var id = job ?? value(["task_id","job_id","id","request_id"])
        if id == nil {
            for row in rows {
                if let number = (row["task_id"] ?? row["id"]) as? NSNumber {
                    id = number.stringValue
                    break
                }
            }
        }
        if let id, ["queued","processing","pending","running","in_progress","in_queue","submitted","created","starting","generating","waiting"].contains(status) {
            let pct = rows.compactMap { ($0["progress"] as? NSNumber)?.intValue }.first
            return .waiting(id,pct.map { max(0,min($0,100)) })
        }
        if let b64 = value(["b64_json","base64","video_base64","image_base64"]) {
            let raw = b64.hasPrefix("data:") ? String(b64.split(separator:",",maxSplits:1).last ?? "") : b64
            guard let decoded = Data(base64Encoded:raw), !decoded.isEmpty else { throw AppError("媒体数据解码失败。") }
            return .bytes(decoded)
        }
        let keys = kind == .video ? ["video_url","download_url","output_url","url","video"] : ["image_url","download_url","output_url","url","image"]
        var address = value(keys)
        if address == nil {
            for row in rows {
                if let first = (row["data"] as? [String])?.first, first.hasPrefix("https://") {
                    address = first
                    break
                }
            }
        }
        if address == nil {
            for row in rows {
                if let raw = (row["output"] as? [String])?.first ?? row["output"] as? String, raw.hasPrefix("https://") {
                    address = raw; break
                }
            }
        }
        if let address {
            if address.hasPrefix("data:"), let separator = address.firstIndex(of:","),
               address[..<separator].hasSuffix(";base64"),
               let bytes = Data(base64Encoded:String(address[address.index(after:separator)...])) {
                return .bytes(bytes)
            }
            return .link(try MediaService.https(address))
        }
        guard let id else { throw AppError("未找到生成结果或任务 ID，请检查接口格式。") }
        if ["completed","succeeded","success","done","finished","ready"].contains(status) { return .ready(id) }
        if job == nil && status.isEmpty { return .waiting(id,nil) }
        throw AppError("无法识别任务状态，请检查查询地址。")
    }
}
