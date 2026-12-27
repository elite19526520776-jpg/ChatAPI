import SwiftUI

@main
struct ChatAPIApp: App {
    @StateObject private var state = ChatState()
    var body: some Scene {
        WindowGroup {
            RootScreen(state:state,speech:state.speech)
                .environmentObject(state)
                .preferredColorScheme(state.tint)
                .environment(\.clearChatGlass,state.library.clearGlass == true)
        }
    }
}

extension Color {
    static let paper = Color(uiColor:UIColor { $0.userInterfaceStyle == .dark ?
        UIColor(white:0.067,alpha:1) : UIColor(white:0.985,alpha:1) })
    static let bubble = Color(uiColor:UIColor { $0.userInterfaceStyle == .dark ?
        UIColor(red:0.09,green:0.21,blue:0.3,alpha:1) :
        UIColor(red:0.918,green:0.965,blue:0.995,alpha:1) })
    static let bubbleInk = Color(uiColor:UIColor { $0.userInterfaceStyle == .dark ?
        UIColor(red:0.75,green:0.9,blue:1,alpha:1) : UIColor(red:0.105,green:0.37,blue:0.54,alpha:1) })
}

extension AnyTransition {
    static var softSwap: AnyTransition {
        .opacity.combined(with:.offset(y:8))
    }
}

struct RoundAction: View {
    let name: String
    let label: String
    var size: CGFloat = 19
    var action: () -> Void
    var body: some View {
        Button(action:action) {
            Image(systemName:name).font(.system(size:size,weight:.semibold))
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct DeerMark: View {
    var body: some View {
        Canvas { context,size in
            let scale = size.width / 24
            context.scaleBy(x:scale,y:scale)
            var p = Path()
            p.move(to:CGPoint(x:6,y:5))
            for pair in [(13,3,8,-0.3),(21,10,22,1),(15,21,26,17),(5,20,10,25),(3,13,0,19),(6,5,-1,7)] {
                p.addQuadCurve(to:CGPoint(x:CGFloat(pair.0),y:CGFloat(pair.1)),
                               control:CGPoint(x:CGFloat(pair.2),y:CGFloat(pair.3)))
            }
            for x: CGFloat in [6,13] {
                let y: CGFloat = x == 6 ? 12 : 10.5
                p.move(to:CGPoint(x:x,y:y))
                p.addQuadCurve(to:CGPoint(x:x+4,y:y-0.6),control:CGPoint(x:x+1.8,y:y-2.7))
            }
            context.stroke(p, with:.foreground, style:StrokeStyle(lineWidth:2.05,lineCap:.round,lineJoin:.round))
        }.aspectRatio(1,contentMode:.fit)
    }
}

struct RootScreen: View {
    @ObservedObject var state: ChatState
    @ObservedObject var speech: SpeechBox
    @Environment(\.scenePhase) var phase
    @Environment(\.accessibilityReduceMotion) var reduce
    @FocusState var focused: Bool
    @State private var suggestions = false
    @State private var canJump = false
    @State private var jumpRequest = 0
    @Namespace private var tabMotion
    private var motion: Animation? { reduce ? nil : .smooth(duration:0.25) }

    var body: some View {
        Group {
            if let message = state.loadError {
                ContentUnavailableView {
                    Label("无法载入记录",systemImage:"lock.doc")
                } description: { Text(message) } actions: { Button("重新加载") { state.reload() } }
            } else {
                surface
            }
        }
        .fullScreenCover(item:$state.automaticPreview) { file in
            DocumentViewer(file:file)
        }
        .sheet(item:$state.panel,onDismiss:{ state.speech.stopAll(); state.memoryDraft = "" }) { panel in
            Sheets(panel:panel)
                .environment(\.clearChatGlass,state.library.clearGlass == true)
                .environmentObject(state)
                .presentationDragIndicator(.visible)
                .preferredColorScheme(state.tint)
        }
        .alert("提示",isPresented:Binding(get:{ state.problem != nil && state.panel == nil },set:{ if !$0 { state.problem = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(state.problem ?? "") }
        .alert("删除这段聊天？",isPresented:$state.confirmDelete) {
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) { state.deleteCurrent() }
        } message: { Text("本机聊天和附件将一并删除，无法撤销。") }
        .alert("切换聊天？",isPresented:$state.confirmReplace) {
            Button("留在这里",role:.cancel) { state.cancelChange() }
            Button("切换",role:.destructive) { state.applyChange() }
        } message: { Text("将停止当前生成并清空草稿。临时聊天也会退出。") }
        .alert("发送至新接口？",isPresented:$state.confirmRoute) {
            Button("取消",role:.cancel) {}
            Button("确认发送") { state.allowRoute() }
        } message: { Text("将把这段聊天的历史、附件和启用的个人偏好与记忆发送到 \(state.model?.host ?? "")。") }
        .alert("重命名聊天",isPresented:$state.askTitle) {
            TextField("标题",text:$state.newTitle)
            Button("取消",role:.cancel) {}
            Button("保存") {
                if !state.newTitle.trimmed.isEmpty {
                    state.renameCurrent(state.newTitle)
                }
            }
        }
        .onChange(of:state.hasChat) { _,_ in suggestions = false }
        .onChange(of:state.temporary) { _,value in
            suggestions = false
            state.memoryDraft = ""
            state.writingMemory = false
            state.searchMode = state.canUsePreferences ? state.library.preferredSearch : .off
        }
        .onChange(of:state.more) { _,value in
            focused = false
            suggestions = false
            if value { speech.stopRecording() }
        }
        .onChange(of:focused) { _,value in if value { suggestions = false } }
        .onChange(of:state.sidebar) { _, value in if value { focused = false } }
        .onChange(of:state.panel) { _, value in if value != nil { focused = false } }
        .onChange(of:speech.problem) { _, message in
            if let message { state.problem = message; speech.problem = nil }
        }
        .onChange(of:phase) { _, value in
            if value == .background {
                speech.stopAll()
                if state.chat.locked { state.reset() }
            }
        }
        .overlay {
            if phase != .active && (state.chat.locked || state.temporary) {
                Color.paper.ignoresSafeArea().overlay(Image(systemName:"lock.fill").font(.title))
            }
        }
    }

    private var surface: some View {
        ZStack {
            ChatBackdrop().ignoresSafeArea().allowsHitTesting(false)
            // Give scrolling content an actual viewport between the glass bars.
            // The backdrop alone can extend under system controls and the keyboard.
            VStack(spacing:0) {
                topBar.glassGroup()
                    .fixedSize(horizontal:false,vertical:true)
                ZStack {
                    Group {
                        if state.hasChat {
                            Transcript(focus:$focused,jumpRequest:jumpRequest)
                                .id(state.chat.id)
                        } else {
                            Welcome(expanded:focused || state.canSend,suggestions:$suggestions) { value in
                                state.draft = value
                                focused = true
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { if focused { focused = false } }
                        }
                    }
                    .opacity(state.more ? 0 : 1)
                    .allowsHitTesting(!state.more)
                    .accessibilityHidden(state.more)
                    if state.more {
                        MoreScreen().transition(reduce ? .opacity : .softSwap)
                    }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .clipped()
                .onPreferenceChange(CanJumpToBottom.self) { canJump = $0 }
                VStack(spacing:0) {
                    if state.more {
                        searchBar
                    } else {
                        Composer(focus:$focused,speech:speech)
                    }
                    if !focused {
                        tabBar.transition(reduce ? .opacity : .move(edge:.bottom).combined(with:.opacity))
                    }
                }
                .fixedSize(horizontal:false,vertical:true)
                .background {
                    LinearGradient(colors:[.clear,Color.paper.opacity(0.12),Color.paper.opacity(0.40)],
                                   startPoint:.top,endPoint:.bottom)
                        .padding(.top,-16).ignoresSafeArea(edges:.bottom).allowsHitTesting(false)
                }
            }
            .accessibilityHidden(state.sidebar || state.menu)
            if !state.sidebar {
                Color.clear.frame(width:18).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:16).onEnded { drag in
                        if drag.translation.width > 45 { state.sidebar = true }
                    }).frame(maxWidth:.infinity,alignment:.leading)
            }
            if state.sidebar {
                SidePanel().transition(reduce ? .opacity : .opacity.combined(with:.move(edge:.leading)))
            }
            if state.menu {
                ChatMenu().transition(reduce ? .opacity : .opacity.combined(with:.scale(scale:0.72,anchor:.topTrailing)))
            }
            if !state.toast.isEmpty {
                Text(state.toast).font(.subheadline.weight(.medium)).padding(.vertical,10).padding(.horizontal,16)
                    .frost().allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(motion,value:state.sidebar).animation(motion,value:state.menu)
        .animation(motion,value:focused)
        .animation(motion,value:state.toast)
        .animation(motion,value:state.more)
        .animation(motion,value:suggestions)
    }

    private var topBar: some View {
        HStack(spacing:0) {
            Button {
                if suggestions { suggestions = false }
                else { focused = false; state.sidebar = true }
            } label: {
                ZStack {
                    if suggestions {
                        Image(systemName:"xmark").font(.system(size:18,weight:.medium))
                    } else {
                        VStack(alignment:.leading,spacing:6) {
                            Capsule().frame(width:18,height:2.1)
                            Capsule().frame(width:12,height:2.1)
                        }
                    }
                }
                .frame(width:45,height:45).contentShape(Circle())
            }.buttonStyle(.plain).frost(interactive:true).accessibilityLabel(suggestions ? "收起建议" : "打开侧栏")
            if canJump && state.hasChat && !state.more && !suggestions {
                RoundAction(name:"arrow.down",label:"回到底部",size:16) { jumpRequest += 1 }
                    .frost(interactive:true)
                    .padding(.leading,6)
                    .transition(reduce ? .opacity : .scale(scale:0.8).combined(with:.opacity))
            }
            Spacer(minLength:4)
            if state.more {
                RoundAction(name:"gearshape",label:"设置") { state.show(.settings) }
                    .frost(interactive:true)
            } else if !suggestions {
                if state.hasChat && state.canUsePreferences {
                    conversationTitle
                    Spacer()
                } else if state.temporary || state.chat.deer || state.chat.locked {
                    Text(state.temporary ? "临时聊天" : (state.chat.locked ? "已锁定" : "小鹿"))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        .lineLimit(1).padding(.horizontal,13).frame(minHeight:32).frost(17)
                    Spacer()
                }
                HStack(spacing:8) {
                    RoundAction(name:"waveform",label:"语音对话",size:18) { speech.stopAll(); state.show(.voice) }
                    if state.hasChat {
                        RoundAction(name:"ellipsis",label:"聊天菜单",size:20) { focused = false; state.menu = true }
                            .transition(.opacity.combined(with:.scale))
                    } else if (focused || state.temporary) && !state.writingMemory {
                        RoundAction(name:"eyeglasses",label:state.temporary ? "退出临时聊天" : "临时聊天") {
                            state.temporary.toggle()
                            state.notify(state.temporary ? "临时聊天不保存到历史" : "已关闭临时聊天")
                        }.foregroundStyle(state.temporary ? Color.blue : Color.primary)
                    }
                }
                .padding(.horizontal,1).frame(height:45).frost()
                .animation(motion,value:state.hasChat)
            }
        }
        .padding(.horizontal,16).padding(.top,3).padding(.bottom,8)
        .animation(reduce ? nil : .snappy(duration:0.19),value:canJump)
    }

    private var conversationTitle: some View {
        Button {
            focused = false
            state.newTitle = state.chat.title
            state.askTitle = true
        } label: {
            HStack(spacing:5) {
                if state.chat.deer { DeerMark().frame(width:15,height:15) }
                if state.titleJobs[state.chat.id] != nil {
                    Image(systemName:"sparkles").font(.caption).foregroundStyle(.blue)
                        .symbolEffect(.pulse,isActive:!reduce)
                }
                Text(state.chat.title).font(.subheadline.weight(.medium))
                    .lineLimit(1).truncationMode(.tail)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal,13).frame(minHeight:33)
            .frost(17,interactive:true).frame(minHeight:44).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("对话标题，" + state.chat.title)
        .accessibilityHint("轻点重命名")
        .animation(motion,value:state.chat.title)
        .padding(.horizontal,5)
    }

    private var searchBar: some View {
        Button { state.show(.search) } label: {
            HStack {
                Image(systemName:"magnifyingglass")
                Text("搜索聊天").foregroundStyle(.secondary).frame(maxWidth:.infinity)
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal,16).frame(height:46).contentShape(Capsule())
        }.buttonStyle(.plain).frost(24,interactive:true).padding(.horizontal,20)
    }

    private var tabBar: some View {
        HStack(spacing:20) {
            tab("首页，新聊天",active:!state.more && !state.chat.deer) {
                if state.more { state.more = false }
                else if suggestions { suggestions = false }
                else { state.start() }
            } icon: { Image(systemName:state.chat.deer || state.more ? "house" : "house.fill") }
            tab("小鹿",active:state.chat.deer && !state.more) {
                state.show(.deer)
            } icon: { DeerMark().frame(width:22,height:22) }
            tab("更多",active:state.more) { state.more.toggle() } icon: {
                Image(systemName:state.more ? "circle.grid.2x2.fill" : "circle.grid.2x2")
            }
        }
        .font(.system(size:20,weight:.semibold)).buttonStyle(.plain)
        .padding(5).frost(28).padding(.top,11).padding(.bottom,4)
        .animation(motion,value:state.chat.deer)
    }

    private func tab<Icon: View>(_ title: String,active: Bool,action: @escaping () -> Void,
                                 @ViewBuilder icon: () -> Icon) -> some View {
        Button(action:action) {
            icon().frame(width:66,height:41).contentShape(Capsule())
                .background {
                    if active {
                        Capsule().fill(Color.accentColor.opacity(0.14))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.40),lineWidth:0.65))
                            .matchedGeometryEffect(id:"tab",in:tabMotion)
                    }
                }
        }
        .foregroundStyle(active ? Color.primary : Color.secondary)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
