import UIKit

/// The highlighter layer: every highlighter stroke drawn solid and then made see-through once, so where
/// highlights overlap they do not get darker.
///
/// It used to be one shape layer per stroke inside a see-through group layer. Core Animation drew that group
/// off-screen again on every zoom and scroll frame (and once more for each stroke cut by the eraser), which
/// made busy pages lag and the iPad warm. Now the strokes are drawn into tiles in the background, once per
/// detail level; while zooming the tiles are only stretched.
///
/// When the highlights change, a new set of tiles is drawn out of sight and swapped in when it is ready, so
/// the old highlights never blink.
final class HighlightLayerView: UIView {
    struct Mark {
        let path: CGPath
        let color: CGColor
        let width: CGFloat
        /// the part left after the point eraser (nil = all of it)
        let mask: CGPath?
        /// where it draws, line width included
        let box: CGRect
    }

    /// how see-through the highlights are
    static let alpha: CGFloat = 0.34

    private var current: DrawnTiles?
    private var incoming: DrawnTiles?
    private var swapWork: DispatchWorkItem?
    private var fallbackWork: DispatchWorkItem?
    private var marks: [Mark] = []
    /// counts the sets of tiles: a tile of an older set says nothing about the newest
    private var round = 0

    /// the highlighter stroke being drawn right now
    private let preview: CAShapeLayer = {
        let l = CAShapeLayer()
        l.fillColor = nil
        l.lineCap = .round
        l.lineJoin = .round
        l.actions = ["path": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull(), "hidden": NSNull(), "position": NSNull(), "bounds": NSNull()]
        return l
    }()
    /// the preview is cleared when the new tiles (which include the finished stroke) are on screen
    private var clearPreviewOnSwap = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        layer.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { cancelSwap(); current?.retire(); incoming?.retire() }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview.frame = bounds
        // the board changed size (paper direction): draw again for the new size
        // (or it had no size yet when the highlights came)
        let drawn = current ?? incoming
        if let c = drawn, c.frame.size != bounds.size { set(quietly: true, marks) }
        else if drawn == nil, !marks.isEmpty { set(quietly: true, marks) }
    }

    func set(quietly: Bool = false, _ new: [Mark]) {
        marks = new
        cancelSwap()
        incoming?.retire(); incoming = nil
        guard !new.isEmpty, bounds.width > 0 else {
            current?.retire(); current = nil
            if !quietly { clearPreview() }
            return
        }
        round += 1
        let me = round
        let t = Self.tiles(frame: bounds, marks: new) { [weak self] in self?.tileDrawn(me) }
        if quietly || (current == nil && preview.path == nil) {
            // nothing on screen that could blink: show it straight away
            current?.retire()
            layer.insertSublayer(t, at: 0)
            current = t
            return
        }
        // drawn almost invisible above the old tiles, then swapped in
        t.opacity = 0.01
        if let c = current { layer.insertSublayer(t, above: c) } else { layer.insertSublayer(t, at: 0) }
        incoming = t
        clearPreviewOnSwap = true
        let fb = DispatchWorkItem { [weak self] in self?.swap() }
        fallbackWork = fb
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: fb)
    }

    /// A tile of the new set was drawn: swap once no more come for a moment.
    private func tileDrawn(_ n: Int) {
        guard incoming != nil, n == round else { return }
        swapWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.swap() }
        swapWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    private func swap() {
        cancelSwap()
        guard let t = incoming else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        t.opacity = 1
        current?.retire()
        current = t
        incoming = nil
        if clearPreviewOnSwap { clearPreviewOnSwap = false; preview.path = nil }
        CATransaction.commit()
    }

    private func cancelSwap() {
        swapWork?.cancel(); swapWork = nil
        fallbackWork?.cancel(); fallbackWork = nil
    }

    /// The stroke being drawn (nil hides it, unless new tiles are on their way with it).
    func showPreview(_ path: CGPath?, color: UIColor, width: CGFloat) {
        if path == nil, incoming != nil { return } // cleared by the swap
        if path != nil { clearPreviewOnSwap = false }
        preview.path = path
        preview.strokeColor = color.withAlphaComponent(Self.alpha).cgColor
        preview.lineWidth = width
    }

    /// Hide the preview now, whatever is on its way.
    func clearPreview() {
        clearPreviewOnSwap = false
        preview.path = nil
    }
}

extension HighlightLayerView {
    /// One set of highlighter tiles (never changed once made).
    static func tiles(frame: CGRect, marks: [Mark], onDrawn: @escaping () -> Void) -> DrawnTiles {
        DrawnTiles(frame: frame, onDrawn: onDrawn) { ctx, rect in
            let hits = marks.filter { $0.box.intersects(rect) }
            guard !hits.isEmpty else { return }
            ctx.setAlpha(alpha)
            ctx.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for m in hits {
                ctx.saveGState()
                if let mask = m.mask { ctx.addPath(mask); ctx.clip() }
                ctx.addPath(m.path)
                ctx.setStrokeColor(m.color)
                ctx.setLineWidth(m.width)
                ctx.strokePath()
                ctx.restoreGState()
            }
            ctx.endTransparencyLayer()
        }
    }
}
