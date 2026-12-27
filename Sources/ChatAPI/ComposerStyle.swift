import SwiftUI

// The same contour bounds the glass, its light and the entire touch surface.
struct ComposerSurface: ViewModifier {
    let expanded: Bool
    let focused: Bool
    let generating: Bool
    let visible: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.clearChatGlass) private var clearGlass
    private let shape = RoundedRectangle(cornerRadius:28,style:.continuous)

    func body(content: Content) -> some View {
        glass(content)
            .overlay {
                ComposerRim(shape:shape,active:focused || generating,visible:visible)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .contentShape(shape)
            .padding(.horizontal,expanded ? 12 : 16)
    }

    // Use one piece of material across the full row. The rim supplies its
    // only stroke, including on devices using the material fallback.
    @ViewBuilder private func glass(_ content: Content) -> some View {
        if solid {
            content.background(Color(uiColor:.secondarySystemBackground),in:shape)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                let material: Glass = clearGlass && contrast != .increased ? .clear : .regular
                content.glassEffect(material,in:shape)
            } else {
                content.background(.regularMaterial,in:shape)
            }
            #else
            content.background(.regularMaterial,in:shape)
            #endif
        }
    }
}

private struct ComposerRim: View {
    let shape: RoundedRectangle
    let active: Bool
    let visible: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var elapsed: TimeInterval = 0
    @State private var start: Date?

    private var moving: Bool { active && visible && scene == .active && !reduce && !solid }
    private var dark: Bool { scheme == .dark }

    private var colors: [Color] {
        let aqua = dark ? Color(red:0.22,green:0.97,blue:1) : Color(red:0,green:0.74,blue:0.96)
        let blue = dark ? Color(red:0.32,green:0.55,blue:1) : Color(red:0.15,green:0.39,blue:1)
        let violet = dark ? Color(red:0.71,green:0.43,blue:1) : Color(red:0.52,green:0.24,blue:0.98)
        let pink = dark ? Color(red:1,green:0.42,blue:0.84) : Color(red:0.93,green:0.32,blue:0.77)
        return [aqua,blue,violet,pink,violet,blue,aqua]
    }

    var body: some View {
        // Only the two strokes update. The field, keyboard, and transcript
        // stay outside the timeline and keep their current layout and focus.
        TimelineView(.animation(minimumInterval:1.0 / 30.0,paused:!moving)) { context in
            let seconds = elapsed + (start.map { max(0,context.date.timeIntervalSince($0)) } ?? 0)
            let angle: Double = seconds.truncatingRemainder(dividingBy:10) * 36 - 38
            let light = AngularGradient(gradient:Gradient(colors:colors),center:.center,angle:.degrees(angle))
            let high = contrast == .increased
            ZStack {
                if !solid {
                    // Extend the drawing bounds equally on both ends so the
                    // soft outer edge has space without changing the hit area.
                    shape.stroke(light,lineWidth:active ? 3.8 : 2.6)
                        .padding(11)
                        .blur(radius:active ? 4.3 : 3.3)
                        .opacity(active ? (dark ? 0.76 : 0.56) : (dark ? 0.42 : 0.28))
                        .padding(-11)
                }
                shape.strokeBorder(light,lineWidth:high ? 2 : (active ? 1.6 : 1.1))
                    .opacity(high || active ? 1 : (dark ? 0.82 : 0.68))
            }
            .animation(reduce ? nil : .easeInOut(duration:0.22),value:active)
        }
        .onChange(of:moving,initial:true) { _,play in
            let now = Date()
            if play {
                start = now
            } else if let previous = start {
                elapsed = (elapsed + max(0,now.timeIntervalSince(previous))).truncatingRemainder(dividingBy:10)
                start = nil
            }
        }
    }
}

struct ComposerPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduce ? nil : .easeOut(duration:0.12),value:configuration.isPressed)
    }
}

// A 44 pt target remains available around the smaller visual circle.
struct ComposerGlyph: View {
    enum Kind { case add, voice, recording, send, save, stop }
    let kind: Kind
    private var action: Bool { kind == .send || kind == .save || kind == .stop }
    private var symbol: String {
        switch kind {
        case .add: return "plus"
        case .voice: return "mic"
        case .recording: return "stop.fill"
        case .send: return "arrow.up"
        case .save: return "checkmark"
        case .stop: return "stop.fill"
        }
    }

    var body: some View {
        let stop = kind == .stop || kind == .recording
        let size: CGFloat = stop ? 13 : (kind == .add ? 19 : 18)
        Image(systemName:symbol)
            .font(.system(size:size,weight:action ? .bold : .medium))
            .foregroundStyle(action || kind == .recording ? Color.white : Color.primary)
            .contentTransition(.symbolEffect(.replace))
            .frame(width:36,height:36)
            .background {
                if action {
                    Circle().fill(LinearGradient(colors:[
                        Color(red:0.08,green:0.52,blue:0.99),
                        Color(red:0.10,green:0.33,blue:0.89)
                    ],startPoint:.topLeading,endPoint:.bottomTrailing))
                } else if kind == .recording {
                    Circle().fill(Color.red)
                }
            }
            .frame(width:44,height:44).contentShape(Rectangle())
    }
}
