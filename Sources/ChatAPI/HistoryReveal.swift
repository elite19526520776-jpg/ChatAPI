import SwiftUI

// Only this layer follows the finger. The message feed keeps its identity.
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
    @State private var settling = false

    private enum Pan {
        case idle, tracking(origin: CGFloat, direction: CGFloat)
        var active: Bool {
            if case .tracking = self { return true }
            return false
        }
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width = max(1,$0) }
            .accessibilityHidden(mounted || presented)
            .overlay {
                if mounted {
                    ZStack {
                        Color.clear.contentShape(Rectangle())
                        HistoryLayers(progress:fraction,meter:meter,panel:SidePanel())
                            .allowsHitTesting(presented && !pan.active && !settling)
                    }
                    .accessibilityHidden(!presented || pan.active || settling)
                    .accessibilityAction(.escape) { presented = false }
                    .transition(.identity)
                    .onAppear {
                        if presented && !pan.active && !settling { settle(true) }
                    }
                }
            }
            .background {
                HistoryPanSurface(allowed:enabled, open:presented || mounted,
                                  edge:Self.edgeWidth, update:handlePan)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onChange(of:presented,initial:true) { _,show in
                pan = .idle
                if show && !mounted { mounted = true }
                else if mounted { settle(show) }
            }
            .onChange(of:enabled) { _,allowed in
                if !allowed && mounted { finish(presented) }
            }
            .onDisappear { finish(presented) }
    }

    private func handlePan(_ phase: UIGestureRecognizer.State,_ dx: CGFloat,_ velocity: CGFloat) {
        guard enabled else { return }
        switch phase {
        case .began, .changed:
            if case .idle = pan {
                let start = mounted ? (settling ? meter.displayed : fraction) : 0
                let sign: CGFloat = presented && dx > 0 ? -1 : 1
                meter.revision &+= 1
                settling = false
                pan = .tracking(origin:start,direction:sign)
                state.trackingHistory = true
                mounted = true
            }
            guard case let .tracking(origin,sign) = pan else { return }
            var transaction = Transaction(animation:nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                fraction = bounded(origin + sign * dx / width)
                meter.displayed = fraction
            }
        case .ended:
            guard case let .tracking(origin,sign) = pan else { return }
            pan = .idle
            let current = bounded(origin + sign * dx / width)
            let momentum = sign * velocity * 0.14 / width
            let projection = current + min(0.40,max(-0.40,momentum))
            let open = projection >= (presented ? 0.58 : 0.42)
            if open == presented { settle(open) }
            else { presented = open }
        default:
            cancelPan()
        }
    }

    private func cancelPan() {
        let moving = pan.active
        pan = .idle
        if moving { settle(presented) }
    }

    private func finish(_ show: Bool) {
        meter.revision &+= 1
        var transaction = Transaction(animation:nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            pan = .idle
            settling = false
            fraction = show ? 1 : 0
            meter.displayed = fraction
            mounted = show
            state.trackingHistory = false
        }
    }

    private func settle(_ show: Bool) {
        let target: CGFloat = show ? 1 : 0
        let remaining = abs(target - (settling ? meter.displayed : fraction))
        guard enabled, remaining > 0.001 else { finish(show); return }
        meter.revision &+= 1
        let revision = meter.revision
        state.trackingHistory = true
        settling = true
        let duration = reduce ? 0.10 : (show ? 0.23 : 0.16) * max(0.4,Double(remaining))
        withAnimation(.easeOut(duration:duration),completionCriteria:.logicallyComplete) {
            fraction = target
        } completion: {
            guard revision == meter.revision, presented == show, !pan.active else { return }
            finish(show)
        }
    }
}

private func bounded(_ value: CGFloat) -> CGFloat { min(1,max(0,value)) }

// Presentation readback for a new swipe that interrupts a settle.
private final class RevealMeter {
    var displayed: CGFloat = 0
    var revision: UInt = 0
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
        set {
            progress = newValue
            meter.displayed = bounded(newValue)
        }
    }

    var body: some View {
        let p = bounded(progress)
        let edge = 1.42 * p - 0.42
        let stronger = contrast == .increased
        let reveal = LinearGradient(colors:[.black,.black.opacity(0.84),.clear],
                                    startPoint:UnitPoint(x:edge,y:0.5),
                                    endPoint:UnitPoint(x:edge + 0.42,y:0.5))
        ZStack {
            // One continuous mask drives the material, tint and list. There
            // is no separate blur animation to finish after the last row.
            ZStack {
                if !solid { Rectangle().fill(.thinMaterial) }
                LinearGradient(colors:[
                    Color.paper.opacity(solid ? 1 : (stronger ? 0.94 : 0.76)),
                    Color.paper.opacity(solid ? 1 : (stronger ? 0.88 : 0.56)),
                    Color.paper.opacity(solid ? 1 : (stronger ? 0.78 : 0.29))
                ],startPoint:.leading,endPoint:.trailing)
            }
            .mask(reveal.opacity(solid ? 1 : min(1,p * 1.45)))
            .ignoresSafeArea().allowsHitTesting(false)
            panel
                .offset(x:reduce ? 0 : -56 * (1 - p))
                .mask(reveal)
                .opacity(min(1,p * 3.2))
        }
        .transaction { $0.animation = nil }
    }
}

import SwiftUI
import UIKit

// A transparent probe locates this scene without overlaying the feed.
// Reject non-edge touches before the pan even starts tracking them.
struct HistoryPanSurface: UIViewRepresentable {
    let allowed: Bool
    let open: Bool
    let edge: CGFloat
    let update: (UIGestureRecognizer.State,CGFloat,CGFloat) -> Void

    func makeUIView(context: Context) -> Probe { Probe(frame:.zero) }
    func updateUIView(_ view: Probe,context: Context) {
        view.configuration = self
        view.pan.isEnabled = allowed
    }
    static func dismantleUIView(_ view: Probe,coordinator: ()) {
        view.configuration = nil
        view.detach()
    }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var configuration: HistoryPanSurface?
        lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target:self,action:#selector(didPan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            return pan
        }()

        func detach() { pan.view?.removeGestureRecognizer(pan) }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard pan.view !== window else { return }
            detach()
            if let window { window.addGestureRecognizer(pan) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldReceive touch: UITouch) -> Bool {
            guard let cfg = configuration, cfg.allowed, let window,
                  window.rootViewController?.presentedViewController == nil,
                  touch.view?.window === window else { return false }
            let point = touch.location(in:self)
            return bounds.contains(point) && (cfg.open || point.x <= cfg.edge)
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let cfg = configuration, cfg.allowed else { return false }
            let translation = pan.translation(in:self)
            let direction = translation == .zero ? pan.velocity(in:self) : translation
            return abs(direction.x) > abs(direction.y) * 1.25 && (cfg.open || direction.x > 0)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

        @objc private func didPan(_ sender: UIPanGestureRecognizer) {
            configuration?.update(sender.state,sender.translation(in:self).x,sender.velocity(in:self).x)
        }
    }
}
