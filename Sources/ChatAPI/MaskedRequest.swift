import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension MediaService {
    // Never infer a new host for an existing key. An explicit path allows
    // compatible proxies with a different route on the same service.
    func editingService() throws -> Self {
        let origin = try createURL()
        let raw = editEndpoint?.trimmed ?? ""
        let address: URL
        if raw.isEmpty {
            guard origin.path.hasSuffix("/images/generations") || origin.path.hasSuffix("/images/generations/") else {
                throw AppError("请到「设置 → 生成接口 → 生图」填写完整的局部编辑地址。")
            }
            address = origin.deletingLastPathComponent().appendingPathComponent("edits")
        } else { address = try Self.https(raw) }
        guard address.host?.lowercased() == origin.host?.lowercased(),
              (address.port ?? 443) == (origin.port ?? 443), address.query == nil else {
            throw AppError("局部编辑地址需与生图接口同域、同端口，且不能包含查询参数。")
        }
        var result = self
        result.endpoint = address.absoluteString
        if let override = editModel?.trimmed, !override.isEmpty { result.model = override }
        result.format = .form
        result.extra = ""
        result.size = ""
        guard !result.model.trimmed.isEmpty else { throw AppError("请填写局部编辑模型或生图模型。") }
        return result
    }

    func maskedRequest(key: String, input: Data, mask: Data, instruction: String) throws -> URLRequest {
        guard enabled, !input.isEmpty, !mask.isEmpty, !instruction.trimmed.isEmpty,
              instruction.utf8.count <= 16000 else { throw AppError("请检查生图开关、选区与编辑要求。") }
        let boundary = "ChatAPI-" + UUID().uuidString
        var body = Data()
        func field(_ header: String, _ bytes: Data) {
            body.append(Data(("--" + boundary + "\r\nContent-Disposition: form-data; " + header + "\r\n\r\n").utf8))
            body.append(bytes)
            body.append(Data("\r\n".utf8))
        }
        field("name=\"model\"",Data(model.trimmed.utf8))
        field("name=\"prompt\"",Data(instruction.trimmed.utf8))
        field("name=\"image\"; filename=\"image.png\"\r\nContent-Type: image/png",input)
        field("name=\"mask\"; filename=\"mask.png\"\r\nContent-Type: image/png",mask)
        body.append(Data(("--" + boundary + "--\r\n").utf8))
        guard body.count <= 24 * 1024 * 1024 else { throw AppError("图片和蒙版过大，请使用更小的图片。") }
        var req = try request(kind:.image,key:key)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=" + boundary,forHTTPHeaderField:"Content-Type")
        req.httpBody = body
        return req
    }
}
