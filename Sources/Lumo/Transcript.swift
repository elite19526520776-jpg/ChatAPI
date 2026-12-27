import SwiftUI

struct Transcript: View {
    @EnvironmentObject var state: ChatState
    var focus: FocusState<Bool>.Binding
    @State private var follow = true
    @State private var nearEnd = true
    @State private var pendingScroll: Task<Void,Never>?
    private let bottom = "end"
    private func scroll(_ proxy: ScrollViewProxy, anchor: UUID? = nil) {
        pendingScroll?.cancel()
        pendingScroll = Task { @MainActor in
            try? await Task.sleep(nanoseconds:50_000_000)
            guard !Task.isCancelled else { return }
            if let anchor {
                withAnimation { proxy.scrollTo(anchor,anchor:.top) }
            } else if follow {
                proxy.scrollTo(bottom,anchor:.bottom)
            }
        }
    }

    var body: some View {
        GeometryReader { frame in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:31) {
                        ForEach(state.chat.turns) { turn in
                            Group {
                                if turn.user { UserText(turn:turn) }
                                else { Reply(turn:turn,isLast:state.chat.turns.last?.id == turn.id) }
                            }.id(turn.id)
                        }
                        Color.clear.frame(height:10).id(bottom)
                            .background(GeometryReader { edge in
                                let y = edge.frame(in:.named("feed")).maxY
                                Color.clear.onChange(of:y,initial:true) { _, end in
                                    nearEnd = end < frame.size.height + 85
                                    if nearEnd { follow = true }
                                }
                            })
                    }.padding(.horizontal,20).padding(.top,14)
                }
                .coordinateSpace(name:"feed")
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture(minimumDistance:12).onChanged { value in
                    if value.translation.height > 8 { follow = false }
                })
                .simultaneousGesture(TapGesture().onEnded { focus.wrappedValue = false })
                .onAppear { if state.chat.turns.count > 2 { scroll(proxy) } }
                .onChange(of:state.chat.id) { _,_ in follow = true; scroll(proxy) }
                .onChange(of:state.chat.turns.count) { _,_ in follow = true; scroll(proxy) }
                .onChange(of:state.chat.turns.last?.text.count) { _,_ in if follow { scroll(proxy) } }
                .onChange(of:state.destination) { _,id in
                    if let id { follow = false; scroll(proxy,anchor:id); state.destination = nil }
                }
                .onChange(of:frame.size.height) { _,_ in if follow { scroll(proxy) } }
                .overlay(alignment:.bottom) {
                    if !nearEnd && !follow {
                        RoundAction(name:"arrow.down",label:"回到底部",size:16) {
                            follow = true; scroll(proxy)
                        }.frost().padding(.bottom,8)
                    }
                }
                .onDisappear { pendingScroll?.cancel() }
            }
        }
    }
}

struct UserText: View {
    let turn: Turn
    var body: some View {
        HStack(spacing:0) {
            Spacer(minLength:42)
            VStack(alignment:.trailing,spacing:5) {
                ForEach(turn.files) { item in FileBadge(item:item) }
                if !turn.text.isEmpty {
                    Text(turn.text).font(.system(size:17)).lineSpacing(4)
                        .foregroundStyle(Color.bubbleInk).textSelection(.enabled)
                        .padding(.vertical,12).padding(.horizontal,16)
                        .background(Color.bubble,in:RoundedRectangle(cornerRadius:23,style:.continuous))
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
            if streaming && turn.text.isEmpty { ProgressView().controlSize(.small).accessibilityLabel("正在生成") }
            if !turn.text.isEmpty {
                if streaming { Text(turn.text).lineSpacing(6) }
                else { RichReply(source:turn.text) }
            }
            if let note = turn.note {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                if isLast {
                    HStack(spacing:16) {
                        Button("重新生成") { state.send(again:true) }
                        Button("模型设置") { state.show(.models) }
                    }.font(.subheadline)
                }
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

struct RichReply: View {
    let source: String
    var body: some View {
        let sections = source.components(separatedBy:"\u{60}\u{60}\u{60}")
        VStack(alignment:.leading,spacing:14) {
            ForEach(sections.indices,id:\.self) { i in
                if i % 2 == 0 {
                    let paragraphs = sections[i].trimmed.components(separatedBy:"\n\n")
                    ForEach(paragraphs.indices,id:\.self) { index in
                        let line = paragraphs[index].trimmed
                        if !line.isEmpty { paragraph(line) }
                    }
                } else {
                    code(sections[i])
                }
            }
        }.textSelection(.enabled)
    }

    private func paragraph(_ line: String) -> some View {
        let mark = ["### ","## ","# "].first { line.hasPrefix($0) } ?? ""
        let content = String(line.dropFirst(mark.count)).replacingOccurrences(of:"\n- ",with:"\n• ")
        let pretty = content.hasPrefix("- ") ? "• " + String(content.dropFirst(2)) : content
        let value = (try? AttributedString(markdown:pretty,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(pretty)
        return Text(value).lineSpacing(6).font(mark.isEmpty ? .system(size:17) : .system(size:19,weight:.semibold))
            .fixedSize(horizontal:false,vertical:true)
    }

    private func code(_ source: String) -> some View {
        let rows = source.split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
        let snippet = rows.count > 1 ? String(rows[1]) : source
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(rows.count > 1 && !rows[0].isEmpty ? String(rows[0]) : "代码").font(.caption)
                Spacer()
                Button { UIPasteboard.general.string = snippet } label: { Label("复制",systemImage:"doc.on.doc").font(.caption) }
            }
            ScrollView(.horizontal) { Text(snippet).font(.system(.footnote,design:.monospaced)).fixedSize() }
        }.padding(14).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:15))
    }
}
