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
        let system = [config.prompt.trimmed, persona.trimmed].filter { !$0.isEmpty }.joined(separator: "\n")
        let style = config.style
        var messages: [Object] = turns.compactMap { turn in
            let text = turn.sentText
            let photos = turn.files.compactMap(\.jpeg)
            guard !text.isEmpty || !photos.isEmpty else { return nil }
            var item: Object = ["role": turn.user ? "user" : "assistant", "content": text]
            if !photos.isEmpty {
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
            if config.effort != .standard { body["reasoning_effort"] = config.effort.rawValue }
        case .responses:
            body["input"] = messages
            body["store"] = false
            if !system.isEmpty { body["instructions"] = system }
            if config.effort != .standard { body["reasoning"] = ["effort":config.effort.rawValue] }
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

    static func decode(_ data: Data) throws -> (piece: String, done: Bool) {
        guard let dict = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw AppError("响应格式与所选协议不符。")
        }
        let type = dict["type"] as? String ?? ""
        if dict["error"] is Object || dict["error"] is String || (dict["status"] as? String) == "failed" ||
            ["error","response.failed","response.incomplete"].contains(type) {
            throw AppError("模型返回错误或回复不完整，请检查模型、额度与参数。")
        }
        if let choice = (dict["choices"] as? [Object])?.first {
            let part = (choice["delta"] ?? choice["message"]) as? Object
            let value = extractText(part?["content"] ?? part?["refusal"])
            return (value, choice["finish_reason"] is String || choice["message"] != nil)
        }
        switch type {
        case "response.output_text.delta", "response.refusal.delta":
            return (dict["delta"] as? String ?? "", false)
        case "content_block_delta":
            return ((dict["delta"] as? Object)?["text"] as? String ?? "", false)
        case "response.completed","message_stop": return ("",true)
        default: break
        }
        if let items = dict["output"] as? [Object] {
            return (items.map { extractText($0["content"]) }.joined(), true)
        }
        if let text = dict["output_text"] as? String { return (text,true) }
        if dict["content"] != nil { return (extractText(dict["content"]),true) }
        return ("",false)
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
    private(set) var done = false

    mutating func read(_ line: String) throws -> String {
        if done { return "" }
        count += line.utf8.count + 1
        guard count <= 12 * 1024 * 1024 else { throw AppError("回复过长，请缩短请求。") }
        if line.hasPrefix("data:") {
            streaming = true
            let event = String(line.dropFirst(5)).trimmed
            if event == "[DONE]" {
                let last = try flush()
                done = true
                return last
            }
            // Some compatible servers omit the empty separator between JSON records.
            let previous = lines.joined(separator: "\n")
            var pending = ""
            if !previous.isEmpty, (try? JSONSerialization.jsonObject(with: Data(previous.utf8))) != nil {
                pending = try flush()
            }
            if !done { lines.append(event) }
            return pending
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
        let result = try Wire.decode(Data(payload.utf8))
        done = result.done
        return result.piece
    }

    mutating func finish() throws -> String {
        if done { return "" }
        if !streaming && !plain.isEmpty { return try Wire.decode(Data(plain.utf8)).piece }
        return try flush()
    }

    var cutShort: Bool { streaming && !done }
}
