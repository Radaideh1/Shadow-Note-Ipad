import UIKit
import UIKit.UIGestureRecognizerSubclass
import ShadowCore

/// Keeps the hand that holds the pen from moving the page, for all open pages together (with two side by side the
/// hand often lies on the other one). The rules are in `PalmGuard`.
///
/// The app writes with its own pen, so PencilKit's own care for the hand does not run then: without this a palm is
/// just another finger that scrolls.
final class Palm {
    static let shared = Palm()

    private(set) var guardian = PalmGuard()
    var hold: PenHold {
        get { guardian.hold }
        set { guardian.hold = newValue; UserDefaults.standard.set(newValue.rawValue, forKey: "pen.hold") }
    }

    /// The pages, and the scroll or zoom going on in each: where it began and how the page lay then.
    private final class Page {
        weak var view: UIScrollView?
        var began: (time: TimeInterval, places: [CGPoint], offset: CGPoint, zoom: CGFloat)?
        init(_ v: UIScrollView) { view = v }
    }
    private var pages: [Page] = []
    private var wake: DispatchWorkItem?

    private init() {
        if let s = UserDefaults.standard.string(forKey: "pen.hold"), let h = PenHold(rawValue: s) { guardian.hold = h }
    }

    func add(_ v: UIScrollView) {
        pages.removeAll { $0.view == nil }
        pages.append(Page(v))
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func isPalm(_ t: UITouch) -> Bool {
        guard t.type == .direct else { return false }
        let p = t.location(in: nil)
        return guardian.isPalm(x: p.x, y: p.y, radius: t.majorRadius, at: now)
    }

    /// A page asks before it scrolls or zooms. `radius`: the widest finger touching it now.
    func mayMove(_ v: UIScrollView, by g: UIGestureRecognizer, radius: CGFloat) -> Bool {
        let places = (0..<g.numberOfTouches).map { g.location(ofTouch: $0, in: nil) }
        if places.contains(where: { guardian.isPalm(x: $0.x, y: $0.y, radius: radius, at: now) }) { return false }
        if let page = pages.first(where: { $0.view === v }) {
            let moving = v.isDragging || v.isZooming
            if !moving || page.began == nil { page.began = (now, places, v.contentOffset, v.zoomScale) }
        }
        return true
    }

    // MARK: the pen

    func penDown(at p: CGPoint) {
        guardian.penDown(x: p.x, y: p.y)
        wake?.cancel(); wake = nil
        for page in pages { page.view.map { still($0, page: page, tip: p) } }
    }

    func penMoved(to p: CGPoint) { guardian.penMoved(x: p.x, y: p.y) }

    func penUp() {
        guardian.penUp(at: now)
        // the pages may move again once the hand had time to go on to the next word
        wake?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.free() }
        wake = w
        DispatchQueue.main.asyncAfter(deadline: .now() + PalmGuard.quiet, execute: w)
    }

    private func free() {
        for page in pages {
            guard let v = page.view else { continue }
            v.panGestureRecognizer.isEnabled = true
            v.pinchGestureRecognizer?.isEnabled = true
        }
    }

    /// Stop the page. The hand often comes down just before the pen and has moved the page a little by then: that
    /// is taken back. A scroll by a finger elsewhere only stops.
    private func still(_ v: UIScrollView, page: Page, tip: CGPoint) {
        let held = v.isDragging || v.isZooming, moving = held || v.isDecelerating
        if v.panGestureRecognizer.isEnabled { v.panGestureRecognizer.isEnabled = false }
        if v.pinchGestureRecognizer?.isEnabled == true { v.pinchGestureRecognizer?.isEnabled = false }
        let began = page.began
        page.began = nil
        guard moving else { return }
        Perf.count("palm: page stopped")
        if held, let b = began, now - b.time < 1.5,
           b.places.contains(where: { guardian.underHand(x: $0.x, y: $0.y, tip: (tip.x, tip.y)) }) {
            if v.zoomScale != b.zoom { v.setZoomScale(b.zoom, animated: false) }
            v.setContentOffset(b.offset, animated: false)
        } else {
            v.setContentOffset(v.contentOffset, animated: false)
        }
    }
}

/// Sees every touch on the page and takes none: tells `Palm` about the pen, and knows how wide the fingers are.
final class PalmWatch: UIGestureRecognizer {
    /// the pen writes, erases or chooses here (in Type and reading mode it scrolls like a finger)
    var penWrites: () -> Bool = { true }
    private let fingers = NSHashTable<UITouch>.weakObjects()
    private weak var pen: UITouch?

    convenience init() {
        self.init(target: nil, action: nil)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        cancelsTouchesInView = false
    }

    /// the widest finger on the page now
    var radius: CGFloat { fingers.allObjects.filter { $0.phase != .ended && $0.phase != .cancelled }.map(\.majorRadius).max() ?? 0 }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches {
            if t.type == .pencil {
                guard pen == nil, penWrites() else { continue }
                pen = t
                Palm.shared.penDown(at: t.location(in: nil))
            } else { fingers.add(t) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let p = pen, touches.contains(p) { Palm.shared.penMoved(to: p.location(in: nil)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { gone(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { gone(touches) }

    private func gone(_ touches: Set<UITouch>) {
        for t in touches { fingers.remove(t) }
        if let p = pen, touches.contains(p) { lift() }
        if pen == nil, fingers.allObjects.isEmpty, state == .possible { state = .failed }
    }

    private func lift() { pen = nil; Palm.shared.penUp() }

    override func reset() {
        fingers.removeAllObjects()
        if pen != nil { lift() }
    }

    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}
