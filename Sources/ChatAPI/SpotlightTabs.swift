import SwiftUI

struct SpotlightTabs: View {
    enum Tab: Int, CaseIterable {
        case home, agent, more
        var name: String {
            switch self {
            case .home: return "首页"
            case .agent: return "Agent"
            case .more: return "更多"
            }
        }
        var symbol: String {
            switch self {
            case .home: return "house"
            case .agent: return "square.stack.3d.up"
            case .more: return "circle.grid.2x2"
            }
        }
    }

    let active: Tab
    let homeLabel: String
    let action: (Tab) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo:.caption) private var labelSize: CGFloat = 11
    private var dark: Bool { scheme == .dark }
    private var accent: Color {
        dark ? Color(red:0.69,green:0.75,blue:1) : Color(red:0.23,green:0.32,blue:0.94)
    }

    var body: some View {
        HStack(spacing:0) {
            ForEach(Tab.allCases,id:\.rawValue) { tab in
                let selected = active == tab
                Button { action(tab) } label: {
                    VStack(spacing:3) {
                        Image(systemName:tab.symbol)
                            .font(.system(size:21,weight:selected ? .medium : .regular))
                            .frame(height:25)
                            .shadow(color:selected && dark && !solid ? accent.opacity(0.88) : .clear,radius:6)
                        Text(tab.name).font(.system(size:min(labelSize,17),weight:.semibold))
                            .lineLimit(1).minimumScaleFactor(0.8).opacity(selected ? 1 : 0)
                    }
                    .offset(y:selected ? 2 : (min(labelSize,17) + 6) / 2)
                    .foregroundStyle(selected ? (dark ? Color.white : Color.indigo) :
                        Color.primary.opacity(contrast == .increased ? 0.9 : 0.68))
                    .frame(maxWidth:.infinity,minHeight:70)
                    .contentShape(Rectangle())
                    .animation(reduce ? nil : .smooth(duration:0.19),value:selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab == .home ? homeLabel : (tab == .agent ? "Agent 工作模式" : tab.name))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth:360)
        .background {
            GeometryReader { proxy in
                let cell = proxy.size.width / CGFloat(Tab.allCases.count)
                let index = direction == .rightToLeft ? Tab.allCases.count - 1 - active.rawValue : active.rawValue
                let center = cell * (CGFloat(index) + 0.5)
                let lampWidth = min(cell * 0.54,53)
                ZStack(alignment:.topLeading) {
                    if !solid {
                        // A broad falloff under the emitter follows slightly behind the rim.
                        SpotlightCone()
                            .fill(LinearGradient(colors:[accent.opacity(dark ? 0.63 : 0.32),
                                    accent.opacity(dark ? 0.23 : 0.12),.clear],
                                    startPoint:.top,endPoint:.bottom))
                            .frame(width:lampWidth * 1.93,height:proxy.size.height)
                            .blur(radius:5)
                            .offset(x:center - lampWidth * 0.965)
                            .animation(reduce ? nil : .smooth(duration:0.32),value:active)
                        RadialGradient(colors:[accent.opacity(dark ? 0.45 : 0.24),.clear],
                                       center:.top,startRadius:0,endRadius:50)
                            .frame(width:110,height:65)
                            .offset(x:center - 55)
                            .animation(reduce ? nil : .smooth(duration:0.25),value:active)
                    }
                    Capsule()
                        .fill(dark ? Color(red:0.87,green:0.9,blue:1) : accent)
                        .frame(width:lampWidth,height:contrast == .increased ? 4 : 3)
                        .shadow(color:solid ? .clear : accent,radius:4,y:2)
                        .offset(x:center - lampWidth / 2,y:0.6)
                        .animation(reduce ? nil : .smooth(duration:0.22),value:active)
                }
                .frame(width:proxy.size.width,height:proxy.size.height,alignment:.topLeading)
                .clipShape(RoundedRectangle(cornerRadius:21,style:.continuous))
            }
            .environment(\.layoutDirection,.leftToRight)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .frost(21,readable:true)
        .sensoryFeedback(.selection,trigger:active)
    }
}

private struct SpotlightCone: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to:CGPoint(x:rect.width * 0.24,y:0))
        path.addLine(to:CGPoint(x:rect.width * 0.76,y:0))
        path.addLine(to:CGPoint(x:rect.maxX,y:rect.maxY))
        path.addLine(to:CGPoint(x:0,y:rect.maxY))
        path.closeSubpath()
        return path
    }
}
