import SwiftUI
import UIKit

@main
struct ChatAPIApp: App {
    @StateObject private var state = ChatState()
    var body: some Scene {
        WindowGroup {
            RootScreen(state:state,speech:state.speech)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background {
                    // Paint through the safe areas without moving any controls.
                    // The extra point covers rounding at the snapshot boundary.
                    ChatBackdrop()
                        .background(WindowPaper())
                        .padding(.vertical,-1)
                        .ignoresSafeArea(.all,edges:.all)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transaction { transaction in
                            transaction.animation = nil
                            transaction.disablesAnimations = true
                        }
                }
                .environmentObject(state)
                .preferredColorScheme(state.tint)
                .environment(\.clearChatGlass,state.library.clearGlass == true)
        }
    }
}

private extension UIColor {
    static func chatPaper(dark: Bool) -> UIColor {
        UIColor(white:dark ? 0.067 : 0.985,alpha:1)
    }
}

// Keep the owning scene opaque during window resizes and background snapshots.
// This view is never installed in the keyboard or another scene's window.
private struct WindowPaper: UIViewRepresentable {
    @Environment(\.colorScheme) private var scheme

    final class BackingView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            syncWindow()
        }

        func syncWindow() {
            guard let window, let color = backgroundColor else { return }
            if window.backgroundColor != color { window.backgroundColor = color }
        }
    }

    func makeUIView(context: Context) -> BackingView {
        let view = BackingView(frame:.zero)
        view.isOpaque = true
        view.isUserInteractionEnabled = false
        view.backgroundColor = .chatPaper(dark:scheme == .dark)
        return view
    }

    func updateUIView(_ view: BackingView,context: Context) {
        let color = UIColor.chatPaper(dark:scheme == .dark)
        if view.backgroundColor != color { view.backgroundColor = color }
        view.syncWindow()
    }
}

extension Color {
    static let paper = Color(uiColor:UIColor { .chatPaper(dark:$0.userInterfaceStyle == .dark) })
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

struct RootScreen: View {
    @ObservedObject var state: ChatState
    @ObservedObject var speech: SpeechBox
    @Environment(\.scenePhase) var phase
    @Environment(\.accessibilityReduceMotion) var reduce
    @FocusState var focused: Bool
    @State private var suggestions = false
    @State private var canJump = false
    @State private var jumpRequest = 0
    // Scope the hidden state to one conversation. Manual restoration is
    // sticky while the current reply streams, including after keyboard changes.
    @State private var readingThread: UUID?
    private var reading: Bool { readingThread == state.chat.id }
    private var docked: Bool { reading && state.hasChat && !state.more && !focused }
    @State private var naturalTabHeight: CGFloat?

    @State private var tuning = false
    @State private var pickingModel = false
    @State private var restoreInputFor: UUID?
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
        .alert("提示",isPresented:Binding(get:{ state.problem != nil && state.panel == nil && !pickingModel },set:{ if !$0 { state.problem = nil } })) {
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
        .onChange(of:state.inAgent) { _,_ in suggestions = false }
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
        .onChange(of:focused) { _,value in
            if value { suggestions = false } else { tuning = false }
        }
        .onChange(of:state.draft) { _,_ in if tuning { tuning = false } }
        .onChange(of:state.chat.id,initial:true) { _,id in
            readingThread = state.chat.turns.contains(where:{ !$0.user && $0.memoryID == nil }) ? id : nil
            closeSelector()
        }
        .onChange(of:state.chat.turns.last?.id) { _,_ in
            if let latest = state.chat.turns.last, !latest.user, latest.memoryID == nil, !state.more {
                readingThread = state.chat.id
            }
        }
        .onChange(of:state.hasChat) { _,hasChat in if !hasChat { readingThread = nil } }
        .onChange(of:state.sidebar) { _, value in if value { closeSelector(); focused = false } }
        .onChange(of:state.panel) { _, value in if value != nil { closeSelector(); focused = false } }
        .onChange(of:speech.problem) { _, message in
            if let message { state.problem = message; speech.problem = nil }
        }
        .onChange(of:phase) { _, value in
            if value == .background {
                closeSelector()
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

    private func closeSelector() {
        restoreInputFor = nil
        tuning = false
        pickingModel = false
    }

    private var canSelect: Bool {
        phase == .active && state.panel == nil && !state.sidebar && !state.menu &&
        !state.trackingHistory && !state.more && !state.running && !speech.recording &&
        !state.writingMemory && state.model != nil && !pickingModel
    }

    private func presentModels() {
        guard canSelect else { return }
        restoreInputFor = focused ? state.chat.id : nil
        tuning = false
        focused = false
        pickingModel = true
    }

    private func restoreKeyboard() {
        defer { restoreInputFor = nil }
        if restoreInputFor == state.chat.id && canSelect && state.problem == nil {
            focused = true
        }
    }

    private var surface: some View {
        GeometryReader { page in
            // Only the restore target extends into the home-indicator area.
            // The composer and the keyboard keep the standard container insets.
            let bottom = min(44, page.safeAreaInsets.bottom)
            contentSurface(bottom:bottom)
                .overlay {
                    if docked && !state.sidebar && !state.trackingHistory && !state.menu &&
                        !tuning && !pickingModel && state.panel == nil {
                        restoreTabs(height:max(16,bottom))
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
                            .ignoresSafeArea(.container,edges:.bottom)
                            .transition(.opacity)
                    }
                }
        }
    }

    private func restoreTabs(height: CGFloat) -> some View {
        Button { readingThread = nil } label: {
            VStack(spacing:0) {
                Capsule().fill(.secondary.opacity(0.48)).frame(width:36,height:3)
                    .padding(.top,5)
                Spacer(minLength:0)
            }
            .frame(maxWidth:.infinity).frame(height:height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("显示首页、Agent 和更多")
        .accessibilityHint("轻点此处恢复底部导航")
    }

    private func contentSurface(bottom: CGFloat) -> some View {
        ZStack {
            // Give scrolling content an actual viewport between the glass bars.
            // The backdrop alone can extend under system controls and the keyboard.
            VStack(spacing:0) {
                topBar.glassGroup()
                    .fixedSize(horizontal:false,vertical:true)
                    .animation(motion,value:focused)
                ZStack {
                    Group {
                        if state.hasChat {
                            Transcript(focus:$focused,jumpRequest:jumpRequest,onRead:{
                                guard !reading, !state.more, !state.sidebar, !state.trackingHistory,
                                      !state.menu, !tuning, !pickingModel else { return }
                                readingThread = state.chat.id
                            })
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
                .animation(motion,value:state.more)
                .onPreferenceChange(CanJumpToBottom.self) { canJump = $0 }
                VStack(spacing:0) {
                    if state.more {
                        searchBar
                    } else {
                        Composer(focus:$focused,speech:speech,showEffort:{
                            if canSelect { tuning = true }
                        },showModels:presentModels,obscured:tuning || pickingModel)
                    }
                    if !focused {
                        // A top-aligned, shrinking slot translates the controls
                        // together. No separate restore row pushes the field up.
                        tabBar
                            .fixedSize(horizontal:false,vertical:true)
                            .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { h in
                                if h > 0 { naturalTabHeight = h }
                            }
                            .frame(height:docked ? max(0,16 - bottom) : naturalTabHeight,alignment:.top)
                            .opacity(docked ? 0 : 1)
                            .allowsHitTesting(!docked)
                            .accessibilityHidden(docked)
                            .transition(.opacity)
                    }
                }
                .fixedSize(horizontal:false,vertical:true)
                .padding(.top,state.more ? 0 : 9)
                .animation(motion,value:focused)
                // Leave the same text field mounted and focused behind the selector.
                .blur(radius:tuning && !reduce ? 9 : 0)
                .opacity(tuning ? 0.03 : 1)
            }
            .animation(reduce ? nil : .smooth(duration:0.26),value:reading)
            .accessibilityHidden(state.menu || tuning)
            .modifier(HistoryReveal(state:state,presented:$state.sidebar,
                                    enabled:!state.menu && state.panel == nil && !tuning && !pickingModel && phase == .active))
        }
        .overlay(alignment:.bottom) {
            ZStack(alignment:.bottom) {
                if tuning,let model = state.model {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { tuning = false }
                        .accessibilityHidden(true)
                    EffortSelector(model:model,effort:state.effort(for:model),
                                   select:{ state.setEffort($0,for:model.id) },showModels:presentModels,
                                   close:{ tuning = false })
                        .transition(reduce ? .opacity : .opacity.combined(with:
                            .scale(scale:0.30,anchor:UnitPoint(x:0.23,y:0.76))))
                }
            }
        }
        .overlay {
            if state.menu {
                ChatMenu().transition(reduce ? .opacity : .opacity.combined(with:.scale(scale:0.72,anchor:.topTrailing)))
            }
            if !state.toast.isEmpty {
                Text(state.toast).font(.subheadline.weight(.medium)).padding(.vertical,10).padding(.horizontal,16)
                    .frost().allowsHitTesting(false).transition(.opacity)
            }
        }
        .sheet(isPresented:$pickingModel,onDismiss:restoreKeyboard) {
            ModelSelectionSheet(state:state) { profile in
                if !state.running { state.choose(profile) }
                pickingModel = false
            }
            .preferredColorScheme(state.tint)
        }
        .animation(reduce ? .easeOut(duration:0.12) : .snappy(duration:0.24),value:tuning)
        .animation(motion,value:state.menu)
        .animation(motion,value:state.toast)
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
                if state.temporary || state.chat.locked {
                    Text(state.temporary ? "临时聊天" : "已锁定")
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
        SpotlightTabs(active:state.more ? .more : (state.inAgent ? .agent : .home),
                      homeLabel:state.inAgent ? "返回普通聊天" : "首页，新聊天") { tab in
            switch tab {
            case .home:
                if state.inAgent { state.setAgent(nil) }
                else if state.more { state.more = false }
                else if suggestions { suggestions = false }
                else { state.start() }
            case .agent:
                suggestions = false
                state.openAgent()
            case .more:
                state.more.toggle()
            }
        }
        .padding(.horizontal,26).padding(.top,11).padding(.bottom,4)
    }
}
