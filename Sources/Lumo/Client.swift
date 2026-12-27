import Foundation

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Client {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func models(_ config: Profile, key: String) async throws -> [String] {
        let (data,response) = try await session.data(for: Wire.request(config, key: key))
        try Wire.validate(response)
        return try Wire.modelList(data)
    }

    static func answer(_ config: Profile, key: String, turns: [Turn], persona: String,
                       update: @escaping @MainActor (String) -> Void) async throws -> String {
        let request = try Wire.request(config,key:key,turns:turns,persona:persona)
        let (stream,response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        try Wire.validate(response)
        var reader = EventReader()
        var output = ""
        var last = Date.distantPast
        for try await line in stream.lines {
            try Task.checkCancellation()
            let more = try reader.read(line)
            if !more.isEmpty {
                output += more
                if Date().timeIntervalSince(last) > 0.055 {
                    await update(output)
                    last = Date()
                }
            }
            if reader.done { break }
        }
        output += try reader.finish()
        try Task.checkCancellation()
        if reader.cutShort {
            await update(output)
            throw AppError("连接提前结束，可重新生成。")
        }
        guard !output.trimmed.isEmpty else { throw AppError("没有收到文字，请检查接口协议，或关闭流式输出再试。") }
        return output
    }
}
