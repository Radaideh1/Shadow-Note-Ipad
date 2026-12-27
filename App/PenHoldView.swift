import SwiftUI
import ShadowCore

/// "How do you hold a pen?": six hands to choose from. It tells the page where your hand rests (see `PalmGuard`).
struct PenHoldGrid: View {
    @Environment(Editor.self) private var editor
    private let order: [PenHold] = [.rightAbove, .rightSide, .rightBelow, .leftAbove, .leftSide, .leftBelow]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(order[(row * 3)..<(row * 3 + 3)], id: \.self) { h in
                        let on = editor.penHold == h
                        Button { editor.setPenHold(h) } label: {
                            HandPicture(hold: h)
                                .frame(width: 112, height: 94)
                                .padding(6)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Theme.accent : .clear, lineWidth: 3))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Self.name(h))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    static func name(_ h: PenHold) -> String {
        let side: String
        switch h {
        case .rightAbove, .leftAbove: side = "wrist above"
        case .rightSide, .leftSide: side = "wrist to the side"
        case .rightBelow, .leftBelow: side = "wrist below"
        }
        return (h.left ? "Left hand, " : "Right hand, ") + side
    }
}

/// The popover in the Draw tab.
struct PenHoldPopover: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How do you hold a pen?").font(.headline)
            PenHoldGrid()
            Text("While you write, your hand does not move the page or open anything on it.")
                .font(.caption).foregroundStyle(Theme.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 430)
        .presentationCompactAdaptation(.popover)
    }
}

/// A hand with a pen on a sheet: one drawing, turned around the pen's tip (and mirrored for the left hand).
private struct HandPicture: View {
    let hold: PenHold

    var body: some View {
        Canvas { c, size in
            // drawn on a field of 212 × 178, the sheet inside it
            let k = min(size.width / 212, size.height / 178)
            c.scaleBy(x: k, y: k)
            c.translateBy(x: 6, y: 4)
            c.fill(Path(roundedRect: CGRect(x: 0, y: 12, width: 200, height: 150), cornerRadius: 6), with: .color(Color(rgb: 0xe4e1ea)))
            if hold.left { c.translateBy(x: 200, y: 0); c.scaleBy(x: -1, y: 1) }
            let tip: CGPoint
            switch hold {
            case .rightAbove, .leftAbove: tip = CGPoint(x: 104, y: 140)
            case .rightSide, .leftSide: tip = CGPoint(x: 52, y: 92)
            case .rightBelow, .leftBelow: tip = CGPoint(x: 62, y: 46)
            }
            c.translateBy(x: tip.x, y: tip.y)
            c.rotate(by: .degrees(hold.turn))
            c.scaleBy(x: 0.82, y: 0.82)
            let line = GraphicsContext.Shading.color(Color(rgb: 0x6b7280)), skin = GraphicsContext.Shading.color(.white)
            func draw(_ p: Path, _ fill: GraphicsContext.Shading?, _ width: CGFloat = 3) {
                if let fill { c.fill(p, with: fill) }
                c.stroke(p, with: line, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            draw(Self.palm, skin)
            draw(Self.hollow, .color(Color(rgb: 0xc9c4d4)), 2.5)
            draw(Self.creases, nil, 2.5)
            c.fill(Self.pen, with: line)
            draw(Self.finger, skin)
            draw(Self.thumb, skin)
        }
        .accessibilityHidden(true)
    }

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static let palm = Path { q in
        q.move(to: p(20, -12))
        q.addCurve(to: p(86, -20), control1: p(46, -24), control2: p(72, -28))
        q.addCurve(to: p(122, 44), control1: p(100, -6), control2: p(112, 18))
        q.addCurve(to: p(102, 180), control1: p(114, 78), control2: p(104, 104))
        q.addLine(to: p(36, 180))
        q.addCurve(to: p(8, 60), control1: p(36, 112), control2: p(14, 84))
        q.addCurve(to: p(8, 20), control1: p(0, 42), control2: p(0, 26))
        q.closeSubpath()
    }
    private static let hollow = Path { q in
        q.move(to: p(30, 24))
        q.addCurve(to: p(84, 26), control1: p(46, 12), control2: p(78, 14))
        q.addCurve(to: p(56, 72), control1: p(86, 46), control2: p(70, 66))
        q.addCurve(to: p(30, 24), control1: p(42, 66), control2: p(30, 48))
        q.closeSubpath()
    }
    private static let creases = Path { q in
        q.move(to: p(44, 58)); q.addLine(to: p(62, 30))
        q.move(to: p(56, 70)); q.addLine(to: p(74, 34))
    }
    private static let pen = Path { q in
        q.move(to: .zero)
        q.addLine(to: p(20, -1))
        q.addLine(to: p(160, 47))
        q.addCurve(to: p(155, 62), control1: p(169, 51), control2: p(164, 65))
        q.addLine(to: p(15, 14))
        q.closeSubpath()
    }
    private static let finger = Path { q in
        q.move(to: p(24, 2))
        q.addCurve(to: p(26, -16), control1: p(14, -2), control2: p(16, -14))
        q.addCurve(to: p(80, -26), control1: p(46, -24), control2: p(66, -30))
        q.addCurve(to: p(80, -5), control1: p(92, -22), control2: p(92, -8))
        q.addCurve(to: p(24, 2), control1: p(62, -2), control2: p(40, 4))
        q.closeSubpath()
    }
    private static let thumb = Path { q in
        q.move(to: p(6, 40))
        q.addCurve(to: p(14, 12), control1: p(-2, 26), control2: p(4, 12))
        q.addCurve(to: p(30, 34), control1: p(26, 12), control2: p(28, 22))
        q.addCurve(to: p(58, 74), control1: p(34, 52), control2: p(44, 64))
    }
}
