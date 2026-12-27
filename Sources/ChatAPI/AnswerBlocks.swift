import SwiftUI
import Charts

enum AnswerBlock: Equatable {
    case prose(String,Int)
    case table([[String]])
    case code(String,String)
    case divider
    case visual(VisualSpec)
    case preparing(VisualSpec.Kind)
    case picture(String,String)
    case loadingPicture
    case writingFile(String,Bool)
    case quote(String)

    static func parse(_ text: String, live: Bool) -> [AnswerBlock] {
        let lines = text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var blocks = [AnswerBlock]()
        var plain = [String]()
        var i = 0
        func flush() {
            if !plain.isEmpty {
                blocks += paragraphBlocks(plain.joined(separator:"\n"),live:live && i >= lines.count)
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
            if line.hasPrefix("<svg") || line.hasPrefix("<html") || line.lowercased().hasPrefix("<!doctype html") {
                let kind: VisualSpec.Kind = line.hasPrefix("<svg") ? .svg : .html
                let close = kind == .svg ? "</svg>" : "</html>"
                if let end = lines[i...].firstIndex(where:{ $0.trimmed.lowercased().hasSuffix(close) }) {
                    flush()
                    blocks.append(.visual(VisualSpec(kind:kind,source:lines[i...end].joined(separator:"\n"))))
                    i = end + 1
                    continue
                }
            }
            if line == "$$" || line == "\\[" {
                let close = line == "$$" ? "$$" : "\\]"
                if let end = lines[(i+1)...].firstIndex(where:{ $0.trimmed == close }) {
                    flush()
                    let math = lines[(i+1)..<end].joined(separator:"\n")
                    blocks.append(.visual(VisualSpec(kind:.latex,source:math)))
                    i = end + 1
                    continue
                }
            }
            if line.hasPrefix("\u{60}\u{60}\u{60}") || line.hasPrefix("~~~") {
                let fence = line.prefix(while:{ $0 == line.first })
                flush()
                let language = String(line.dropFirst(fence.count)).trimmed
                i += 1
                let start = i
                while i < lines.count {
                    let candidate = lines[i].trimmed
                    if candidate.hasPrefix(fence) && candidate.allSatisfy({ $0 == fence.first }) { break }
                    i += 1
                }
                if live,let name = ReplyFiles.namedFence(language) {
                    blocks.append(.writingFile(name,i < lines.count))
                } else if live && i == lines.count,let kind = VisualSpec.format(language) {
                    blocks.append(.preparing(kind))
                } else {
                    blocks.append(fenced(language,lines[start..<i].joined(separator:"\n"),closed:i < lines.count))
                }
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
                    let start = i
                    var rows = [fields]
                    i += 2
                    while i < lines.count && (lines[i].contains("|") || (live && i == lines.count-1 && !lines[i].isEmpty)) {
                        let row = cells(lines[i])
                        rows.append(Array(row.prefix(fields.count)) + Array(repeating:"",count:max(0,fields.count-row.count)))
                        i += 1
                    }
                    if !live && rows.contains(where:{ $0.contains(where:VisualSpec.hasMath) }) {
                        let raw = lines[start..<i].joined(separator:"\n")
                        blocks.append(.visual(VisualSpec(kind:.mathTable,source:raw)))
                    } else {
                        blocks.append(.table(rows))
                    }
                    continue
                }
            }
            let level = line.prefix(while:{ $0 == "#" }).count
            if level > 0 && level < 7 && line.dropFirst(level).first == " " {
                flush()
                if (!live || i+1 < lines.count) && VisualSpec.hasMath(line) {
                    blocks.append(.visual(VisualSpec(kind:.mathText,source:line)))
                } else {
                    blocks.append(.prose(String(line.dropFirst(level+1)),level))
                }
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
    private var fence = ""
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
            let starts = trimmed.hasPrefix("\u{60}\u{60}\u{60}") || trimmed.hasPrefix("~~~")
            let closes = trimmed.hasPrefix(fence) && trimmed.allSatisfy { $0 == fence.first }
            if language == nil ? starts : closes {
                if let language {
                    if code.last == "\n" { code.removeLast() }
                    if let name = ReplyFiles.namedFence(language) {
                        fixed.append(.writingFile(name,true))
                    } else { fixed.append(.fenced(language,code,closed:true)) }
                    self.language = nil
                    code = ""
                } else {
                    commitParagraph()
                    fence = String(trimmed.prefix(while:{ $0 == trimmed.first }))
                    language = String(trimmed.dropFirst(fence.count)).trimmed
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
            if let name = ReplyFiles.namedFence(language) { return fixed + [.writingFile(name,false)] }
            if let kind = VisualSpec.format(language) { return fixed + [.preparing(kind)] }
            let closing = line.trimmed.hasPrefix(fence)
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
        case let .visual(spec):
            VisualCard(spec:spec).id(spec)
        case let .picture(source,caption):
            AnswerPicture(source:.link(source),caption:caption).id(source)
        case let .writingFile(name,closed):
            HStack(spacing:12) {
                Image(systemName:"doc.text.fill").font(.title2).foregroundStyle(.blue)
                VStack(alignment:.leading,spacing:4) {
                    Text(name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if closed { Text("等待回复完成").font(.caption).foregroundStyle(.secondary) }
                    else { ShimmerLabel(title:"正在写入文件") }
                }
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:16))
        case .loadingPicture:
            ShimmerLabel(title:"正在接收图片").frame(minHeight:76)
        case let .preparing(kind):
            HStack(spacing:10) {
                Image(systemName:kind.symbol).foregroundStyle(.teal)
                ShimmerLabel(title:"正在绘制" + kind.title)
            }.frame(maxWidth:.infinity,minHeight:76,alignment:.leading)
        case let .quote(text):
            InlineAnswer(value:text).lineSpacing(5).foregroundStyle(.secondary).padding(.leading,14)
                .overlay(alignment:.leading) { Capsule().fill(.teal.opacity(0.5)).frame(width:3) }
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

private struct ReplyContentWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var replyContentWidth: CGFloat {
        get { self[ReplyContentWidthKey.self] }
        set { self[ReplyContentWidthKey.self] = newValue }
    }
}

// Choose widths before measuring text. Incoming tokens can grow a row vertically
// without changing the line breaks in any of the rows above it.
private struct TableColumns: Equatable {
    let gap: CGFloat
    let first: CGFloat
    let other: CGFloat
    let width: CGFloat

    init(count: Int, available: CGFloat, fontSize: CGFloat) {
        let remaining = CGFloat(max(1,count - 1))
        gap = max(12, fontSize * 0.75)
        let room = max(0,available - gap * remaining)
        let minFirst = fontSize * 5.1
        let minOther = fontSize * (count > 3 ? 9 : 7)
        let share: CGFloat = count == 2 ? 0.34 : 0.24
        first = min(fontSize * 9, max(minFirst, floor(room * share)))
        other = max(minOther, (room - first) / remaining)
        width = first + (gap + other) * remaining
    }
}

private struct AnswerTableRow: View, Equatable {
    let cells: [String]
    let columns: TableColumns
    let isHeader: Bool
    let trail: [Int]

    var body: some View {
        let tail = trail.isEmpty ? nil : cells.lastIndex(where:{ !$0.isEmpty })
        HStack(alignment:.top,spacing:columns.gap) {
            ForEach(cells.indices,id:\.self) { index in
                let text = cells[index].replacingOccurrences(of:#"(?i)<br\s*/?>"#,with:"\n",options:.regularExpression)
                InlineAnswer(value:text,trail:index == tail ? trail : [])
                    .equatable()
                    .font(.subheadline.weight(isHeader ? .semibold : .regular))
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(4)
                    .frame(width:index == 0 ? columns.first : columns.other,alignment:.topLeading)
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .padding(.vertical,11)
        .overlay(alignment:.bottom) { Divider() }
        .accessibilityElement(children:.contain)
        .accessibilityAddTraits(isHeader ? .isHeader : [])
    }
}

private struct AnswerTable: View {
    let rows: [[String]]
    let trail: [Int]
    let live: Bool
    @State private var column = 0
    @State private var selected: Int?
    @State private var trend = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.replyContentWidth) private var contentWidth
    @ScaledMetric(relativeTo:.subheadline) private var cellSize: CGFloat = 15
    private var header: [String] { rows.first ?? [] }

    @ViewBuilder private var table: some View {
        let columns = TableColumns(count:header.count,available:contentWidth,fontSize:cellSize)
        let grid = VStack(alignment:.leading,spacing:0) {
            ForEach(rows.indices,id:\.self) { index in
                AnswerTableRow(cells:rows[index],columns:columns,isHeader:index == 0,
                               trail:index == rows.count - 1 ? trail : [])
                    .equatable()
            }
        }
        .frame(width:columns.width,alignment:.leading)
        .fixedSize(horizontal:false,vertical:true)

        if columns.width > contentWidth + 0.5 {
            Label("左右滑动查看更多",systemImage:"arrow.left.and.right")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal,showsIndicators:true) { grid.padding(.bottom,5) }
                .scrollBounceBehavior(.basedOnSize,axes:.horizontal)
                .frame(maxWidth:.infinity,alignment:.leading)
                .fixedSize(horizontal:false,vertical:true)
        } else {
            grid
        }
    }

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
                            .padding(.horizontal,12).frame(minHeight:38).frost(20,interactive:true)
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
                table
            } else {
                let data = points(column)
                if trend {
                    linePlot(data,metric:header[column])
                } else {
                    barPlot(data,metric:header[column])
                }
                if let selected, let point = data.first(where:{ $0.id == selected }) {
                    Text(point.label + "  ·  " + rows[selected][column])
                        .font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true)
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
        .frame(height:max(150,CGFloat(data.count) * max(34,cellSize * 2.2)))
    }

    private func linePlot(_ data: [PlotPoint],metric: String) -> some View {
        // Reserve space for the value axis and distribute ticks across the full
        // domain. Appending a final tick after a fixed stride can crowd its neighbor.
        let available = max(0,contentWidth - 70)
        let slots = max(2,Int(available / max(66,cellSize * 4.4)))
        let intervals = max(1,min(data.count,slots) - 1)
        let marks = (0...intervals).map { index in
            1 + Int((Double(index * (data.count - 1)) / Double(intervals)).rounded())
        }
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
                AxisValueLabel(collisionResolution:.greedy) {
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
