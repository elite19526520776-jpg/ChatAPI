import SwiftUI

// The glass, hairline and focus accent share a single continuous outline.
// No extra blur or shadow is applied to the editable text.
struct ComposerSurface: ViewModifier {
    let expanded: Bool
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius:27,style:.continuous)
        let accent = Color(uiColor:.systemBlue)
        let high = contrast == .increased
        content
            .background {
                if !solid {
                    shape.fill(LinearGradient(colors:[
                        Color.white.opacity(dark ? 0.055 : 0.36),
                        Color.white.opacity(dark ? 0.012 : 0.13)
                    ],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .allowsHitTesting(false)
                }
            }
            .frost(27,readable:true)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors:[
                        focused ? accent.opacity(high ? 0.75 : 0.40) : .primary.opacity(high ? 0.28 : 0.08),
                        Color.primary.opacity(high ? 0.23 : 0.055),
                        focused ? Color.indigo.opacity(high ? 0.60 : 0.18) : .primary.opacity(0.08)
                    ],startPoint:.topLeading,endPoint:.bottomTrailing),
                    lineWidth:high ? 1.4 : 0.85)
                    .animation(reduce ? nil : .easeInOut(duration:0.17),value:focused)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
            .padding(.horizontal,expanded ? 12 : 16)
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
    @Environment(\.colorSchemeContrast) private var contrast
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
                } else if kind == .add {
                    Circle().fill(.primary.opacity(contrast == .increased ? 0.15 : 0.065))
                }
            }
            .frame(width:44,height:44).contentShape(Rectangle())
    }
}
