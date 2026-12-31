import UIKit
import ShadowCore

/// One stroke on the page, with what drawing it needs. Never changed once made: a stroke that is moved, recoloured or
/// cut gets a new one, so two of them can be told apart without looking at their points.
final class InkMark: @unchecked Sendable {
    let stroke: Stroke
    /// where it draws, its thickness included (page units)
    let box: CGRect
    /// nil: the paper's own ink colour
    let color: CGColor?
    let highlighter: Bool

    init(_ s: Stroke) {
        stroke = s
        highlighter = s.tool == .hl
        box = InkCurve.box(s)
        color = s.color == "auto" ? nil : InkConvert.color(hex: s.color)?.cgColor
    }

    /// A page's strokes. Those that are the same in `old` stay the very same marks, so they are not drawn again.
    static func list(_ strokes: [Stroke], like old: [InkMark] = []) -> [InkMark] {
        guard !old.isEmpty else { return strokes.map(InkMark.init) }
        var known: [String: InkMark] = [:]
        for m in old { known[m.stroke.id] = m }
        return strokes.map { s in
            if let m = known[s.id], m.stroke == s { return m }
            return InkMark(s)
        }
    }
}

/// A layer that never moves or fades by itself.
final class QuietLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { nil }
}

/// Draws strokes into pictures. Works on values only, on any thread.
enum InkPainter {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// how see-through highlighters are
    static let highlighterAlpha: CGFloat = 0.34

    /// `scale`: pixels for one page unit. `base`: what was there already (the same size), the strokes go on top.
    /// Nil when there is nothing to show.
    static func picture(of area: CGRect, width: Int, height: Int, scale: CGFloat, over base: CGImage? = nil,
                        paint: (CGContext) -> Void) -> CGImage? {
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        if let base {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.setBlendMode(.copy)
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
            ctx.restoreGState()
        }
        // y goes down, in page units
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        paint(ctx)
        return ctx.makeImage()
    }

    static func draw(_ marks: [InkMark], auto: CGColor, in ctx: CGContext) {
        for m in marks { InkCurve.draw(m.stroke, color: m.color ?? auto, in: ctx) }
    }

    /// Highlighters (solid in one see-through layer, so where they cross they do not get darker) under the pens.
    static func drawAll(_ marks: [InkMark], auto: CGColor, in ctx: CGContext) {
        let under = marks.filter(\.highlighter)
        if !under.isEmpty {
            ctx.saveGState()
            ctx.setAlpha(highlighterAlpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setAlpha(1)
            draw(under, auto: auto, in: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        draw(marks.filter { !$0.highlighter }, auto: auto, in: ctx)
    }
}

/// The ink on screen, drawn by the app itself.
///
/// It is a floor of small pictures ("tiles") over the part of the page you see. A stroke you finish is painted on top
/// of the one or two tiles it touches and nothing else is drawn again; erasing or undoing draws only the tiles that
/// change. (The system's drawing canvas, used before, drew the whole page again after every pause: that is what kept
/// the processor busy and the iPad warm.)
///
/// While you zoom, the tiles are stretched; when you stop, sharp ones are drawn in the background and take their
/// place at once, without a blink.
final class InkTilesView: UIView {
    /// pixels along a tile's side
    private static let side = 512
    private static let queue = DispatchQueue(label: "shadow-note.ink-tiles", qos: .userInitiated, attributes: .concurrent)
    /// so many at the same time
    private static let hands = 3

    private struct Place: Hashable { var x: Int, y: Int }

    private final class Tile {
        let area: CGRect
        /// its floor's layer
        let root: CALayer
        var layer: CALayer?
        var picture: CGImage?
        /// strokes that came on top since it was drawn
        var added: [InkMark] = []
        /// it has to be drawn from nothing
        var again: Bool
        var busy = false
        /// scrolled far away, or of a floor that was replaced
        var gone = false
        init(_ area: CGRect, on root: CALayer, again: Bool) { self.area = area; self.root = root; self.again = again }
        var ready: Bool { !again && !busy && added.isEmpty }
    }

    /// All tiles for one zoom.
    private final class Floor {
        /// pixels for one page unit
        let scale: CGFloat
        let root = QuietLayer()
        var tiles: [Place: Tile] = [:]
        var covers = (x0: 0, x1: -1, y0: 0, y1: -1)
        init(scale: CGFloat) { self.scale = scale }
        var side: CGFloat { CGFloat(InkTilesView.side) / scale }

        func remove() {
            root.removeFromSuperlayer()
            for t in tiles.values { t.gone = true }
            tiles = [:]
        }
    }

    private let seeThrough: Float
    private var marks: [InkMark] = []
    private var auto = CGColor(gray: 0, alpha: 1)
    /// what is on screen
    private var floor: Floor?
    /// the one for the new zoom, until all you see of it is drawn
    private var coming: Floor?
    private var visible = CGRect.zero
    private var scale: CGFloat = 0
    /// tiles a little beyond what you see are drawn too: while you scroll and once you rest, not while you zoom
    private var wide = false
    private var rest: DispatchWorkItem?
    private var work: [Int: [Tile]] = [:]
    private var works = 0
    private var waiting: [(area: CGRect, then: () -> Void)] = []

    init(alpha: CGFloat = 1) {
        seeThrough = Float(alpha)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: what is asked of it

    /// Another page comes: nothing is shown until its ink is given and the place you look at is known.
    func clear() {
        visible = .zero
        set([], auto: auto)
    }

    /// iOS is short of memory: only what you see stays.
    func trim() {
        for f in [floor, coming].compactMap({ $0 }) {
            for (p, t) in f.tiles where !t.area.intersects(visible) {
                t.gone = true
                t.layer?.removeFromSuperlayer()
                f.tiles[p] = nil
            }
            f.covers = (0, -1, 0, -1)
        }
    }

    /// Show these strokes. Only what is different is drawn.
    func set(_ new: [InkMark], auto colour: CGColor) {
        let old = marks, recoloured = colour != auto
        marks = new
        auto = colour
        guard !new.isEmpty else {
            floor?.remove(); floor = nil
            coming?.remove(); coming = nil
            done()
            return
        }
        guard floor != nil || coming != nil else { begin(scale); return }
        let floors = [floor, coming].compactMap { $0 }
        if recoloured {
            for f in floors { for t in f.tiles.values { redraw(t) } }
        } else {
            var i = 0
            let n = min(old.count, new.count)
            while i < n, old[i] === new[i] { i += 1 }
            if i == old.count {
                // the usual case: new strokes on top
                for m in new[i...] where !m.box.isNull {
                    for f in floors { for t in f.tiles.values where !t.again && t.area.intersects(m.box) { t.added.append(m) } }
                }
            } else {
                var a = old.count, b = new.count
                while a > i, b > i, old[a - 1] === new[b - 1] { a -= 1; b -= 1 }
                let was = Set(old[i..<a].map(ObjectIdentifier.init)), now = Set(new[i..<b].map(ObjectIdentifier.init))
                let boxes = (old[i..<a].filter { !now.contains(ObjectIdentifier($0)) } + new[i..<b].filter { !was.contains(ObjectIdentifier($0)) })
                    .map(\.box).filter { !$0.isNull }
                for f in floors { for t in f.tiles.values where boxes.contains(where: { $0.intersects(t.area) }) { redraw(t) } }
            }
        }
        go()
        done()
    }

    /// The part of the page on screen (page units) changed. `settled`: the fingers are off, draw it as sharp as it is
    /// shown; meanwhile only what is missing is added.
    func look(at r: CGRect, zoom: CGFloat, settled: Bool) {
        visible = r
        let was = scale
        scale = max(zoom, 0.02) * (window?.screen.scale ?? UIScreen.main.scale)
        if settled { widenLater() } else { wide = scale == was }
        guard !marks.isEmpty, let f = coming ?? floor else { begin(scale); return }
        let k = scale / f.scale
        if settled, abs(k - 1) > 0.002 { begin(scale); return }
        // pinching out: more and more of the page comes into view, and fine tiles for it would be many and thrown
        // away a moment later. Coarser ones do until the fingers are off.
        if !settled, k < 0.7 || (k < 0.9 && gap(f)) { begin(scale * 0.75); return }
        lay(f)
        go()
        swap()
    }

    /// Do this once the ink inside `area` is on screen as it is now.
    func whenDrawn(_ area: CGRect, _ then: @escaping () -> Void) {
        waiting.append((area, then))
        done()
    }

    // MARK: floors and tiles

    private func widenLater() {
        rest?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.wide = true
            guard let f = self.coming ?? self.floor else { return }
            self.lay(f)
            self.go()
        }
        rest = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    /// A new floor with so many pixels for one page unit.
    private func begin(_ sharp: CGFloat) {
        guard !marks.isEmpty, sharp > 0, visible.width > 1, visible.height > 1, bounds.width > 0 else { return }
        coming?.remove(); coming = nil
        let f = Floor(scale: sharp)
        f.root.frame = bounds
        // out of sight until it is drawn
        f.root.isHidden = true
        if let old = floor { layer.insertSublayer(f.root, above: old.root) } else { layer.insertSublayer(f.root, at: 0) }
        coming = f
        lay(f)
        go()
        swap()
    }

    /// The tiles of a floor that this part of the page needs.
    private func places(_ f: Floor, _ r: CGRect) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        let side = f.side, area = r.intersection(bounds)
        guard !area.isNull, area.width > 0, area.height > 0 else { return nil }
        return (x0: Int((area.minX / side).rounded(.down)), x1: Int((area.maxX / side).rounded(.down)),
                y0: Int((area.minY / side).rounded(.down)), y1: Int((area.maxY / side).rounded(.down)))
    }

    /// Something you see has no tile yet.
    private func gap(_ f: Floor) -> Bool {
        guard let c = places(f, visible) else { return false }
        for y in c.y0...c.y1 { for x in c.x0...c.x1 where f.tiles[Place(x: x, y: y)] == nil { return true } }
        return false
    }

    /// Tiles where you look and a little around; the ones far away go.
    private func lay(_ f: Floor) {
        let side = f.side, more = wide ? side * 0.6 : 0
        guard let c = places(f, visible.insetBy(dx: -more, dy: -more)), c != f.covers else { return }
        f.covers = c
        for (p, t) in f.tiles where p.x < c.x0 - 1 || p.x > c.x1 + 1 || p.y < c.y0 - 1 || p.y > c.y1 + 1 {
            t.gone = true
            t.layer?.removeFromSuperlayer()
            f.tiles[p] = nil
        }
        var missing: [Place] = []
        for y in c.y0...c.y1 { for x in c.x0...c.x1 where f.tiles[Place(x: x, y: y)] == nil { missing.append(Place(x: x, y: y)) } }
        guard !missing.isEmpty else { return }
        let whole = CGRect(x: CGFloat(c.x0) * side, y: CGFloat(c.y0) * side, width: CGFloat(c.x1 - c.x0 + 1) * side, height: CGFloat(c.y1 - c.y0 + 1) * side)
        let near = marks.filter { $0.box.intersects(whole) }
        for p in missing {
            let a = CGRect(x: CGFloat(p.x) * side, y: CGFloat(p.y) * side, width: side, height: side)
            f.tiles[p] = Tile(a, on: f.root, again: near.contains { $0.box.intersects(a) })
        }
    }

    private func redraw(_ t: Tile) { t.again = true; t.added = [] }

    /// Give out work: at most a few tiles at a time, what you see first.
    private func go() {
        guard work.count < Self.hands, let f = coming ?? floor else { return }
        let c = CGPoint(x: visible.midX, y: visible.midY)
        func far(_ t: Tile) -> CGFloat { max(abs(t.area.midX - c.x) / max(visible.width, 1), abs(t.area.midY - c.y) / max(visible.height, 1)) }
        let todo = f.tiles.values.filter { !$0.busy && !$0.ready }
        guard !todo.isEmpty else { return }
        // a new stroke goes on all of its tiles together, so it is never half there
        let more = todo.filter { !$0.again }
        if !more.isEmpty { start(more, scale: f.scale) }
        for t in todo.filter(\.again).sorted(by: { far($0) < far($1) }) {
            guard work.count < Self.hands else { return }
            start([t], scale: f.scale)
        }
    }

    private struct Job: @unchecked Sendable { let area: CGRect, list: [InkMark], base: CGImage?, again: Bool }

    private func start(_ tiles: [Tile], scale: CGFloat) {
        // (the tiles themselves stay here: layers belong to the main thread)
        let jobs = tiles.map { Job(area: $0.area, list: $0.again ? marks : $0.added, base: $0.again ? nil : $0.picture, again: $0.again) }
        for t in tiles {
            Perf.count(t.again ? "ink: tiles drawn" : "ink: strokes put on tiles")
            t.again = false
            t.added = []
            t.busy = true
        }
        works += 1
        let n = works, auto = self.auto
        work[n] = tiles
        Self.queue.async { [weak self] in
            let made = jobs.map { j in autoreleasepool { Perf.cost("ink: tiles (background)") { Self.paint(j, scale: scale, auto: auto) } } }
            DispatchQueue.main.async { self?.finish(n, made) }
        }
    }

    private static func paint(_ j: Job, scale: CGFloat, auto: CGColor) -> CGImage? {
        let hits = j.again ? j.list.filter { $0.box.intersects(j.area) } : j.list
        guard !hits.isEmpty else { return j.base }
        return Perf.measure(j.again ? "ink: one tile (background)" : "ink: stroke on a tile (background)") {
            InkPainter.picture(of: j.area, width: side, height: side, scale: scale, over: j.base) { InkPainter.draw(hits, auto: auto, in: $0) }
        }
    }

    private func finish(_ n: Int, _ made: [CGImage?]) {
        guard let tiles = work.removeValue(forKey: n) else { return }
        for (t, picture) in zip(tiles, made) {
            t.busy = false
            guard !t.gone else { continue }
            t.picture = picture
            guard let picture else {
                t.layer?.removeFromSuperlayer()
                t.layer = nil
                continue
            }
            let l: CALayer
            if let old = t.layer { l = old } else {
                l = QuietLayer()
                l.frame = t.area
                l.opacity = seeThrough
                l.contentsGravity = .resize
                l.edgeAntialiasingMask = []
                t.layer = l
            }
            l.contents = picture
            if l.superlayer == nil { t.root.addSublayer(l) }
        }
        go()
        swap()
        done()
    }

    /// The new floor takes the old one's place when all you see of it is drawn.
    private func swap() {
        guard let f = coming, f.tiles.values.allSatisfy({ $0.ready || !$0.area.intersects(visible) }) else { return }
        f.root.isHidden = false
        floor?.remove()
        floor = f
        coming = nil
        done()
    }

    /// Tell those who wait for ink that is on screen now.
    private func done() {
        guard !waiting.isEmpty, coming == nil else { return }
        var now: [() -> Void] = []
        waiting.removeAll { w in
            if let f = floor, f.tiles.values.contains(where: { !$0.ready && $0.area.intersects(w.area) }) { return false }
            now.append(w.then)
            return true
        }
        now.forEach { $0() }
    }
}
