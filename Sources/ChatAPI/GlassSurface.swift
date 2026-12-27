import SwiftUI

private struct ClearChatGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var clearChatGlass: Bool {
        get { self[ClearChatGlassKey.self] }
        set { self[ClearChatGlassKey.self] = newValue }
    }
}

struct ChatBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack {
                Color.paper
                if !solid {
                    // Let the native lens pick up the icon's colors behind the bars.
                    RadialGradient(colors:[.cyan.opacity(0.19),.clear],center:.topLeading,
                                   startRadius:0,endRadius:width * 0.66)
                    RadialGradient(colors:[.indigo.opacity(0.16),.clear],center:.topTrailing,
                                   startRadius:0,endRadius:width * 0.50)
                    RadialGradient(colors:[.blue.opacity(0.20),.clear],center:.bottomLeading,
                                   startRadius:0,endRadius:min(width * 0.82,height * 0.38))
                    RadialGradient(colors:[.purple.opacity(scheme == .dark ? 0.24 : 0.14),.clear],
                                   center:.bottomTrailing,startRadius:0,endRadius:width * 0.71)
                }
            }
        }.accessibilityHidden(true)
    }
}

struct Frost: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.clearChatGlass) private var clear
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat
    var interactive: Bool
    var readable: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if solid {
            content.background(Color(uiColor:.secondarySystemBackground),in:shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.22),lineWidth:0.7).allowsHitTesting(false))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                let glass: Glass = clear && !readable && contrast != .increased ? .clear : .regular
                content
                    .glassEffect(glass.interactive(interactive),in:shape)
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(colors:[.white.opacity(scheme == .dark ? 0.33 : 0.85),
                                                   .clear,.primary.opacity(0.08),.white.opacity(0.42)],
                                           startPoint:.topLeading,endPoint:.bottomTrailing),
                            lineWidth:0.75).allowsHitTesting(false)
                    }
                    .shadow(color:.black.opacity(scheme == .light ? 0.065 : 0.16),radius:9,y:4)
            } else {
                material(content,shape)
            }
            #else
            material(content,shape)
            #endif
        }
    }

    private func material(_ content: Content,_ shape: RoundedRectangle) -> some View {
        content.background {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.strokeBorder(.white.opacity(0.46),lineWidth:0.9))
                .shadow(color:.black.opacity(0.10),radius:10,y:4)
        }
    }
}

extension View {
    func frost(_ radius: CGFloat = 24,interactive: Bool = false,readable: Bool = false) -> some View {
        modifier(Frost(radius:radius,interactive:interactive,readable:readable))
    }

    @ViewBuilder func glassGroup() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing:12) { self }
        } else { self }
        #else
        self
        #endif
    }
}

struct GlassSettings: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var moved = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var status: String {
        if solid { return "系统已开启「降低透明度」。如需玻璃效果，可在 iPhone 设置的「辅助功能 → 显示与文字大小」里调整。" }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return contrast == .increased ? "原生液态玻璃 · 增强对比度下固定为标准样式" : "原生液态玻璃 · 使用系统 GlassEffect"
        }
        return "系统超薄材质 · 原生液态玻璃需要 iOS 26 或更新版本"
        #else
        return "系统超薄材质 · 当前构建工具较旧，请使用 Swift 6.2 和 iOS 26 或更新的 SDK 重新构建。"
        #endif
    }

    var body: some View {
        Section {
            ZStack {
                LinearGradient(colors:[.cyan,.blue,.indigo,.purple],startPoint:.topLeading,endPoint:.bottomTrailing)
                Circle().fill(.mint).frame(width:72).offset(x:moved ? 72 : -57,y:19)
                Capsule().fill(.white.opacity(0.62)).frame(width:19,height:155)
                    .rotationEffect(.degrees(32)).offset(x:moved ? -65 : 60)
                Button {
                    withAnimation(reduce ? nil : .snappy(duration:0.65)) { moved.toggle() }
                } label: {
                    Label("轻点预览",systemImage:"sparkles").font(.headline)
                        .padding(.horizontal,21).frame(height:48)
                }.buttonStyle(.plain).frost(25,interactive:true)
                    .environment(\.clearChatGlass,state.library.clearGlass == true)
            }.frame(height:116).clipped().listRowInsets(EdgeInsets())
            Picker("玻璃样式",selection:Binding(get:{state.library.clearGlass == true},set:{ value in
                state.library.clearGlass = value; state.save()
            })) {
                Text("标准").tag(false)
                Text("清透").tag(true)
            }.pickerStyle(.segmented).disabled(solid || contrast == .increased)
        } header: { Text("液态玻璃") } footer: { Text(status) }
    }
}
