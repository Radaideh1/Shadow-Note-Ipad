import Foundation

/// How you hold the pen: it says where your hand rests, seen from the pen's tip.
/// The names say which hand, and where the wrist is.
public enum PenHold: String, CaseIterable, Sendable {
    case rightAbove, rightSide, rightBelow, leftAbove, leftSide, leftBelow

    public var left: Bool { self == .leftAbove || self == .leftSide || self == .leftBelow }

    /// How far the hand is turned around the tip from the usual hold (wrist below), in degrees, for a right hand.
    /// A left hand is its mirror image.
    public var turn: Double {
        switch self {
        case .rightBelow, .leftBelow: return 0
        case .rightSide, .leftSide: return -42
        case .rightAbove, .leftAbove: return -120
        }
    }

    /// From the tip to the middle of the hand (x to the right, y down, length 1).
    public var direction: (x: Double, y: Double) {
        let a = (60 + turn) * Double.pi / 180
        return (left ? -cos(a) : cos(a), sin(a))
    }
}

/// Tells the hand resting on the screen from a finger that means something. The pen decides: while it writes,
/// nothing else on the page counts. Once it lifts, a finger may move the page at once (`mayMove`); taps wait a
/// little longer (`isPalm`), so a hand coming to rest does not press anything.
/// Someone who never uses a pen never meets it.
/// Places are in points on the screen, times in seconds (any clock, the same for all).
public struct PalmGuard {
    public var hold: PenHold = .rightBelow
    public private(set) var writing = false
    private var tip: (x: Double, y: Double)?
    private var lifted = -Double.infinity

    /// after the pen lifts, everything is ignored this long (the hand moves to the next word)…
    public static let quiet = 0.35
    /// …and touches where the hand rests this long
    public static let handRests = 1.5
    /// wide touches are a hand whenever a pen was used in the last while
    static let wide = 42.0, penInUse = 20.0
    /// how far the hand reaches from the tip
    static let reach = 460.0

    public init() {}

    public mutating func penDown(x: Double, y: Double) { writing = true; tip = (x, y) }
    public mutating func penMoved(x: Double, y: Double) { tip = (x, y) }
    public mutating func penUp(at time: Double) { writing = false; lifted = time }

    /// Is this place where the hand rests when the tip is at `t`?
    public func underHand(x: Double, y: Double, tip t: (x: Double, y: Double)) -> Bool {
        let dx = x - t.x, dy = y - t.y
        let far = (dx * dx + dy * dy).squareRoot()
        guard far < Self.reach else { return false }
        if far < 30 { return true }
        // a wide half circle on the hand's side
        let d = hold.direction
        return (dx * d.x + dy * d.y) / far > -0.1
    }

    public func underHand(x: Double, y: Double) -> Bool { tip.map { underHand(x: x, y: y, tip: $0) } ?? false }

    /// May a touch that came down after the pen lifted scroll or zoom the page? Only a wide one where the hand
    /// rests may not, and only for a moment. When in doubt the page moves: if it was the hand after all, the pen
    /// follows at once and the page is put back.
    public func mayMove(x: Double, y: Double, radius: Double, at time: Double) -> Bool {
        if writing { return false }
        return !(time - lifted < Self.handRests && radius >= Self.wide && underHand(x: x, y: y))
    }

    /// Should a tap or hold by this touch (not the pen) be left out? `radius`: how wide it is.
    public func isPalm(x: Double, y: Double, radius: Double, at time: Double) -> Bool {
        if writing { return true }
        let since = time - lifted
        if since < Self.quiet { return true }
        if since < Self.penInUse, radius >= Self.wide { return true }
        return since < Self.handRests && underHand(x: x, y: y)
    }
}
