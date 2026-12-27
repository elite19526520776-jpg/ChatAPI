import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum Wire {
    typealias Object = [String: Any]

    static func request(_ config: Profile, key: String, turns: [Turn]? = nil, persona: String = "") throws -> URLRequest {
        var req = URLRequest(url: try config.endpoint(models: turns == nil))
        req.timeoutInterval = turns == nil ? 25 : 120
        if key.trimmed.rangeOfCharacter(from: .controlCharacters) != nil {
            throw AppError("密钥中含换行或其他控制字符。")
        }
        if config.style == .messages {
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.trimmed.isEmpty { req.setValue(key.trimmed, forHTTPHeaderField: "x-api-key") }
        } else if !key.trimmed.isEmpty {
            req.setValue("Bearer " + key.trimmed, forHTTPHeaderField: "Authorization")
        }
        guard let turns else { return req }
        guard !config.model.trimmed.isEmpty else { throw AppError("请先填写模型 ID。") }
        let system = [config.prompt.trimmed, persona.trimmed, config.effortGuidance].filter { !$0.isEmpty }.joined(separator: "\n")
        let style = config.style
        var messages: [Object] = try turns.compactMap { turn in
            guard turn.memoryID == nil else { return nil }
            let text = turn.sentText
            let photos = turn.files.compactMap(\.jpeg)
            let documents = turn.files.filter { $0.document != nil }
            guard !text.isEmpty || !photos.isEmpty || !documents.isEmpty else { return nil }
            var item: Object = ["role": turn.user ? "user" : "assistant", "content": text]
            if !photos.isEmpty || !documents.isEmpty {
                var parts = [Object]()
                if !text.isEmpty {
                    parts.append(["type": style == .responses ? "input_text" : "text", "text": text])
                }
                for photo in photos {
                    let b64 = photo.base64EncodedString()
                    let url = "data:image/jpeg;base64," + b64
                    switch style {
                    case .chat: parts.append(["type":"image_url", "image_url":["url":url]])
                    case .responses: parts.append(["type":"input_image", "image_url":url])
                    case .messages:
                        parts.append(["type":"image", "source":["type":"base64", "media_type":"image/jpeg", "data":b64]])
                    }
                }
                for file in documents {
                    let ext = (file.name as NSString).pathExtension.lowercased()
                    guard let data = file.document,let mime = ReplyFile.office[ext] else { throw AppError("附件格式不支持。") }
                    guard style == .responses || ext == "pdf" else {
                        throw AppError("发送 Office 文档需要支持文件输入的 Responses 接口。也可以改用 PDF。")
                    }
                    let base64 = data.base64EncodedString()
                    let payload = "data:" + mime + ";base64," + base64
                    switch style {
                    case .responses:
                        parts.append(["type":"input_file","filename":file.name,"file_data":payload])
                    case .chat:
                        parts.append(["type":"file","file":["filename":file.name,"file_data":payload]])
                    case .messages:
                        parts.append(["type":"document","source":["type":"base64","media_type":mime,"data":base64]])
                    }
                }
                item["content"] = parts
            }
            return item
        }
        var body: Object = ["model":config.model.trimmed, "stream":config.stream]
        if config.useTemperature { body["temperature"] = config.temperature }
        switch style {
        case .chat:
            if !system.isEmpty { messages.insert(["role":"system","content":system], at:0) }
            body["messages"] = messages
            if let effort = config.nativeEffort { body["reasoning_effort"] = effort.rawValue }
        case .responses:
            body["input"] = messages
            body["store"] = false
            if !system.isEmpty { body["instructions"] = system }
            var reasoning = [String:String]()
            if let effort = config.nativeEffort { reasoning["effort"] = effort.rawValue }
            if config.reasoningSummary == true { reasoning["summary"] = "auto" }
            if !reasoning.isEmpty { body["reasoning"] = reasoning }
            var tools: [Object] = []
            if config.webSearch == true { tools.append(["type":"web_search"]) }
            if config.imageGeneration == true { tools.append(["type":"image_generation"]) }
            if config.fileGeneration == true {
                tools.append(["type":"code_interpreter","container":["type":"auto"]])
            }
            if !tools.isEmpty { body["tools"] = tools }
        case .messages:
            body["messages"] = messages
            body["max_tokens"] = config.maxTokens
            if !system.isEmpty { body["system"] = system }
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.stream ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        let data = try JSONSerialization.data(withJSONObject: body)
        guard data.count <= 24 * 1024 * 1024 else {
            throw AppError("会话和附件已超过 24 MB，请新建聊天或减少图片。")
        }
        req.httpBody = data
        return req
    }

    static func modelList(_ data: Data) throws -> [String] {
        let json = try JSONSerialization.jsonObject(with: data)
        let rows = (json as? Object)?["data"] as? [Object] ?? json as? [Object] ?? []
        let ids = Set(rows.compactMap { $0["id"] as? String }.filter { !$0.isEmpty })
        guard !ids.isEmpty else { throw AppError("未获取到模型列表，可手动输入模型 ID。") }
        return ids.sorted()
    }

    static func extractText(_ content: Any?) -> String {
        if let text = content as? String { return text }
        let blocks = content as? [Object] ?? []
        return blocks.compactMap { ($0["text"] ?? $0["refusal"]) as? String }.joined()
    }

    struct Part {
        var piece = ""
        var thought = ""
        var done = false
        var snapshot = false
        var newMessage = false
        var searching: Bool?
        var sources: [Citation] = []
        var images: [Data] = []
        var drawing: Bool?
        var outputIndex: Int?
        var contentIndex = 0
        var finalText = false
        var messageParts: [String]?
        var files: [ReplyFile] = []
        var creatingFile: Bool?
    }

    private static func image(_ block: Object,into result: inout Part) {
        let source = block["source"] as? Object
        let link = block["image_url"] as? Object
        let encoded = (block["result"] ?? block["b64_json"] ?? source?["data"] ?? block["data"]) as? String
        guard let raw = encoded ?? (link?["url"] ?? block["image_url"] ?? block["url"]) as? String else { return }
        if raw.hasPrefix("https://"),raw.utf8.count <= 4096,
           let url = URL(string:raw),url.host != nil,url.user == nil,url.password == nil {
            result.piece += "\n\n![图片](<" + url.absoluteString + ">)\n\n"
            return
        }
        let value = raw.hasPrefix("data:image/") ? String(raw.drop(while:{ $0 != "," }).dropFirst()) : raw
        guard value.utf8.count <= 12 * 1024 * 1024,
              let data = Data(base64Encoded:value), !data.isEmpty, result.images.count < 4 else { return }
        result.images.append(data)
    }

    // Some compatible APIs return a typed visual block instead of Markdown.
    // Normalize it into the same document used for streaming and history.
    private static func visual(_ block: Object,kind: String) -> String {
        let payload = block["text"] ?? block["code"] ?? block["content"] ?? block[kind] ?? block["config"]
        let text: String
        if let literal = payload as? String { text = literal }
        else if let raw = block["data"] as? String,payload == nil { text = raw }
        else {
            let object: Any = payload ?? block["data"] ?? block
            guard JSONSerialization.isValidJSONObject(object),
                  let json = try? JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]) else { return "" }
            text = String(decoding:json,as:UTF8.self)
        }
        guard !text.trimmed.isEmpty else { return "" }
        let fence = text.contains("~~~") ? "\u{60}\u{60}\u{60}" : "~~~"
        return "\n\n" + fence + kind + "\n" + text + "\n" + fence + "\n\n"
    }

    static func content(_ blocks: [Object],depth: Int = 0) -> Part {
        var result = Part()
        guard depth < 6 else { return result }
        for block in blocks {
            switch block["type"] as? String {
            case "thinking", "reasoning", "reasoning_text", "summary_text":
                result.thought += extractText(block["summary"] ?? block["thinking"] ?? block["text"] ?? block["content"])
            case "redacted_thinking","file","output_file","file_url","file_path","container_file_citation","document": continue
            case "chart","echarts","chartjs","mermaid","svg","html","latex","math":
                if let kind = block["type"] as? String { result.piece += visual(block,kind:kind) }
            case "image_generation_call", "image", "image_url", "output_image":
                image(block,into:&result)
            case "code_interpreter_call":
                for item in block["outputs"] as? [Object] ?? [] where item["type"] as? String == "image" {
                    image(item,into:&result)
                }
            case "message":
                let nested = (block["content"] as? [Object]).map { content($0,depth:depth+1) }
                let value = nested?.piece ?? extractText(block["content"] ?? block["text"] ?? block["refusal"])
                if let nested { result.images += nested.images.prefix(4 - result.images.count) }
                if !value.isEmpty && !result.piece.isEmpty { result.piece += "\n\n" }
                result.piece += value
            default: result.piece += extractText(block["content"] ?? block["text"] ?? block["refusal"])
            }
        }
        return result
    }

    private static func citations(_ object: Object, depth: Int = 0) -> [Citation] {
        guard depth < 6 else { return [] }
        if let type = object["type"] as? String,["file","output_file","file_url","file_path","container_file_citation","document"].contains(type) { return [] }
        var items: [Citation] = []
        if let raw = object["url"] as? String, let url = URL(string:raw),
           url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
           url.user == nil, url.password == nil {
            items.append(Citation(url:url,title:(object["title"] as? String)?.trimmed ?? ""))
        }
        for key in ["url_citation","annotations","annotation","citations","citation","response","output","content","message","choices","delta","item"] {
            if let nested = object[key] as? Object {
                items += citations(nested,depth:depth+1)
            } else if let rows = object[key] as? [Object] {
                for row in rows.prefix(64) { items += citations(row,depth:depth+1) }
            } else if key == "citations", let urls = object[key] as? [String] {
                for url in urls.prefix(32) { items += citations(["url":url],depth:depth+1) }
            }
            if items.count >= 32 { break }
        }
        return items
    }

    static func decode(_ data: Data) throws -> Part {
        guard let dict = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw AppError("响应格式与所选协议不符。")
        }
        var result = try parse(dict)
        result.sources = citations(dict)
        result.files = ReplyFiles.collect(dict)
        return result
    }

    private static func parse(_ dict: Object) throws -> Part {
        let type = dict["type"] as? String ?? ""
        if dict["error"] is Object || dict["error"] is String || (dict["status"] as? String) == "failed" ||
            ["error","response.failed","response.incomplete"].contains(type) {
            throw AppError("模型返回错误或回复不完整，请检查模型、额度与参数。")
        }
        if let choice = (dict["choices"] as? [Object])?.first {
            let part = (choice["delta"] ?? choice["message"]) as? Object
            let raw = part?["content"] ?? part?["refusal"]
            var result = (raw as? [Object]).map { content($0) } ?? Part(piece:extractText(raw))
            for key in ["reasoning_content","reasoning","reasoning_summary","thinking"] where result.thought.isEmpty {
                result.thought = extractText(part?[key])
            }
            if let images = part?["images"] as? [Object] {
                for item in images.prefix(4) { image(item,into:&result) }
            }
            result.done = choice["finish_reason"] is String || choice["message"] != nil
            result.snapshot = choice["message"] != nil
            return result
        }
        let index = dict["output_index"] as? Int ?? 0
        let partIndex = dict["content_index"] as? Int ?? 0
        switch type {
        case "response.code_interpreter_call.in_progress","response.code_interpreter_call.interpreting":
            return Part(creatingFile:true)
        case "response.code_interpreter_call.completed": return Part(creatingFile:false)
        case "response.image_generation_call.in_progress", "response.image_generation_call.generating":
            return Part(drawing:true)
        case "response.output_item.added", "response.output_item.done":
            let item = dict["item"] as? Object
            let added = type == "response.output_item.added"
            if let item, item["type"] as? String == "image_generation_call" {
                var result = added ? Part() : content([item])
                result.drawing = added
                return result
            }
            if item?["type"] as? String == "web_search_call" { return Part(searching:added) }
            guard let item else { return Part() }
            if !added,let kind = item["type"] as? String,
               ["code_interpreter_call","image","image_url","output_image","chart","echarts","chartjs","mermaid","svg","html","latex","math"].contains(kind) {
                return content([item])
            }
            guard item["type"] as? String == "message" else { return Part() }
            if added { return Part(newMessage:true) }
            // Some compatible gateways send only output_item.done, without deltas.
            var result = Part(outputIndex:index,finalText:true)
            if let blocks = item["content"] as? [Object] {
                var parts = [String]()
                for block in blocks {
                    let parsed = content([block])
                    parts.append(parsed.piece)
                    result.images += parsed.images.prefix(4 - result.images.count)
                }
                result.messageParts = parts
            } else { result.piece = content([item]).piece }
            return result
        case "response.web_search_call.in_progress", "response.web_search_call.searching":
            return Part(searching:true)
        case "response.web_search_call.completed": return Part(searching:false)
        case "response.output_text.delta", "response.refusal.delta":
            return Part(piece:dict["delta"] as? String ?? "",outputIndex:index,contentIndex:partIndex)
        case "response.output_text.done", "response.refusal.done":
            return Part(piece:(dict["text"] ?? dict["refusal"]) as? String ?? "",outputIndex:index,contentIndex:partIndex,finalText:true)
        case "response.content_part.done":
            guard let block = dict["part"] as? Object else { return Part() }
            var result = content([block])
            result.outputIndex = index
            result.contentIndex = partIndex
            result.finalText = true
            return result
        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
            return Part(thought:dict["delta"] as? String ?? "")
        case "response.reasoning_summary_text.done":
            return Part(thought:dict["text"] as? String ?? "",snapshot:true)
        case "content_block_start":
            if let block = dict["content_block"] as? Object { return content([block]) }
            return Part()
        case "content_block_delta":
            let delta = dict["delta"] as? Object
            return Part(piece:delta?["text"] as? String ?? "",thought:delta?["thinking"] as? String ?? "")
        case "response.completed":
            let response = dict["response"] as? Object
            var result = content(response?["output"] as? [Object] ?? [])
            if result.piece.isEmpty { result.piece = response?["output_text"] as? String ?? "" }
            result.done = true
            result.snapshot = true
            return result
        case "message_stop": return Part(done:true)
        default: break
        }
        if let items = (dict["output"] ?? dict["content"]) as? [Object] {
            var result = content(items)
            result.done = true
            return result
        }
        if let text = (dict["output_text"] ?? dict["content"]) as? String { return Part(piece:text,done:true) }
        return Part()
    }

    static func validate(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw AppError("服务未返回 HTTP 状态。") }
        switch status {
        case 200..<300: return
        case 300..<400: throw AppError("接口要求跳转，请直接填写最终的 HTTPS 地址。")
        case 401,403: throw AppError("HTTP \(status) · 请核对 API Key 和模型权限。")
        case 404: throw AppError("HTTP 404 · 请核对接口路径、版本号和模型 ID。")
        case 429: throw AppError("HTTP 429 · 请求过快或额度不足。")
        case 400,422: throw AppError("HTTP \(status) · 请核对模型 ID、协议、图片支持和推理参数。")
        default: throw AppError("HTTP \(status) · 服务暂时不可用。")
        }
    }
}

struct EventReader {
    private var lines: [String] = []
    private var plain = ""
    private var streaming = false
    private var count = 0
    private var hasThought = false
    private var hasText = false
    private var partialText: [Int:[Int:String]] = [:]
    private var lastOutput: Int?
    private var accumulated = ""
    private var images: [Data] = []
    private var drawing: Bool?
    private(set) var hasImages = false
    private(set) var files = ReplyFiles()
    private var creatingFile: Bool?
    private var separateMessage = false
    private var thought = ""
    private var search: Bool?
    private var citations: [Citation] = []
    private var visited = Set<URL>()
    private var markup = ThoughtMarkup()
    private(set) var done = false

    mutating func takeThought() -> String {
        defer { thought = "" }
        return thought
    }

    mutating func packet(_ text: String) -> Wire.Part {
        defer { search = nil; citations = []; images = []; drawing = nil; creatingFile = nil }
        return Wire.Part(piece:text,thought:takeThought(),done:done,searching:search,sources:citations,
                         images:images,drawing:drawing,creatingFile:creatingFile)
    }

    private mutating func appendPart(_ text: String,output: Int,index: Int,final: Bool) -> String {
        if final {
            // text.done, content_part.done and output_item.done may all repeat
            // the same content. Only publish a suffix missing from the stream.
            let prior = partialText[output]?[index] ?? ""
            guard text.hasPrefix(prior),text != prior else { return "" }
            partialText[output,default:[:]][index] = text
            return String(text.dropFirst(prior.count))
        }
        partialText[output,default:[:]][index,default:""] += text
        return text
    }

    private mutating func consume(_ event: Wire.Part) -> String {
        done = event.done
        if let active = event.creatingFile { creatingFile = active }
        for file in event.files { files.insert(file) }
        if let value = event.searching { search = value }
        if hasText && (event.newMessage || event.searching == true) { separateMessage = true }
        for link in event.sources where visited.count < 32 {
            if visited.insert(link.url).inserted { citations.append(link) }
        }
        if !(event.snapshot && hasThought) && !event.thought.isEmpty {
            thought += event.thought
            hasThought = true
        }
        if let value = event.drawing { drawing = value }
        if !event.images.isEmpty {
            hasImages = true
            images += event.images
        }
        var raw = event.piece
        if let output = event.outputIndex {
            if let parts = event.messageParts {
                raw = ""
                for (i,part) in parts.enumerated() {
                    raw += appendPart(part,output:output,index:i,final:true)
                }
            } else {
                raw = appendPart(raw,output:output,index:event.contentIndex,final:event.finalText)
            }
            if !raw.isEmpty {
                if let lastOutput,lastOutput != output,hasText { separateMessage = true }
                lastOutput = output
            }
        }
        if event.snapshot && !accumulated.isEmpty {
            // Some gateways send the final code fence only in the final snapshot.
            raw = raw.hasPrefix(accumulated) ? String(raw.dropFirst(accumulated.count)) : ""
            if !raw.isEmpty { separateMessage = false }
        }
        if separateMessage && !raw.isEmpty { accumulated += "\n\n" }
        accumulated += raw
        let split = markup.append(raw,end:done)
        thought += split.thought
        hasThought = hasThought || !split.thought.isEmpty
        hasText = hasText || !split.text.isEmpty
        if separateMessage && !split.text.isEmpty {
            separateMessage = false
            return "\n\n" + split.text
        }
        return split.text
    }

    mutating func read(_ line: String) throws -> String {
        if done { return "" }
        count += line.utf8.count + 1
        guard count <= 32 * 1024 * 1024 else { throw AppError("回复过长，请缩短请求。") }
        if line.hasPrefix("data:") {
            streaming = true
            let event = String(line.dropFirst(5)).trimmed
            if event == "[DONE]" {
                let last = try flush()
                done = true
                return last + consume(Wire.Part(done:true))
            }
            // Deliver single-line JSON immediately, even if the server omits blank lines.
            if lines.isEmpty && event.hasSuffix("}") {
                do { return consume(try Wire.decode(Data(event.utf8))) }
                catch let error as AppError { throw error }
                catch { /* A multi-line JSON value may continue on the next data line. */ }
            }
            lines.append(event)
            return ""
        }
        if line.isEmpty { return try flush() }
        if line.hasPrefix(":") || line.hasPrefix("event:") || line.hasPrefix("id:") || line.hasPrefix("retry:") { return "" }
        if !streaming { plain += line + "\n" }
        return ""
    }

    private mutating func flush() throws -> String {
        guard !lines.isEmpty else { return "" }
        let payload = lines.joined(separator:"\n")
        lines.removeAll(keepingCapacity:true)
        if payload.isEmpty { return "" }
        return consume(try Wire.decode(Data(payload.utf8)))
    }

    mutating func finish() throws -> String {
        if done { return "" }
        if !streaming && !plain.isEmpty { return consume(try Wire.decode(Data(plain.utf8))) }
        return try flush()
    }

    var cutShort: Bool { streaming && !done }
}

// Only a leading model-supplied tag is interpreted. Later code samples stay intact.
private struct ThoughtMarkup {
    private enum Phase { case start, inside, after, body }
    private var phase = Phase.start
    private var pending = ""

    mutating func append(_ raw: String,end: Bool) -> (text:String,thought:String) {
        if phase == .body { return (raw,"") }
        pending += raw
        var thought = ""
        if phase == .start {
            let probe = pending.drop(while:{ $0.isWhitespace })
            if probe.hasPrefix("<think>") {
                pending = String(probe.dropFirst(7))
                phase = .inside
            } else if !end && "<think>".hasPrefix(probe) && pending.utf8.count < 128 {
                return ("","")
            } else { phase = .body }
        }
        if phase == .inside {
            let tag = "</think>"
            if let close = pending.range(of:tag) {
                thought = String(pending[..<close.lowerBound])
                pending = String(pending[close.upperBound...])
                phase = .after
            } else {
                var tail = 0
                if !end {
                    for n in 1..<tag.count where pending.hasSuffix(String(tag.prefix(n))) { tail = n }
                }
                thought = String(pending.dropLast(tail))
                pending = String(pending.suffix(tail))
                return ("",thought)
            }
        }
        if phase == .after {
            pending = String(pending.drop(while:{ $0.isWhitespace }))
            if !pending.isEmpty { phase = .body }
        }
        defer { pending = "" }
        return (pending,thought)
    }
}
