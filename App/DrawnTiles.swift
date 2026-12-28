import UIKit

/// Tiles drawn in the background (rule lines, highlights).
///
/// They used to be views. A view is not kept while its tiles are being drawn on the drawing threads: when one was
/// taken away at that moment (every new highlight does that, and every change of page) the drawing went on with a
/// view that was gone, and now and then the app closed. This layer has no view behind it: it draws from its own
/// values, and one that is taken away is kept until its last tile is done.
final class DrawnTiles: CATiledLayer {
    typealias Paint = (CGContext, CGRect) -> Void

    private let lock = NSLock()
    private var paint: Paint?
    private var drawing = 0
    private var onDrawn: (() -> Void)?

    /// tiles appear at once (the default cross-fade looks like flicker when zooming)
    override class func fadeDuration() -> CFTimeInterval { 0 }

    /// `paint` runs on any thread; `onDrawn` on the main one, after each tile.
    init(frame: CGRect, onDrawn: (() -> Void)? = nil, paint: @escaping Paint) {
        super.init()
        self.paint = paint
        self.onDrawn = onDrawn
        self.frame = frame
        isOpaque = false
        tileSize = CGSize(width: 512, height: 512)
        // detail levels from 4× (zoomed in) down to 1/32 (whole board on screen)
        levelsOfDetail = 8
        levelsOfDetailBias = 2
        contentsScale = UIScreen.main.scale
        setNeedsDisplay()
    }

    /// (Core Animation makes such copies for its animations)
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func action(forKey event: String) -> CAAction? { nil }

    override func draw(in ctx: CGContext) {
        lock.lock()
        let paint = self.paint, done = onDrawn
        if paint != nil { drawing += 1 }
        lock.unlock()
        guard let paint else { return }
        autoreleasepool {
            UIGraphicsPushContext(ctx)
            paint(ctx, ctx.boundingBoxOfClipPath)
            UIGraphicsPopContext()
        }
        lock.lock(); drawing -= 1; lock.unlock()
        if let done { DispatchQueue.main.async(execute: done) }
    }

    private var busy: Bool { lock.lock(); defer { lock.unlock() }; return drawing > 0 }

    /// taken away, waiting for their last tile (main thread)
    private static var leaving: [DrawnTiles] = []

    /// Take it off the screen for good (from any thread).
    func retire() {
        lock.lock(); paint = nil; onDrawn = nil; lock.unlock()
        if Thread.isMainThread { leave() } else { DispatchQueue.main.async { self.leave() } }
    }

    private func leave() {
        removeFromSuperlayer()
        Self.leaving.append(self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Self.sweep() }
    }

    private static func sweep() {
        leaving.removeAll { l in
            if l.busy { return false }
            l.contents = nil
            return true
        }
        if !leaving.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sweep() } }
    }
}
