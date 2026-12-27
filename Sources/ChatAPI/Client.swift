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

    // One bounded decision request for skill routing and reasoning together.
    // No history files, visual tools, searches, or file downloads on this pass.
    static func decide(_ task: AgentRequest,key: String) async throws -> AgentRun {
        guard task.needsDecision else { return task.resolve(nil) }
        let reply = try await withThrowingTaskGroup(of:String?.self) { group in
            group.addTask {
                try? await answer(task.planner,key:key,turns:[Turn(user:true,text:task.excerpt)],
                                  persona:"",receiveFiles:false,planning:true) { _ in }
            }
            group.addTask {
                try await Task.sleep(for:.seconds(20))
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        try Task.checkCancellation()
        return task.resolve(reply)
    }

    static func answer(_ config: Profile, key: String, turns: [Turn], persona: String,
                       decideSearch: Bool = false,receiveFiles: Bool = true,planning: Bool = false,extended: Bool = false,
                       update: @escaping @MainActor (Wire.Part) -> Void) async throws -> String {
        try Task.checkCancellation()
        let system = decideSearch ? persona + "\n\n" + SearchDecision.instructions : persona
        var request = try Wire.request(config,key:key,turns:turns,persona:system)
        if extended { request.timeoutInterval = 600 }
        if planning { request.timeoutInterval = 20 }
        var decision = SearchDecision(enabled:decideSearch)
        let (stream,response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        try Wire.validate(response)
        var reader = EventReader()
        var output = ""
        var planningBytes = 0
        func publish(_ part: Wire.Part) async {
            if !part.piece.isEmpty || !part.thought.isEmpty || part.searching != nil ||
                !part.sources.isEmpty || part.drawing != nil || !part.images.isEmpty ||
                part.creatingFile != nil || !part.files.isEmpty {
                await update(part)
            }
        }
        for try await line in stream.lines {
            try Task.checkCancellation()
            if planning {
                planningBytes += line.utf8.count + 1
                guard planningBytes <= 256 * 1024 else { throw AppError("任务分类返回过长。") }
            }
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
        if receiveFiles {
            var files = reader.files
            output = files.extract(from:output)
            if !files.items.isEmpty {
                await update(Wire.Part(creatingFile:true))
                var completed = [ReplyFile]()
                var room = ReplyFile.totalLimit - files.items.reduce(0) { $0 + ($1.data?.count ?? 0) }
                for var file in files.items {
                    try Task.checkCancellation()
                    if file.data == nil && file.fileID != nil {
                        do {
                            let request = try file.request(profile:config,key:key)
                            file = try await download(request,file:file,limit:min(room,ReplyFile.byteLimit))
                            room -= file.data?.count ?? 0
                        } catch {
                            try Task.checkCancellation()
                            file.issue = (error as? AppError)?.text ?? "文件下载失败，请检查网络后重新生成"
                        }
                    }
                    file.containerID = nil
                    file.fileID = nil
                    completed.append(file)
                }
                try Task.checkCancellation()
                await update(Wire.Part(files:completed,creatingFile:false))
                return output
            }
        }
        guard reader.hasImages || !output.trimmed.isEmpty else { throw AppError("没有收到可显示的文字、图片或文件，请检查接口协议、附件大小或流式输出设置。") }
        return output
    }

    static func download(_ request: URLRequest,file: ReplyFile,limit: Int = ReplyFile.byteLimit) async throws -> ReplyFile {
        guard limit > 0 else { throw AppError("本轮文件总大小超过 20 MB") }
        let (bytes,response) = try await session.bytes(for:request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse,http.statusCode == 200 else {
            throw AppError("文件无法取回，可能已过期或接口未支持下载")
        }
        let mime = response.mimeType?.lowercased()
        guard (mime != "text/html" || ["html","htm"].contains(file.ext)) &&
              (mime != "application/json" || file.ext == "json") else {
            throw AppError("下载地址未返回对应的文件")
        }
        let sizeError = AppError(limit == ReplyFile.byteLimit ? "文件超过 12 MB" : "本轮文件总大小超过 20 MB")
        guard response.expectedContentLength <= Int64(limit) else { throw sizeError }
        var data = Data()
        if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard data.count < limit else { throw sizeError }
            data.append(byte)
            if data.count % 16384 == 0 { try Task.checkCancellation() }
        }
        guard !data.isEmpty else { throw AppError("文件内容为空") }
        var received = file
        received.inferExtension(mime)
        if received.ext == "pdf" && !data.prefix(1024).contains(Data("%PDF-".utf8)) {
            throw AppError("返回的文件不是有效 PDF")
        }
        received.data = data
        received.issue = nil
        return received
    }
}
