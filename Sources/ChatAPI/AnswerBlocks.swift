import SwiftUI
import Charts

enum AnswerBlock: Equatable {
    case prose(String,Int)
    case table([[String]])
    case code(String,String)
    case divider

    static func parse(_ text: String, live: Bool) -> [AnswerBlock] {
        let lines = text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var blocks = [AnswerBlock]()
        var plain = [String]()
        var i = 0
        func flush() {
            if !plain.isEmpty {
                blocks.append(.prose(plain.joined(separator:"\n"),0))
                plain.removeAll(keepingCapacity:true)
            }
        }
        while i < lines.count {
            let line = lines[i].trimmed
            if line.isEmpty {
                flush()
                i += 1
                continue
            }
            if line.hasPrefix("\u{60}\u{60}\u{60}") {
                flush()
                let language = String(line.dropFirst(3)).trimmed
                i += 1
                let start = i
                while i < lines.count && !lines[i].trimmed.hasPrefix("\u{60}\u{60}\u{60}") { i += 1 }
                blocks.append(.code(language,lines[start..<i].joined(separator:"\n")))
                if i < lines.count { i += 1 }
                continue
            }
            if line.contains("|"), i+1 < lines.count {
                let fields = cells(line)
                let separators = cells(lines[i+1])
                if fields.count > 1 && fields.count <= 24 && fields.count == separators.count &&
                    separators.allSatisfy({ cell in
                        let rule = cell.trimmingCharacters(in:CharacterSet(charactersIn:":"))
                        return rule.count >= 2 && rule.allSatisfy { $0 == "-" }
                    }) {
                    flush()
                    var rows = [fields]
                    i += 2
                    while i < lines.count && (lines[i].contains("|") || (live && i == lines.count-1 && !lines[i].isEmpty)) {
                        let row = cells(lines[i])
                        rows.append(Array(row.prefix(fields.count)) + Array(repeating:"",count:max(0,fields.count-row.count)))
                        i += 1
                    }
                    blocks.append(.table(rows))
                    continue
                }
            }
            let level = line.prefix(while:{ $0 == "#" }).count
            if level > 0 && level < 7 && line.dropFirst(level).first == " " {
                flush()
                blocks.append(.prose(String(line.dropFirst(level+1)),level))
            } else if line == "---" || line == "***" {
                flush(); blocks.append(.divider)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                plain.append("•  " + String(line.dropFirst(2)))
            } else {
                plain.append(line)
            }
            i += 1
        }
        flush()
        return blocks
    }

    private static func cells(_ string: String) -> [String] {
        var line = string.trimmed
        if line.first == "|" { line.removeFirst() }
        if line.last == "|" && !line.hasSuffix("\\|") { line.removeLast() }
        var row = [String]()
        var value = ""
        var inline = false
        for c in line {
            if c == "\u{60}" { inline.toggle() }
            if c == "|" && !inline {
                if value.last == "\\" { value.removeLast(); value.append(c) }
                else { row.append(value.trimmed); value = "" }
            } else { value.append(c) }
        }
        row.append(value.trimmed)
        return row
    }
}

// Only reparse the open paragraph, fence or table as new characters arrive.
// A blank line outside a fenced block makes all earlier blocks immutable.
struct LiveDocument {
    private var fixed: [AnswerBlock] = []
    private var paragraph = ""
    private var line = ""
    private var language: String?
    private var code = ""

    private mutating func commitParagraph() {
        guard !paragraph.isEmpty else { return }
        fixed.append(contentsOf:AnswerBlock.parse(paragraph,live:false))
        paragraph = ""
    }

    mutating func append(_ chunk: Substring) -> [AnswerBlock] {
        for character in chunk {
            if character != "\n" && character != "\r\n" {
                line.append(character)
                continue
            }
            let trimmed = line.trimmed
            if trimmed.hasPrefix("\u{60}\u{60}\u{60}") {
                if let language {
                    if code.last == "\n" { code.removeLast() }
                    fixed.append(.code(language,code))
                    self.language = nil
                    code = ""
                } else {
                    commitParagraph()
                    language = String(trimmed.dropFirst(3))
                }
            } else if language != nil {
                code += line + "\n"
            } else if trimmed.isEmpty {
                commitParagraph()
            } else {
                paragraph += line + "\n"
            }
            line = ""
        }
        // Completed code lines need no further Markdown scanning on each frame.
        if let language {
            let closing = line.trimmed.hasPrefix("\u{60}\u{60}\u{60}")
            return fixed + [.code(language,closing ? code : code + line)]
        }
        return fixed + AnswerBlock.parse(paragraph + line,live:true)
    }
}

// Cache only one uncolored value per mounted text block. Fade frames can reuse
// its Markdown runs, without keeping a global cache of past or private messages.
private final class InlineStyle: ObservableObject {
    private var key: String?
    private var base = AttributedString()

    func formatted(_ value: String) -> AttributedString {
        if key != value {
            key = value
            base = (try? AttributedString(markdown:value,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace)))
                ?? AttributedString(value)
        }
        return base
    }
}

private struct InlineAnswer: View, Equatable {
    let value: String
    var trail: [Int] = []
    @Environment(\.colorScheme) private var scheme
    var markdown = true
    @StateObject private var cache = InlineStyle()

    nonisolated static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.value == rhs.value && lhs.trail == rhs.trail && lhs.markdown == rhs.markdown
    }

    private var styled: AttributedString {
        var result = markdown ? cache.formatted(value) : AttributedString(value)
        // Rebase from the end after each mutation. AttributedString indices
        // need not survive a run split. Do not dim settled words on a new burst.
        for (offset,age) in trail.enumerated() {
            let chars = result.characters
            guard let upper = chars.index(chars.endIndex,offsetBy:-offset,limitedBy:chars.startIndex),
                  upper != chars.startIndex else { break }
            let lower = chars.index(before:upper)
            let t = min(1,max(Double(age)/7,Double(offset)/11))
            let ink = scheme == .dark ? 1.0 : 0.0
            let blue = Color(red:0.16 + (ink-0.16)*t,
                             green:0.60 + (ink-0.60)*t,
                             blue:0.69 + (ink-0.69)*t)
            result[lower..<upper].foregroundColor = blue.opacity(0.19 + 0.81*t)
        }
        return result
    }

    var body: some View {
        Text(styled).fixedSize(horizontal:false,vertical:true)
    }
}

struct RichReply: View, Equatable {
    let source: String
    var liveBlocks: [AnswerBlock]?
    var trail: [Int] = []
    var body: some View {
        let blocks = liveBlocks ?? AnswerBlock.parse(source,live:false)
        let live = liveBlocks != nil
        VStack(alignment:.leading,spacing:15) {
            ForEach(blocks.indices,id:\.self) { index in
                AnswerSection(block:blocks[index],trail:index == blocks.count-1 ? trail : [],live:live)
                    .equatable()
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .textSelection(.enabled)
    }
}

private struct AnswerSection: View, Equatable {
    let block: AnswerBlock
    let trail: [Int]
    let live: Bool
    var body: some View {
        switch block {
        case let .prose(text,level):
            InlineAnswer(value:text,trail:trail)
                .font(level == 0 ? .system(size:17) : .system(size:level == 1 ? 21 : 19,weight:.semibold))
                .lineSpacing(6)
        case let .code(language,code):
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(language.isEmpty ? "代码" : language).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button { UIPasteboard.general.string = code } label: {
                        Label("复制",systemImage:"doc.on.doc").font(.caption)
                    }
                }
                ScrollView(.horizontal) {
                    InlineAnswer(value:code,trail:trail,markdown:false)
                        .font(.system(.footnote,design:.monospaced)).fixedSize()
                }
            }.padding(14).background(.primary.opacity(0.043),in:RoundedRectangle(cornerRadius:17))
        case let .table(rows):
            AnswerTable(rows:rows,trail:trail,live:live)
        case .divider: Divider()
        }
    }
}

private struct PlotPoint: Identifiable {
    let id: Int
    let label: String
    let number: Double
    let suffix: String
}

private struct AnswerTable: View {
    let rows: [[String]]
    let trail: [Int]
    let live: Bool
    @State private var column = 0
    @State private var selected: Int?
    @State private var trend = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var header: [String] { rows.first ?? [] }

    private func points(_ column: Int) -> [PlotPoint] {
        guard rows.count >= 3 && rows.count <= 51 && column > 0 && column < header.count else { return [] }
        var values: [PlotPoint] = []
        for i in 1..<rows.count {
            let raw = rows[i][column].replacingOccurrences(of:"**",with:"").trimmed
            let suffix = raw.hasSuffix("%") ? "%" : ""
            let numeric = String(raw.dropLast(suffix.count))
            if numeric.contains(",") {
                let pattern = #"^[+-]?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$"#
                guard numeric.range(of:pattern,options:.regularExpression) != nil else { return [] }
            }
            let clean = numeric.replacingOccurrences(of:",",with:"")
            guard let value = Double(clean), value.isFinite, abs(value) <= 1e18,
                  values.first == nil || values.first?.suffix == suffix else { return [] }
            values.append(PlotPoint(id:i,label:rows[i][0],number:value,suffix:suffix))
        }
        return values
    }

    var body: some View {
        let metrics = live ? [] : header.indices.filter { !points($0).isEmpty }
        VStack(alignment:.leading,spacing:8) {
            if !metrics.isEmpty {
                HStack {
                    Menu {
                        Button("表格") { column = 0; selected = nil }
                        ForEach(metrics,id:\.self) { index in
                            Button(header[index]) { column = index; selected = nil }
                        }
                    } label: {
                        Label(metrics.contains(column) ? header[column] : "查看图表",systemImage:"chart.bar.xaxis")
                            .font(.subheadline.weight(.medium)).lineLimit(1)
                            .padding(.horizontal,12).frame(height:38).frost(20,interactive:true)
                    }
                    if metrics.contains(column) {
                        Spacer(minLength:4)
                        Picker("图表样式",selection:$trend) {
                            Image(systemName:"chart.bar.fill").accessibilityLabel("条形图").tag(false)
                            Image(systemName:"chart.xyaxis.line").accessibilityLabel("折线图").tag(true)
                        }
                        .pickerStyle(.segmented).frame(width:101)
                        Button { column = 0; selected = nil } label: {
                            Image(systemName:"tablecells").frame(width:38,height:38)
                        }.frost(20,interactive:true).accessibilityLabel("返回表格")
                    }
                }
            }
            if column == 0 || !metrics.contains(column) {
                ScrollView(.horizontal,showsIndicators:true) {
                    Grid(alignment:.leading,horizontalSpacing:21,verticalSpacing:0) {
                        ForEach(rows.indices,id:\.self) { r in
                            GridRow(alignment:.top) {
                                ForEach(rows[r].indices,id:\.self) { c in
                                    let lastCell = r == rows.count-1 && c == rows[r].lastIndex(where:{ !$0.isEmpty })
                                    InlineAnswer(value:rows[r][c],trail:lastCell ? trail : [])
                                        .equatable()
                                        .font(.system(size:15,weight:r == 0 ? .semibold : .regular))
                                        .lineSpacing(4).frame(minWidth:72,idealWidth:nil,maxWidth:230,alignment:.leading)
                                        .padding(.vertical,11)
                                }
                            }
                            Divider().gridCellUnsizedAxes(.horizontal)
                        }
                    }.fixedSize(horizontal:true,vertical:false)
                }
                .padding(.bottom,5)
            } else {
                let data = points(column)
                if trend {
                    linePlot(data,metric:header[column])
                } else {
                    barPlot(data,metric:header[column])
                }
                if let selected, let point = data.first(where:{ $0.id == selected }) {
                    Text(point.label + "  ·  " + rows[selected][column]).font(.callout.weight(.medium))
                } else { Text(trend ? "沿折线滑动查看数值" : "点按条形查看数值").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .animation(reduce ? nil : .snappy(duration:0.25),value:column)
        .animation(reduce ? nil : .snappy(duration:0.25),value:trend)
    }

    private func barPlot(_ data: [PlotPoint],metric: String) -> some View {
        Chart(data) { point in
            BarMark(x:.value(metric,point.number),y:.value("项目",String(point.id)))
                .foregroundStyle(Color.cyan.gradient)
                .cornerRadius(5)
                .opacity(selected == nil || selected == point.id ? 1 : 0.35)
                .accessibilityLabel(point.label)
                .accessibilityValue(String(point.number) + point.suffix)
        }
        .chartYAxis {
            AxisMarks(values:data.map { String($0.id) }) { mark in
                AxisValueLabel {
                    if let key = mark.as(String.self), let i = Int(key), rows.indices.contains(i) {
                        Text(rows[i][0]).lineLimit(1).frame(maxWidth:95)
                    }
                }
            }
        }
        .chartYSelection(value:Binding<String?>(get:{ selected.map { String($0) } },set:{ selected = $0.flatMap { Int($0) } }))
        .frame(height:max(150,CGFloat(data.count)*34))
    }

    private func linePlot(_ data: [PlotPoint],metric: String) -> some View {
        let stride = max(1,Int(ceil(Double(data.count)/5)))
        let marks = data.filter { ($0.id-1).isMultiple(of:stride) || $0.id == data.count }.map(\.id)
        return Chart(data) { point in
            LineMark(x:.value("顺序",point.id),y:.value(metric,point.number))
                .foregroundStyle(.cyan)
                .lineStyle(StrokeStyle(lineWidth:2.5,lineCap:.round,lineJoin:.round))
                .accessibilityLabel(point.label)
                .accessibilityValue(String(point.number) + point.suffix)
            if selected == point.id {
                RuleMark(x:.value("顺序",point.id))
                    .foregroundStyle(.secondary.opacity(0.35))
            }
            PointMark(x:.value("顺序",point.id),y:.value(metric,point.number))
                .symbolSize(selected == point.id ? 68 : 17)
                .foregroundStyle(selected == point.id ? Color.blue : Color.cyan)
        }
        .chartXAxis {
            AxisMarks(values:marks) { mark in
                AxisValueLabel {
                    if let key = mark.as(Int.self),rows.indices.contains(key) {
                        Text(rows[key][0]).lineLimit(1).frame(maxWidth:56)
                    }
                }
            }
        }
        .chartXSelection(value:$selected)
        .frame(height:220)
    }
}
