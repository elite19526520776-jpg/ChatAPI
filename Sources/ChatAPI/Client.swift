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
                       decideSearch: Bool = false,
                       update: @escaping @MainActor (Wire.Part) -> Void) async throws -> String {
        try Task.checkCancellation()
        let system = decideSearch ? persona + "\n\n" + SearchDecision.instructions : persona
        let request = try Wire.request(config,key:key,turns:turns,persona:system)
        var decision = SearchDecision(enabled:decideSearch)
        let (stream,response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        try Wire.validate(response)
        var reader = EventReader()
        var output = ""
        func publish(_ part: Wire.Part) async {
            if !part.piece.isEmpty || !part.thought.isEmpty || part.searching != nil ||
                !part.sources.isEmpty || part.drawing != nil || !part.images.isEmpty {
                await update(part)
            }
        }
        for try await line in stream.lines {
            try Task.checkCancellation()
            let chunk = try reader.read(line)
            let more = try decision.consume(chunk,finished:reader.done)
            output += more
            await publish(reader.packet(more))
            if reader.done { break }
        }
        let remaining = try reader.finish()
        let tail = try decision.consume(remaining,finished:!reader.cutShort)
        output += tail
        await publish(reader.packet(tail))
        try Task.checkCancellation()
        if reader.cutShort {
            throw AppError("连接提前结束，可重新生成。")
        }
        guard reader.hasImages || !output.trimmed.isEmpty else { throw AppError("没有收到可显示的文字或图片，请检查接口协议、图片大小或流式输出设置。") }
        return output
    }
}
