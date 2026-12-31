import XCTest
@testable import ShadowCore

final class GeometryTests: XCTestCase {
    func doc(_ s: String) -> Doc { Doc.from(try! JSON.parse(Data(s.utf8)))! }

    func testANormalPageIsSixByThreeA4() {
        let g = PageGeometry(doc: doc(#"{"id":"p","paper":{"orient":"p"},"strokes":[]}"#), isPDFPage: false)
        XCTAssertEqual(g.width, 6 * 794)
        XCTAssertEqual(g.height, 3 * 1123)
        XCTAssertEqual(g.columns, 6)
        XCTAssertEqual(g.rows, 3)
        XCTAssertEqual(g.cellNumber(column: 0, row: 0), 1)
        XCTAssertEqual(g.cellNumber(column: 0, row: 1), 2)
        XCTAssertEqual(g.cellNumber(column: 1, row: 0), 4)
    }

    func testLandscapeSwapsTheCells() {
        let g = PageGeometry(doc: doc(#"{"id":"p","paper":{"orient":"l"},"strokes":[]}"#), isPDFPage: false)
        XCTAssertEqual(g.width, 6 * 1123)
        XCTAssertEqual(g.height, 3 * 794)
    }

    func testOlderNotesFurtherOutGrowTheBoard() {
        let g = PageGeometry(doc: doc(#"{"id":"p","paper":{},"strokes":[{"id":"s","t":"pen","c":"auto","w":2,"p":[7000,100,0.5,7100,120,0.5]}]}"#), isPDFPage: false)
        XCTAssertEqual(g.width, 9 * 794)
        XCTAssertEqual(g.height, 3 * 1123)
    }

    func testPDFPagesAreStackedLikeTheWebApp() {
        let d = doc(#"{"id":"p","paper":{},"strokes":[],"pdfs":[{"id":"x","file":"f1","name":"a.pdf","x":40,"y":110,"w":794,"pages":[[595,842],[842,595]]}]}"#)
        let g = PageGeometry(doc: d, isPDFPage: true)
        XCTAssertTrue(g.isPDF)
        XCTAssertEqual(g.pdfPages.count, 2)
        XCTAssertEqual(g.pdfPages[0].y, 110)
        XCTAssertEqual(g.pdfPages[0].h, 842 * 794 / 595, accuracy: 0.001)
        XCTAssertEqual(g.pdfPages[1].y, 110 + 842 * 794 / 595 + 22, accuracy: 0.001)
        XCTAssertEqual(g.width, 40 * 2 + 794)
        // inside a normal page a PDF has a 36-unit title bar above it
        let g2 = PageGeometry(doc: d, isPDFPage: false)
        XCTAssertEqual(g2.pdfPages[0].y, 146)
        XCTAssertFalse(g2.isPDF)
    }

    func testRulesAndColours() {
        XCTAssertEqual(Paper.rule("grid-small"), Paper.Rule(spacing: 16, kind: .grid))
        XCTAssertEqual(Paper.rule(nil), Paper.Rule(spacing: 28, kind: .lines))
        XCTAssertEqual(Paper.rule("nonsense").spacing, 28)
        XCTAssertGreaterThan(Paper.lightness("#ffffff"), 0.9)
        XCTAssertLessThan(Paper.lightness("#101012"), 0.1)
    }
}

final class ExportTests: XCTestCase {
    private func doc() -> Doc { Doc(id: "d", device: "t") }

    func testOnlyPagesWithWritingInColumnOrder() {
        var d = doc()
        // something on A4 1 (top-left), A4 5 (column 2, middle) and A4 3 (column 1, bottom)
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [100, 100, 0.5, 200, 120, 0.5]),
                     Stroke(tool: .pen, color: "auto", width: 3, points: [900, 1300, 0.5, 950, 1350, 0.5]),
                     Stroke(tool: .pen, color: "auto", width: 3, points: [300, 2400, 0.5, 320, 2500, 0.5])]
        let g = PageGeometry(doc: d, isPDFPage: false)
        let cells = g.exportCells(doc: d)
        XCTAssertEqual(cells.map(\.number), [1, 3, 5], "down each column first: 1 2 3 / 4 5 6")
        XCTAssertEqual(cells[0].pointWidth, 595.28); XCTAssertEqual(cells[0].pointHeight, 841.89)
        XCTAssertEqual(cells[2].x, 794); XCTAssertEqual(cells[2].y, 1123)
    }

    func testAStrokeAcrossTwoPagesPrintsBoth() {
        var d = doc()
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [700, 100, 0.5, 900, 100, 0.5])]
        XCTAssertEqual(PageGeometry(doc: d, isPDFPage: false).exportCells(doc: d).map(\.number), [1, 4])
    }

    func testEmptyTextIsLeftOut() {
        var d = doc()
        d.raw["blocks"] = .array([.object(["id": "a", "x": 100, "y": 100, "w": 300, "html": "<p> </p>"]),
                                  .object(["id": "b", "x": 900, "y": 100, "w": 300, "html": "<p>Hi</p>"])])
        XCTAssertEqual(PageGeometry(doc: d, isPDFPage: false).exportCells(doc: d).map(\.number), [4])
        // broken sizes (far too big for a whole number) do not stop the app
        d.strokes += [Stroke(tool: .pen, color: "auto", width: 2, points: [1e300, 1e300, 0.5, 2e300, 2e300, 0.5]),
                      Stroke(tool: .pen, color: "auto", width: 2, points: [-1e300, 10, 0.5, -1e200, 20, 0.5])]
        XCTAssertEqual(PageGeometry(doc: d, isPDFPage: false).exportCells(doc: d).map(\.number), [4])
    }

    func testAPDFPagePrintsAllItsPagesAtTheirOwnSize() {
        var d = doc()
        d.raw["pdfs"] = .array([Library.pdfEntry(fileId: "f1", name: "L", x: 40, y: 110, w: 794, pages: [[612, 792], [842, 595]])])
        let cells = PageGeometry(doc: d, isPDFPage: true).exportCells(doc: d)
        XCTAssertEqual(cells.map(\.number), [1, 2])
        XCTAssertEqual(cells[1].pointWidth, 842); XCTAssertEqual(cells[1].pointHeight, 595)
        XCTAssertTrue(cells.allSatisfy(\.isPDFPage))
    }

    func testColoursOnWhitePaper() {
        let white = Paper.printColor(0.95, 0.95, 0.95)
        XCTAssertEqual(white.0, 29 / 255, accuracy: 0.001)
        let red = Paper.printColor(0.9, 0.33, 0.29)
        XCTAssertEqual(red.0, 0.9, accuracy: 0.001, "strong colours stay")
        let pale = Paper.printColor(1, 0.9, 0.95)
        XCTAssertLessThan(pale.0, 0.6, "very light colours get darker")
        let yellow = Paper.printColor(1, 0.88, 0.3)
        XCTAssertEqual(yellow.1, 0.88, accuracy: 0.001, "a yellow highlighter stays yellow")
    }
}
