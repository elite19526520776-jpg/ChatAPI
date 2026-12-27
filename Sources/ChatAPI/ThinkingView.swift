import SwiftUI

// Keep the same table and disclosure views mounted when the stream settles.
// Finished turns share a quiet publisher, so only the live row observes ticks.
struct ReplyContent: View {
    private static let idle = StreamPlayback()
    @ObservedObject private var playback: StreamPlayback
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var expanded = false
    private let turn: Turn
    private let live: Bool

    init(turn: Turn,stream: StreamPlayback?) {
        self.turn = turn
        self.live = stream != nil
        self.playback = stream ?? Self.idle
    }

    var body: some View {
        let frame = playback.frame
        let source = live ? frame.text : turn.text
        let thought = live ? frame.thought : (turn.thought ?? "")
        let time = live ? frame.seconds : turn.thinkingSeconds
        let images = live ? frame.images : (turn.generatedImages ?? [])
        let files = live ? frame.files : (turn.outputFiles ?? [])
        let starting = live && frame.planning == nil && source.isEmpty && images.isEmpty && !frame.drawing && !frame.creatingFile && files.isEmpty
        VStack(alignment:.leading,spacing:15) {
            if live,let status = frame.planning {
                HStack(spacing:8) {
                    Image(systemName:"square.stack.3d.up.fill").foregroundStyle(.indigo)
                    ShimmerLabel(title:status)
                }
            } else if let run = turn.agentRun {
                AgentReceipt(run:run)
            }
            if live { PendingMediaReview() }
            if let warning = turn.mediaWarning {
                Label(warning,systemImage:"info.circle").font(.footnote).foregroundStyle(.secondary)
            }
            if starting || !thought.isEmpty || (time ?? 0) >= 5 {
                ThinkingRow(thought:thought,seconds:time,waiting:starting,
                            searching:frame.searching,searchLabel:frame.searchLabel,expanded:$expanded)
                    .transition(.opacity)
            }
            if live && frame.creatingFile { ShimmerLabel(title:"正在处理文件") }
            if live && frame.drawing {
                ImageGenerationView(status:frame.imageStatus ?? "正在生成图片")
                    .transition(.opacity)
            }
            if !source.isEmpty {
                RichReply(source:source,liveBlocks:live ? frame.blocks : nil,trail:frame.trail)
                    .equatable().transition(.opacity)
                if live && frame.waiting && !frame.drawing && !frame.creatingFile {
                    ShimmerLabel(title:frame.searching ? frame.searchLabel : "正在思考",web:frame.searching)
                }
            }
            ForEach(files) { file in DocumentCard(file:file) }
            ForEach(images.indices,id:\.self) { index in
                AnswerPicture(source:.bytes(images[index]),caption:"生成图片 \(index + 1)")
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .animation(reduce ? nil : .easeInOut(duration:0.25),value:live && frame.drawing)
        .animation(reduce ? nil : .easeOut(duration:0.16),value:starting)
        .animation(reduce ? nil : .easeInOut(duration:0.16),value:frame.searching)
    }
}

struct ThinkingRow: View {
    let thought: String
    let seconds: Int?
    let waiting: Bool
    var searching = false
    var searchLabel = "正在搜索网页"
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Button {
                withAnimation(reduce ? nil : .snappy(duration:0.25)) { expanded.toggle() }
            } label: {
                HStack(spacing:5) {
                    if waiting {
                        ShimmerLabel(title:searching ? searchLabel : "正在思考",web:searching)
                    } else {
                        let time = seconds ?? 0
                        Text(time > 0 ? "思考了 \(time)s" : "思考摘要")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    if !thought.isEmpty {
                        Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold))
                            .foregroundStyle(.tertiary).rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }.font(.system(size:16)).frame(minHeight:26).contentShape(Rectangle())
            }.buttonStyle(.plain).allowsHitTesting(!thought.isEmpty)
                .accessibilityRemoveTraits(thought.isEmpty ? .isButton : [])
                .accessibilityValue(thought.isEmpty ? "" : (expanded ? "已展开" : "已收起"))
            if expanded && !thought.isEmpty {
                Text(thought).font(.system(size:15)).foregroundStyle(.secondary)
                    .lineSpacing(5).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    .padding(.leading,14)
                    .overlay(alignment:.leading) { Capsule().fill(.secondary.opacity(0.23)).frame(width:2) }
                    .transition(reduce ? .opacity : .opacity.combined(with:.move(edge:.top)))
            }
        }
    }
}

struct ShimmerLabel: View {
    let title: String
    var web = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var sweep = false
    var body: some View {
        HStack(spacing:7) {
            if web { Image(systemName:"globe").font(.system(size:15)).foregroundStyle(.cyan) }
            Text(title).foregroundStyle(.secondary)
                .overlay {
                    if !reduce {
                        GeometryReader { bounds in
                            LinearGradient(colors:[.clear,Color.paper.opacity(0.88),.clear],startPoint:.leading,endPoint:.trailing)
                                .frame(width:bounds.size.width * 0.74)
                                .offset(x:bounds.size.width * (sweep ? 1.10 : -0.84))
                        }.mask(Text(title))
                    }
                }
        }
        .font(.system(size:16))
        .onAppear {
            if !reduce {
                withAnimation(.linear(duration:1.28).repeatForever(autoreverses:false)) { sweep = true }
            }
        }
    }
}

struct SourceLinks: View {
    let sources: [Citation]
    var engine: String?
    @State private var presented = false
    var body: some View {
        Button { presented = true } label: {
            HStack(spacing:6) {
                HStack(spacing:-6) {
                    ForEach(Array(sources.prefix(3))) { link in
                        Text(String(link.host.prefix(1)).uppercased()).font(.system(size:10,weight:.semibold))
                            .foregroundStyle(Color.bubbleInk).frame(width:19,height:19)
                            .background(Color.bubble,in:Circle()).overlay(Circle().stroke(Color.paper,lineWidth:1.5))
                    }
                }
                Text(engine.map { "\($0) · \(sources.count) 个来源" } ?? "来源").font(.system(size:13,weight:.medium))
            }.frame(height:36).contentShape(Rectangle())
        }.accessibilityLabel("\(sources.count) 个来源")
            .sheet(isPresented:$presented) {
                NavigationStack {
                    List(Array(sources.enumerated()),id:\.element.id) { index,item in
                        Link(destination:item.url) {
                            VStack(alignment:.leading,spacing:5) {
                                Text("[\(index+1)] \(item.title.isEmpty ? item.host : item.title)")
                                    .font(.headline).foregroundStyle(.primary).lineLimit(3)
                                if let snippet = item.snippet {
                                    Text(snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(6)
                                }
                                Text(item.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }.navigationTitle(engine.map { $0 + " 搜索来源" } ?? "来源").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { presented = false } }
                }.presentationDetents([.medium,.large])
            }
    }
}

struct VoicePlayback: View {
    @ObservedObject var playback: StreamPlayback
    var body: some View {
        if playback.frame.waiting {
            ShimmerLabel(title:playback.frame.planning ?? (playback.frame.searching ? playback.frame.searchLabel : "正在思考"),
                         web:playback.frame.searching)
        }
        if !playback.frame.text.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(playback.frame.text).lineSpacing(5).frame(maxWidth:.infinity,alignment:.leading)
                    Color.clear.frame(height:1).id("voiceTail")
                }
                .onChange(of:playback.frame.text.utf8.count) { _,_ in proxy.scrollTo("voiceTail",anchor:.bottom) }
                .frame(maxHeight:180)
            }
        }
    }
}

private struct PendingMediaReview: View {
    @EnvironmentObject private var state: ChatState
    var body: some View {
        if let proposal = state.mediaApproval {
            MediaApprovalCard(proposal).id(proposal.id)
        }
    }
}
