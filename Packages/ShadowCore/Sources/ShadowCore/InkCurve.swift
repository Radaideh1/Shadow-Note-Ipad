import Foundation
import CoreGraphics

/// How a stroke looks: a smooth curve through its points, as thick as the pen was pressed. The line while it is being
/// written, the page, the lasso's picture and the PDF all draw it with this, and the PC draws the same curve
/// (`runPath` and `paintStroke` there), so a stroke looks the same everywhere and does not change when it is finished.
///
/// Points are x, y, pressure one after another, as they are saved.
public enum InkCurve {
    /// The thickness for a pressure (0…1): `w × clamp(0.35 + 1.3·p, 0.35, 1.65)`; 0.5 is the pen's own.
    public static func width(_ w: Double, pressure p: Double) -> Double { w * min(max(0.35 + 1.3 * p, 0.35), 1.65) }

    /// A part of a line that is drawn with one thickness.
    public struct Run: Equatable, Sendable {
        /// the first and the last of its points
        public var from: Int, to: Int
        public var width: Double
        public init(from: Int, to: Int, width: Double) { self.from = from; self.to = to; self.width = width }
    }

    /// Cuts a line into runs of nearly the same thickness. It goes point by point and never changes what it said
    /// about the points before, so the line being written is cut exactly as the finished one.
    public struct Runs: Sendable {
        public let width: Double, even: Bool
        /// at most this many points in one run (the line being written: only its last piece is made again)
        public let most: Int
        public private(set) var list: [Run] = []
        /// points seen so far
        public private(set) var count = 0
        private let step: Double

        public init(width: Double, even: Bool, most: Int = .max) {
            self.width = width; self.even = even; self.most = most
            step = max(0.22, width * 0.12)
        }

        public mutating func add(upTo n: Int, pressure: (Int) -> Double) {
            if count == 0, n > 0 {
                list = [Run(from: 0, to: 0, width: even ? width : InkCurve.width(width, pressure: pressure(0)))]
                count = 1
            }
            while count < n {
                let i = count
                count += 1
                var last = list[list.count - 1], w = last.width
                if !even {
                    let raw = InkCurve.width(width, pressure: (pressure(i - 1) + pressure(i)) / 2)
                    let level = max(0.35, (raw / step).rounded() * step)
                    if i == 1 || (abs(raw - last.width) > step * 0.85 && level != last.width) { w = level }
                }
                if i > 1, w != last.width || last.to - last.from >= most {
                    list.append(Run(from: i - 1, to: i, width: w))
                } else {
                    last.to = i
                    last.width = w
                    list[list.count - 1] = last
                }
            }
        }
    }

    public static func runs(_ s: Stroke) -> [Run] {
        var r = Runs(width: s.width, even: s.tool == .hl || s.noPressure || s.straight)
        r.add(upTo: s.points.count / 3) { s.points[$0 * 3 + 2] }
        return r.list
    }

    /// The curve through the points `a`…`b` of a line (straight pieces for a ruler line). One point is a dot.
    public static func path(_ p: [Double], from a: Int, to b: Int, straight: Bool = false) -> CGPath {
        let path = CGMutablePath()
        let n = p.count / 3
        guard n > 0 else { return path }
        func at(_ i: Int) -> CGPoint {
            let k = min(max(i, 0), n - 1) * 3
            return CGPoint(x: p[k], y: p[k + 1])
        }
        path.move(to: at(a))
        if b <= a {
            path.addLine(to: CGPoint(x: at(a).x + 0.01, y: at(a).y))
        } else if straight {
            for i in (a + 1)...b { path.addLine(to: at(i)) }
        } else {
            for i in (a + 1)...b {
                let p0 = at(i - 2), p1 = at(i - 1), p2 = at(i), p3 = at(i + 1)
                path.addCurve(to: p2,
                              control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                              control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
            }
        }
        return path
    }

    /// Draw the stroke solid (page units; the context is already placed). Works on any thread.
    public static func draw(_ s: Stroke, color: CGColor, in ctx: CGContext) {
        ctx.setStrokeColor(color)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for r in runs(s) {
            ctx.setLineWidth(CGFloat(r.width))
            ctx.addPath(path(s.points, from: r.from, to: r.to, straight: s.straight))
            ctx.strokePath()
        }
    }

    /// Where the stroke draws, its thickness included; `.null` when a place in it is broken (it is not drawn then).
    public static func box(_ s: Stroke) -> CGRect {
        let p = s.points, n = p.count / 3
        guard n > 0, p.allSatisfy({ abs($0) < 1e7 }) else { return .null } // (not true of a broken number either)
        var x0 = p[0], x1 = p[0], y0 = p[1], y1 = p[1], press = p[2]
        func see(_ x: Double, _ y: Double) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
        for i in 1..<max(n, 1) {
            let k = i * 3
            see(p[k], p[k + 1])
            press = max(press, p[k + 2])
            guard !s.straight else { continue }
            // the curve goes a little beyond its points, never beyond these
            let j = max(i - 2, 0) * 3, l = min(i + 1, n - 1) * 3
            see(p[k - 3] + (p[k] - p[j]) / 6, p[k - 2] + (p[k + 1] - p[j + 1]) / 6)
            see(p[k] - (p[l] - p[k - 3]) / 6, p[k + 1] - (p[l + 1] - p[k - 2]) / 6)
        }
        let even = s.tool == .hl || s.noPressure || s.straight
        let m = (even ? s.width : max(s.width * 0.1, width(s.width, pressure: press))) / 2 + 1 + s.width * 0.1
        return CGRect(x: x0 - m, y: y0 - m, width: x1 - x0 + 2 * m, height: y1 - y0 + 2 * m)
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

// MARK: - the pen's way over the glass, made into a line

/// Takes the pen's places as they come and gives the points of the line.
///
/// A pen never reports its place exactly: the points tremble by a fraction of a millimetre, most of all with a pen
/// that is not Apple's, and a line drawn through them looks rough. Each point is pulled a little towards where the
/// line was going: more when the pen goes slowly (there the trembling shows), hardly at all when it goes fast (there
/// the line would stay behind the pen). It works on what is on screen, so it feels the same at every zoom.
public struct InkWriter: Sendable {
    /// the line so far, ready to be saved: x, y, pressure
    public private(set) var points: [Double] = []
    /// the pen's own places with their times (to see a scribble, or a pen held still)
    public private(set) var raw: [InkShapes.P] = []
    /// where the pen is now, a little ahead of the line
    public private(set) var tip = CGPoint.zero

    private let zoom: Double
    private var x = 0.0, y = 0.0, last = InkShapes.P(0, 0), speed = 0.0, pressure = 0.5

    public init(zoom: Double) { self.zoom = max(zoom, 0.01) }

    public var count: Int { points.count / 3 }

    /// How much of the way to a new value to go, for a filter that lets changes slower than `hz` through.
    private static func share(_ hz: Double, _ dt: Double) -> Double { dt / (dt + 1 / (2 * .pi * hz)) }

    /// `t`: seconds since the stroke began; the place in page units.
    public mutating func add(x nx: Double, y ny: Double, pressure p: Double = 0.5, t: Double) {
        guard nx.isFinite, ny.isFinite, p.isFinite, t.isFinite else { return }
        let now = InkShapes.P(nx, ny, t)
        guard !raw.isEmpty else {
            (x, y, pressure, last) = (nx, ny, p, now)
            raw = [now]
            tip = CGPoint(x: nx, y: ny)
            put()
            return
        }
        let dt = min(max(t - last.t, 0.0005), 0.1)
        let v = hypot(nx - last.x, ny - last.y) * zoom / dt
        speed = raw.count == 1 ? v : speed + (v - speed) * Self.share(14, dt)
        let k = Self.share(9 + 0.07 * speed, dt)
        x += (nx - x) * k
        y += (ny - y) * k
        pressure += (p - pressure) * Self.share(9, dt)
        last = now
        tip = CGPoint(x: nx, y: ny)
        if let q = raw.last, hypot(nx - q.x, ny - q.y) * zoom > 0.7 || t - q.t > 0.08 { raw.append(now) }
        let n = points.count
        if hypot(x - points[n - 3], y - points[n - 2]) * zoom >= 1 { put() }
    }

    private mutating func put() {
        points.append(InkCurve.round2(x)); points.append(InkCurve.round2(y)); points.append(InkCurve.round2(pressure))
    }

    /// The pen left the glass: the line goes to where that was.
    public mutating func end() {
        guard let q = raw.last else { return }
        if q != last { raw.append(last) }
        let n = points.count
        if hypot(last.x - points[n - 3], last.y - points[n - 2]) * zoom > 0.3 {
            // a pen presses less as it lifts: the end keeps the thickness it had
            let p = points[n - 1]
            points.append(InkCurve.round2(last.x)); points.append(InkCurve.round2(last.y)); points.append(p)
        }
        // a dot: a second point beside the first, so that every version shows it
        if points.count == 3 { points += [points[0] + 0.05, points[1], points[2]] }
    }
}

// MARK: - the eraser

/// The eraser, by the PC's rules: whole strokes, or only the part it goes over.
public enum InkEraser {
    /// How far the eraser reaches, in points on screen.
    public static func radius(part: Bool, finger: Bool) -> Double { (part ? 10 : 6) + (finger ? 6 : 0) }

    private static func distance(_ x: Double, _ y: Double, _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Double {
        let dx = bx - ax, dy = by - ay, l = dx * dx + dy * dy
        let t = l > 0 ? min(max(((x - ax) * dx + (y - ay) * dy) / l, 0), 1) : 0
        return hypot(x - ax - t * dx, y - ay - t * dy)
    }

    public static func touches(_ s: Stroke, x: Double, y: Double, radius r: Double) -> Bool {
        let p = s.points, n = p.count / 3, reach = r + s.width / 2
        guard n > 0 else { return false }
        if n == 1 { return hypot(x - p[0], y - p[1]) <= reach }
        for i in 1..<n where distance(x, y, p[i * 3 - 3], p[i * 3 - 2], p[i * 3], p[i * 3 + 1]) <= reach { return true }
        return false
    }

    /// What is left of the stroke after the eraser was at this place (nil: it did not touch it).
    public static func split(_ s: Stroke, x: Double, y: Double, radius r: Double) -> [Stroke]? {
        guard touches(s, x: x, y: y, radius: r) else { return nil }
        let p = s.points, n = p.count / 3, reach = r + s.width / 2
        var src: [Double] = []
        src.reserveCapacity(p.count + 60)
        for i in 0..<n {
            if i > 0 {
                let ax = p[i * 3 - 3], ay = p[i * 3 - 2], bx = p[i * 3], by = p[i * 3 + 1]
                let len = hypot(bx - ax, by - ay)
                // near the eraser a long step gets points on the way (on the same curve), so only what it covers goes
                if len > 2, distance(x, y, ax, ay, bx, by) <= reach + len {
                    let m = min(Int(len), 4000)
                    let j = max(i - 2, 0) * 3, k = min(i + 1, n - 1) * 3
                    let c1x = ax + (bx - p[j]) / 6, c1y = ay + (by - p[j + 1]) / 6
                    let c2x = bx - (p[k] - ax) / 6, c2y = by - (p[k + 1] - ay) / 6
                    for q in stride(from: 1, to: m, by: 1) {
                        let t = Double(q) / Double(m), u = 1 - t
                        let qx: Double, qy: Double
                        if s.straight { qx = ax + (bx - ax) * t; qy = ay + (by - ay) * t } else {
                            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                            qx = a * ax + b * c1x + c * c2x + d * bx
                            qy = a * ay + b * c1y + c * c2y + d * by
                        }
                        src.append(InkCurve.round2(qx)); src.append(InkCurve.round2(qy))
                        src.append(p[i * 3 - 1] + (p[i * 3 + 2] - p[i * 3 - 1]) * t)
                    }
                }
            }
            src.append(p[i * 3]); src.append(p[i * 3 + 1]); src.append(p[i * 3 + 2])
        }
        var out: [Stroke] = [], run: [Double] = []
        func close() {
            // (a crumb shorter than the line is thick is not worth keeping)
            if run.count >= 6 {
                var part = s
                part.id = newId()
                part.points = run
                let b = part.bounds
                if max(b.maxX - b.minX, b.maxY - b.minY) > s.width * 0.5 { out.append(part) }
            }
            run.removeAll(keepingCapacity: true)
        }
        for i in stride(from: 0, to: src.count, by: 3) {
            if hypot(src[i] - x, src[i + 1] - y) <= reach { close() } else {
                run.append(src[i]); run.append(src[i + 1]); run.append(src[i + 2])
            }
        }
        close()
        return out
    }
}

// MARK: - changing strokes

extension Stroke {
    /// The stroke moved, turned or made bigger (its thickness grows with it).
    public func moved(by t: CGAffineTransform) -> Stroke {
        var s = self
        for i in stride(from: 0, to: s.points.count - 2, by: 3) {
            let q = CGPoint(x: s.points[i], y: s.points[i + 1]).applying(t)
            s.points[i] = InkCurve.round2(Double(q.x))
            s.points[i + 1] = InkCurve.round2(Double(q.y))
        }
        let k = Double(abs(t.a * t.d - t.b * t.c)).squareRoot()
        if abs(k - 1) > 1e-6 { s.width = min(max(InkCurve.round2(s.width * k), 0.3), 60) }
        return s
    }

    /// The same stroke under a new id (a copy beside it).
    public func copied() -> Stroke {
        var s = self
        s.id = newId()
        return s
    }

    /// Its points, for the lasso and the other tools.
    public var places: [InkShapes.P] {
        stride(from: 0, to: points.count - 2, by: 3).map { InkShapes.P(points[$0], points[$0 + 1]) }
    }

    /// A drawn shape or a ruler line: one thickness, and two points are joined by a straight line.
    public static func shape(_ line: [InkShapes.P], tool: Tool, color: String, width: Double) -> Stroke {
        Stroke(tool: tool, color: color, width: width,
               points: line.flatMap { [InkCurve.round2($0.x), InkCurve.round2($0.y), 0.5] }, straight: line.count == 2, noPressure: true)
    }
}
