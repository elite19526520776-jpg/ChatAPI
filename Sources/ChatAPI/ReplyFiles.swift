import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Files returned by the assistant stay separate from the user's uploads.
struct ReplyFile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var data: Data?
    var link: URL?
    var fileID: String?
    var containerID: String?
    var issue: String?
    var plainText: Bool?

    static let byteLimit = 12 * 1024 * 1024
    static let totalLimit = 20 * 1024 * 1024
    static let textTypes: Set<String> = [
        "txt","text","md","markdown","csv","tsv","json","jsonl","log","xml","yaml","yml","toml",
        "html","htm","css","svg","js","jsx","ts","tsx","py","swift","java","c","h","cpp","cs",
        "go","rs","php","sql","sh","rb","tex","ini","srt","vtt","rt","mmd","mermaid","r","kt","vue"
    ]
    static let office: [String:String] = [
        "pdf":"application/pdf","doc":"application/msword",
        "docx":"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "ppt":"application/vnd.ms-powerpoint","pptx":"application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "xls":"application/vnd.ms-excel","xlsx":"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "rtf":"application/rtf","odt":"application/vnd.oasis.opendocument.text"
    ]
    static let pictures: Set<String> = ["jpg","jpeg","png","gif","webp","heic","tiff","bmp"]
    static let downloads = textTypes.union(office.keys).union(pictures).union(["zip","7z","rar","tar","gz","pages","numbers","key","epub","mp3","wav","m4a","mp4","mov"])
    var ext: String { (name as NSString).pathExtension.lowercased() }
    var isText: Bool { plainText == true || Self.textTypes.contains(ext) }
    var isPicture: Bool { Self.pictures.contains(ext) || ext == "svg" }
    var shouldAutoOpen: Bool { canAutoPreview && !isPicture }
    var canAutoPreview: Bool {
        data != nil && (isText || Self.pictures.contains(ext) || Self.office[ext] != nil ||
            ["pages","numbers","key","mp4","mov","mp3","m4a","wav"].contains(ext))
    }

    // A number of compatible gateways only provide a MIME type or a data URL.
    // Keep explicit extensions intact, including compound filenames.
    mutating func inferExtension(_ mime: String?) {
        guard ext.isEmpty || ext == "bin",let mime else { return }
        let type = String(mime.prefix(while:{ $0 != ";" })).trimmed.lowercased()
        let types = ["text/plain":"txt","text/markdown":"md","text/csv":"csv","text/tab-separated-values":"tsv",
                     "text/html":"html","text/css":"css","application/json":"json","application/zip":"zip",
                     "application/xml":"xml","image/svg+xml":"svg","image/jpeg":"jpg","image/png":"png",
                     "image/gif":"gif","image/webp":"webp","image/heic":"heic","video/mp4":"mp4",
                     "audio/mpeg":"mp3","audio/wav":"wav"]
        guard let suffix = types[type] ?? Self.office.first(where:{ $0.value == type })?.key else { return }
        name = Self.safeName((name as NSString).deletingPathExtension + "." + suffix)
    }

    static func safeName(_ raw: String) -> String {
        let leaf = (raw.replacingOccurrences(of:"\\",with:"/") as NSString).lastPathComponent
        let filtered = leaf.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format && $0 != ":" && $0 != "/"
        }
        let value = String(filtered).trimmingCharacters(in:CharacterSet(charactersIn:". ").union(.whitespacesAndNewlines))
        guard !value.isEmpty else { return "文件.bin" }
        if value.utf8.count <= 190 { return value }
        let suffix = (value as NSString).pathExtension
        let tail = suffix.isEmpty || suffix.utf8.count > 24 ? "" : "." + suffix
        return String(String(decoding:value.utf8.prefix(154),as:UTF8.self).dropLast()) + tail
    }

    // Only structured API references can use the authenticated session.
    // Markdown paths and external URLs can never select a service endpoint.
    func request(profile: Profile,key: String) throws -> URLRequest {
        func validID(_ id: String) -> Bool {
            id.range(of:#"^[A-Za-z0-9_-]{1,192}$"#,options:.regularExpression) != nil &&
                id.rangeOfCharacter(from:.controlCharacters) == nil
        }
        guard let fileID,validID(fileID),profile.style != .messages else { throw AppError("接口未提供有效的文件编号。") }
        var request = try Wire.request(profile,key:key)
        var url = try profile.endpoint(models:true).deletingLastPathComponent()
        if let containerID {
            guard validID(containerID) else { throw AppError("文件容器编号无效。") }
            url = url.appendingPathComponent("containers").appendingPathComponent(containerID)
        }
        request.url = url.appendingPathComponent("files").appendingPathComponent(fileID).appendingPathComponent("content")
        request.timeoutInterval = 40
        return request
    }
}

extension PayloadFile {
    var preview: ReplyFile {
        ReplyFile(id:id,name:ReplyFile.safeName(name),data:document ?? jpeg ?? text.map { Data($0.utf8) },
                  plainText:text != nil)
    }
}

struct ReplyFiles {
    private(set) var items = [ReplyFile]()
    private var total = 0

    mutating func insert(_ file: ReplyFile) {
        if let i = items.firstIndex(where:{ old in
            if let key = file.fileID,let previous = old.fileID { return key == previous && old.containerID == file.containerID }
            if let url = file.link,let previous = old.link { return url == previous }
            if let data = file.data,let bytes = old.data { return data == bytes && old.name == file.name }
            return old.name == file.name
        }) {
            if items[i].data != nil || (items[i].fileID != nil && file.data == nil) { return }
            if file.data == nil && file.fileID == nil && file.link == nil { return }
            items.remove(at:i)
        }
        guard items.count < 8 else { return }
        var next = file
        let size = next.data?.count ?? 0
        if size > ReplyFile.byteLimit || total + size > ReplyFile.totalLimit {
            next.data = nil
            next.issue = "文件超过大小限制"
        } else { total += size }
        items.append(next)
    }

    static func collect(_ object: Wire.Object) -> [ReplyFile] {
        var files = ReplyFiles()
        func scan(_ item: Wire.Object,_ depth: Int,_ listed: Bool = false) {
            guard depth < 10,files.items.count < 8 else { return }
            let type = item["type"] as? String ?? ""
            if ["file","output_file","file_url","file_path","container_file_citation","document"].contains(type) ||
                (listed && type != "image") {
                let value = item["file"] as? Wire.Object ?? item["file_path"] as? Wire.Object ?? item
                let source = value["source"] as? Wire.Object
                let location = value["file_url"] as? Wire.Object
                let rawURL = (location?["url"] ?? value["file_url"] ?? value["download_url"] ?? value["url"] ?? source?["url"]) as? String
                let url = rawURL.flatMap { $0.utf8.count <= 8192 && $0.lowercased().hasPrefix("https://") ? URL(string:$0) : nil }
                let name = (value["filename"] ?? value["name"] ?? item["filename"] ?? location?["filename"]) as? String
                let mime = (value["mime_type"] ?? value["media_type"] ?? source?["media_type"] ?? value["mimeType"]) as? String
                let path = url?.lastPathComponent ?? ""
                var file = ReplyFile(name:ReplyFile.safeName(name ?? (path.isEmpty ? "文件.bin" : path)))
                file.inferExtension(mime)
                file.fileID = value["file_id"] as? String
                file.containerID = value["container_id"] as? String
                if let url,url.scheme?.lowercased() == "https",url.user == nil,url.password == nil,
                   url.host != nil,url.absoluteString.utf8.count <= 8192 { file.link = url }
                let embedded = (value["file_data"] ?? value["b64_json"] ?? value["base64"] ?? source?["data"] ?? value["data"]) as? String
                if let raw = embedded ?? (rawURL?.hasPrefix("data:") == true ? rawURL : nil) {
                    if raw.hasPrefix("data:") {
                        let header = raw.dropFirst(5).prefix(160).prefix(while:{ $0 != "," })
                        file.inferExtension(String(header))
                    }
                    let payload = raw.hasPrefix("data:") ? raw.drop(while:{ $0 != "," }).dropFirst() : raw[...]
                    if payload.utf8.count <= 16 * 1024 * 1024,
                       let bytes = Data(base64Encoded:String(payload)), !bytes.isEmpty { file.data = bytes }
                    else { file.issue = "文件数据无效或超过 12 MB" }
                } else if file.isText,let text = (value["text"] ?? value["content"]) as? String {
                    file.data = Data(text.utf8)
                }
                if file.data == nil && file.link == nil && file.fileID == nil && file.issue == nil {
                    file.issue = "接口未返回文件内容"
                }
                files.insert(file)
                return
            }
            for key in ["response","output","choices","delta","message","item","content","part","content_block",
                        "annotation","annotations","files","attachments","outputs"] {
                let listed = key == "files" || key == "attachments"
                if let nested = item[key] as? Wire.Object { scan(nested,depth+1,listed) }
                else if let rows = item[key] as? [Wire.Object] {
                    for row in rows.prefix(96) { scan(row,depth+1,listed) }
                }
            }
        }
        scan(object,0)
        return files.items
    }

    static func namedFence(_ hint: String) -> String? {
        var tag = hint.trimmed
        if let marker = tag.range(of:" filename=",options:.caseInsensitive) {
            tag = String(tag[marker.lowerBound...]).trimmed
        }
        let lowered = tag.lowercased()
        guard let prefix = ["file:","file ","filename:","filename="].first(where:lowered.hasPrefix) else { return nil }
        let raw = String(tag.dropFirst(prefix.count)).trimmed.trimmingCharacters(in:CharacterSet(charactersIn:"\"'"))
        let name = ReplyFile.safeName(raw)
        guard !raw.isEmpty,ReplyFile.textTypes.contains((name as NSString).pathExtension.lowercased()) else { return nil }
        return name
    }

    // Import only closed, explicitly named text fences. Never scrape example
    // links from code samples or turn an unfinished response into a document.
    mutating func extract(from answer: String) -> String {
        guard answer.contains("](") || answer.lowercased().contains("file") else { return answer }
        var lines = answer.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var removed = [Range<Int>]()
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmed
            if let marker = line.first,(marker == "\u{60}" || marker == "~"),line.prefix(3).count == 3,
               line.prefix(3).allSatisfy({ $0 == marker }) {
                let fence = line.prefix(while:{ $0 == marker })
                let name = Self.namedFence(String(line.dropFirst(fence.count)))
                let start = i
                i += 1
                while i < lines.count {
                    let close = lines[i].trimmed
                    if close.hasPrefix(fence) && close.allSatisfy({ $0 == marker }) { break }
                    i += 1
                }
                if let name,i < lines.count,i > start + 1,items.count < 8 {
                    let text = lines[(start+1)..<i].joined(separator:"\n")
                    if !text.isEmpty,text.utf8.count <= ReplyFile.byteLimit,total + text.utf8.count <= ReplyFile.totalLimit {
                        insert(ReplyFile(name:name,data:Data(text.utf8)))
                        removed.append(start..<i+1)
                    }
                }
            } else if line.contains("](") {
                lines[i] = extractLinks(in:lines[i])
            }
            i += 1
        }
        for range in removed.reversed() { lines.replaceSubrange(range,with:[""]) }
        return lines.joined(separator:"\n").trimmed
    }

    private static let linkPattern = try? NSRegularExpression(
        pattern:#"(\x60[^\x60]*\x60)|(!?)\[([^\]\n]*)\]\(\s*<?(sandbox:/[^>\n)]{1,1024}|https://[^\s>)]{1,8192})>?\s*\)"#)
    private mutating func extractLinks(in line: String) -> String {
        guard let pattern = Self.linkPattern else { return line }
        var result = ""
        var cursor = line.startIndex
        for match in pattern.matches(in:line,range:NSRange(line.startIndex...,in:line)).prefix(24) {
            guard let pathRange = Range(match.range(at:4),in:line),
                  let span = Range(match.range,in:line),let label = Range(match.range(at:3),in:line) else { continue }
            let path = String(line[pathRange]).trimmed
            let title = String(line[label])
            if path.hasPrefix("sandbox:/") {
                let name = ReplyFile.safeName(path.removingPercentEncoding ?? path)
                if !items.contains(where:{ $0.name == name }) &&
                   !items.contains(where:{ $0.containerID != nil && $0.ext == (name as NSString).pathExtension.lowercased() }) {
                    guard items.count < 8 else { continue }
                    insert(ReplyFile(name:name,issue:"只有临时路径，服务商未返回文件编号或内容"))
                }
                result += String(line[cursor..<span.lowerBound]) + title
                cursor = span.upperBound
            } else if match.range(at:2).length == 0,let url = URL(string:path),url.host != nil,url.user == nil,url.password == nil {
                let name = ReplyFile.downloads.contains(url.pathExtension.lowercased()) ? url.lastPathComponent : title
                guard ReplyFile.downloads.contains((name as NSString).pathExtension.lowercased()) else { continue }
                guard items.count < 8 else { continue }
                insert(ReplyFile(name:ReplyFile.safeName(name),link:url))
            }
        }
        return result + String(line[cursor...])
    }
}
