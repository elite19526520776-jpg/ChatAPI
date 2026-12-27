import SwiftUI

// The animation clock is confined to this view. The task status and its
// VoiceOver label update only when the provider sends a new status.
struct ImageGenerationView: View {
    var status: String
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.replyViewportHeight) private var viewport
    @State private var visible = false
    @State private var start = Date()
    @ScaledMetric(relativeTo:.body) private var cardHeight: CGFloat = 212
    private var dark: Bool { scheme == .dark }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:20,style:.continuous)
        let play = visible && !reduce && scene == .active
        VStack(spacing:16) {
            Spacer(minLength:12)
            ZStack {
                Circle().fill(.regularMaterial)
                Image(systemName:"photo.on.rectangle.angled")
                    .font(.system(size:28,weight:.medium))
                    .foregroundStyle(LinearGradient(colors:[.indigo,.blue],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .symbolEffect(.pulse,options:.repeating,isActive:play)
            }.frame(width:64,height:64)
            Text(status).font(.subheadline.weight(.medium)).monospacedDigit()
                .multilineTextAlignment(.center)
                .padding(.horizontal,15).padding(.vertical,8)
                .background(.regularMaterial,in:Capsule())
                .contentTransition(.numericText())
            Spacer(minLength:12)
        }
        .padding(.horizontal,14)
        .frame(maxWidth:.infinity,minHeight:min(285,cardHeight))
        .background {
            if solid {
                Color(uiColor:.secondarySystemBackground)
            } else {
                TimelineView(.animation(minimumInterval:1.0 / 24,paused:!play)) { tick in
                    let time = play ? max(0,tick.date.timeIntervalSince(start)) : 0
                    Canvas { ctx, size in
                        let w = size.width, h = size.height
                        let rect = CGRect(origin:.zero,size:size)
                        ctx.fill(Path(rect),with:.color(dark ? Color(red:0.08,green:0.09,blue:0.19) : Color(red:0.93,green:0.94,blue:1)))
                        let t = CGFloat(time) * 0.75
                        let clouds: [(Color,CGFloat,CGFloat)] = [
                            (.cyan,0.17 + 0.20 * sin(t),0.26 + 0.16 * cos(t)),
                            (.indigo,0.72 + 0.22 * cos(t * 0.8),0.46 + 0.35 * sin(t * 0.8)),
                            (.pink,0.48 + 0.26 * sin(t * 0.67),0.94 + 0.12 * cos(t))
                        ]
                        for (color,x,y) in clouds {
                            let stops = Gradient(colors:[color.opacity(dark ? 0.49 : 0.34),color.opacity(0)])
                            ctx.fill(Path(rect),with:.radialGradient(stops,center:CGPoint(x:w*x,y:h*y),startRadius:0,endRadius:max(w,h) * 0.57))
                        }
                        for i in 0..<18 {
                            let n = CGFloat(i)
                            let point = CGPoint(x:w * (n * 0.618 + 0.11).truncatingRemainder(dividingBy:1),
                                                y:h * (n * 0.387 + 0.08).truncatingRemainder(dividingBy:1) + 7 * sin(n+t))
                            let pulse = (1 + sin(t * 2.4 + n * 3.9)) * 0.5
                            let r = 0.7 + 1.45 * pulse
                            ctx.fill(Path(ellipseIn:CGRect(x:point.x-r,y:point.y-r,width:r*2,height:r*2)),
                                     with:.color(.white.opacity(Double(0.2 + 0.62 * pulse))))
                        }
                        if play {
                            let x = (w + h + 130) * CGFloat(time.truncatingRemainder(dividingBy:3.2) / 3.2) - h - 65
                            let light = Gradient(colors:[.clear,.white.opacity(dark ? 0.09 : 0.36),.clear])
                            ctx.fill(Path(rect),with:.linearGradient(light,startPoint:CGPoint(x:x,y:0),endPoint:CGPoint(x:x+92,y:32)))
                        }
                    }
                }
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.055),lineWidth:1) }
        .onGeometryChange(for:Bool.self) { proxy in
            let rect = proxy.frame(in:.named("feed"))
            return rect.maxY > 0 && (viewport <= 0 || rect.minY < viewport)
        } action: { visible = $0 }
        .allowsHitTesting(false)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(status)
    }
}
