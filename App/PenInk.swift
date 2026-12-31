import UIKit
import UIKit.UIGestureRecognizerSubclass
import ShadowCore

/// Writing, highlighting and erasing: takes the pen's (or, with finger drawing on, a finger's) way over the page.
/// It never takes the touch away from the other gestures (the wheel, taps).
final class PenRecognizer: UIGestureRecognizer {
    var zoom: () -> CGFloat = { 1 }
    var onBegin: (() -> Void)?
    /// the line so far, and where the pen will probably be a moment later (only for showing)
    var onMove: ((InkWriter, [CGPoint]) -> Void)?
    var onEnd: ((InkWriter) -> Void)?
    var onCancel: (() -> Void)?

    private var line = InkWriter(zoom: 1)
    private var tracked: UITouch?
    private var start: TimeInterval = 0
    /// the place before the newest, on screen
    private var step = CGFloat.zero, place = CGPoint.zero

    /// Does this pen feel how hard it is pressed? Pens that are not Apple's say the same number all the time, or
    /// none: they write with one even thickness.
    private(set) static var feelsPressure = false
    private static var forces = Set<Int>()

    /// a finger draws
    var byFinger: Bool { tracked?.type != .pencil }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        cancelsTouchesInView = false
    }

    convenience init() { self.init(target: nil, action: nil) }

    /// 0…1 with 0.5 for a normal hand: between about 0.75 and 1.35 of the pen's thickness, so the six sizes stay apart.
    private func pressure(_ t: UITouch) -> Double {
        guard t.type == .pencil, t.maximumPossibleForce > 0 else { return 0.5 }
        if !Self.feelsPressure {
            Self.forces.insert(Int(t.force * 50))
            Self.feelsPressure = Self.forces.count > 5
            return 0.5
        }
        return Double(min(max(0.5 + 0.22 * (t.force - 0.8), 0.31), 0.77))
    }

    private func page(_ t: UITouch) -> CGPoint {
        let z = max(zoom(), 0.01), l = t.preciseLocation(in: view)
        return CGPoint(x: l.x / z, y: l.y / z)
    }

    private func add(_ t: UITouch) {
        let p = page(t), l = t.preciseLocation(in: nil)
        line.add(x: Double(p.x), y: Double(p.y), pressure: pressure(t), t: t.timestamp - start)
        step = hypot(l.x - place.x, l.y - place.y)
        place = l
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // a second finger means scrolling or zooming; the hand resting beside the pencil means nothing
        let pencil = touches.first { $0.type == .pencil }
        if let now = tracked {
            if now.type != .pencil { cancel() }
            // (with finger drawing on, the hand can come down before the pen: the pen writes)
            if pencil == nil || tracked != nil { return }
        }
        guard let t = pencil ?? touches.first, !somethingIsOpen else { return }
        if t.type != .pencil, (event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1) > 1 { return }
        tracked = t
        start = t.timestamp
        line = InkWriter(zoom: Double(zoom()))
        place = t.preciseLocation(in: nil)
        onBegin?()
        add(t)
        onMove?(line, [])
    }

    /// A window over the page (pen sizes, page colour, an alert): the tap that closes it must not leave a dot.
    private var somethingIsOpen: Bool {
        guard let w = view?.window else { return true }
        if w.rootViewController?.presentedViewController != nil { return true }
        return w.subviews.contains { v in v.subviews.contains { String(describing: type(of: $0)).contains("Popover") } }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        for c in event.coalescedTouches(for: t) ?? [t] { add(c) }
        // one frame ahead: further than that it is only a guess, and the end of the line would swing about
        let soon = (event.predictedTouches(for: t) ?? []).prefix { $0.timestamp - t.timestamp < 0.018 }.map(page)
        onMove?(line, Array(soon))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        // many pens jump aside as they leave the glass: that would be a little hook at the end of the line
        let l = t.preciseLocation(in: nil)
        if hypot(l.x - place.x, l.y - place.y) <= step * 2 + 3 { add(t) }
        line.end()
        let done = line
        tracked = nil
        onEnd?(done)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        cancel()
        state = .failed
    }

    /// Give up the line being written (the wheel opened, another tool was taken).
    func cancel() {
        guard tracked != nil else { return }
        tracked = nil
        onCancel?()
    }

    override func reset() { cancel() }
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}

/// The line while it is being written, in page units. It is the finished line (`InkCurve`) in short pieces, so only
/// the newest one is made again as the pen moves, and nothing changes when the pen is lifted.
final class LiveInk {
    let layer = QuietLayer()
    private let color: CGColor, alpha: CGFloat
    private var runs: InkCurve.Runs
    private var pieces: [CAShapeLayer] = []
    /// from the line's end to the pen's tip
    private lazy var tail = shape()

    /// `alpha` below 1: a highlighter, in one piece (where pieces meet it would be darker).
    init(color: CGColor, alpha: CGFloat, width: Double, even: Bool) {
        self.color = color
        self.alpha = alpha
        runs = InkCurve.Runs(width: width, even: even, most: alpha < 1 ? .max : 24)
    }

    private static let still: [String: CAAction] = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "lineWidth": NSNull(), "contents": NSNull()]

    private func shape() -> CAShapeLayer {
        let l = CAShapeLayer()
        l.fillColor = nil
        l.strokeColor = alpha < 1 ? color.copy(alpha: alpha) : color
        l.lineCap = .round
        l.lineJoin = .round
        l.contentsScale = UIScreen.main.scale
        l.actions = Self.still
        layer.addSublayer(l)
        return l
    }

    /// `ahead`: the pen's tip, and where it will be a moment later (nothing when it was lifted).
    func show(_ points: [Double], ahead: [CGPoint]) {
        let n = points.count / 3
        guard n > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let seen = runs.count
        runs.add(upTo: n) { points[$0 * 3 + 2] }
        var all = points
        for p in ahead { all.append(Double(p.x)); all.append(Double(p.y)); all.append(points[n * 3 - 1]) }
        let end = all.count / 3 - 1
        // the last step changes once more: the curve looks at the point after it
        var k = runs.list.count - 1
        while k > 0, runs.list[k - 1].to >= seen - 1 { k -= 1 }
        for i in k..<runs.list.count {
            while pieces.count <= i { pieces.append(shape()) }
            let r = runs.list[i], last = i == runs.list.count - 1
            pieces[i].lineWidth = CGFloat(r.width)
            pieces[i].path = InkCurve.path(all, from: r.from, to: last && alpha < 1 ? end : r.to)
        }
        guard alpha >= 1 else { return }
        tail.lineWidth = CGFloat(runs.list[runs.list.count - 1].width)
        tail.path = end > n - 1 ? InkCurve.path(all, from: n - 1, to: end) : nil
    }
}

/// The eraser at work: the ink before it began (one step for Undo), and where it was last.
struct Rubbing {
    let before: [InkMark]
    var last: CGPoint?
    let radius: Double
    let ring: CAShapeLayer
}

extension PageCanvasHost {
    /// The view that draws this kind of stroke.
    func tiles(highlighter: Bool) -> InkTilesView { highlighter ? paper.highlights : pens }

    func penBegan() {
        penCancelled()
        Perf.begin("pen")
        beganWriting()
        guard let s = setup else { return }
        if s.tool == .eraser { rubbingBegan(part: s.pointEraser); return }
        let marker = s.pen.highlighter
        liveEven = marker || !PenRecognizer.feelsPressure
        let l = LiveInk(color: color(s.pen.color).cgColor, alpha: marker ? InkPainter.highlighterAlpha : 1, width: s.pen.width, even: liveEven)
        tiles(highlighter: marker).layer.addSublayer(l.layer)
        liveInk = l
    }

    func penMoved(_ line: InkWriter, soon: [CGPoint]) {
        if rubbing != nil { rub(to: line.tip); return }
        liveInk?.show(line.points, ahead: [line.tip] + soon)
    }

    func penCancelled() {
        if rubbing != nil { rubbingEnded(); return }
        liveInk?.layer.removeFromSuperlayer()
        liveInk = nil
    }

    func penEnded(_ line: InkWriter) {
        // (with what the end of the line brings)
        defer { DispatchQueue.main.async { Perf.end("pen") } }
        if rubbing != nil { rub(to: line.tip); rubbingEnded(); return }
        guard let live = liveInk else { return }
        liveInk = nil
        guard let s = setup, line.count > 0, !reading else { live.layer.removeFromSuperlayer(); return }
        live.show(line.points, ahead: [])
        let stroke = Stroke(tool: s.pen.highlighter ? .hl : .pen, color: s.pen.color, width: s.pen.width, points: line.points, noPressure: liveEven)
        lastStrokeAt = Date()
        Perf.measure("ink: stroke added") { add(stroke, raw: line.raw, live: live.layer) }
    }

    /// Straighten, snap to the ruler or scribble out: true when the stroke became something else.
    private func becameSomethingElse(_ m: InkMark, raw: [InkShapes.P]) -> Bool {
        guard raw.count >= 2, let s = setup else { return false }
        let before = ink
        // scribble over ink to erase it
        if !m.highlighter, s.scribble, InkShapes.isScribble(raw) {
            let b = InkShapes.bounds(raw)
            let area = CGRect(x: b.minX - 4, y: b.minY - 4, width: b.maxX - b.minX + 8, height: b.maxY - b.minY + 8)
            let near = before.indices.filter { before[$0].box.intersects(area) }
            let gone = Set(InkShapes.covered(by: raw, strokes: near.map { before[$0].stroke.places }).map { near[$0] })
            if !gone.isEmpty {
                replaceInk(before.enumerated().filter { !gone.contains($0.offset) }.map(\.element), undoTo: before, name: "Scribble out")
                return true
            }
        }
        func clean(_ lines: [[InkShapes.P]], _ name: String) -> Bool {
            let made = lines.map { InkMark(.shape($0, tool: m.stroke.tool, color: m.stroke.color, width: m.stroke.width)) }
            replaceInk(before + made, undoTo: before, name: name)
            return true
        }
        // the ruler: a line that starts by its edge becomes straight along it
        if !ruler.isHidden, let line = snapToRuler(raw, width: m.stroke.width) { return clean([line], "Ruler line") }
        // only when it is switched on: hold the pen still at the end of a drawing and it becomes the clean shape
        if s.perfect, InkShapes.heldStillAtEnd(raw), let lines = InkShapes.perfect(raw) { return clean(lines, "Perfect shape") }
        return false
    }

    /// A finished stroke goes on the page. The line you wrote stays on screen until the page shows it.
    func add(_ stroke: Stroke, raw: [InkShapes.P], live: CALayer) {
        let mark = InkMark(stroke)
        if !becameSomethingElse(mark, raw: raw) {
            let before = ink
            replaceInk(before + [mark], undoTo: before, name: stroke.tool == .hl ? "Highlight" : "Writing", later: true)
        }
        tiles(highlighter: stroke.tool == .hl).whenDrawn(mark.box) { live.removeFromSuperlayer() }
    }

    // MARK: the eraser

    private func rubbingBegan(part: Bool) {
        // (the lines you just wrote leave the screen with their tiles: they must be on them first)
        pens.hurry()
        let r = InkEraser.radius(part: part, finger: penByFinger)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        ring.fillColor = UIColor(white: 0.5, alpha: 0.18).cgColor
        ring.strokeColor = UIColor(white: 0.5, alpha: 0.9).cgColor
        ring.lineWidth = 1
        ring.actions = ["position": NSNull()]
        ring.isHidden = true
        layer.addSublayer(ring)
        rubbing = Rubbing(before: ink, last: nil, radius: r, ring: ring)
    }

    /// The eraser went to this place (page units): what it passed over goes.
    private func rub(to p: CGPoint) {
        guard var now = rubbing, let s = setup else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        now.ring.position = screenPoint(Double(p.x), Double(p.y))
        now.ring.isHidden = false
        CATransaction.commit()
        let z = Double(max(canvas.zoomScale, 0.01)), r = now.radius / z, from = now.last ?? p
        now.last = p
        rubbing = now
        let steps = max(1, min(400, Int((hypot(Double(p.x - from.x), Double(p.y - from.y)) * z / 5).rounded(.up))))
        var marks = ink, changed = false
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let x = Double(from.x) + Double(p.x - from.x) * t, y = Double(from.y) + Double(p.y - from.y) * t
            if let left = Self.rubbed(marks, x: x, y: y, radius: r, part: s.pointEraser) { marks = left; changed = true }
        }
        if changed { showInk(marks) }
    }

    /// The page after the eraser was at one place; nil when it touched nothing.
    private static func rubbed(_ marks: [InkMark], x: Double, y: Double, radius r: Double, part: Bool) -> [InkMark]? {
        let reach = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
        var out: [InkMark]?
        for (i, m) in marks.enumerated() {
            if m.box.intersects(reach) {
                if part, let left = InkEraser.split(m.stroke, x: x, y: y, radius: r) {
                    if out == nil { out = Array(marks[..<i]) }
                    out?.append(contentsOf: left.map(InkMark.init))
                    continue
                }
                if !part, InkEraser.touches(m.stroke, x: x, y: y, radius: r) {
                    if out == nil { out = Array(marks[..<i]) }
                    continue
                }
            }
            out?.append(m)
        }
        return out
    }

    private func rubbingEnded() {
        guard let r = rubbing else { return }
        rubbing = nil
        r.ring.removeFromSuperlayer()
        let after = ink
        guard after.count != r.before.count || !zip(after, r.before).allSatisfy({ $0 === $1 }) else { return }
        noteUndo(from: r.before, to: after, name: "Erase")
        markChanged()
    }
}
