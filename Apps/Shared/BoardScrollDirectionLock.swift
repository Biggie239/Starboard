import SwiftUI
#if os(iOS)
import UIKit.UIGestureRecognizerSubclass
#endif

extension View {
    /// On iPhone and iPad one drag moves a scroll view in one direction. Put this on the content
    /// of the board's sideways scroll view: it also carries pull-to-refresh, so without the lock
    /// a sideways drag that drifts down pulls the page down as well. The Mac scrolls by trackpad
    /// and wheel and keeps its own behavior.
    @ViewBuilder
    func scrollsOneDirectionPerDrag() -> some View {
        #if os(iOS)
        background(ScrollDirectionLock())
        #else
        self
        #endif
    }

    /// Lets the navigation bar follow the vertical scroll view around this content, so the
    /// search field under the title folds away while it scrolls down and returns at the top.
    /// The system only finds the first scroll view by itself; on a project the tab row and the
    /// board's sideways scroll view come first. The scroll view touched last is followed.
    @ViewBuilder
    func navigationBarFollowsScrolling() -> some View {
        #if os(iOS)
        background(NavigationBarScrollFollower())
        #else
        self
        #endif
    }
}

#if os(iOS)
/// Remembers where the finger of the running touch went down and recognizes nothing itself: the
/// scroll view's own gesture only knows the finger's way from the moment it starts to scroll.
/// The place is only known while that touch lasts, so a later trackpad scroll has none.
private final class TouchStartRecorder: UIGestureRecognizer {
    /// Called when a new touch goes down.
    var onTouchDown: (() -> Void)?
    /// The touch `start` belongs to; once it has ended the place is no longer known.
    private weak var touch: UITouch?
    private var start: CGPoint?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    convenience init() {
        self.init(target: nil, action: nil)
    }

    /// In the coordinates of `view`, which has to be the view this recognizer is attached to.
    func location(in view: UIView) -> CGPoint? {
        guard let touch, touch.phase != .ended, touch.phase != .cancelled,
              let start, let window = view.window
        else { return nil }
        return view.convert(start, from: window)
    }

    func forget() {
        touch = nil
        start = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let window = view?.window {
            self.touch = touch
            start = touch.location(in: window)
            onTouchDown?()
        }
        // Nothing to recognize. Failing at once keeps this out of the way of every other
        // gesture; staying possible swallowed drags that start on a column's menu button.
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

/// Sits in a scroll view's content and switches on the system's directional lock for the scroll
/// view around it. SwiftUI has no modifier for it.
private struct ScrollDirectionLock: UIViewRepresentable {
    func makeUIView(context: Context) -> ScrollDirectionLockView {
        ScrollDirectionLockView()
    }

    func updateUIView(_ uiView: ScrollDirectionLockView, context: Context) {
        uiView.lockEnclosingScrollView()
    }

    static func dismantleUIView(_ uiView: ScrollDirectionLockView, coordinator: ()) {
        uiView.detach()
    }
}

final class ScrollDirectionLockView: UIView {
    /// Movement below this does not say yet where the drag is going.
    private static let decisionDistance: CGFloat = 8

    private weak var lockedScrollView: UIScrollView?
    private let touchStart = TouchStartRecorder()
    private var offsetObservation: NSKeyValueObservation?
    private var dragStartX: CGFloat = 0
    private var touchDownX: CGFloat?
    /// The sideways position a drag that goes down keeps, from the drag's start until the
    /// scroll view rests again or the next touch goes down.
    private var heldX: CGFloat?
    /// The running drag has shown its direction; a sideways one never turns into one that
    /// goes down, however far the finger drifts afterwards.
    private var isDecided = false
    private var isHoldingOffset = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        touchStart.onTouchDown = { [weak self] in
            guard let self else { return }
            heldX = nil
            isDecided = false
            // Before the scroll view has moved at all; its own gesture starts a little later.
            touchDownX = lockedScrollView?.contentOffset.x
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        lockEnclosingScrollView()
    }

    /// Without a scroll view around it there is nothing to lock, and scrolling stays as it is.
    func lockEnclosingScrollView() {
        guard window != nil else {
            detach()
            return
        }
        var node = superview
        while let current = node {
            if let scrollView = current as? UIScrollView {
                attach(to: scrollView)
                return
            }
            node = current.superview
        }
        detach()
    }

    /// The system's lock gives up when a drag starts diagonally, and where the scroll view
    /// cannot move down, as on a column title, it only starts once the finger turns sideways
    /// and takes that for a sideways drag. So a drag whose first clear direction is down, seen
    /// from where the finger went down, keeps the board where it is sideways.
    private func attach(to scrollView: UIScrollView) {
        guard lockedScrollView !== scrollView else { return }
        detach()
        // One owner per scroll view: two would write different positions back. The board has
        // one; a second helper would stay idle and does not take over when the first leaves.
        let hasOwner = scrollView.gestureRecognizers?.contains { $0 is TouchStartRecorder } ?? false
        guard hasOwner == false else { return }
        scrollView.isDirectionalLockEnabled = true
        lockedScrollView = scrollView
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        scrollView.addGestureRecognizer(touchStart)
        offsetObservation = scrollView.observe(\.contentOffset) { [weak self] scrollView, _ in
            MainActor.assumeIsolated {
                self?.holdSidewaysPosition(of: scrollView)
            }
        }
    }

    func detach() {
        offsetObservation = nil
        lockedScrollView?.panGestureRecognizer.removeTarget(self, action: #selector(handlePan(_:)))
        lockedScrollView?.removeGestureRecognizer(touchStart)
        lockedScrollView = nil
        touchStart.forget()
        heldX = nil
        isDecided = false
        touchDownX = nil
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let scrollView = lockedScrollView else { return }
        switch pan.state {
        case .began:
            heldX = nil
            isDecided = false
            dragStartX = scrollView.contentOffset.x
            // The finger's way before the scroll view started. Without a running touch, as
            // for a trackpad, there is none and the translation below decides.
            if let start = touchStart.location(in: scrollView) {
                dragStartX = touchDownX ?? dragStartX
                let now = pan.location(in: scrollView)
                decide(moved: CGPoint(x: now.x - start.x, y: now.y - start.y), in: scrollView)
            }
        case .changed where isDecided == false:
            decide(moved: pan.translation(in: scrollView), in: scrollView)
        case .ended, .cancelled, .failed:
            // Held on through the run-out; without one the drag is over now.
            DispatchQueue.main.async { [weak self, weak scrollView] in
                guard let self, let scrollView, scrollView.isDecelerating == false, pan.state == .possible else { return }
                self.heldX = nil
            }
        default:
            break
        }
    }

    private func decide(moved: CGPoint, in scrollView: UIScrollView) {
        guard isDecided == false, max(abs(moved.x), abs(moved.y)) >= Self.decisionDistance else { return }
        isDecided = true
        guard abs(moved.y) > abs(moved.x) else { return }
        heldX = dragStartX
        holdSidewaysPosition(of: scrollView)
    }

    private func holdSidewaysPosition(of scrollView: UIScrollView) {
        guard let heldX, isHoldingOffset == false else { return }
        let pan = scrollView.panGestureRecognizer
        let isDragging = pan.state == .began || pan.state == .changed
        // At rest again: scrolling by code, as for a new column, is free.
        guard isDragging || scrollView.isDecelerating else {
            self.heldX = nil
            return
        }
        // Within what the content allows now; it may have become narrower meanwhile.
        let insets = scrollView.adjustedContentInset
        let lowest = -insets.left
        let highest = max(lowest, scrollView.contentSize.width - scrollView.bounds.width + insets.right)
        let x = min(max(heldX, lowest), highest)
        guard scrollView.contentOffset.x != x else { return }
        isHoldingOffset = true
        scrollView.contentOffset.x = x
        isHoldingOffset = false
    }
}

/// Sits in a scroll view's content and hands that scroll view to the screen's navigation bar
/// when it appears first and whenever a drag starts on it. SwiftUI has no modifier for it.
private struct NavigationBarScrollFollower: UIViewRepresentable {
    func makeUIView(context: Context) -> NavigationBarScrollFollowerView {
        NavigationBarScrollFollowerView()
    }

    func updateUIView(_ uiView: NavigationBarScrollFollowerView, context: Context) {
        uiView.attach()
    }

    static func dismantleUIView(_ uiView: NavigationBarScrollFollowerView, coordinator: ()) {
        uiView.detach()
    }
}

final class NavigationBarScrollFollowerView: UIView {
    private weak var scrollView: UIScrollView?
    /// The screen whose bar this follower's scroll view was handed to, kept to hand it back.
    private weak var controller: UIViewController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // Already when the content is built, before it is on screen: the bar decides whether the
    // search field shows when it first lays out, and it needs the scroll view by then.
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        attach()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }

    /// Without a scroll view or a navigation bar around it, nothing changes.
    func attach() {
        guard superview != nil, let found = enclosingScrollView() else {
            detach()
            return
        }
        if found !== scrollView {
            detach()
            scrollView = found
            found.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
        }
        // The first scroll view of the screen is followed until another one is dragged, or
        // until it leaves the screen, as when the tab row shows another surface.
        guard let controller = navigationChild() else { return }
        self.controller = controller
        let followed = controller.contentScrollView(for: .top)
        if followed == nil || (followed?.window == nil && window != nil) {
            controller.setContentScrollView(found, for: .top)
        }
    }

    func detach() {
        guard let scrollView else { return }
        scrollView.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
        self.scrollView = nil
        // Hand the scroll view back once it has left the screen, as when the tab row shows a
        // surface without a list, so the bar does not follow content that is gone. A row that
        // a list reuses leaves its scroll view on screen, which stays followed, and a scroll
        // view another follower handed over since stays as it is.
        DispatchQueue.main.async { [weak scrollView, weak controller] in
            guard let controller, let scrollView, controller.contentScrollView(for: .top) === scrollView,
                  scrollView.window == nil
            else { return }
            controller.setContentScrollView(nil, for: .top)
        }
    }

    @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .began, let scrollView, let controller = navigationChild() else { return }
        if controller.contentScrollView(for: .top) !== scrollView {
            controller.setContentScrollView(scrollView, for: .top)
        }
    }

    private func enclosingScrollView() -> UIScrollView? {
        var node = superview
        while let current = node {
            if let scrollView = current as? UIScrollView {
                return scrollView
            }
            node = current.superview
        }
        return nil
    }

    /// The screen the navigation controller shows, whose bar the scroll view should move.
    private func navigationChild() -> UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController, controller.parent is UINavigationController {
                return controller
            }
            responder = current.next
        }
        return nil
    }
}
#endif
