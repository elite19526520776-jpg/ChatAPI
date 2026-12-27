import SwiftUI

struct CanJumpToBottom: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

// One stable group per question (or memory receipt). Keep its identity as the
// reply streams and as newer questions are appended.
private struct Exchange: Identifiable {
    let id: UUID
    let turns: ArraySlice<Turn>

    static func split(_ turns: [Turn]) -> [Exchange] {
        guard !turns.isEmpty else { return [] }
        var result: [Exchange] = []
        var start = turns.startIndex
        for i in turns.indices.dropFirst() where turns[i].user || turns[i].memoryID != nil {
            result.append(Exchange(id:turns[start].id,turns:turns[start..<i]))
            start = i
        }
        result.append(Exchange(id:turns[start].id,turns:turns[start...]))
        return result
    }
}

private enum FeedTarget: Hashable {
    case question(UUID)
    case result(UUID)
    case end
}

// Scheduling should not invalidate every mounted message when the stream grows.
@MainActor
private final class FeedScrollQueue {
    var pending: Task<Void,Never>?
    weak var viewport: UIScrollView?
    var fingerDown = false
    var busy: Bool {
        guard let viewport else { return fingerDown }
        return fingerDown || viewport.isTracking || viewport.isDragging || viewport.isDecelerating
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }
}

struct Transcript: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.accessibilityReduceMotion) private var reduce
    var focus: FocusState<Bool>.Binding
    let jumpRequest: Int
    let onRead: () -> Void
    private let gutter: CGFloat = 20
    private let inset: CGFloat = 16
    @State private var nearEnd = true
    @State private var dragging = false
    // nil means the user is reading at their own position.
    @State private var anchor: FeedTarget?
    @State private var queue = FeedScrollQueue()

    private func scroll(_ proxy: ScrollViewProxy,to target: FeedTarget,animated: Bool = false) {
        guard !dragging, !queue.busy, queue.pending == nil else { return }
        queue.pending = Task { @MainActor in
            // The new header and its minimum height must both be in the layout.
            await Task.yield()
            guard !Task.isCancelled else { return }
            queue.pending = nil
            guard !dragging, !queue.busy else { return }
            var transaction = Transaction(animation:animated && !reduce ? .snappy(duration:0.29) : nil)
            transaction.disablesAnimations = transaction.animation == nil
            withTransaction(transaction) {
                proxy.scrollTo(target,anchor:target == .end ? .bottom : .top)
            }
        }
    }

    private func move(_ proxy: ScrollViewProxy,to target: FeedTarget,animated: Bool = false) {
        queue.cancel()
        guard !dragging, !queue.busy else { return }
        if case .result = target { anchor = nil }
        else { anchor = target }
        scroll(proxy,to:target,animated:animated)
    }

    private func position(_ proxy: ScrollViewProxy,latest: UUID?) {
        if let id = state.destination {
            state.destination = nil
            move(proxy,to:.result(id),animated:true)
        } else if let latest, latest == state.lastSent {
            move(proxy,to:.question(latest))
        } else {
            move(proxy,to:.end)
        }
    }

    private func tracking(_ active: Bool,atEnd: Bool?) {
        if active {
            guard !dragging else { return }
            queue.cancel()
            dragging = true
            anchor = nil
            if state.chat.turns.contains(where:{ !$0.user && $0.memoryID == nil }) {
                onRead()
            }
        } else if dragging {
            dragging = false
            // Releasing a drag never issues a scroll command. Only future
            // growth of a live reply may follow the bottom.
            anchor = (atEnd ?? nearEnd) ? .end : nil
        }
    }

    @ViewBuilder private func row(_ turn: Turn,arrivalY: CGFloat?) -> some View {
        if let id = turn.memoryID { MemoryReceipt(id:id,created:turn.memoryDate) }
        else if turn.user {
            UserText(state:state,turn:turn,arrivalY:arrivalY ?? 0,canSave:state.canUsePreferences)
        } else {
            let last = state.chat.turns.last?.id == turn.id
            Reply(state:state,turn:turn,isLast:last,streaming:last && state.running,canSave:state.canUsePreferences)
                .modifier(ReplyEntrance(stage:last && arrivalY != nil && !reduce))
        }
    }

    private func exchange(_ group: Exchange,latest: Bool,frame: GeometryProxy,proxy: ScrollViewProxy) -> some View {
        let reserve = latest && group.id == state.lastSent
        let arrivalY = reserve ? frame.frame(in:.global).minY + inset : nil
        return VStack(alignment:.leading,spacing:0) {
            Color.clear.frame(height:inset).id(FeedTarget.question(group.id))
            VStack(alignment:.leading,spacing:31) {
                ForEach(group.turns) { turn in
                    row(turn,arrivalY:arrivalY).id(FeedTarget.result(turn.id))
                }
            }
        }
        // The header plus the end marker fill exactly one viewport for a
        // short answer. Once the answer grows, its natural height takes over.
        .frame(maxWidth:.infinity,minHeight:reserve ? max(0,frame.size.height - inset) : nil,
               alignment:.topLeading)
        .background {
            if latest {
                ReplyGrowth {
                    guard anchor == .end, state.running, !dragging else { return }
                    scroll(proxy,to:.end)
                }
            }
        }
        .padding(.bottom,latest ? 0 : 31 - inset)
    }

    var body: some View {
        GeometryReader { frame in
            ScrollViewReader { proxy in
                let groups = Exchange.split(state.chat.turns)
                let latest = groups.last?.id
                ScrollView {
                    // All vertical offsets come from measured rows. Changing an
                    // offscreen height estimate must not relocate the last answer.
                    VStack(alignment:.leading,spacing:0) {
                        ForEach(groups) { group in
                            exchange(group,latest:group.id == latest,frame:frame,proxy:proxy)
                        }
                        Color.clear.frame(height:inset).id(FeedTarget.end)
                            .onGeometryChange(for:Bool.self) { edge in
                                edge.frame(in:.named("feed")).maxY <= frame.size.height + 6
                            } action: { close in
                                nearEnd = close
                            }
                    }
                    .environment(\.replyViewportHeight,frame.size.height)
                    .environment(\.replyContentWidth,max(0,frame.size.width - 2 * gutter))
                    .padding(.horizontal,gutter)
                    .background {
                        FeedPanProbe(queue:queue,change:tracking)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .coordinateSpace(name:"feed")
                .animation(nil,value:state.chat.turns.last?.id)
                .scrollDismissesKeyboard(.interactively)
                .modifier(TrackUserScroll(queue:queue,change:tracking))
                .simultaneousGesture(TapGesture().onEnded { focus.wrappedValue = false },
                                     including:focus.wrappedValue ? .all : .subviews)
                .onChange(of:state.chat.turns.last?.id,initial:true) { _,_ in
                    position(proxy,latest:latest)
                }
                .onChange(of:state.destination) { _,id in
                    if id != nil { position(proxy,latest:latest) }
                }
                .onPreferenceChange(PreviewMeasurements.self) { _ in
                    // WebKit and ImageIO finish after the initial scroll. Keep the
                    // chosen anchor only until a manual scroll takes ownership.
                    if let anchor,!dragging { scroll(proxy,to:anchor) }
                }
                .onChange(of:frame.size) { _,_ in
                    // Keyboard dismissal can change the viewport after send.
                    if let anchor { scroll(proxy,to:anchor) }
                }
                .onChange(of:state.running) { wasRunning,running in
                    if wasRunning && !running && anchor == .end { scroll(proxy,to:.end) }
                }
                .preference(key:CanJumpToBottom.self,value:!nearEnd)
                .onChange(of:jumpRequest) { _,_ in move(proxy,to:.end,animated:true) }
                .onDisappear { queue.cancel(); queue.fingerDown = false; dragging = false }
            }
        }
    }
}

// Keep the measurement local. The first layout of an exchange is not growth,
// and changing the height should not invalidate the rest of the transcript.
private struct ReplyGrowth: View {
    let onGrowth: () -> Void
    @State private var previous: CGFloat?

    var body: some View {
        Color.clear.onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height in
            let old = previous
            previous = height
            if let old, height > old { onGrowth() }
        }
    }
}

// Stop scheduling jumps at finger-down, before the pan exceeds its threshold.
private struct TrackUserScroll: ViewModifier {
    let queue: FeedScrollQueue
    let change: (Bool,Bool?) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _,phase,context in
                queue.fingerDown = phase == .tracking
                switch phase {
                case .tracking: queue.cancel()
                case .interacting, .decelerating: change(true,nil)
                case .idle:
                    let geometry = context.geometry
                    change(false,geometry.visibleRect.maxY >= geometry.contentSize.height - 6)
                default: break
                }
            }
        } else {
            content
        }
    }
}

// Pass action targets by reference and rendering inputs by value so changes
// to the draft don't republish to every old message and attachment.
private struct UserText: View {
    let state: ChatState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var origin: CGSize = .zero
    @State private var flying = false
    let turn: Turn
    let arrivalY: CGFloat
    let canSave: Bool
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
                        .contextMenu {
                            Button { UIPasteboard.general.string = turn.text } label: { Label("复制",systemImage:"doc.on.doc") }
                            if canSave {
                                Button { state.prepareMemory(turn.text) } label: { Label("保存到记忆",systemImage:"brain.head.profile") }
                            }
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
                        // The row may still be far below the screen when it first
                        // appears. Animate toward the final top inset of the feed.
                        let distance = max(0,start.midY - arrivalY - end.height / 2)
                        origin = CGSize(width:start.minX - end.minX - 16,height:distance)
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

// Reserve the answer's space immediately. Fade it in as the question lands
// without delaying the request or putting the network stream on a timer.
private struct ReplyEntrance: ViewModifier {
    let stage: Bool
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(!stage || visible ? 1 : 0)
            .onChange(of:stage,initial:true) { _,active in
                guard active, !visible else { return }
                withAnimation(.easeOut(duration:0.14).delay(0.20)) { visible = true }
            }
    }
}

private struct Reply: View {
    let state: ChatState
    let turn: Turn
    let isLast: Bool
    let streaming: Bool
    let canSave: Bool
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
            if !streaming && turn.text.isEmpty && turn.note == nil && isLast &&
                (turn.generatedImages?.isEmpty == false || turn.outputFiles?.isEmpty == false) {
                Button("重新生成") { state.send(again:true) }.font(.subheadline)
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
                        if isLast {
                            Button { state.send(again:true) } label: { Label("重新生成",systemImage:"arrow.clockwise") }
                        }
                        if canSave {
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

// Observe the existing scroll view. No extra drag recognizer or delegate
// replacement is needed, including on iOS 17.
private struct FeedPanProbe: UIViewRepresentable {
    let queue: FeedScrollQueue
    let change: (Bool,Bool?) -> Void

    func makeUIView(context: Context) -> Observer { Observer(frame:.zero) }
    func updateUIView(_ view: Observer,context: Context) {
        view.queue = queue
        view.changed = change
        if view.window != nil { view.attach() }
    }
    static func dismantleUIView(_ view: Observer,coordinator: ()) {
        view.detach()
        view.changed = nil
    }

    final class Observer: UIView {
        weak var queue: FeedScrollQueue?
        weak var scroll: UIScrollView?
        var changed: ((Bool,Bool?) -> Void)?
        private var momentum: Task<Void,Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func attach() {
            var parent = superview
            while let node = parent, !(node is UIScrollView) { parent = node.superview }
            guard let view = parent as? UIScrollView else { return }
            queue?.viewport = view
            guard view !== scroll else { return }
            detach()
            scroll = view
            queue?.viewport = view
            if #available(iOS 18.0, *) { return }
            view.panGestureRecognizer.addTarget(self,action:#selector(panned(_:)))
        }

        func detach() {
            momentum?.cancel()
            momentum = nil
            scroll?.panGestureRecognizer.removeTarget(self,action:#selector(panned(_:)))
            if queue?.viewport === scroll { queue?.viewport = nil }
            scroll = nil
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                momentum?.cancel()
                changed?(true,nil)
            case .cancelled, .failed, .ended:
                momentum?.cancel()
                momentum = Task { @MainActor [weak self] in
                    repeat {
                        do { try await Task.sleep(for:.milliseconds(32)) } catch { return }
                        guard let view = self?.scroll else { return }
                        if view.isTracking || view.isDragging || view.isDecelerating { continue }
                        let end = view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom
                        self?.changed?(false,end >= view.contentSize.height - 6)
                        return
                    } while !Task.isCancelled
                }
            default: break
            }
        }
    }
}
