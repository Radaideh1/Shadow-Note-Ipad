import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
public typealias InkColor = UIColor
#else
import AppKit
public typealias InkColor = NSColor
#endif

/// Colours as they are saved (`#rrggbb`) and as the screen needs them.
public enum InkConvert {
    public static func color(hex: String) -> InkColor? {
        guard let (r, g, b) = Paper.rgb(hex) else { return nil }
        return InkColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
    }

    /// 0…1 sRGB components.
    public static func components(_ c: InkColor) -> (Double, Double, Double)? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        #else
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        s.getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        let f = { (v: CGFloat) in min(max(Double(v), 0), 1) }
        return (f(r), f(g), f(b))
    }

    public static func hex(_ c: InkColor) -> String {
        guard let (r, g, b) = components(c) else { return "#000000" }
        func two(_ v: Double) -> String {
            let s = String(Int((v * 255).rounded()), radix: 16)
            return s.count == 1 ? "0" + s : s
        }
        return "#" + two(r) + two(g) + two(b)
    }
}
