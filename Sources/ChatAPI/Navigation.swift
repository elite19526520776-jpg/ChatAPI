import SwiftUI

struct SidePanel: View {
    @State private var deletionID: UUID?

    private var deletionTarget: ThreadItem? {
        guard let id = deletionID else { return nil }
        return state.library.history.first { $0.id == id }
    }

    @EnvironmentObject var state: ChatState
    @State private var expanded = false
    var body: some View {
        let history = state.history
        let pins = history.filter(\.pinned)
        let recent = history.filter { !$0.pinned }
        ZStack(alignment:.bottom) {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    SideLink(icon:"house",title:"首页") { state.sidebar = false; state.setAgent(nil) }
                    SideLink(icon:"square.stack.3d.up",title:"Agent 工作模式") { state.openAgent() }
                    SideLink(icon:"circle.grid.2x2",title:"更多") { state.sidebar = false; state.more = true }
                    if !pins.isEmpty || !state.library.projects.isEmpty {
                        Text("置顶").font(.system(size:16,weight:.semibold)).padding(.top,34).padding(.bottom,14)
                        let projects = state.library.projects
                        ForEach(Array(projects.prefix(expanded ? projects.count : 2)),id:\.self) { name in
                            Button { state.folder = name; state.show(.folder) } label: {
                                Label(name,systemImage:"folder").lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).frame(height:48)
                            }.contextMenu {
                                Button { state.start(project:name) } label: { Label("在项目中新建聊天",systemImage:"square.and.pencil") }
                            }
                        }
                        ForEach(Array(pins.prefix(expanded ? pins.count : max(0,2-projects.count)))) { item in row(item,pin:true) }
                        if pins.count + projects.count > 2 {
                            Button { expanded.toggle() } label: {
                                Label(expanded ? "收起" : "查看全部",systemImage:expanded ? "chevron.up" : "chevron.down")
                            }.foregroundStyle(.secondary).frame(height:48)
                        }
                    }
                    Text("聊天").font(.system(size:16,weight:.semibold)).padding(.top,34).padding(.bottom,14)
                    if recent.isEmpty && pins.isEmpty {
                        Text("新对话会显示在这里").foregroundStyle(.secondary).font(.subheadline).padding(.vertical,16)
                        if state.model == nil {
                            Button("添加第一个模型") { state.show(.models) }.foregroundStyle(.blue).padding(.vertical,10)
                        }
                    }
                    ForEach(recent) { item in row(item,pin:false) }
                }
                .padding(.horizontal,28).padding(.top,24).padding(.bottom,100)
                .buttonStyle(.plain).frame(maxWidth:.infinity,alignment:.leading)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops:[.init(color:.black,location:0.88),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
            HStack {
                Button { state.start() } label: {
                    Label("新建",systemImage:"square.and.pencil").font(.system(size:16,weight:.semibold))
                        .foregroundStyle(.white).padding(.horizontal,20).frame(height:48)
                        .background(LinearGradient(colors:[Color(red:0.33,green:0.72,blue:1),.blue.opacity(0.85)],startPoint:.topLeading,endPoint:.bottomTrailing),in:Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.45),lineWidth:1))
                }.buttonStyle(.plain)
                Spacer()
                HStack(spacing:14) {
                    RoundAction(name:"magnifyingglass",label:"搜索聊天",size:21) { state.show(.search) }
                    RoundAction(name:"gearshape",label:"设置",size:21) { state.show(.settings) }
                }.padding(.horizontal,4).frame(height:48).frost(25)
            }.padding(.horizontal,37).padding(.bottom,8)
        }
        .overlay(alignment:.trailing) {
            Button { state.sidebar = false } label: {
                Image(systemName:"xmark").font(.system(size:16,weight:.medium)).foregroundStyle(.secondary).frame(width:44,height:44)
            }.accessibilityLabel("关闭侧栏").frame(maxHeight:.infinity,alignment:.top).padding(.top,6).padding(.trailing,12)
        }
        .confirmationDialog("删除这段聊天？",isPresented:Binding(
            get:{ deletionID != nil },
            set:{ if !$0 { deletionID = nil } }
        ),titleVisibility:.visible,presenting:deletionTarget) { item in
            Button("删除对话",role:.destructive) {
                state.deleteFromHistory(id:item.id)
            }
            Button("取消",role:.cancel) {}
        } message: { item in
            let warning = state.chat.id == item.id && (state.running || state.canSend)
                ? "当前生成将停止，未发送的草稿和附件也会清空。" : ""
            Text("将删除「\(item.shownTitle)」及其本机附件。\(warning)此操作无法撤销。")
        }
        .onChange(of:state.sidebar) { _,open in
            if !open { deletionID = nil }
        }
    }

    private func row(_ item: ThreadItem,pin: Bool) -> some View {
        let open = {
            guard state.sidebar, !state.trackingHistory, deletionID == nil else { return }
            state.open(item)
        }
        let requestDelete = {
            guard state.sidebar, !state.trackingHistory, deletionID == nil else { return }
            deletionID = item.id
        }
        return HStack(spacing:10) {
            if item.locked { Image(systemName:"lock").font(.body) }
            else if pin { Image(systemName:"pin") }
            else if item.agent != nil { Image(systemName:"square.stack.3d.up").foregroundStyle(.indigo) }
            Text(item.shownTitle).lineLimit(1)
            Spacer(minLength:0)
        }
        .frame(height:48).contentShape(Rectangle())
        // A pan cancels both row actions, even when the finger slides back.
        // The scroll view and the history reveal still receive the same drag.
        .simultaneousGesture(
            DragGesture(minimumDistance:6,coordinateSpace:.global)
                .exclusively(before:LongPressGesture(minimumDuration:0.5,maximumDistance:6)
                    .exclusively(before:TapGesture()))
                .onEnded { result in
                    switch result {
                    case .second(.first(true)): requestDelete()
                    case .second(.second): open()
                    default: break
                    }
                }
        )
        .accessibilityElement(children:.combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("轻点打开，长按删除对话")
        .accessibilityAction { open() }
        .accessibilityAction(named:"删除对话",requestDelete)
    }
}

struct SideLink: View {
    let icon: String
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:17) {
                Image(systemName:icon).frame(width:26,height:26)
                Text(title)
            }.font(.system(size:22,weight:.semibold)).frame(height:56).contentShape(Rectangle())
        }
    }
}

struct ChatMenu: View {
    @EnvironmentObject var state: ChatState
    var body: some View {
        GeometryReader { bounds in
            ZStack(alignment:.topTrailing) {
                Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { state.menu = false }
                ViewThatFits(in:.vertical) {
                    contents
                    ScrollView { contents }.scrollIndicators(.hidden)
                }
                .frame(width:min(bounds.size.width-32,251))
                .clipShape(RoundedRectangle(cornerRadius:35,style:.continuous))
                .frost(35,readable:true)
                .padding(.trailing,27).padding(.top,3).padding(.bottom,12)
            }
        }
    }

    private var contents: some View {
        VStack(alignment:.leading,spacing:0) {
            action("square.and.pencil","新聊天") { state.start() }
                .padding(.bottom,9)
            Divider().padding(.horizontal,18)
            Button {
                state.menu = false; state.newTitle = state.chat.title; state.askTitle = true
            } label: {
                Text(state.chat.title).font(.system(size:13,weight:.medium)).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.horizontal,21).frame(maxWidth:.infinity,alignment:.leading).frame(height:39)
            }.accessibilityLabel("重命名聊天")
            ShareLink(item:state.chat.exported) { label("square.and.arrow.up","分享") }
            if !state.temporary {
                action("pin",state.chat.pinned ? "取消置顶" : "置顶") {
                    state.chat.pinned.toggle(); state.record(touch:false); state.menu = false
                }
                Button { state.show(.project) } label: { label("folder","添加到项目",chevron:true) }
                action(state.chat.locked ? "lock.open" : "lock",state.chat.locked ? "解除锁定" : "锁定聊天") { state.toggleLock() }
            }
            action("square.stack.3d.up","Agent 技能库") { state.show(.skills) }
            action("paperclip","聊天文件") { state.show(.files) }
            action("magnifyingglass","在聊天中查找") { state.show(.find) }
            if !state.temporary {
                action("archivebox",state.chat.archived ? "取消归档" : "归档") { state.archive() }
            }
            action("trash","删除") { state.menu = false; state.confirmDelete = true }.foregroundStyle(.red)
        }.buttonStyle(.plain).padding(.vertical,12)
    }

    private func action(_ icon: String,_ title: String,perform: @escaping () -> Void) -> some View {
        Button(action:perform) { label(icon,title) }
    }
    private func label(_ icon: String,_ title: String,chevron: Bool = false) -> some View {
        HStack(spacing:14) {
            Image(systemName:icon).font(.system(size:17,weight:.medium)).frame(width:20)
            Text(title).font(.system(size:16.5)).lineLimit(1).minimumScaleFactor(0.82)
            Spacer(minLength:0)
            if chevron { Image(systemName:"chevron.right").font(.system(size:13,weight:.semibold)) }
        }.padding(.horizontal,29).frame(height:42).contentShape(Rectangle())
    }
}
