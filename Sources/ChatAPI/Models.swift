import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct AppError: LocalizedError {
    let text: String
    init(_ message: String) { text = message }
    var errorDescription: String? { text }
}

enum APIStyle: String, Codable, CaseIterable, Identifiable {
    case chat = "Chat Completions"
    case responses = "Responses"
    case messages = "Anthropic Messages"
    var id: String { rawValue }
    var path: String {
        switch self {
        case .chat: return "chat/completions"
        case .responses: return "responses"
        case .messages: return "messages"
        }
    }
}

enum Effort: String, CaseIterable, Codable, Identifiable {
    case standard = "", low, medium, high
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "默认"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }
}

struct Profile: Identifiable, Codable, Equatable {
    var id = UUID()
    var alias = ""
    var root = ""
    var model = ""
    var style = APIStyle.chat
    var effort = Effort.standard
    var stream = true
    var webSearch: Bool?
    var reasoningSummary: Bool?
    var prompt = ""
    var useTemperature = false
    var temperature = 0.7
    var maxTokens = 4096
    var label: String { alias.trimmed.isEmpty ? model.trimmed : alias.trimmed }
    var host: String { (try? endpoint().host) ?? "" }

    func endpoint(models: Bool = false) throws -> URL {
        guard var base = URLComponents(string: root.trimmed),
              base.scheme?.lowercased() == "https",
              let host = base.host, !host.isEmpty, base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil else {
            throw AppError("请填写完整的 HTTPS 地址，不含账号、查询参数或片段。")
        }
        var path = base.percentEncodedPath
        while path.last == "/" { path.removeLast() }
        for suffix in APIStyle.allCases.map({ "/" + $0.path }) + ["/models"] {
            if path.hasSuffix(suffix) {
                path.removeLast(suffix.count)
                break
            }
        }
        base.percentEncodedPath = path + "/" + (models ? "models" : style.path)
        guard let url = base.url else { throw AppError("接口地址无效。") }
        return url
    }

    static let examples: [(String, String, String, APIStyle)] = [
        ("DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat", .chat),
        ("硅基流动", "https://api.siliconflow.cn/v1", "", .chat),
        ("阿里云百炼", "https://dashscope.aliyuncs.com/compatible-mode/v1", "", .chat),
        ("OpenRouter", "https://openrouter.ai/api/v1", "", .chat),
        ("OpenAI", "https://api.openai.com/v1", "", .responses),
        ("Anthropic", "https://api.anthropic.com/v1", "", .messages),
        ("自定义", "", "", .chat)
    ]
}

struct PayloadFile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String?
    var jpeg: Data?
}

struct Citation: Identifiable, Codable, Equatable {
    let url: URL
    let title: String
    var id: URL { url }
    var host: String { url.host ?? "" }
}

struct Turn: Identifiable, Codable, Equatable {
    var id = UUID()
    var user: Bool
    var text: String
    var files: [PayloadFile] = []
    var feedback = 0
    var note: String?
    var model: String?
    // Optional for archives created by version 1.0. Never included in sentText.
    var thought: String?
    var thinkingSeconds: Int?
    var sources: [Citation]?
    var sentText: String {
        ([text] + files.compactMap { item in
            item.text.map { "\n[附件 \(item.name)]\n\($0)\n[附件结束]" }
        }).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct ThreadItem: Identifiable, Codable {
    var id = UUID()
    var title = "新聊天"
    var updated = Date()
    var turns: [Turn] = []
    var pinned = false
    var archived = false
    var locked = false
    var project: String?
    var deer = false
    var route: String?
    var modelID: UUID?
    var shownTitle: String { locked ? "已锁定的聊天" : title }
    var exported: String {
        turns.map { ($0.user ? "我" : ($0.model ?? "助手")) + "\n" + $0.sentText }.joined(separator: "\n\n")
    }
    func matches(_ word: String) -> Bool {
        if word.isEmpty { return true }
        return !locked && (title.localizedCaseInsensitiveContains(word) ||
            turns.contains { $0.sentText.localizedCaseInsensitiveContains(word) })
    }
}

struct Library: Codable {
    var models: [Profile] = []
    var selected: UUID?
    var history: [ThreadItem] = []
    var projects: [String] = []
    var persona = "你叫小鹿，是一位温暖、机灵的中文助手。和用户自然交流，先回答关键问题，遇到不确定的信息要说明。"
    var appearance = 0
    var active: Profile? { models.first(where: { $0.id == selected }) ?? models.first }
}
