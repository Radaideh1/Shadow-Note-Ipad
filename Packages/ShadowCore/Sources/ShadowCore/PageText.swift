import Foundation

/// Pages as the text of their files and of what is sent to the server.
///
/// The whole page is written every time you pause, and a page of ink is hundreds of thousands of numbers: making all
/// that text again was much of what kept the processor busy while you wrote. Now every stroke's text is made once and
/// kept while its page is open, so a save costs only the strokes that are new.
public final class PageText: @unchecked Sendable {
    private struct Kept { var stroke: Stroke; var text: [UInt8] }
    private struct Page { var strokes: [String: Kept] = [:]; var fields: [String: (JSON, [UInt8])] = [:] }

    private let lock = NSLock()
    /// the last two pages written (two can be open side by side)
    private var pages: [String: Page] = [:]
    private var order: [String] = []
    /// strokes whose text was made (for the tests)
    private(set) var made = 0

    public init() {}

    /// The page as JSON: the same as `doc.json.data()`.
    public func data(_ d: Doc) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let id = d.id
        let old = pages[id] ?? Page()
        var new = Page()
        new.strokes.reserveCapacity(d.strokes.count)
        var out: [UInt8] = []
        out.reserveCapacity(old.strokes.values.reduce(4096) { $0 + $1.text.count + 1 })
        out.append(UInt8(ascii: "{"))
        for (k, v) in d.raw where k != "strokes" {
            Self.string(k, into: &out)
            out.append(UInt8(ascii: ":"))
            // (comparing costs nothing when the value is the very same one: pictures are megabytes of text)
            if let f = old.fields[k], f.0 == v {
                out.append(contentsOf: f.1)
                new.fields[k] = f
            } else {
                let t = [UInt8](try v.data())
                out.append(contentsOf: t)
                if t.count > 2000, t.count < 8_000_000 { new.fields[k] = (v, t) }
            }
            out.append(UInt8(ascii: ","))
        }
        out.append(contentsOf: #""strokes":["#.utf8)
        var first = true
        for s in d.strokes {
            if first { first = false } else { out.append(UInt8(ascii: ",")) }
            if let k = old.strokes[s.id], k.stroke == s {
                out.append(contentsOf: k.text)
                new.strokes[s.id] = k
            } else {
                let t = try Self.text(s)
                made += 1
                out.append(contentsOf: t)
                new.strokes[s.id] = Kept(stroke: s, text: t)
            }
        }
        out.append(contentsOf: "]}".utf8)
        pages[id] = new
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > 2 { pages[order.removeFirst()] = nil }
        return Data(out)
    }

    /// Forget what is kept (iOS is short of memory).
    public func clear() { lock.lock(); pages = [:]; order = []; lock.unlock() }

    static func text(_ s: Stroke) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(s.points.count * 6 + 80)
        out.append(contentsOf: #"{"id":"#.utf8); string(s.id, into: &out)
        out.append(contentsOf: #","t":""#.utf8); out.append(contentsOf: s.tool.rawValue.utf8)
        out.append(contentsOf: #"","c":"#.utf8); string(s.color, into: &out)
        out.append(contentsOf: #","w":"#.utf8); number(s.width, into: &out)
        out.append(contentsOf: #","p":["#.utf8)
        for (i, v) in s.points.enumerated() {
            if i > 0 { out.append(UInt8(ascii: ",")) }
            number(v, into: &out)
        }
        out.append(UInt8(ascii: "]"))
        if s.straight { out.append(contentsOf: #","s":1"#.utf8) }
        if s.noPressure { out.append(contentsOf: #","np":1"#.utf8) }
        for (k, v) in s.extra where !Stroke.known.contains(k) {
            out.append(UInt8(ascii: ","))
            string(k, into: &out)
            out.append(UInt8(ascii: ":"))
            out.append(contentsOf: try v.data())
        }
        out.append(UInt8(ascii: "}"))
        return out
    }

    /// A number, exactly. Nearly all of them have at most two places behind the point, and those are written by hand.
    static func number(_ v: Double, into out: inout [UInt8]) {
        guard v.isFinite else { out.append(UInt8(ascii: "0")); return }
        let h = (v * 100).rounded()
        guard abs(h) < 1e15, h / 100 == v else { out.append(contentsOf: "\(v)".utf8); return }
        var n = Int(h)
        if n < 0 { out.append(UInt8(ascii: "-")); n = -n }
        let part = n % 100
        var whole = n / 100
        if whole == 0 { out.append(48) } else {
            let start = out.count
            while whole > 0 { out.append(UInt8(48 + whole % 10)); whole /= 10 }
            out[start...].reverse()
        }
        guard part > 0 else { return }
        out.append(UInt8(ascii: "."))
        out.append(UInt8(48 + part / 10))
        if part % 10 > 0 { out.append(UInt8(48 + part % 10)) }
    }

    /// A text in quotes.
    static func string(_ s: String, into out: inout [UInt8]) {
        let u = s.utf8
        if u.allSatisfy({ $0 >= 0x20 && $0 < 0x7f && $0 != UInt8(ascii: "\"") && $0 != UInt8(ascii: "\\") }) {
            out.append(UInt8(ascii: "\""))
            out.append(contentsOf: u)
            out.append(UInt8(ascii: "\""))
        } else if let d = try? JSON.string(s).data() {
            out.append(contentsOf: d)
        } else {
            out.append(contentsOf: "\"\"".utf8)
        }
    }
}
