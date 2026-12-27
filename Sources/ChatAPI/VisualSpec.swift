import Foundation

struct VisualSpec: Hashable {
    enum Kind: String, Hashable {
        case mermaid, echarts, chart, svg, html, latex, mathText, mathTable
        var title: String {
            switch self {
            case .mermaid: return "图解"
            case .chart, .echarts: return "数据图表"
            case .svg: return "矢量图"
            case .html: return "静态网页"
            case .latex: return "公式"
            case .mathText: return "数学排版"
            case .mathTable: return "公式表格"
            }
        }

        var symbol: String {
            switch self {
            case .mermaid: return "point.3.connected.trianglepath.dotted"
            case .chart,.echarts: return "chart.bar.xaxis"
            case .svg: return "scribble.variable"
            case .html: return "safari"
            default: return "function"
            }
        }

        var estimate: CGFloat {
            switch self {
            case .mathText: return 78
            case .latex: return 88
            case .chart,.echarts: return 320
            default: return 240
            }
        }
    }

    let kind: Kind
    let source: String
    var compact: Bool { kind == .mathText || kind == .latex }

    static func format(_ language: String) -> Kind? {
        let tag = language.trimmed.lowercased().split(whereSeparator:\.isWhitespace).first ?? ""
        switch tag {
        case "mermaid","mmd": return .mermaid
        case "chart","chartjs","chart.js","chart-js","chart-json": return .chart
        case "echarts","echart","apache-echarts": return .echarts
        case "svg": return .svg
        case "html","html5","htm": return .html
        case "math","tex","latex","katex","mathjax": return .latex
        default: return nil
        }
    }

    static func detect(_ language: String,code: String) -> Kind? {
        let explicit = format(language)
        if let explicit,explicit != .chart,explicit != .echarts { return explicit }
        let tag = language.trimmed.lowercased().split(whereSeparator:\.isWhitespace).first ?? ""
        guard explicit != nil || ["","json","xml","jsonc"].contains(tag),
              code.utf8.count <= 320_000 else { return explicit }
        let text = code.trimmed
        if text.hasPrefix("<svg") || (text.hasPrefix("<?xml") && text.contains("<svg")) { return .svg }
        if tag.isEmpty {
            if text.range(of:#"^(flowchart|graph)\s+(TD|TB|LR|RL|BT)\b|^(sequenceDiagram|mindmap|stateDiagram-v2|classDiagram|erDiagram|gantt|timeline|quadrantChart|xychart(?:-beta)?)\s*\n"#,options:.regularExpression) != nil {
                return .mermaid
            }
            if text.lowercased().hasPrefix("<!doctype html") || text.hasPrefix("<html") { return .html }
        }
        // "chart" is used by gateways for both libraries. Prefer the data shape.
        if text.hasPrefix("{"),let object = try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any] {
            if object["series"] is [[String:Any]] || object["series"] is [String:Any] { return .echarts }
            if object["type"] is String, let data = object["data"] as? [String:Any],data["datasets"] != nil { return .chart }
            if object["type"] is String,object["labels"] is [Any],
               (object["values"] ?? object["data"] ?? object["datasets"]) is [Any] { return .chart }
        }
        return explicit
    }

    static func hasMath(_ text: String) -> Bool {
        guard text.contains("$") || text.contains("\\") else { return false }
        let pattern = #"\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([\s\S]+?\\\)|(?<!\\)\$(?![\s$])[^$\n]+?(?<!\s)\$(?![0-9])|\\begin\{(equation|align|gather|matrix|cases)\*?\}"#
        return text.range(of:pattern,options:.regularExpression) != nil
    }
}

extension AnswerBlock {
    static func fenced(_ language: String,_ code: String,closed: Bool) -> AnswerBlock {
        guard closed,let kind = VisualSpec.detect(language,code:code) else { return .code(language,code) }
        return .visual(VisualSpec(kind:kind,source:code))
    }

    static func paragraphBlocks(_ value: String,live: Bool) -> [AnswerBlock] {
        if live {
            if value.contains("](data:image/") || value.contains("](<data:image/") {
                return [.loadingPicture]
            }
            return [.prose(value,0)]
        }
        func formatted(_ text: String) -> AnswerBlock {
            if text.hasPrefix("{"),text.hasSuffix("}"),let kind = VisualSpec.detect("",code:text) {
                return .visual(VisualSpec(kind:kind,source:text))
            }
            if VisualSpec.hasMath(text) { return .visual(VisualSpec(kind:.mathText,source:text)) }
            if text.hasPrefix("> ") {
                return .quote(text.components(separatedBy:"\n").map {
                    $0.hasPrefix("> ") ? String($0.dropFirst(2)) : $0
                }.joined(separator:"\n"))
            }
            return .prose(text,0)
        }
        guard value.contains("!["),let pattern = try? NSRegularExpression(
            pattern:#"!\[([^\]\n]*)\]\(\s*<?(https://[^\s>]+?|data:image/[\w.+-]+;base64,[A-Za-z0-9+/=]+)>?(?:\s+"[^"\n]*")?\s*\)"#)
        else { return [formatted(value)] }
        var blocks = [AnswerBlock]()
        var start = value.startIndex
        for match in pattern.matches(in:value,range:NSRange(value.startIndex...,in:value)).prefix(16) {
            guard let range = Range(match.range,in:value),
                  let alt = Range(match.range(at:1),in:value),let url = Range(match.range(at:2),in:value) else { continue }
            let before = String(value[start..<range.lowerBound]).trimmed
            if !before.isEmpty { blocks.append(formatted(before)) }
            blocks.append(.picture(String(value[url]),String(value[alt])))
            start = range.upperBound
        }
        let rest = String(value[start...]).trimmed
        if !rest.isEmpty { blocks.append(formatted(rest)) }
        return blocks
    }
}
