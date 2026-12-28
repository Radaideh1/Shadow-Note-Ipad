import Foundation

/// Geometry for the pen tools: shapes, holding still to straighten, scribbling to erase, snapping to the ruler.
/// Everything is in page units and works on plain points, so it is tested without PencilKit.
public enum InkShapes {
    public struct P: Equatable, Sendable {
        public var x: Double, y: Double
        /// seconds since the stroke began (0 when unknown)
        public var t: Double
        public init(_ x: Double, _ y: Double, _ t: Double = 0) { self.x = x; self.y = y; self.t = t }
    }

    public enum Shape: String, CaseIterable, Sendable { case line, arrow, rectangle, ellipse }

    public static func length(_ pts: [P]) -> Double {
        guard pts.count > 1 else { return 0 }
        var l = 0.0
        for i in 1..<pts.count { l += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }
        return l
    }

    public static func bounds(_ pts: [P]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var a = Double.infinity, b = Double.infinity, c = -Double.infinity, d = -Double.infinity
        for p in pts { a = min(a, p.x); b = min(b, p.y); c = max(c, p.x); d = max(d, p.y) }
        return (a, b, c, d)
    }

    // MARK: shapes

    /// The lines that make a shape dragged from `a` to `b` (each inner array is one stroke).
    public static func shape(_ s: Shape, from a: P, to b: P, width: Double = 3) -> [[P]] {
        switch s {
        case .line:
            return [[a, b]]
        case .arrow:
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0.5 else { return [[a, b]] }
            let head = min(max(len * 0.22, 10 + width * 2), 34)
            let ang = atan2(b.y - a.y, b.x - a.x)
            let spread = 0.5 // about 28°
            let l = P(b.x - head * cos(ang - spread), b.y - head * sin(ang - spread))
            let r = P(b.x - head * cos(ang + spread), b.y - head * sin(ang + spread))
            return [[a, b], [l, b], [r, b]]
        case .rectangle:
            let x0 = min(a.x, b.x), x1 = max(a.x, b.x), y0 = min(a.y, b.y), y1 = max(a.y, b.y)
            let tl = P(x0, y0), tr = P(x1, y0), br = P(x1, y1), bl = P(x0, y1)
            return [[tl, tr], [tr, br], [br, bl], [bl, tl]]
        case .ellipse:
            let cx = (a.x + b.x) / 2, cy = (a.y + b.y) / 2, rx = abs(b.x - a.x) / 2, ry = abs(b.y - a.y) / 2
            let n = 72
            return [(0...n).map { i in
                let t = Double(i) / Double(n) * 2 * .pi
                return P(cx + rx * cos(t), cy + ry * sin(t))
            }]
        }
    }

    // MARK: hold at the end to straighten

    /// True when the pen stayed still at the end of a stroke long enough (the web app's hold-to-straighten).
    public static func heldStillAtEnd(_ pts: [P], hold: Double = 0.45, radius: Double = 4, minLength: Double = 28) -> Bool {
        guard let last = pts.last, pts.count >= 3, last.t >= hold + 0.1 else { return false }
        guard length(pts) >= minLength else { return false }
        let tail = pts.filter { $0.t >= last.t - hold }
        guard tail.count >= 2, let first = tail.first, last.t - first.t >= hold * 0.8 else { return false }
        return tail.allSatisfy { hypot($0.x - last.x, $0.y - last.y) <= radius }
    }

    /// Where the pen really stopped (ignores the shaky part while holding).
    public static func straight(_ pts: [P]) -> [P] {
        guard let a = pts.first, let b = pts.last else { return pts }
        return [a, b]
    }

    // MARK: perfect shapes

    /// The clean shape a stroke was meant to be: a line, a circle or ellipse, a square, rectangle or other four-sided
    /// shape, or a triangle. Each inner array is one stroke. Nil when it looks like none of them (it stays as drawn).
    public static func perfect(_ pts: [P]) -> [[P]]? {
        guard let last = pts.last else { return nil }
        // without the shaky part while the pen was held still
        var body = pts
        while body.count > 2, hypot(body[body.count - 1].x - last.x, body[body.count - 1].y - last.y) <= 4 { body.removeLast() }
        body.append(last)
        let whole = length(body), a = body[0]
        guard whole >= 28 else { return nil }
        let p = evenly(body, 96)
        let gap = hypot(last.x - a.x, last.y - a.y)
        if gap > whole * 0.9 {
            return p.allSatisfy { distance($0, a, last) <= max(6, gap * 0.08) } ? [[a, last]] : nil
        }

        let b = bounds(p), w = b.maxX - b.minX, h = b.maxY - b.minY, size = hypot(w, h)
        guard gap <= whole * 0.15, min(w, h) >= max(12, size * 0.1) else { return nil }
        let corners = loopCorners(p, 4)
        func off(_ c: [P]) -> Double {
            var sum = 0.0
            for q in p { sum += c.indices.map { distance(q, c[$0], c[($0 + 1) % c.count]) }.min() ?? 0 }
            return sum / Double(p.count) / size
        }
        let round = ellipse(p, size: size), four = off(corners)
        let triangle = loopCorners(p, 3), three = off(triangle)
        // (a fourth corner always fits a little better: a triangle is one that hardly gains by it)
        if three < 0.022, three < round.off, three < four * 1.6 + 0.004 { return sides(level(triangle)) }
        guard min(round.off, four) < 0.035 else { return nil }
        return round.off <= four ? [round.line] : sides(squared(corners))
    }

    /// `n` points the same distance apart along the stroke.
    private static func evenly(_ pts: [P], _ n: Int) -> [P] {
        let step = length(pts) / Double(n - 1)
        var out = [pts[0]], walked = 0.0, next = step
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i], l = hypot(b.x - a.x, b.y - a.y)
            while l > 0, walked + l >= next, out.count < n - 1 {
                let k = (next - walked) / l
                out.append(P(a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k))
                next += step
            }
            walked += l
        }
        out.append(pts[pts.count - 1])
        return out
    }

    private static func distance(_ p: P, _ a: P, _ b: P) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy
        let k = l > 0 ? min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / l, 0), 1) : 0
        return hypot(p.x - a.x - k * dx, p.y - a.y - k * dy)
    }

    /// The `n` corners of a closed stroke, in the order they were drawn: the two points farthest apart, then again
    /// and again the point farthest from the sides so far.
    private static func loopCorners(_ p: [P], _ n: Int) -> [P] {
        var at = [0, 1], far = -1.0
        for i in p.indices { for j in (i + 1)..<max(p.count, i + 1) {
            let d = hypot(p[i].x - p[j].x, p[i].y - p[j].y)
            if d > far { far = d; at = [i, j] }
        } }
        while at.count < n {
            var best = -1.0, new = 0
            for i in p.indices where !at.contains(i) {
                // the side this point belongs to: the corners before and after it
                let before = at.last { $0 < i } ?? at[at.count - 1], after = at.first { $0 > i } ?? at[0]
                let d = distance(p[i], p[before], p[after])
                if d > best { best = d; new = i }
            }
            at = (at + [new]).sorted()
        }
        return at.map { p[$0] }
    }

    private static func sides(_ c: [P]) -> [[P]] { c.indices.map { [c[$0], c[($0 + 1) % c.count]] } }

    /// A side that is nearly level or upright becomes exactly so.
    private static func level(_ corners: [P]) -> [P] {
        var c = corners
        for i in c.indices {
            let j = (i + 1) % c.count, dx = abs(c[j].x - c[i].x), dy = abs(c[j].y - c[i].y)
            if dy < dx * 0.14 { let y = (c[i].y + c[j].y) / 2; c[i].y = y; c[j].y = y }
            else if dx < dy * 0.14 { let x = (c[i].x + c[j].x) / 2; c[i].x = x; c[j].x = x }
        }
        return c
    }

    /// Four corners that are nearly right angles become a rectangle (nearly the same sides: a square), upright when
    /// it is nearly upright. Others keep their corners.
    private static func squared(_ c: [P]) -> [P] {
        let e = c.indices.map { i -> (x: Double, y: Double, l: Double) in
            let a = c[i], b = c[(i + 1) % 4]
            return (b.x - a.x, b.y - a.y, max(hypot(b.x - a.x, b.y - a.y), 0.001))
        }
        for i in 0..<4 {
            let f = e[(i + 1) % 4]
            if abs(e[i].x * f.x + e[i].y * f.y) / (e[i].l * f.l) > 0.34 { return level(c) } // more than 20° off
        }
        // the direction of all four sides together
        var s = 0.0, k = 0.0
        for v in e { let t = atan2(v.y, v.x) * 4; s += sin(t) * v.l; k += cos(t) * v.l }
        var turn = atan2(s, k) / 4
        if abs(turn) < 0.18 { turn = 0 }
        let x = c.map(\.x).reduce(0, +) / 4, y = c.map(\.y).reduce(0, +) / 4
        // which pair of sides runs along `turn`
        let along = abs(e[0].x * cos(turn) + e[0].y * sin(turn)) > e[0].l * 0.7 ? 0 : 1
        var w = (e[along].l + e[along + 2].l) / 2, h = (e[1 - along].l + e[3 - along].l) / 2
        if abs(w - h) < max(w, h) * 0.15 { w = (w + h) / 2; h = w }
        return [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { q in
            let u = q.0 * w / 2, v = q.1 * h / 2
            return P(x + u * cos(turn) - v * sin(turn), y + u * sin(turn) + v * cos(turn))
        }
    }

    /// The ellipse around a closed stroke (a circle when it is nearly one), and how far the stroke is from it.
    private static func ellipse(_ p: [P], size: Double) -> (line: [P], off: Double) {
        func fit(_ turn: Double) -> (line: [P], off: Double) {
            let c = cos(turn), s = sin(turn)
            let q = p.map { P($0.x * c + $0.y * s, $0.y * c - $0.x * s) }
            let b = bounds(q), x = (b.minX + b.maxX) / 2, y = (b.minY + b.maxY) / 2
            var rx = max((b.maxX - b.minX) / 2, 0.001), ry = max((b.maxY - b.minY) / 2, 0.001)
            var sum = 0.0
            for v in q {
                let r = hypot((v.x - x) / rx, (v.y - y) / ry)
                sum += r > 0 ? abs(1 - 1 / r) * hypot(v.x - x, v.y - y) : min(rx, ry)
            }
            let off = sum / Double(q.count) / size
            if abs(rx - ry) < max(rx, ry) * 0.15 { rx = (rx + ry) / 2; ry = rx }
            let line = (0...72).map { i -> P in
                let t = Double(i) / 72 * 2 * .pi, u = x + rx * cos(t), v = y + ry * sin(t)
                return P(u * c - v * s, u * s + v * c)
            }
            return (line, off)
        }
        let upright = fit(0)
        let turned = stride(from: 5.0, to: 90, by: 5).map { fit($0 * .pi / 180) }.min { $0.off < $1.off }!
        return turned.off < upright.off - 0.008 ? turned : upright
    }

    // MARK: scribble to erase

    /// A quick back-and-forth scribble (at least 4 turns along its long side).
    public static func isScribble(_ pts: [P]) -> Bool {
        guard pts.count >= 8 else { return false }
        let b = bounds(pts)
        let w = b.maxX - b.minX, h = b.maxY - b.minY
        let span = max(w, h)
        guard span >= 18, length(pts) >= 2.6 * span else { return false }
        let alongX = w >= h
        var turns = 0, dir = 0, travelled = 0.0
        for i in 1..<pts.count {
            let d = alongX ? pts[i].x - pts[i - 1].x : pts[i].y - pts[i - 1].y
            if abs(d) < 0.3 { continue }
            let s = d > 0 ? 1 : -1
            if dir == 0 { dir = s; travelled = abs(d); continue }
            if s == dir { travelled += abs(d) } else if travelled >= 5 { turns += 1; dir = s; travelled = abs(d) } else { travelled += abs(d) }
        }
        return turns >= 4
    }

    /// Indexes of the strokes a scribble covers: those with at least 40 % of their points under it.
    public static func covered(by scribble: [P], strokes: [[P]]) -> [Int] {
        let b = bounds(scribble)
        let x0 = b.minX - 4, x1 = b.maxX + 4, y0 = b.minY - 4, y1 = b.maxY + 4
        var out: [Int] = []
        for (i, s) in strokes.enumerated() where !s.isEmpty {
            let inside = s.filter { $0.x >= x0 && $0.x <= x1 && $0.y >= y0 && $0.y <= y1 }.count
            if Double(inside) >= 0.4 * Double(s.count) { out.append(i) }
        }
        return out
    }

    // MARK: lasso

    /// Is this point inside the loop (closed by itself from its end to its start)?
    public static func contains(_ loop: [P], _ x: Double, _ y: Double) -> Bool {
        var inside = false
        var j = loop.count - 1
        for i in loop.indices {
            let a = loop[i], b = loop[j]
            if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Indexes of the strokes a lasso loop takes: at least half of the stroke is inside it.
    public static func lassoed(by loop: [P], strokes: [[P]]) -> [Int] {
        guard loop.count >= 3 else { return [] }
        let b = bounds(loop)
        var out: [Int] = []
        for (i, s) in strokes.enumerated() where !s.isEmpty {
            // measured along the stroke, so a long straight line of two points counts right too
            var inside = 0, all = 0
            func look(_ x: Double, _ y: Double) {
                all += 1
                if x >= b.minX, x <= b.maxX, y >= b.minY, y <= b.maxY, contains(loop, x, y) { inside += 1 }
            }
            look(s[0].x, s[0].y)
            for k in 1..<max(s.count, 1) {
                let a = s[k - 1], c = s[k]
                let n = max(1, min(200, Int(hypot(c.x - a.x, c.y - a.y) / 6)))
                for q in 1...n { let t = Double(q) / Double(n); look(a.x + (c.x - a.x) * t, a.y + (c.y - a.y) * t) }
            }
            if inside * 2 >= all { out.append(i) }
        }
        return out
    }

    /// The stroke closest to a tap, if it is within reach (the top one when several are as close).
    public static func nearest(_ x: Double, _ y: Double, strokes: [[P]], reach: Double) -> Int? {
        var best: (Int, Double)?
        for (i, s) in strokes.enumerated() {
            guard let first = s.first else { continue }
            var d = hypot(first.x - x, first.y - y)
            for k in 1..<max(s.count, 1) {
                let a = s[k - 1], b = s[k]
                let dx = b.x - a.x, dy = b.y - a.y
                let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9)))
                d = min(d, hypot(x - a.x - t * dx, y - a.y - t * dy))
            }
            if d <= reach, d <= (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    // MARK: ruler

    /// If a stroke starts close to the ruler's edge (the line through `e0`–`e1`), the straight line it should become,
    /// moved off the edge by `offset` on the side where the stroke started.
    public static func snap(_ pts: [P], edge e0: P, _ e1: P, reach: Double, offset: Double) -> [P]? {
        guard let a = pts.first, let z = pts.last else { return nil }
        let dx = e1.x - e0.x, dy = e1.y - e0.y
        let len = hypot(dx, dy)
        guard len > 1 else { return nil }
        let ux = dx / len, uy = dy / len
        // signed distance of a point from the edge
        func side(_ p: P) -> Double { (p.x - e0.x) * -uy + (p.y - e0.y) * ux }
        let d = side(a)
        guard abs(d) <= reach else { return nil }
        // only along the ruler, not far past its ends
        func along(_ p: P) -> Double { (p.x - e0.x) * ux + (p.y - e0.y) * uy }
        let s0 = along(a), s1 = along(z)
        guard s0 > -reach, s0 < len + reach else { return nil }
        let off = d >= 0 ? offset : -offset
        func at(_ s: Double) -> P { P(e0.x + ux * s - uy * off, e0.y + uy * s + ux * off) }
        return [at(s0), at(s1)]
    }
}
