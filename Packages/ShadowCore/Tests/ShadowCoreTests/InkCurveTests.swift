import XCTest
import CoreGraphics
@testable import ShadowCore

final class InkCurveTests: XCTestCase {
    typealias P = InkShapes.P

    /// What a stroke looks like: how dark each pixel is (0…1), four pixels to a page unit, y going down.
    private struct Picture {
        let px: [UInt8], w: Int, h: Int, scale: Int
        func dark(_ x: Double, _ y: Double) -> Double {
            let i = Int(x * Double(scale)), j = Int(y * Double(scale))
            return i < 0 || j < 0 || i >= w || j >= h ? 0 : Double(px[(j * w + i) * 4 + 3]) / 255
        }
        /// how thick the ink is up and down at this x
        func thick(at x: Double) -> Double { stride(from: 0, to: Double(h / scale), by: 1 / Double(scale)).reduce(0) { $0 + dark(x, $1) } / Double(scale) }
        var ink: Double { Double(stride(from: 3, to: px.count, by: 4).reduce(0) { $0 + Int(px[$1]) }) / 255 / Double(scale * scale) }
    }

    private func picture(width: Int = 200, height: Int = 100, _ paint: (CGContext) -> Void) throws -> Picture {
        let k = 4, w = width * k, h = height * k
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: CGFloat(k), y: -CGFloat(k))
        paint(ctx)
        let data = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        return Picture(px: Array(UnsafeBufferPointer(start: data, count: w * h * 4)), w: w, h: h, scale: k)
    }

    private let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

    private func line(_ pts: [(Double, Double)], width: Double = 3, pressure: (Int) -> Double = { _ in 0.5 }, straight: Bool = false, np: Bool = false) -> Stroke {
        Stroke(tool: .pen, color: "auto", width: width, points: pts.enumerated().flatMap { [$1.0, $1.1, pressure($0)] }, straight: straight, noPressure: np)
    }

    // MARK: how it looks

    /// Every width is drawn as thick as it says, from a hairline to a thick pen.
    func testPensAreDrawnAsThickAsSaved() throws {
        for w in [0.5, 0.7, 1.2, 2, 3.5, 6, 10, 16] {
            let p = try picture { InkCurve.draw(line([(10, 50), (60, 50), (190, 50)], width: w, np: true), color: black, in: $0) }
            XCTAssertEqual(p.thick(at: 100), w, accuracy: 0.12, "a pen of \(w)")
            // with pressure the thickness goes in steps (as on the PC), so it can be a little off
            let q = try picture { InkCurve.draw(line([(10, 50), (60, 50), (190, 50)], width: w), color: black, in: $0) }
            XCTAssertEqual(q.thick(at: 100), w, accuracy: 0.12 + w * 0.05, "a pen of \(w) that feels pressure")
        }
        // a pressed line is thicker, a light one thinner
        let hard = try picture { InkCurve.draw(line([(10, 50), (60, 50), (190, 50)], width: 4, pressure: { _ in 1 }), color: black, in: $0) }
        let soft = try picture { InkCurve.draw(line([(10, 50), (60, 50), (190, 50)], width: 4, pressure: { _ in 0.2 }), color: black, in: $0) }
        XCTAssertGreaterThan(hard.thick(at: 100), 5.8)
        XCTAssertLessThan(soft.thick(at: 100), 3)
    }

    /// Points on a circle, far apart, give a round line, not a polygon.
    func testTheLineIsACurve() throws {
        let pts = (0...12).map { i -> (Double, Double) in
            let a = Double(i) / 12 * 2 * .pi
            return (50 + 40 * cos(a), 50 + 40 * sin(a))
        }
        let round = try picture { InkCurve.draw(line(pts, width: 2), color: black, in: $0) }
        let sharp = try picture { InkCurve.draw(line(pts, width: 2, straight: true), color: black, in: $0) }
        // half way between two points
        let a = 4.5 / 12 * 2 * Double.pi
        XCTAssertGreaterThan(round.dark(50 + 39.9 * cos(a), 50 + 39.9 * sin(a)), 0.9)
        XCTAssertLessThan(sharp.dark(50 + 40 * cos(a), 50 + 40 * sin(a)), 0.6)
    }

    func testADotIsRound() throws {
        let p = try picture { InkCurve.draw(line([(50, 50)], width: 8), color: black, in: $0) }
        XCTAssertEqual(p.ink, .pi * 16, accuracy: 2)
        XCTAssertEqual(p.thick(at: 50), 8, accuracy: 0.3)
    }

    /// The line on screen while you write is cut into short pieces as the points come: it must be the finished line.
    func testTheLineBeingWrittenIsTheFinishedOne() throws {
        let pts = (0..<90).map { i -> (Double, Double) in
            let k = Double(i)
            return (20 + k * 1.7, 50 + sin(k / 6) * 22)
        }
        for even in [true, false] {
            let s = line(pts, width: 3, pressure: { 0.5 + 0.35 * sin(Double($0) / 9) }, np: even)
            let done = try picture { InkCurve.draw(s, color: black, in: $0) }
            var live = InkCurve.Runs(width: s.width, even: even, most: 24)
            for n in 1...s.pointCount { live.add(upTo: n) { s.points[$0 * 3 + 2] } }
            XCTAssertTrue(live.list.allSatisfy { $0.to - $0.from <= 24 })
            XCTAssertEqual(live.list.last?.to, s.pointCount - 1)
            XCTAssertEqual(InkCurve.runs(s).count == 1, even)
            if even { XCTAssertEqual(live.list.count, 4) }
            let now = try picture { ctx in
                ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setStrokeColor(black)
                for r in live.list { ctx.setLineWidth(CGFloat(r.width)); ctx.addPath(InkCurve.path(s.points, from: r.from, to: r.to)); ctx.strokePath() }
            }
            // only the soft edges at the joints may differ
            let far = zip(done.px, now.px).filter { abs(Int($0) - Int($1)) > 20 }.count
            XCTAssertLessThan(far, 200, "pixels that differ")
        }
    }

    func testTheBoxHoldsTheWholeLine() throws {
        let s = line([(60, 50), (100, 20), (140, 80), (150, 22), (60, 60)], width: 10, pressure: { _ in 1 })
        let b = InkCurve.box(s)
        let p = try picture { InkCurve.draw(s, color: black, in: $0) }
        for x in stride(from: 0.0, to: 200, by: 1) { for y in stride(from: 0.0, to: 100, by: 1) where p.dark(x, y) > 0 {
            XCTAssertTrue(b.contains(CGPoint(x: x, y: y)), "ink at \(x), \(y) is outside \(b)")
        } }
        XCTAssertTrue(InkCurve.box(line([(1, 1), (1e300, 5)])).isNull, "a broken place is not drawn")
        XCTAssertTrue(InkCurve.box(line([(1, .nan), (2, 3)])).isNull)
    }

    // MARK: writing

    /// A slow line by a pen that trembles comes out smoother, and in the right place.
    func testATremblingPenWritesASmoothLine() {
        var w = InkWriter(zoom: 1)
        var seed: UInt64 = 7
        func shake() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) - 0.5 }
        var rough = 0.0, before: (Double, Double)?
        for i in 0..<240 {
            let x = 20 + Double(i) * 0.5, y = 50 + shake() * 1.2
            w.add(x: x, y: y, t: Double(i) / 120)
            if let b = before { rough += abs(y - b.1) }
            before = (x, y)
        }
        w.end()
        var smooth = 0.0
        for i in 1..<w.count { smooth += abs(w.points[i * 3 + 1] - w.points[i * 3 - 2]) }
        XCTAssertLessThan(smooth, rough * 0.35, "rough \(rough), smooth \(smooth)")
        for i in 0..<w.count { XCTAssertEqual(w.points[i * 3 + 1], 50, accuracy: 0.7) }
        XCTAssertEqual(w.points[w.points.count - 3], 20 + 239 * 0.5, accuracy: 0.02, "it ends where the pen left")
    }

    /// Quick writing keeps its shape: the line passes close to every place the pen was.
    func testQuickLettersKeepTheirShape() {
        var w = InkWriter(zoom: 1.3)
        var way: [(Double, Double)] = []
        for i in 0..<60 {
            let a = Double(i) / 60 * 4 * .pi
            way.append((100 + Double(i) * 0.6 + 7 * cos(a), 100 + 7 * sin(a)))
            w.add(x: way[i].0, y: way[i].1, t: Double(i) / 120)
        }
        w.end()
        let pts = w.points
        for q in way {
            var d = Double.infinity
            for i in 1..<w.count {
                let a = (pts[i * 3 - 3], pts[i * 3 - 2]), b = (pts[i * 3], pts[i * 3 + 1])
                let dx = b.0 - a.0, dy = b.1 - a.1, t = min(max(((q.0 - a.0) * dx + (q.1 - a.1) * dy) / max(dx * dx + dy * dy, 1e-9), 0), 1)
                d = min(d, hypot(q.0 - a.0 - t * dx, q.1 - a.1 - t * dy))
            }
            XCTAssertLessThan(d, 1.6, "the line is far from \(q)")
        }
    }

    func testATapIsADotAndAStillPenIsSeen() {
        var tap = InkWriter(zoom: 1)
        tap.add(x: 10, y: 20, t: 0)
        tap.end()
        XCTAssertEqual(tap.points, [10, 20, 0.5, 10.05, 20, 0.5])
        var held = InkWriter(zoom: 1)
        for i in 0..<30 { held.add(x: 10 + Double(i) * 6, y: 20 + sin(Double(i)) * 5, t: Double(i) * 0.01) }
        for i in 1...30 { held.add(x: 184 + (i % 2 == 0 ? 0.3 : -0.3), y: 20, t: 0.29 + Double(i) * 0.02) }
        held.end()
        XCTAssertTrue(InkShapes.heldStillAtEnd(held.raw))
        // broken numbers are passed over
        held.add(x: .nan, y: 1, t: 2)
        XCTAssertTrue(held.points.allSatisfy(\.isFinite))
    }

    // MARK: the eraser

    func testTheEraserTakesOnlyWhatItTouches() throws {
        let s = line([(0, 50), (100, 50), (200, 50)], width: 4)
        XCTAssertTrue(InkEraser.touches(s, x: 50, y: 57, radius: 6))
        XCTAssertFalse(InkEraser.touches(s, x: 50, y: 70, radius: 6))
        XCTAssertNil(InkEraser.split(s, x: 50, y: 70, radius: 6))
        // a line of three points loses just the piece under the eraser
        let parts = try XCTUnwrap(InkEraser.split(s, x: 60, y: 50, radius: 8))
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0].bounds.maxX, 50, accuracy: 2)
        XCTAssertEqual(parts[1].bounds.minX, 70, accuracy: 2)
        XCTAssertEqual(parts[1].bounds.maxX, 200)
        XCTAssertEqual(Set(parts.map(\.id)).union([s.id]).count, 3, "each part is a stroke of its own")
        XCTAssertEqual(parts[0].width, 4)
        // a ruler line stays straight
        let ruler = try XCTUnwrap(InkEraser.split(line([(0, 0), (90, 90)], straight: true), x: 45, y: 45, radius: 5))
        XCTAssertEqual(ruler.count, 2)
        XCTAssertTrue(ruler.allSatisfy { p in p.straight && stride(from: 0, to: p.points.count, by: 3).allSatisfy { abs(p.points[$0] - p.points[$0 + 1]) < 0.02 } })
        // a dot goes entirely
        XCTAssertEqual(InkEraser.split(line([(10, 10), (10.05, 10)]), x: 12, y: 10, radius: 6), [])
    }

    func testRubbingAllOfALineLeavesNothing() {
        let pts = (0...20).map { i -> (Double, Double) in (Double(i) * 8, 50 + sin(Double(i)) * 6) }
        var left = [line(pts, width: 3)]
        for x in stride(from: -10.0, to: 180, by: 4) {
            left = left.flatMap { s -> [Stroke] in InkEraser.split(s, x: x, y: 50, radius: 12) ?? [s] }
        }
        XCTAssertEqual(left, [])
    }

    // MARK: changing strokes

    func testStrokesAreMovedAndGrow() {
        var s = Stroke(id: "a", tool: .pen, color: "auto", width: 2, points: [10, 20, 0.5, 30, 40, 0.7], extra: ["later": "kept"])
        s = s.moved(by: CGAffineTransform(scaleX: 2, y: 2).concatenating(CGAffineTransform(translationX: 100, y: 0)))
        XCTAssertEqual(s.points, [120, 40, 0.5, 160, 80, 0.7])
        XCTAssertEqual(s.width, 4)
        XCTAssertEqual(s.id, "a")
        XCTAssertEqual(s.extra["later"], "kept")
        XCTAssertNotEqual(s.copied().id, "a")
        XCTAssertEqual(s.places, [P(120, 40), P(160, 80)])
        // turning keeps the thickness
        XCTAssertEqual(s.moved(by: CGAffineTransform(rotationAngle: 1)).width, 4)
        let side = Stroke.shape([P(0, 0), P(10, 0)], tool: .pen, color: "#ff0000", width: 3)
        XCTAssertTrue(side.straight && side.noPressure)
        XCTAssertFalse(Stroke.shape(InkShapes.shape(.ellipse, from: P(0, 0), to: P(9, 9))[0], tool: .hl, color: "auto", width: 3).straight)
    }

    // MARK: pages as text

    func testPageTextIsTheSameJSON() throws {
        let web = #"""
        {"id":"lq9x2abc1234","updatedAt":1733800123456,"dev":"web-ab12","paper":{"rule":"grid-small","a4":true,"bg":null},
         "blocks":[{"id":"b1","x":104,"y":150.5,"html":"<h1>Ohm \"قانون\"</h1>\n<p>\\ V = IR</p>"}],"images":[],"pdfs":[],
         "strokes":[{"id":"s1","t":"pen","c":"auto","w":2.5,"p":[10,20,0.5,30.25,-40.07,0.75,0,-0.5,1]},
                    {"id":"قلم\"2","t":"hl","c":"#ffe14d","w":18.123456,"p":[0.000012,1e20,0.333333333333,100,0,0.5],"s":1,"np":1,"later":{"a":[1,true,null,"x"]}}],
         "tl":["b-plane"]}
        """#
        let d = try XCTUnwrap(Doc.from(JSON.parse(Data(web.utf8))))
        let t = PageText()
        XCTAssertEqual(try JSON.parse(t.data(d)), try JSON.parse(d.json.data()))
        XCTAssertEqual(try JSON.parse(t.data(d)), try JSON.parse(d.json.data()), "the second time from what was kept")
        XCTAssertEqual(t.made, 2, "each stroke's text is made once")
        var e = d
        e.strokes[0].points[0] = 11
        e.raw["paper"] = .object(["rule": "none"])
        e.strokes.append(Stroke(tool: .pen, color: "auto", width: 2, points: [1, 2, 0.5]))
        XCTAssertEqual(try JSON.parse(t.data(e)), try JSON.parse(e.json.data()), "a changed stroke is written as it is now")
        XCTAssertEqual(t.made, 4)
        e.strokes = []
        XCTAssertEqual(try JSON.parse(t.data(e)), try JSON.parse(e.json.data()))
    }

    func testNumbersAreExact() throws {
        for v in [0, 1, -1, 0.1, 0.07, -0.07, 12.3, 12.34, 99.99, 100, 123456.78, 0.005, 1.0 / 3, 1e-9, 1e15, 1e21, -4.2e-7, 2.675, .greatestFiniteMagnitude] {
            var out: [UInt8] = []
            PageText.number(v, into: &out)
            XCTAssertEqual(try JSON.parse(Data(out)).double, v, String(decoding: out, as: UTF8.self))
        }
    }

    /// Saving a big page again after one more stroke costs next to nothing (it was hundreds of ms of processor time).
    func testABigPageIsWrittenQuickly() throws {
        var d = Doc(id: "big", device: "t")
        d.strokes = (0..<3000).map { k -> Stroke in
            let left = Double(k % 60) * 70, top = Double(k / 60) * 60
            let pts = (0..<60).map { i -> (Double, Double) in
                (InkCurve.round2(left + Double(i) * 1.57), InkCurve.round2(top + sin(Double(i) / 5) * 8))
            }
            return line(pts, width: 3)
        }
        func time(_ f: () throws -> Void) rethrows -> Double { let t = Date(); try f(); return Date().timeIntervalSince(t) }
        let t = PageText()
        let old = try time { _ = try d.json.data() }
        let first = try time { _ = try t.data(d) }
        d.strokes.append(line([(1, 2), (3, 4)]))
        let again = try time { _ = try t.data(d) }
        print("PERF: a page of 3000 strokes as text: before \(old) s, now \(first) s, saved again \(again) s")
        XCTAssertLessThan(again, old / 4)
    }
}
