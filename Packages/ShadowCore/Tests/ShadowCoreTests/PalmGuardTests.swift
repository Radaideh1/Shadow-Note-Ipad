import XCTest
@testable import ShadowCore

final class PalmGuardTests: XCTestCase {
    func testNothingIsLeftOutWithoutAPen() {
        let g = PalmGuard()
        XCTAssertFalse(g.isPalm(x: 100, y: 100, radius: 20, at: 5))
        XCTAssertFalse(g.isPalm(x: 100, y: 100, radius: 80, at: 5), "a wide thumb counts when there is no pen")
    }

    func testTheHandIsLeftOutWhileWritingAndJustAfter() {
        var g = PalmGuard()
        g.penDown(x: 400, y: 400)
        XCTAssertTrue(g.isPalm(x: 40, y: 40, radius: 10, at: 1), "anywhere while the pen writes")
        g.penMoved(x: 450, y: 400)
        g.penUp(at: 10)
        XCTAssertTrue(g.isPalm(x: 40, y: 40, radius: 10, at: 10.2), "between two letters")
        // a moment later the other hand may scroll, the writing hand may still rest
        XCTAssertFalse(g.isPalm(x: 200, y: 300, radius: 20, at: 10.6))
        XCTAssertTrue(g.isPalm(x: 520, y: 520, radius: 20, at: 10.6))
        XCTAssertFalse(g.isPalm(x: 520, y: 520, radius: 20, at: 12), "a finger scrolls where you wrote")
        XCTAssertTrue(g.isPalm(x: 520, y: 520, radius: 60, at: 12), "a wide touch is still a hand")
        XCTAssertFalse(g.isPalm(x: 520, y: 520, radius: 60, at: 500), "the pen was put away long ago")
    }

    func testAFingerMovesThePageAsSoonAsThePenLifts() {
        var g = PalmGuard()
        g.penDown(x: 400, y: 400)
        XCTAssertFalse(g.mayMove(x: 100, y: 100, radius: 20, at: 9))
        g.penUp(at: 10)
        XCTAssertTrue(g.mayMove(x: 100, y: 100, radius: 20, at: 10.01))
        XCTAssertTrue(g.mayMove(x: 450, y: 500, radius: 25, at: 10.01), "also just below what you wrote")
        XCTAssertTrue(g.mayMove(x: 100, y: 100, radius: 60, at: 10.1), "a wide thumb beside the hand")
        XCTAssertFalse(g.mayMove(x: 450, y: 500, radius: 60, at: 10.1), "the hand itself")
        XCTAssertTrue(g.mayMove(x: 450, y: 500, radius: 60, at: 11.6), "but only for a moment")
    }

    func testWhereTheHandIsFollowsTheHold() {
        var g = PalmGuard()
        let tip = (x: 500.0, y: 500.0)
        // (right of and below the tip, then left of and below, then above on the right, then above on the left)
        let places = [(600.0, 640.0), (400.0, 640.0), (600.0, 360.0), (400.0, 360.0)]
        func under(_ h: PenHold) -> [Bool] { g.hold = h; return places.map { g.underHand(x: $0.0, y: $0.1, tip: tip) } }
        XCTAssertEqual(under(.rightBelow)[0], true); XCTAssertEqual(under(.rightBelow)[3], false)
        XCTAssertEqual(under(.leftBelow)[1], true); XCTAssertEqual(under(.leftBelow)[2], false)
        XCTAssertEqual(under(.rightAbove)[2], true); XCTAssertEqual(under(.rightAbove)[1], false)
        XCTAssertEqual(under(.leftAbove)[3], true); XCTAssertEqual(under(.leftAbove)[0], false)
        XCTAssertEqual(under(.rightSide)[0], true); XCTAssertEqual(under(.rightSide)[3], false)
        XCTAssertEqual(under(.leftSide)[1], true); XCTAssertEqual(under(.leftSide)[2], false)
        XCTAssertFalse(g.underHand(x: 500, y: 1200, tip: tip), "far away is not the hand")
    }
}
