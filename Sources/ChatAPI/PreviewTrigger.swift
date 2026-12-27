import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Resolve only on lift. All distances use window coordinates so the feed
// moving underneath the finger cannot turn a drag into a tap.
private final class PictureTapRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var origin = CGPoint.zero
    private var beganAt: TimeInterval = 0
    private weak var first: UITouch?
    private var scrolls: [(UIScrollView,CGPoint)] = []
    private let maximumDuration: TimeInterval = 0.28
    private let maximumDistance: CGFloat = 6

    override init(target: Any?,action: Selector?) {
        super.init(target:target,action:action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>,with event: UIEvent) {
        guard first == nil, touches.count == 1, let touch = touches.first,
              let window = view?.window else { state = .failed; return }
        first = touch
        beganAt = touch.timestamp
        origin = touch.location(in:window)
        var ancestor = view?.superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                scrolls.append((scroll,scroll.contentOffset))
            }
            ancestor = current.superview
        }
        if !isStill(touch) { state = .failed }
    }

    private func isStill(_ touch: UITouch) -> Bool {
        guard let window = view?.window, touch === first,
              touch.timestamp - beganAt < maximumDuration else { return false }
        let point = touch.location(in:window)
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        guard dx * dx + dy * dy < maximumDistance * maximumDistance else { return false }
        return !scrolls.contains { scroll,initial in
            scroll.isDragging || scroll.isDecelerating || scroll.isZooming ||
            abs(scroll.contentOffset.y - initial.y) > 1 || abs(scroll.contentOffset.x - initial.x) > 1
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>,with event: UIEvent) {
        guard let touch = touches.first, isStill(touch) else { state = .failed; return }
        if let samples = event.coalescedTouches(for:touch), let window = view?.window {
            for sample in samples {
                let point = sample.location(in:window)
                if hypot(point.x - origin.x,point.y - origin.y) >= maximumDistance {
                    state = .failed
                    return
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>,with event: UIEvent) {
        guard let touch = touches.first, let view,
              view.bounds.contains(touch.location(in:view)), isStill(touch)
        else { state = .failed; return }
        state = .recognized
    }

    override func touchesCancelled(_ touches: Set<UITouch>,with event: UIEvent) {
        state = .failed
    }

    override func reset() {
        super.reset()
        first = nil
        scrolls.removeAll(keepingCapacity:true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private struct PictureTouchArea: UIViewRepresentable {
    let open: () -> Void
    @Environment(\.isEnabled) private var enabled

    final class Coordinator: NSObject {
        var action: (() -> Void)?
        @objc func activate(_ recognizer: UIGestureRecognizer) {
            guard recognizer.state == .ended, recognizer.view?.window != nil else { return }
            action?()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame:.zero)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.isAccessibilityElement = false
        view.addGestureRecognizer(PictureTapRecognizer(target:context.coordinator,action:#selector(Coordinator.activate(_:))))
        return view
    }

    func updateUIView(_ view: UIView,context: Context) {
        context.coordinator.action = enabled ? open : nil
        view.isUserInteractionEnabled = enabled
    }
}

// Only image previews use the short tap. Other files keep their system button.
struct PreviewTrigger<Content: View>: View {
    let isPicture: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Content
    @Environment(\.isEnabled) private var enabled

    @ViewBuilder var body: some View {
        if isPicture {
            label()
                .overlay { PictureTouchArea(open:action).accessibilityHidden(true) }
                .accessibilityElement(children:.combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if enabled { action() } }
        } else {
            Button(action:action,label:label).buttonStyle(.plain)
        }
    }
}
