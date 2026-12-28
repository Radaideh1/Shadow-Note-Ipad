import XCTest
@testable import ShadowCore

final class InkShapesTests: XCTestCase {
    typealias P = InkShapes.P

    func testShapes() {
        let a = P(100, 100), b = P(300, 200)
        XCTAssertEqual(InkShapes.shape(.line, from: a, to: b), [[a, b]])
        let rect = InkShapes.shape(.rectangle, from: b, to: a)
        XCTAssertEqual(rect.count, 4)
        XCTAssertEqual(rect[0], [P(100, 100), P(300, 100)])
        XCTAssertEqual(rect[2], [P(300, 200), P(100, 200)])
        let arrow = InkShapes.shape(.arrow, from: a, to: b)
        XCTAssertEqual(arrow.count, 3)
        XCTAssertEqual(arrow[1].last, b)
        XCTAssertEqual(arrow[2].last, b)
        // the head points back towards the start
        XCTAssertLessThan(arrow[1][0].x, b.x)
        let ell = InkShapes.shape(.ellipse, from: a, to: b)[0]
        XCTAssertEqual(ell.first!.x, ell.last!.x, accuracy: 0.001)
        let bb = InkShapes.bounds(ell)
        XCTAssertEqual(bb.minX, 100, accuracy: 0.5); XCTAssertEqual(bb.maxX, 300, accuracy: 0.5)
        XCTAssertEqual(bb.minY, 100, accuracy: 0.5); XCTAssertEqual(bb.maxY, 200, accuracy: 0.5)
    }

    func testHoldingStillAtTheEndStraightens() {
        var pts: [P] = []
        for i in 0..<30 { pts.append(P(Double(i) * 6, sin(Double(i)) * 5, Double(i) * 0.01)) }
        let end = pts.last!
        XCTAssertFalse(InkShapes.heldStillAtEnd(pts), "a normal stroke is left alone")
        // then the pen rests for half a second, trembling a little
        for k in 1...30 { pts.append(P(end.x + (k % 2 == 0 ? 1 : -1), end.y + 0.5, end.t + Double(k) * 0.02)) }
        XCTAssertTrue(InkShapes.heldStillAtEnd(pts))
        XCTAssertEqual(InkShapes.straight(pts).count, 2)
        // a tiny tap is never straightened
        XCTAssertFalse(InkShapes.heldStillAtEnd([P(0, 0, 0), P(1, 1, 0.3), P(1, 1, 0.9)]))
    }

    /// Drawn by hand: a little shaky, and held still at the end.
    private func drawn(_ corners: [P], closed: Bool = true, shake: Double = 2.5) -> [P] {
        var out: [P] = []
        let c = closed ? corners + [corners[0]] : corners
        for i in 1..<c.count {
            for k in 0..<25 {
                let f = Double(k) / 25, n = Double(out.count)
                out.append(P(c[i - 1].x + (c[i].x - c[i - 1].x) * f + sin(n * 0.9) * shake, c[i - 1].y + (c[i].y - c[i - 1].y) * f + cos(n * 0.7) * shake, n * 0.01))
            }
        }
        let e = P(c[c.count - 1].x + 5, c[c.count - 1].y + 4), t = Double(out.count) * 0.01
        for k in 0..<30 { out.append(P(e.x + (k % 2 == 0 ? 0.7 : -0.7), e.y, t + Double(k) * 0.02)) }
        return out
    }

    private func round(_ rx: Double, _ ry: Double, turn: Double = 0) -> [P] {
        (0..<40).map { i in
            let a = Double(i) / 40 * 2 * .pi - 1, x = rx * cos(a), y = ry * sin(a)
            return P(300 + x * cos(turn) - y * sin(turn), 300 + x * sin(turn) + y * cos(turn))
        }
    }

    func testPerfectShapes() throws {
        // a line
        let line = try XCTUnwrap(InkShapes.perfect(drawn([P(10, 10), P(200, 60)], closed: false)))
        XCTAssertEqual(line.count, 1); XCTAssertEqual(line[0].count, 2)

        // a circle, also a small one, and an ellipse, upright and leaning
        for r in [30.0, 120] {
            let c = try XCTUnwrap(InkShapes.perfect(drawn(round(r, r * 1.07), shake: r * 0.02)))
            XCTAssertEqual(c.count, 1, "circle \(r)")
            let b = InkShapes.bounds(c[0])
            XCTAssertEqual(b.maxX - b.minX, b.maxY - b.minY, accuracy: 1)
            XCTAssertEqual(b.maxX - b.minX, r * 2, accuracy: r * 0.25)
        }
        let flat = try XCTUnwrap(InkShapes.perfect(drawn(round(150, 70))))
        XCTAssertEqual(flat.count, 1)
        XCTAssertGreaterThan(InkShapes.bounds(flat[0]).maxX - InkShapes.bounds(flat[0]).minX, 280)
        XCTAssertEqual(InkShapes.perfect(drawn(round(150, 70, turn: 0.7)))?.count, 1)

        // a crooked square, begun at a corner or in the middle of a side
        let crooked = [P(100, 104), P(204, 98), P(208, 203), P(97, 199)]
        for c in [crooked, [P(152, 101)] + crooked[1...] + [crooked[0]]] {
            let s = try XCTUnwrap(InkShapes.perfect(drawn(c)))
            XCTAssertEqual(s.count, 4)
            let l = s.map { InkShapes.length($0) }
            for v in l { XCTAssertEqual(v, l[0], accuracy: 0.01, "all sides the same") }
            for e in s { XCTAssertTrue(abs(e[0].x - e[1].x) < 0.01 || abs(e[0].y - e[1].y) < 0.01, "upright") }
        }
        // a rectangle stays longer than it is high; one that leans keeps leaning, with right angles
        let r = try XCTUnwrap(InkShapes.perfect(drawn([P(100, 100), P(320, 106), P(318, 198), P(98, 202)])))
        XCTAssertEqual(r.count, 4)
        XCTAssertGreaterThan(InkShapes.length(r[0]), InkShapes.length(r[1]) * 1.8)
        let lean = try XCTUnwrap(InkShapes.perfect(drawn([P(200, 100), P(340, 180), P(290, 266), P(150, 186)])))
        XCTAssertEqual(lean.count, 4)
        let u = (lean[0][1].x - lean[0][0].x, lean[0][1].y - lean[0][0].y), v = (lean[1][1].x - lean[1][0].x, lean[1][1].y - lean[1][0].y)
        XCTAssertEqual(u.0 * v.0 + u.1 * v.1, 0, accuracy: 0.01)
        XCTAssertGreaterThan(abs(u.1), 20)

        // a triangle, its bottom level
        let t = try XCTUnwrap(InkShapes.perfect(drawn([P(200, 100), P(290, 250), P(110, 244)])))
        XCTAssertEqual(t.count, 3)
        XCTAssertTrue(t.contains { abs($0[0].y - $0[1].y) < 0.01 })
    }

    func testWritingIsNoShape() {
        // a wave, an open curve, an S and a zigzag stay as they were drawn, also with the switch on
        let wave = (0..<40).map { P(Double($0) * 6, 100 + 30 * sin(Double($0) * 0.4)) }
        let bow = (0..<30).map { P(200 + 80 * cos(Double($0) * 0.1), 200 + 80 * sin(Double($0) * 0.1)) }
        let s = (0..<40).map { P(200 + 40 * sin(Double($0) / 40 * 2 * .pi), 100 + Double($0) * 4) }
        for (i, c) in [wave, bow, s, [P(0, 0), P(40, 80), P(80, 0), P(120, 80)]].enumerated() {
            XCTAssertNil(InkShapes.perfect(drawn(c, closed: false, shake: 0.5)), "\(i)")
        }
        XCTAssertNil(InkShapes.perfect([])); XCTAssertNil(InkShapes.perfect([P(1, 1), P(2, 2)]))
    }

    func testScribbleIsRecognisedAndFindsWhatItCovers() {
        var scribble: [P] = []
        for i in 0..<12 { scribble.append(P(i % 2 == 0 ? 100 : 180, 300 + Double(i) * 2)) }
        XCTAssertTrue(InkShapes.isScribble(scribble))
        let word = (0..<10).map { P(110 + Double($0) * 6, 310) }
        let other = (0..<10).map { P(400 + Double($0) * 6, 310) }
        XCTAssertEqual(InkShapes.covered(by: scribble, strokes: [word, other]), [0])
        // a wavy line is not a scribble
        let wave = (0..<40).map { P(Double($0) * 8, 300 + sin(Double($0) / 2) * 10) }
        XCTAssertFalse(InkShapes.isScribble(wave))
        let straightish = (0..<20).map { P(Double($0) * 10, 50) }
        XCTAssertFalse(InkShapes.isScribble(straightish))
    }

    func testRulerSnapping() {
        // a horizontal ruler edge from (0,100) to (500,100)
        let e0 = P(0, 100), e1 = P(500, 100)
        let wobbly = [P(50, 92), P(120, 95), P(200, 90), P(260, 93)]
        let s = InkShapes.snap(wobbly, edge: e0, e1, reach: 20, offset: 2)
        XCTAssertNotNil(s)
        XCTAssertEqual(s![0].x, 50, accuracy: 0.001)
        XCTAssertEqual(s![1].x, 260, accuracy: 0.001)
        XCTAssertEqual(s![0].y, 98, accuracy: 0.001, "kept on the side where the pen was")
        XCTAssertEqual(s![1].y, 98, accuracy: 0.001)
        XCTAssertNil(InkShapes.snap([P(50, 40), P(200, 40)], edge: e0, e1, reach: 20, offset: 2), "too far from the ruler")
        // a ruler turned 90°
        let v = InkShapes.snap([P(105, 10), P(108, 200)], edge: P(100, 0), P(100, 400), reach: 20, offset: 0)
        XCTAssertEqual(v![0].x, 100, accuracy: 0.001)
        XCTAssertEqual(v![1].y, 200, accuracy: 0.001)
    }

    func testLassoTakesWhatIsMostlyInside() {
        let loop = [InkShapes.P(0, 0), InkShapes.P(100, 0), InkShapes.P(100, 100), InkShapes.P(0, 100)]
        let strokes = [
            [InkShapes.P(10, 10), InkShapes.P(50, 60)],
            [InkShapes.P(60, 50), InkShapes.P(400, 50)], // mostly outside
            [InkShapes.P(200, 200)],
            [InkShapes.P(50, 50)],
            [InkShapes.P(-10, 80), InkShapes.P(90, 80)], // a little outside
        ]
        XCTAssertEqual(InkShapes.lassoed(by: loop, strokes: strokes), [0, 3, 4])
        XCTAssertEqual(InkShapes.lassoed(by: [InkShapes.P(0, 0), InkShapes.P(9, 9)], strokes: strokes), [])
        XCTAssertEqual(InkShapes.nearest(200, 56, strokes: strokes, reach: 10), 1)
        XCTAssertNil(InkShapes.nearest(300, 300, strokes: strokes, reach: 10))
    }

    func testSelectionFrameFollowsTheInk() {
        let a = SelectionFrame(minX: 0, minY: 0, maxX: 100, maxY: 50)
        func check(_ b: SelectionFrame, _ p: CGPoint, _ x: Double, _ y: Double, line: UInt = #line) {
            let q = p.applying(b.transform(from: a))
            XCTAssertEqual(Double(q.x), x, accuracy: 0.001, line: line); XCTAssertEqual(Double(q.y), y, accuracy: 0.001, line: line)
        }
        check(a.moved(dx: 3.25, dy: -1), CGPoint(x: 1, y: 1), 4.25, 0)
        // the bottom-right corner pulled out: the top-left one stays
        let big = a.resized(corner: 2, from: (100, 50), to: (200, 100))
        check(big, .zero, 0, 0)
        check(big, CGPoint(x: 100, y: 50), 200, 100)
        // a quarter turn to the right about the middle: the top goes to the right
        check(a.turned(by: 90), CGPoint(x: 50, y: 0), 75, 25)
        let c = a.turned(by: 90).corners()[0]
        check(a.turned(by: 90), .zero, c.0, c.1)
        XCTAssertGreaterThan(a.resized(corner: 2, from: (100, 50), to: (0, 0)).scale, 0.05)
    }
}
