import SwiftUI

// The index is intentionally unbounded. Crossing either end of the five
// choices can then animate by one slot instead of reversing across the rail.
struct EffortSelector: View {
    let model: Profile
    let effort: Effort
    let select: (Effort) -> Void
    let showModels: () -> Void
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.layoutDirection) private var direction
    @State private var position: CGFloat
    @State private var origin: CGFloat?
    @GestureState private var touching = false
    @ScaledMetric(relativeTo:.caption) private var caption: CGFloat = 12

    init(model: Profile,effort: Effort,select: @escaping (Effort) -> Void,
         showModels: @escaping () -> Void,close: @escaping () -> Void) {
        self.model = model
        self.effort = effort
        self.select = select
        self.showModels = showModels
        self.close = close
        _position = State(initialValue:CGFloat(Effort.dialIndex(effort)))
    }

    private var shown: Effort { origin == nil ? effort : Effort.dialValue(Int(position.rounded())) }
    private var motion: Animation? { reduce ? nil : .snappy(duration:0.29,extraBounce:0.04) }
    private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }
    private var guided: Bool { shown.isFixed && !model.efforts.contains(shown) }

    var body: some View {
        VStack(spacing:8) {
            header
            GeometryReader { proxy in
                let pitch = max(1,(proxy.size.width - 20) / CGFloat(Effort.dial.count))
                EffortRing(position:position,manual:shown.isFixed,pitch:pitch,sign:sign,
                           caption:min(16,caption))
                    .contentShape(Capsule())
                    .gesture(rotate(pitch:pitch))
            }
            .frame(height:76)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("思考强度，五档循环")
            .accessibilityValue(shown.title)
            .accessibilityHint("上下轻扫逐档调整，也可以通过上方菜单选择")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: commit(position.rounded() + 1)
                case .decrement: commit(position.rounded() - 1)
                @unknown default: break
                }
            }
        }
        .overlay(alignment:.top) {
            if guided {
                Text("此档位通过提示词引导模型").font(.caption).foregroundStyle(.secondary)
                    .offset(y:-18).allowsHitTesting(false)
            }
        }
        .frame(maxWidth:520)
        .padding(.horizontal,22).padding(.bottom,6)
        .background {
            ZStack {
                if !solid { Rectangle().fill(.thinMaterial) }
                Color.paper.opacity(solid ? 1 : 0.77)
            }
            .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.31),
                                        .init(color:.black,location:1)],startPoint:.top,endPoint:.bottom))
            .padding(.top,-74)
            .ignoresSafeArea(.container,edges:.bottom)
            .allowsHitTesting(false)
        }
        .onChange(of:touching) { _,down in
            // A cancelled gesture must leave the stored preference untouched.
            if !down, let start = origin {
                origin = nil
                withAnimation(motion) { position = start }
            }
        }
        .onChange(of:effort) { _,value in
            guard origin == nil else { return }
            let next = nearest(value)
            if next != position { withAnimation(motion) { position = next } }
        }
        .sensoryFeedback(.selection,trigger:shown)
        .accessibilityElement(children:.contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape,close)
        .accessibilityAction(named:"返回输入",close)
    }

    private var header: some View {
        HStack(spacing:12) {
            Button(action:showModels) {
                HStack(spacing:4) {
                    Text(model.selectorShortName).lineLimit(1).truncationMode(.middle)
                    Image(systemName:"chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                .frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("选择模型，" + model.selectorName)
            Capsule().fill(.quaternary).frame(width:1,height:14).accessibilityHidden(true)
            Menu {
                Section("AI 决定每轮会额外请求一次模型，可能计费") {
                    ForEach(Effort.allCases) { option in
                        Button { select(option) } label: {
                            if effort == option { Label(option.title,systemImage:"checkmark") }
                            else { Text(option.title) }
                        }
                    }
                }
            } label: {
                HStack(spacing:4) {
                    Text(shown.isFixed ? "手动" : shown.title)
                    Image(systemName:"chevron.down").font(.caption2.bold())
                }
                .font(.subheadline.weight(.medium)).lineLimit(1)
                .frame(minHeight:44).contentShape(Rectangle())
            }
            .menuIndicator(.hidden).layoutPriority(1)
            .accessibilityLabel("思考强度，" + shown.title)
            .accessibilityHint("选择固定档位、默认或 AI 决定")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func nearest(_ value: Effort) -> CGFloat {
        position + Effort.dialOffset(index:Effort.dialIndex(value),position:position)
    }

    private func commit(_ target: CGFloat) {
        let snapped = target.rounded()
        origin = nil
        withAnimation(motion) { position = snapped }
        select(Effort.dialValue(Int(snapped)))
    }

    private func rotate(pitch: CGFloat) -> some Gesture {
        DragGesture(minimumDistance:0,coordinateSpace:.local)
            .updating($touching) { _,active,_ in active = true }
            .onChanged { value in
                let dx = value.translation.width
                guard origin != nil || abs(dx) >= 4 else { return }
                var transaction = Transaction(animation:nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    let start = origin ?? position.rounded()
                    origin = start
                    position = start - sign * dx / pitch
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                if origin != nil || abs(dx) >= 4 {
                    commit((origin ?? position.rounded()) - sign * dx / pitch)
                } else if abs(value.translation.height) < 8 {
                    let slot = (value.location.x - 10) / pitch
                    let index = min(Effort.dial.count - 1,max(0,Int(slot)))
                    commit(position.rounded() + sign * CGFloat(index - Effort.dial.count / 2))
                }
            }
    }
}

// A single fixed lens stretches while adjacent icons cross the middle.
// Only the ring interpolates per frame, without recreating the chat.
private struct EffortRing: View, Animatable {
    var position: CGFloat
    let manual: Bool
    let pitch: CGFloat
    let sign: CGFloat
    let caption: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduce

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let dark = scheme == .dark
        let stretch: CGFloat = reduce ? 0 : sin(CGFloat.pi * (position - position.rounded()))
        let lensWidth = min(66,pitch * 0.96) + pitch * 0.62 * stretch * stretch
        let lens = RoundedRectangle(cornerRadius:20,style:.continuous)
        ZStack {
            Capsule()
                .fill(dark ? Color(white:0.095) : Color(white:0.955))
                .overlay {
                    if !solid {
                        Capsule().fill(LinearGradient(colors:[.white.opacity(0.08),.clear,.black.opacity(0.05)],
                                                      startPoint:.top,endPoint:.bottom))
                    }
                }
                .overlay(Capsule().strokeBorder(.primary.opacity(dark ? 0.13 : 0.09),lineWidth:1))
                .shadow(color:.black.opacity(solid ? 0 : 0.10),radius:7,y:3)
            lens.fill(LinearGradient(colors:[Color(red:0.90,green:0.87,blue:1),
                                             Color(red:0.73,green:0.69,blue:0.98)],
                                     startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(lens.strokeBorder(.white.opacity(0.45),lineWidth:0.9))
                .frame(width:lensWidth,height:62)
                .shadow(color:.indigo.opacity(solid ? 0 : 0.20),radius:6,y:2)
                .opacity(manual ? 1 : 0)
            ForEach(Effort.dial.indices,id:\.self) { index in
                mark(index:index)
            }
        }
        .clipShape(Capsule())
        .environment(\.layoutDirection,.leftToRight)
    }

    private func mark(index: Int) -> some View {
        let shift = Effort.dialOffset(index:index,position:position)
        let distance = abs(shift)
        let focus = manual ? max(0,1 - distance * 1.75) : 0
        let ink = manual && distance < 0.57 ? Color(red:0.13,green:0.10,blue:0.25) :
            Color.primary.opacity(contrast == .increased ? 1 : 0.80)
        let label: CGFloat = manual ? focus : 1
        return ZStack {
            HStack(alignment:.bottom,spacing:2.3) {
                ForEach(Effort.dial.indices,id:\.self) { bar in
                    Capsule().fill(ink.opacity(bar <= index ? 1 : 0.20))
                        .frame(width:3,height:CGFloat(6 + 3 * bar))
                }
            }
            .scaleEffect(0.88 + focus * 0.18)
            .offset(y:-9 * label)
            Text(Effort.dial[index].title)
                .font(.system(size:caption,weight:.semibold))
                .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
                .opacity(Double(label)).offset(y:14)
        }
        .frame(width:pitch,height:58)
        .offset(x:shift * pitch * sign)
        .opacity(Double(min(1,max(0,(2.48 - distance) / 0.48))))
    }
}

// Selection stays local until Done. Dismissing the system sheet discards it.
struct ModelSelectionSheet: View {
    @ObservedObject private var state: ChatState
    let apply: (Profile?) -> Void
    private var models: [Profile] { state.library.models }
    @State private var renaming: Profile?
    @State private var pending: UUID?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.dynamicTypeSize) private var typeSize

    init(state: ChatState,apply: @escaping (Profile?) -> Void) {
        self.state = state
        self.apply = apply
        let selected = state.library.selected
        _pending = State(initialValue:state.library.models.first(where:{ $0.id == selected })?.id)
    }

    private var duplicateDetails: [UUID:String] {
        let groups = Dictionary(grouping:models,by:\.selectorName)
        var captions = [UUID:String]()
        for (index,profile) in models.enumerated() {
            let title = profile.selectorName
            if title == "默认" || (groups[title]?.count ?? 0) > 1 {
                captions[profile.id] = "\(index + 1) · \(profile.model) · \(profile.style.rawValue)"
            }
        }
        return captions
    }

    var body: some View {
        let details = duplicateDetails
        return VStack(spacing:0) {
            Text("选择模型").font(.headline).accessibilityAddTraits(.isHeader)
                .frame(maxWidth:.infinity,minHeight:44).padding(.top,14).padding(.bottom,7)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:0) {
                        row(nil,title:"默认")
                            .accessibilityHint("使用第一个配置的模型，" + (models.first?.selectorName ?? ""))
                        ForEach(models) { model in
                            row(model,title:model.selectorName,detail:details[model.id])
                                .contextMenu {
                                    Button { renaming = model } label: {
                                        Label("自定义名称",systemImage:"pencil")
                                    }
                                }
                                .accessibilityHint("长按可以自定义名称")
                                .accessibilityAction(named:"自定义名称") { renaming = model }
                                .id(model.id)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear { if let pending { reader.scrollTo(pending) } }
            }
            Button {
                apply(models.first { $0.id == pending })
            } label: {
                Text("完成").font(.headline)
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .padding(.vertical,8).frame(maxWidth:.infinity,minHeight:46)
                    .background(scheme == .dark ? Color.white : Color.black,in:Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).padding(.top,12).padding(.bottom,8)
        }
        .padding(.horizontal,23)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.65),.large])
        .presentationContentInteraction(.scrolls)
        .presentationBackground(solid ? AnyShapeStyle(Color.paper) : AnyShapeStyle(.ultraThinMaterial))
        .presentationCornerRadius(38)
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.selection,trigger:pending)
        .sheet(item:$renaming) { profile in
            ModelNameSheet(profile:profile,state:state)
        }
    }

    private func row(_ profile: Profile?,title: String,detail: String? = nil) -> some View {
        let selected = pending == profile?.id
        return Button { pending = profile?.id } label: {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.body).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                    if let detail {
                        Text(detail)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.multilineTextAlignment(.leading)
                Spacer(minLength:0)
                Image(systemName:"checkmark").font(.body.weight(.semibold))
                    .fixedSize().opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .padding(.vertical,5)
            .frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
