import SwiftUI

// Only the overlay observes the finger's position. Commit once per gesture.
struct EffortSelector: View {
    private let modelName: String
    private let options: [Effort]
    private let levels: [Effort]
    private let stops: [Effort]
    let effort: Effort
    let select: (Effort) -> Void
    let showModels: () -> Void
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState private var drag: CGFloat?

    private let blue = Color(red:0.02,green:0.61,blue:0.99)
    private let thumb: CGFloat = 39
    private let diameter: CGFloat = 46
    private let inset: CGFloat = 11

    init(model: Profile,effort: Effort,select: @escaping (Effort) -> Void,
         showModels: @escaping () -> Void,close: @escaping () -> Void) {
        modelName = model.selectorShortName
        options = model.efforts
        levels = options.filter(\.isFixed)
        // Messages has only two valid choices, default and automatic.
        stops = levels.isEmpty ? options : levels
        self.effort = effort
        self.select = select
        self.showModels = showModels
        self.close = close
    }

    private var intervals: CGFloat { CGFloat(max(1,stops.count - 1)) }
    private func at(_ fraction: CGFloat) -> Effort {
        stops[Int((fraction * intervals).rounded())]
    }
    private var shown: Effort { drag.map(at) ?? effort }
    private var position: CGFloat? {
        drag ?? stops.firstIndex(of:effort).map { CGFloat($0) / intervals }
    }
    private var snap: Animation? { reduce ? nil : .snappy(duration:0.20,extraBounce:0.02) }

    var body: some View {
        VStack(spacing:0) {
            header
            GeometryReader { proxy in
                track(width:proxy.size.width)
            }
            .frame(height:diameter + inset * 2)
            .frost((diameter + inset * 2) / 2,readable:true)
            .contentShape(Capsule())
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("思考强度")
            .accessibilityValue(shown.title)
            .accessibilityHint("上下轻扫调整，或轻点强度标题选择默认和 AI 决定")
            .accessibilityAdjustableAction { direction in
                let current = stops.firstIndex(of:effort) ?? (stops.count / 2)
                switch direction {
                case .increment: select(stops[min(stops.count - 1,current + 1)])
                case .decrement: select(stops[max(0,current - 1)])
                @unknown default: break
                }
            }
        }
        .frame(maxWidth:520)
        .padding(.horizontal,28).padding(.bottom,2)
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
        .sensoryFeedback(.selection,trigger:shown)
        .accessibilityElement(children:.contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape,close)
        .accessibilityAction(named:"返回输入",close)
    }

    private var header: some View {
        HStack(spacing:4) {
            RoundAction(name:levels.isEmpty ? "sparkles" : "bolt",
                        label:levels.isEmpty ? "AI 决定思考强度，可能额外计费" : "切到轻度",size:18) {
                select(levels.first ?? .automatic)
            }
            .foregroundStyle(.secondary)
            VStack(spacing:0) {
                Menu {
                    Section("AI 决定每轮会额外请求一次模型，可能计费") {
                        ForEach(options) { option in
                            Button { select(option) } label: {
                                if effort == option { Label(option.title,systemImage:"checkmark") }
                                else { Text(option.title) }
                            }
                        }
                    }
                } label: {
                    Text(shown.title).font(.title3.bold())
                        .foregroundStyle(contrast == .increased ? Color.accentColor : blue)
                        .lineLimit(1).minimumScaleFactor(0.75).contentTransition(.opacity)
                        .padding(.bottom,1)
                        .frame(maxWidth:.infinity,minHeight:44,alignment:.bottom)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .accessibilityLabel("思考强度，" + shown.title)
                .accessibilityHint("显示所有档位，包括默认和 AI 决定")
                Button(action:showModels) {
                    HStack(spacing:4) {
                        Text(modelName).lineLimit(1).truncationMode(.middle)
                        Image(systemName:"chevron.right").font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline).foregroundStyle(.primary.opacity(0.82))
                    .padding(.top,1)
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("选择模型，" + modelName)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            RoundAction(name:"arrow.counterclockwise",label:"恢复默认思考强度",size:18) {
                select(.standard)
            }
            .foregroundStyle(.secondary)
        }
    }

    private func progress(_ value: DragGesture.Value,start: CGFloat,span: CGFloat) -> CGFloat {
        var x = value.location.x - start
        // Preserve the grab offset on the thumb. A tap elsewhere jumps to that point.
        if let index = stops.firstIndex(of:effort) {
            let origin = span * CGFloat(index) / intervals
            if abs(value.startLocation.x - start - origin) <= diameter / 2 {
                x = origin + value.translation.width
            }
        }
        return min(1,max(0,x / span))
    }

    private func track(width: CGFloat) -> some View {
        let start = inset + diameter / 2
        let span = max(1,width - start * 2)
        let progress = position ?? 0.5
        let distance = span * progress
        let neutral = position == nil
        return ZStack(alignment:.leading) {
            Capsule().fill(blue)
                .frame(width:diameter + distance,height:diameter)
                .offset(x:inset).opacity(neutral ? 0 : 1)
            ForEach(stops.indices,id:\.self) { index in
                let fraction = CGFloat(index) / intervals
                Circle()
                    .fill(!neutral && fraction <= progress ? Color.white.opacity(0.22) : Color.primary.opacity(0.22))
                    .frame(width:11,height:11)
                    .offset(x:start + fraction * span - 5.5)
            }
            Circle().fill(.white)
                .overlay {
                    if neutral {
                        Image(systemName:effort == .automatic ? "sparkles" : "minus")
                            .font(.system(size:16,weight:.medium)).foregroundStyle(blue)
                    }
                }
                .frame(width:thumb,height:thumb)
                .shadow(color:.black.opacity(0.12),radius:3,y:1)
                .offset(x:start + distance - thumb / 2)
        }
        .frame(width:width,height:diameter + inset * 2,alignment:.leading)
        .animation(drag == nil ? snap : nil,value:position)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
            .updating($drag) { value,current,transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
                current = self.progress(value,start:start,span:span)
            }
            .onEnded { value in
                let final = self.progress(value,start:start,span:span)
                select(at(final))
            })
    }
}

// Selection stays local until Done. Dismissing the system sheet discards it.
struct ModelSelectionSheet: View {
    let models: [Profile]
    let apply: (Profile?) -> Void
    private let details: [UUID:String]
    @State private var pending: UUID?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.dynamicTypeSize) private var typeSize

    init(models: [Profile],selected: UUID?,apply: @escaping (Profile?) -> Void) {
        self.models = models
        self.apply = apply
        _pending = State(initialValue:models.first(where:{ $0.id == selected })?.id)
        let groups = Dictionary(grouping:models,by:\.selectorName)
        var captions = [UUID:String]()
        for (index,profile) in models.enumerated() {
            let title = profile.selectorName
            if title == "默认" || (groups[title]?.count ?? 0) > 1 {
                captions[profile.id] = "\(index + 1) · \(profile.model) · \(profile.host) · \(profile.style.rawValue)"
            }
        }
        details = captions
    }

    var body: some View {
        VStack(spacing:0) {
            Text("选择模型").font(.headline).accessibilityAddTraits(.isHeader)
                .frame(maxWidth:.infinity,minHeight:44).padding(.top,14).padding(.bottom,7)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:0) {
                        row(nil,title:"默认")
                            .accessibilityHint("使用第一个配置的模型，" + (models.first?.selectorName ?? ""))
                        ForEach(models) { model in
                            row(model,title:model.selectorName).id(model.id)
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
    }

    private func row(_ profile: Profile?,title: String) -> some View {
        let selected = pending == profile?.id
        return Button { pending = profile?.id } label: {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.body).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                    if let profile, let detail = details[profile.id] {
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
