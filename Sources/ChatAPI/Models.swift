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

enum SearchMode: String, Codable, CaseIterable, Identifiable {
    case automatic, always, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "由模型决定"
        case .always: return "每次搜索"
        case .off: return "关闭搜索"
        }
    }
    var symbol: String {
        switch self {
        case .automatic: return "sparkles"
        case .always: return "globe"
        case .off: return "minus.circle"
        }
    }
}

enum Effort: String, CaseIterable, Codable, Identifiable {
    case standard = "", automatic = "auto", low, medium, high, xhigh, max
    static let dial: [Effort] = [.low,.medium,.high,.xhigh,.max]

    static func dialIndex(_ effort: Effort) -> Int {
        dial.firstIndex(of:effort) ?? dial.count / 2
    }

    static func dialValue(_ step: Int) -> Effort {
        let offset = step % dial.count
        return dial[offset < 0 ? offset + dial.count : offset]
    }

    static func dialOffset(index: Int,position: CGFloat) -> CGFloat {
        let cycle = CGFloat(dial.count)
        let delta = CGFloat(index) - position
        return delta - (delta / cycle).rounded() * cycle
    }

    var isFixed: Bool { self != .standard && self != .automatic }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "默认"
        case .automatic: return "AI 决定"
        case .low: return "轻度"
        case .medium: return "中"
        case .high: return "高"
        case .xhigh: return "极高"
        case .max: return "最高"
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
    var imageGeneration: Bool?
    var fileGeneration: Bool?
    func filePrompt(for question: String,includeFormat: Bool = false) -> String {
        let tool = style == .responses && fileGeneration == true
        let requested = question.range(of:#"(?i)(文件|导出|下载|另存|文档|演示文稿|电子表格|生成.{0,12}表格|\b(?:file|download|export|document|excel|word|powerpoint)\b|pdf|docx?|pptx?|xlsx?|csv|\.md\b|\.html\b|\.txt\b)"#,options:.regularExpression) != nil
        guard tool || visualEnabled || requested || includeFormat else { return "" }
        return """
        仅在用户明确要求交付文件时使用以下规则。\(tool ? "可用 Python 工具生成实际文件并返回文件链接，尤其是 PDF、Office 和压缩包。" : "")
        文本文件可直接输出围栏，首行写三个反引号紧跟 file 和空格、带扩展名的文件名，例如 file 报告.md。下一行开始写完整内容，独占一行的相同围栏结束。可使用四个反引号包裹含代码块的文档。
        不要用文本冒充二进制文件，不要编造下载链接。没有实际文件工具时，可提供 Markdown、HTML 或 CSV 文件并说明格式。
        """
    }
    var visualGuidance: Bool?
    var prompt = ""
    static let astra = "gpt-6.3-astra"
    var isAstra: Bool {
        guard let name = model.trimmed.lowercased().split(separator:"/").last?.split(separator:":").first else { return false }
        return name == Self.astra || name.hasPrefix(Self.astra + "-") || name == "gpt6.3astra"
    }
    var efforts: [Effort] {
        if style == .messages { return [.standard,.automatic] }
        var values: [Effort] = [.standard,.automatic,.low,.medium,.high]
        if isAstra && style != .messages {
            values.append(.xhigh)
            if style == .responses { values.append(.max) }
        }
        return values
    }
    // UI levels are independent of the endpoint's supported parameter values.
    var nativeEffort: Effort? {
        effort.isFixed && efforts.contains(effort) ? effort : nil
    }

    var effortGuidance: String {
        guard effort.isFixed, nativeEffort == nil else { return "" }
        switch effort {
        case .low: return "轻度思考。直接处理问题，简洁给出必要结果。"
        case .medium: return "中等思考。梳理关键条件，核对结论后回答。"
        case .high: return "高强度思考。认真分析相互依赖的条件，核对结论和边界情况。"
        case .xhigh: return "极高强度思考。分解复杂约束，检查关键假设、反例与例外情况，验证结论。"
        case .max: return "最高强度思考。完整核对所有约束，尽可能用独立方法交叉验证，说明仍有的不确定性。"
        case .standard,.automatic: return ""
        }
    }

    var visualEnabled: Bool { visualGuidance ?? isAstra }
    var visualPrompt: String {
        guard visualEnabled else { return "" }
        return """
        如用户需要可视化，直接在回答中提供可渲染内容。对比用 Markdown 表格，数学公式用 $...$ 或独立行的 $$...$$。
        流程、时序和思维导图用 mermaid 代码块，数据图用 echarts 代码块，内容为严格 JSON 对象，含 series、适用的坐标轴和单位，避免函数与外部资源。矢量示意图可用独立 svg 代码块，写明 viewBox。每个代码块单独闭合，图前后简述要点，不编造数据。用户指定格式时遵循用户要求。
        """
    }
    var useTemperature = false
    var temperature = 0.7
    var maxTokens = 4096
    var label: String { alias.trimmed.isEmpty ? model.trimmed : alias.trimmed }
    // Format bare GPT identifiers for display only. Preserve aliases and provider paths.
    private var gptDisplayName: String? {
        let name = model.trimmed
        guard alias.trimmed.isEmpty, name.lowercased().hasPrefix("gpt-"),
              !name.contains("/"), !name.contains(":") else { return nil }
        let parts = name.dropFirst(4).split(separator:"-",omittingEmptySubsequences:false)
        guard let version = parts.first, version.first?.isNumber == true,
              parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let suffix = parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return ([String(version)] + suffix).joined(separator:" ")
    }
    var selectorName: String { gptDisplayName.map { "GPT-" + $0 } ?? label }
    var selectorShortName: String { gptDisplayName ?? label }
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
        ("GPT-6.3 Astra", "https://api.openai.com/v1", Profile.astra, .responses),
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
    var document: Data?
}

struct Citation: Identifiable, Codable, Equatable {
    let url: URL
    let title: String
    var snippet: String?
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
    var searchedWeb: Bool?
    var searchEngine: String?
    var searchFailed: Bool?
    var skippedSearch: Bool?
    // Output-only media. Never serialize it as a user upload or title prompt.
    var mediaWarning: String?
    var generatedImages: [Data]?
    var outputFiles: [ReplyFile]?
    var agentRun: AgentRun?
    // A receipt only references the local memory. It never contains a second copy.
    var memoryID: UUID?
    var memoryDate: Date?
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
    var deer: Bool? // Preserve legacy archives, never activate a role from them.
    var agent: AgentMode?
    var route: String?
    var modelID: UUID?
    var needsTitle: Bool?
    var shownTitle: String { locked ? "已锁定的聊天" : title }
    var exported: String {
        turns.filter { $0.memoryID == nil }.map { ($0.user ? "我" : ($0.model ?? "助手")) + "\n" + $0.sentText }.joined(separator: "\n\n")
    }
    func matches(_ word: String) -> Bool {
        if word.isEmpty { return true }
        return !locked && (title.localizedCaseInsensitiveContains(word) ||
            turns.contains { $0.sentText.localizedCaseInsensitiveContains(word) })
    }
}

struct SavedMemory: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var enabled = true
    var updated = Date()
}

struct Personalization: Codable, Equatable {
    var enabled = true
    var name = ""
    var occupation = ""
    var about = ""
    var language = "跟随提问"
    var tone = "自然"
    var length = "自动"
    var instructions = ""

    var prompt: String {
        guard enabled else { return "" }
        var lines = [String]()
        if !name.trimmed.isEmpty { lines.append("称呼用户为「\(name.trimmed)」。") }
        if !occupation.trimmed.isEmpty { lines.append("用户身份或职业：\(occupation.trimmed)") }
        if !about.trimmed.isEmpty { lines.append("用户背景：\(about.trimmed)") }
        if language != "跟随提问" { lines.append("优先使用\(language)作答。") }
        if tone != "自然" { lines.append("语气：\(tone)。") }
        if length != "自动" { lines.append("回答篇幅：\(length)。") }
        if !instructions.trimmed.isEmpty { lines.append(instructions.trimmed) }
        return lines.joined(separator:"\n")
    }
}

struct Library: Codable {
    var models: [Profile] = []
    var selected: UUID?
    var history: [ThreadItem] = []
    var projects: [String] = []
    var persona: String? // Keep a pre-1.6 custom prompt when re-saving old data.
    var appearance = 0
    // Missing in archives created before 1.2.
    var clearGlass: Bool?
    var autoTitle: Bool?
    var autoPreviewFiles: Bool?
    var media: MediaSettings?
    var defaultSearch: SearchMode?
    var preferredSearch: SearchMode { defaultSearch ?? .automatic }
    var personalization: Personalization?
    var memories: [SavedMemory]?
    var memoryEnabled: Bool?

    var preferences: Personalization { personalization ?? Personalization() }
    var memoryList: [SavedMemory] { memories ?? [] }
    var usesMemory: Bool { memoryEnabled ?? true }

    func instructions(for thread: ThreadItem, temporary: Bool) -> String {
        var parts = [String]()
        if !temporary && !thread.locked {
            let customization = preferences.prompt
            if !customization.isEmpty { parts.append(customization) }
            let saved = memoryList.filter(\.enabled)
            if usesMemory && !saved.isEmpty {
                let notes = saved.map { "• " + $0.text }.joined(separator:"\n")
                parts.append("用户主动保存的记忆，作为相关背景参考。请优先遵循本次要求，避免主动复述无关隐私。\n" + notes)
            }
        }
        return parts.joined(separator:"\n\n")
    }
    mutating func renameModel(id: UUID, to name: String) throws {
        guard let index = models.firstIndex(where:{ $0.id == id }) else {
            throw AppError("此模型已被删除，请重新选择。")
        }
        models[index].alias = name.trimmed
    }

    var active: Profile? { models.first(where: { $0.id == selected }) ?? models.first }
}
