import XCTest
@testable import ShadowCore

final class SearchTests: XCTestCase {
    private func index(_ html: String...) -> SearchIndex {
        var i = SearchIndex()
        i.add(SearchIndex.entries(page: "p", blocks: html.enumerated().map { .object(["id": .string("b\($0)"), "html": .string($1)]) }, path: "Bag › Page"))
        return i
    }

    func testWordsInBoxesAndTables() {
        let i = index("<h1>Ohm&amp;Co</h1><p>first</p><p>line</p>", "<p>x</p><table><tr><td>Voltage</td><td>Current</td></tr></table>")
        XCTAssertEqual(i.find("ohm&co").map(\.block), ["b0"])
        XCTAssertEqual(i.find("CURRENT").map(\.block), ["b1"])
        XCTAssertEqual(i.find("first line").count, 1)
        XCTAssertTrue(i.find("table").isEmpty, "no tags")
        XCTAssertTrue(i.find("  ").isEmpty)
    }

    func testArabicLettersInAllTheirForms() {
        let i = index("<p>قال أَحْمـــد إلى المدرسة</p>")
        for q in ["احمد", "أحمد", "أَحمد", "الي", "المدرسه"] { XCTAssertEqual(i.find(q).count, 1, q) }
        XCTAssertTrue(i.find("احمد")[0].snippet.contains("أَحْمـــد"), "shown as it was written")
    }

    func testTheSnippetBeginsALittleBefore() {
        let i = index("<p>" + String(repeating: "aَ ", count: 200) + "needle" + String(repeating: " b", count: 200) + "</p>")
        let s = i.find("NEEDLE")[0].snippet
        XCTAssertTrue(s.contains("needle")); XCTAssertTrue(s.hasPrefix("…") && s.hasSuffix("…"))
        XCTAssertLessThanOrEqual(s.unicodeScalars.count, 95)
        XCTAssertEqual(index("<p>needle</p>").find("needle")[0].snippet, "needle")
    }

    func testNotMoreThanTwoHundred() {
        var i = SearchIndex()
        i.add((0..<500).map { SearchIndex.Entry(item: "\($0)", block: nil, text: "same", path: "") })
        XCTAssertEqual(i.find("same").count, 200)
    }

    func testOnlyWhatIsThere() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-find-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = Library(store: try FileStore(root: dir))
        let bag = try lib.add(.bag, under: nil, title: "Bag"), book = try lib.add(.book, under: bag.id, title: "Book")
        let sec = try lib.add(.section, under: book.id, title: "Week"), page = try lib.add(.page, under: sec.id, title: "Ohm")
        var all = lib.searchTitles()
        XCTAssertEqual(all.titles.map(\.text), ["Book", "Week", "Ohm"])
        XCTAssertEqual(all.pages.map(\.path), ["Bag › Book › Week › Ohm"])
        var gone = try XCTUnwrap(lib.items[book.id]); gone.deleted = true; try lib.update(gone)
        all = lib.searchTitles()
        XCTAssertTrue(all.titles.isEmpty && all.pages.isEmpty, "a page in a deleted book: \(page.id)")
    }

    func testRulesBeginUnderTheTitle() {
        XCTAssertEqual(Paper.firstRule(headBottom: 98, spacing: 28), 4)
        XCTAssertEqual(Paper.firstRule(headBottom: 98, spacing: 98), 1)
        XCTAssertEqual(Paper.firstRule(headBottom: 170, spacing: 23.5), 8)
        XCTAssertEqual(Paper.firstRule(headBottom: 0, spacing: 28), 1)
    }
}
