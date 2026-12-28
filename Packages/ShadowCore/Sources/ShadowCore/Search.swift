import Foundation

/// Search in the titles and the typed text of all books.
///
/// The words of every page are read once, when the search opens; only they are kept (a page's pictures are big).
/// Arabic is compared without its small marks, and letters often written for one another count as the same.
public struct SearchIndex: Sendable {
    /// One title or one text box.
    public struct Entry: Sendable {
        /// the page, section or book
        public let item: String
        /// the text box (nil: the title)
        public let block: String?
        public let text: String
        /// the titles from the bag down
        public let path: String
        let plain: String

        public init(item: String, block: String?, text: String, path: String) {
            self.item = item; self.block = block; self.text = text; self.path = path
            plain = SearchIndex.fold(text)
        }
    }

    public struct Hit: Identifiable, Equatable, Sendable {
        public let item: String
        public let block: String?
        public let snippet: String
        public let path: String
        public var id: String { item + "|" + (block ?? "") }
    }

    public static let most = 200
    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func add(_ e: [Entry]) { entries += e }

    /// Everything that contains the words of `query`, titles first. Stops early when the task is cancelled.
    public func find(_ query: String) -> [Hit] {
        let want = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !want.isEmpty else { return [] }
        var out: [Hit] = []
        for titles in [true, false] {
            for e in entries where (e.block == nil) == titles {
                if Task.isCancelled { return [] }
                guard let r = e.plain.range(of: want, options: .literal) else { continue }
                let before = e.plain.unicodeScalars.distance(from: e.plain.startIndex, to: r.lowerBound)
                out.append(Hit(item: e.item, block: e.block, snippet: Self.snippet(e.text, before: before), path: e.path))
                if out.count >= Self.most { return out }
            }
        }
        return out
    }

    /// About 90 letters of the text as it was written, from a little before the match.
    /// `before`: how many letters of the folded text stand before it.
    static func snippet(_ text: String, before: Int) -> String {
        let s = Array(text.unicodeScalars)
        var folded = 0, at = 0
        while at < s.count, folded < before { folded += foldedScalars(s[at]).count; at += 1 }
        // (marks that were left out stand with the letter before them)
        while at < s.count, foldedScalars(s[at]).isEmpty { at += 1 }
        var from = max(0, at - 30)
        while from > 0, foldedScalars(s[from]).isEmpty { from -= 1 }
        let to = min(s.count, from + 90)
        var v = String.UnicodeScalarView()
        v.append(contentsOf: s[from..<to])
        let words = String(v).simplified
        return (from > 0 ? "…" : "") + words + (to < s.count ? "…" : "")
    }

    /// The form that is compared: small letters, no Arabic marks or stretching, one alef, one yeh, one heh.
    static func fold(_ s: String) -> String {
        var v = String.UnicodeScalarView()
        for u in s.unicodeScalars { v.append(contentsOf: foldedScalars(u)) }
        return String(v)
    }

    private static func foldedScalars(_ u: Unicode.Scalar) -> [Unicode.Scalar] {
        switch u.value {
        case 0x41...0x5A: return [Unicode.Scalar(u.value + 32)!]
        case 0x00...0x7F: return [u]
        case 0x064B...0x065F, 0x0670, 0x0640, 0x0610...0x061A, 0x06D6...0x06DC, 0x200B...0x200F: return []
        case 0x0622, 0x0623, 0x0625, 0x0671: return ["\u{0627}"]
        case 0x0649: return ["\u{064A}"]
        case 0x0629: return ["\u{0647}"]
        case 0x00A0: return [" "]
        case 0x0600...0x06FF: return [u]
        default: return Array(u.properties.lowercaseMapping.unicodeScalars)
        }
    }

    /// The words of a text box, tables too; lines and cells are parted by a space.
    public static func words(html: String) -> String {
        var out = ""
        func walk(_ n: HTMLNode) {
            if n.tag.isEmpty { out += n.text; return }
            let apart = HTML.blocks.contains(n.tag) || ["td", "th", "tr", "br"].contains(n.tag)
            if apart { out += " " }
            n.kids.forEach(walk)
            if apart { out += " " }
        }
        walk(HTML.parse(html))
        return out.simplified
    }

    public static func entries(page id: String, blocks: [JSON], path: String) -> [Entry] {
        blocks.compactMap { b in
            guard let html = b["html"]?.string, !html.isEmpty else { return nil }
            let t = words(html: html)
            return t.isEmpty ? nil : Entry(item: id, block: b["id"]?.string ?? "", text: t, path: path)
        }
    }
}

extension Library {
    /// The titles of all books, sections and pages that are there, in the lists' order (nothing in the Recycle bin,
    /// nor in something that is), and the pages to read the text of.
    public func searchTitles() -> (titles: [SearchIndex.Entry], pages: [(id: String, path: String)]) {
        var titles: [SearchIndex.Entry] = [], pages: [(id: String, path: String)] = []
        func walk(_ parent: String?, _ above: String, _ depth: Int) {
            guard depth < 64 else { return }
            for it in children(of: parent) {
                let name = it.title.isEmpty ? "Untitled" : it.title
                let path = above.isEmpty ? name : above + " › " + name
                if it.type == .book || it.type == .section || it.type == .page {
                    titles.append(SearchIndex.Entry(item: it.id, block: nil, text: it.title, path: path))
                }
                if it.type == .page { pages.append((it.id, path)) }
                walk(it.id, path, depth + 1)
            }
        }
        walk(nil, "", 0)
        return (titles, pages)
    }
}
