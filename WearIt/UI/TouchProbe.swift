#if DEBUG
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Temporary, development builds only: scrolling from the background did nothing on Dor's phone,
/// and this shows whether the touch reaches the app and what takes it. It prints class names to
/// the Xcode console, in lines that start with "WEARIT-TOUCH", and never recognizes anything.
/// Remove it once Dor confirms that the background scrolls.
final class TouchProbe: UIGestureRecognizer {
    private var start: CGPoint?
    private var gestures: [UIGestureRecognizer] = []
    private var lastScrollEvent = Date.distantPast

    static func attach(to window: UIWindow) {
        guard window.gestureRecognizers?.contains(where: { $0 is TouchProbe }) != true else { return }
        let probe = TouchProbe(target: nil, action: nil)
        probe.cancelsTouchesInView = false
        probe.delaysTouchesEnded = false
        window.addGestureRecognizer(probe)
        print("WEARIT-TOUCH ready")
    }

    /// A trackpad or a mouse wheel scrolls without a touch.
    override func shouldReceive(_ event: UIEvent) -> Bool {
        if event.type == .scroll, Date().timeIntervalSince(lastScrollEvent) > 1 {
            lastScrollEvent = Date()
            print("WEARIT-TOUCH scroll event, no touch")
        }
        return super.shouldReceive(event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard start == nil, let touch = touches.first else { return }
        let point = touch.location(in: nil)
        start = point
        gestures = touch.gestureRecognizers ?? []
        let target = touch.view.map { Self.className($0) } ?? "-"
        print("WEARIT-TOUCH down at \(Int(point.x)),\(Int(point.y)) on \(target)")
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let touch = touches.first else { return }
        let point = touch.location(in: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 30 else { return }
        // Once for each drag. The start stays set until the finger lifts.
        guard !gestures.isEmpty else { return }
        var views: [String] = []
        var view = touch.view
        while let current = view {
            var text = Self.className(current)
            if let scroll = current as? UIScrollView {
                text += "[content \(Int(scroll.contentSize.width))x\(Int(scroll.contentSize.height)), enabled \(scroll.isScrollEnabled)]"
            }
            views.append(text)
            view = current.superview
        }
        print("WEARIT-TOUCH from \(Int(start.x)),\(Int(start.y)) to \(Int(point.x)),\(Int(point.y))")
        print("WEARIT-TOUCH views: " + views.joined(separator: " < "))
        for gesture in gestures where gesture !== self {
            let owner = gesture.view.map { Self.className($0) } ?? "-"
            print("WEARIT-TOUCH gesture \(Self.className(gesture)) on \(owner): state \(gesture.state.rawValue), enabled \(gesture.isEnabled)")
        }
        gestures = []
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    override func reset() {
        super.reset()
        start = nil
        gestures = []
    }

    private static func className(_ object: AnyObject) -> String {
        String(String(describing: type(of: object)).prefix(60))
    }
}
#endif
