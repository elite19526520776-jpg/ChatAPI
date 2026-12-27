import SwiftUI

struct CanJumpToBottom: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct Transcript: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.accessibilityReduceMotion) private var reduce
    var focus: FocusState<Bool>.Binding
    let jumpRequest: Int
    private let gutter: CGFloat = 20
    @State private var follow = true
    @State private var nearEnd = true
    @State private var dragging = false
    @State private var pendingScroll: Task<Void,Never>?
    private let bottom = "end"

    // Coalesce height changes without postponing the scroll on every incoming token.
    private func scroll(_ proxy: ScrollViewProxy, anchor: UUID? = nil, animated: Bool = false) {
        if anchor != nil || animated { cancelScroll() }
        guard pendingScroll == nil else { return }
        pendingScroll = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            pendingScroll = nil
            guard !dragging else { return }
            withAnimation(animated && !reduce ? .snappy(duration:0.31) : nil) {
                if let anchor { proxy.scrollTo(anchor,anchor:.top) }
                else if follow { proxy.scrollTo(bottom,anchor:.bottom) }
            }
        }
    }

    private func cancelScroll() {
        pendingScroll?.cancel()
        pendingScroll = nil
    }

    private func position(_ proxy: ScrollViewProxy) {
        cancelScroll()
        dragging = false
        if let id = state.destination {
            follow = false
            scroll(proxy,anchor:id,animated:true)
            state.destination = nil
        } else if state.running, let question = state.chat.turns.last(where:\.user) {
            // Keep a new question in view while the answer grows below it.
            follow = false
            scroll(proxy,anchor:question.id)
        } else {
            follow = true
            scroll(proxy)
        }
    }

    @ViewBuilder private func row(_ turn: Turn) -> some View {
        if let id = turn.memoryID { MemoryReceipt(id:id,created:turn.memoryDate) }
        else if turn.user { UserText(turn:turn) }
        else { Reply(turn:turn,isLast:state.chat.turns.last?.id == turn.id) }
    }

    @ViewBuilder
    private func messages(_ turns: [Turn],split: Int,height: CGFloat,pin: Bool) -> some View {
        if split > 0 {
            LazyVStack(alignment:.leading,spacing:31) {
                ForEach(turns[..<split]) { turn in row(turn).id(turn.id) }
            }
            .padding(.bottom,31)
        }
        VStack(alignment:.leading,spacing:31) {
            ForEach(turns[split...]) { turn in row(turn).id(turn.id) }
        }
        .frame(minHeight:pin ? max(0,height - 32) : nil,alignment:.topLeading)
    }

    var body: some View {
        GeometryReader { frame in
            ScrollViewReader { proxy in
                let turns = state.chat.turns
                let split = turns.lastIndex(where:{ $0.user || $0.memoryID != nil }) ?? turns.startIndex
                let pin = state.running || (state.lastSent != nil && state.lastSent == turns[split...].first?.id)
                ScrollView {
                    VStack(alignment:.leading,spacing:0) {
                        messages(turns,split:split,height:frame.size.height,pin:pin)
                        Color.clear.frame(height:16).id(bottom)
                            .onGeometryChange(for:Bool.self) { edge in
                                edge.frame(in:.named("feed")).maxY <= frame.size.height + 45
                            } action: { close in
                                nearEnd = close
                                if close && !dragging && !pin { follow = true }
                            }
                    }
                    .environment(\.replyContentWidth,max(0,frame.size.width - 2 * gutter))
                    .padding(.horizontal,gutter).padding(.top,16)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { _ in
                        if follow && !dragging { scroll(proxy) }
                    }
                }
                .coordinateSpace(name:"feed")
                .scrollDismissesKeyboard(.interactively)
                .modifier(TrackUserScroll { active in
                    if active {
                        dragging = true
                        follow = false
                        cancelScroll()
                    } else if dragging {
                        dragging = false
                        follow = nearEnd
                    }
                })
                .simultaneousGesture(TapGesture().onEnded { focus.wrappedValue = false })
                .onAppear { position(proxy) }
                .onChange(of:state.chat.turns.last?.id) { _,_ in position(proxy) }
                .onChange(of:state.destination) { _,id in if id != nil { position(proxy) } }
                .onChange(of:frame.size.height) { _,_ in
                    if follow && !dragging { scroll(proxy) }
                }
                .preference(key:CanJumpToBottom.self,value:!nearEnd && !follow)
                .onChange(of:jumpRequest) { _,_ in
                    dragging = false
                    follow = true
                    scroll(proxy,animated:true)
                }
                .onDisappear { cancelScroll() }
            }
        }
    }
}

// Newer systems report momentum separately, so an incoming token cannot
// jump the list back to the bottom while a flick is still decelerating.
private struct TrackUserScroll: ViewModifier {
    let change: (Bool) -> Void
    @State private var vertical = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _,phase in
                switch phase {
                case .interacting, .decelerating: change(true)
                case .idle: change(false)
                default: break
                }
            }
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance:10).onChanged { value in
                if !vertical && abs(value.translation.height) > abs(value.translation.width) {
                    vertical = true
                    change(true)
                }
            }.onEnded { _ in
                if vertical { vertical = false; change(false) }
            })
        }
    }
}

struct UserText: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var origin: CGSize = .zero
    @State private var flying = false
    let turn: Turn
    var body: some View {
        HStack(spacing:0) {
            Spacer(minLength:42)
            VStack(alignment:.trailing,spacing:5) {
                ForEach(turn.files) { item in FileBadge(item:item) }
                if !turn.text.isEmpty {
                    Text(turn.text).font(.system(size:17)).lineSpacing(4)
                        .foregroundStyle(Color.bubbleInk)
                        .padding(.vertical,12).padding(.horizontal,16)
                        .background(Color.bubble.opacity(flying ? 0 : 1),in:RoundedRectangle(cornerRadius:23,style:.continuous))
                }
            }
            .contextMenu {
                if !turn.text.isEmpty {
                    Button { UIPasteboard.general.string = turn.text } label: { Label("复制",systemImage:"doc.on.doc") }
                    if state.canUsePreferences {
                        Button { state.prepareMemory(turn.text) } label: { Label("保存到记忆",systemImage:"brain.head.profile") }
                    }
                }
            }
            .scaleEffect(flying ? 0.96 : 1,anchor:.leading)
            .offset(origin)
            .background {
                GeometryReader { bounds in
                    Color.clear.onAppear {
                        guard !reduce, let start = state.takeSendOrigin(for:turn.id) else { return }
                        let end = bounds.frame(in:.global)
                        origin = CGSize(width:start.minX - end.minX - 16,height:start.midY - end.midY)
                        flying = true
                        Task { @MainActor in
                            await Task.yield()
                            withAnimation(.timingCurve(0.16,0.76,0.24,1,duration:0.32)) {
                                origin = .zero
                                flying = false
                            }
                        }
                    }
                }
            }
        }
    }
}

struct Reply: View {
    @EnvironmentObject var state: ChatState
    let turn: Turn
    let isLast: Bool
    private var streaming: Bool { state.running && isLast }
    private func rate(_ feedback: Int) {
        guard let i = state.chat.turns.firstIndex(where:{ $0.id == turn.id }) else { return }
        state.chat.turns[i].feedback = turn.feedback == feedback ? 0 : feedback
        state.record(touch:false)
        state.notify(turn.feedback == feedback ? "已撤销" : "已在本机标记")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            ReplyContent(turn:turn,stream:streaming ? state.playback : nil)
            if let note = turn.note {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                if isLast {
                    HStack(spacing:16) {
                        if turn.searchFailed == true {
                            Button("重试搜索") { state.send(again:true) }
                            Button("不联网回答") { state.send(again:true,withoutWeb:true) }
                        } else {
                            Button("重新生成") { state.send(again:true) }
                            Button("模型设置") { state.show(.models) }
                        }
                    }.font(.subheadline)
                }
            }
            if !streaming,let sources = turn.sources,!sources.isEmpty {
                SourceLinks(sources:sources,engine:turn.searchEngine).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if !streaming && !turn.text.isEmpty {
                HStack(spacing:2) {
                    Button { UIPasteboard.general.string = turn.text; state.notify("已复制") } label: {
                        icon("doc.on.doc")
                    }.accessibilityLabel("复制回复")
                    Menu {
                        Button { rate(1) } label: { Label("有帮助",systemImage:"hand.thumbsup") }
                        Button { rate(-1) } label: { Label("没帮助",systemImage:"hand.thumbsdown") }
                    } label: {
                        if turn.feedback == 0 {
                            HStack(spacing:-4) {
                                Image(systemName:"hand.thumbsup").offset(y:-2)
                                Image(systemName:"hand.thumbsdown").offset(y:2)
                            }.font(.system(size:10,weight:.semibold)).frame(width:29,height:36)
                        } else { icon(turn.feedback > 0 ? "hand.thumbsup.fill" : "hand.thumbsdown.fill") }
                    }.accessibilityLabel("评价回复")
                    Button { state.speech.read(turn.text) } label: { icon("speaker.wave.2") }.accessibilityLabel("朗读或停止")
                    ShareLink(item:turn.text) { icon("square.and.arrow.up") }.accessibilityLabel("分享回复")
                    Menu {
                        if isLast && !state.running {
                            Button { state.send(again:true) } label: { Label("重新生成",systemImage:"arrow.clockwise") }
                        }
                        if state.canUsePreferences {
                            Button { state.prepareMemory(turn.text) } label: { Label("保存到记忆",systemImage:"brain.head.profile") }
                        }
                        Button { state.draft = turn.text } label: { Label("放入输入框",systemImage:"text.cursor") }
                        if let model = turn.model { Text("模型 · " + model) }
                    } label: { icon("ellipsis") }.accessibilityLabel("更多操作")
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.leading,-6)
            }
        }.font(.system(size:17)).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func icon(_ symbol: String) -> some View {
        Image(systemName:symbol).font(.system(size:15,weight:.medium)).frame(width:29,height:36)
    }
}
