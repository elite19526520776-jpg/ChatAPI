import SwiftUI
import UIKit

// Gesture updates stay in this modifier. The transcript, draft and history
// collection remain in place while the compositor changes the reveal.
struct HistoryReveal: ViewModifier {
    static let edgeWidth: CGFloat = 26
    let state: ChatState
    @Binding var presented: Bool
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var mounted = false
    @State private var fraction: CGFloat = 0
    @State private var width: CGFloat = 1
    @State private var pan = Pan.idle
    @State private var meter = RevealMeter()
    @GestureState private var touching = false

    private enum Pan {
        case idle, ignore, tracking(CGFloat)
        var active: Bool {
            if case .tracking = self { return true }
            return false
        }
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width = max(1,$0) }
            .accessibilityHidden(presented || pan.active)
            .overlay {
                if mounted {
                    ZStack {
                        Color.clear.contentShape(Rectangle())
                        HistoryLayers(progress:fraction,meter:meter,panel:SidePanel())
                            .allowsHitTesting(presented && !pan.active)
                    }
                    .accessibilityHidden(!presented || pan.active)
                    .accessibilityAction(.escape) { presented = false }
                    .transition(.identity)
                    .onAppear {
                        // A menu button mounts the layers at zero before animating.
                        if presented && !pan.active { settle(true) }
                    }
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(drag)
            .onChange(of:presented,initial:true) { _,show in
                if pan.active { resetPan() }
                if show && !mounted { mounted = true }
                else if mounted { settle(show) }
            }
            .onChange(of:touching) { _,active in
                // Scroll recognizers and system interruptions can cancel a pan
                // without delivering onEnded.
                if !active { cancelPan() }
            }
            .onChange(of:enabled) { _,allowed in if !allowed { cancelPan() } }
            .onDisappear { cancelPan() }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance:6,coordinateSpace:.global)
            .updating($touching) { _,active,_ in if !active { active = true } }
            .onChanged { value in
                guard enabled else { return }
                let dx = value.translation.width
                if case .idle = pan {
                    let start = mounted ? meter.displayed : 0
                    let interrupted = start > 0 && start < 1
                    let fromEdge = value.startLocation.x <= Self.edgeWidth && dx > 0
                    guard abs(dx) > abs(value.translation.height) * 1.25,
                          interrupted || (presented ? dx < 0 : fromEdge) else {
                        pan = .ignore
                        return
                    }
                    pan = .tracking(start)
                    state.trackingHistory = true
                    mounted = true
                }
                guard case let .tracking(origin) = pan else { return }
                var transaction = Transaction(animation:nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    fraction = bounded(origin + dx / width)
                }
            }
            .onEnded { value in
                guard enabled,case let .tracking(origin) = pan else { cancelPan(); return }
                resetPan()
                let x = value.translation.width
                let current = bounded(origin + x / width)
                let momentum = (value.predictedEndTranslation.width - x) * 0.45 / width
                let projection = current + min(0.40,max(-0.40,momentum))
                let open = projection >= (presented ? 0.58 : 0.42)
                if open == presented { settle(open) }
                else { presented = open }
            }
    }

    private func resetPan() {
        pan = .idle
        state.trackingHistory = false
    }

    private func cancelPan() {
        let moving = pan.active
        resetPan()
        if moving { settle(presented) }
    }

    private func settle(_ show: Bool) {
        let motion: Animation = reduce ? .easeOut(duration:0.13) : .smooth(duration:0.27)
        withAnimation(motion,completionCriteria:.removed) {
            fraction = show ? 1 : 0
        } completion: {
            // A new drag may have interrupted the previous closing animation.
            if !show && !presented && !pan.active && fraction == 0 {
                mounted = false
                meter.displayed = 0
            }
        }
    }
}

private func bounded(_ value: CGFloat) -> CGFloat { min(1,max(0,value)) }

// Non-publishing readback lets a second touch take over a settling animation
// from what is on screen, without a second SwiftUI layout for every frame.
private final class RevealMeter {
    var displayed: CGFloat = 0
}

private struct HistoryLayers: View, Animatable {
    var progress: CGFloat
    let meter: RevealMeter
    let panel: SidePanel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = bounded(progress)
        let edge = 1.42 * p - 0.42
        let stronger = contrast == .increased
        ZStack {
            HistoryBlur(amount:p,solid:solid,meter:meter)
                .ignoresSafeArea().allowsHitTesting(false)
            LinearGradient(colors:[
                Color.paper.opacity(solid ? 1 : (stronger ? 0.94 : 0.76)),
                Color.paper.opacity(solid ? 1 : (stronger ? 0.88 : 0.56)),
                Color.paper.opacity(solid ? 1 : (stronger ? 0.78 : 0.29))
            ],startPoint:.leading,endPoint:.trailing)
                .mask {
                    LinearGradient(colors:[.black,.clear],
                                   startPoint:UnitPoint(x:edge + 0.10,y:0.5),
                                   endPoint:UnitPoint(x:edge + 0.72,y:0.5))
                }
                .opacity(min(1,p * 3.2))
                .ignoresSafeArea().allowsHitTesting(false)
            panel
                .offset(x:reduce ? 0 : -56 * (1 - p))
                .mask {
                    LinearGradient(colors:[.black,.black.opacity(0.84),.clear],
                                   startPoint:UnitPoint(x:edge,y:0.5),
                                   endPoint:UnitPoint(x:edge + 0.42,y:0.5))
                }
                .opacity(min(1,p * 3.2))
        }
    }
}

// Scrub the system backdrop blur itself. This also covers the native glass
// controls and embedded WebKit previews without rasterizing the transcript.
private struct HistoryBlur: UIViewRepresentable {
    let amount: CGFloat
    let solid: Bool
    let meter: RevealMeter

    func makeUIView(context: Context) -> BlurView {
        let view = BlurView(effect:nil)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: BlurView,context: Context) {
        meter.displayed = amount
        view.intensity = solid ? nil : amount
    }

    static func dismantleUIView(_ view: BlurView,coordinator: ()) {
        view.intensity = nil
    }

    final class BlurView: UIVisualEffectView {
        private var animator: UIViewPropertyAnimator?
        var intensity: CGFloat? {
            didSet { if intensity != oldValue { refresh() } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            refresh()
        }

        private func refresh() {
            // The first SwiftUI update may precede attachment to the window.
            guard window != nil,let intensity else {
                if animator?.state == .active { animator?.stopAnimation(true) }
                animator = nil
                effect = nil
                return
            }
            if animator?.state != .active {
                effect = nil
                let scrub = UIViewPropertyAnimator(duration:1,curve:.linear) { [weak self] in
                    self?.effect = UIBlurEffect(style:.systemThinMaterial)
                }
                scrub.scrubsLinearly = true
                scrub.pausesOnCompletion = true
                scrub.pauseAnimation()
                animator = scrub
            }
            animator?.fractionComplete = intensity
        }
    }
}
